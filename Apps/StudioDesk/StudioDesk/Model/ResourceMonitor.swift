//
//  ResourceMonitor.swift
//  StudioDesk
//
//  How much of the iPad StudioDesk is using: memory footprint (what iPadOS counts
//  against the app's limit) and CPU across all threads. Shown in Settings ▸ Diagnostics.
//

import Darwin
import Foundation

nonisolated enum ResourceMonitor {
    struct Sample: Sendable, Equatable {
        /// Physical footprint in megabytes.
        var memoryMB: Double
        /// CPU in percent of one core (can exceed 100 % on a multi-core iPad).
        var cpuPercent: Double
    }

    static func sample() -> Sample {
        Sample(memoryMB: memoryFootprintMB(), cpuPercent: cpuPercent())
    }

    static func memoryFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    static func cpuPercent() -> Double {
        var threads: thread_act_array_t?
        var threadCount = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &threads, &threadCount) == KERN_SUCCESS, let threads else { return 0 }
        defer {   // release every thread port and the array itself
            for index in 0 ..< Int(threadCount) { mach_port_deallocate(mach_task_self_, threads[index]) }
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)),
                          vm_size_t(Int(threadCount) * MemoryLayout<thread_t>.stride))
        }
        var total = 0.0
        for index in 0 ..< Int(threadCount) {
            var info = thread_basic_info()
            var count = mach_msg_type_number_t(THREAD_INFO_MAX)
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    thread_info(threads[index], thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
                }
            }
            if status == KERN_SUCCESS, info.flags & TH_FLAGS_IDLE == 0 {
                total += Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100
            }
        }
        return total
    }
}
