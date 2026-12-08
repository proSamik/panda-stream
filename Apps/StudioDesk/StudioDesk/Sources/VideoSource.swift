//
//  VideoSource.swift
//  StudioDesk
//
//  Every input the compositor can draw. The compositor always pulls the newest
//  frame and never waits: each source keeps exactly one frame in a `LatestFrame` box.
//

import CoreVideo
import Foundation

nonisolated struct SourceFrame: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
    let ptsMicros: UInt64
}

nonisolated enum SourceState: Equatable, Sendable {
    case unavailable(String)
    case waiting
    case live
}

nonisolated protocol VideoSource: AnyObject, Sendable {
    func latestFrame() -> SourceFrame?
}

/// One-slot, lock-protected "newest frame wins" box shared by all sources.
nonisolated final class LatestFrame: @unchecked Sendable {
    private let lock = NSLock()
    private var frame: SourceFrame?
    private var count = 0

    func store(_ frame: SourceFrame) {
        lock.withLock {
            self.frame = frame
            count += 1
        }
    }

    func load() -> SourceFrame? { lock.withLock { frame } }

    func clear() { lock.withLock { frame = nil } }

    /// Frames stored since the last call (for fps readouts).
    func takeCount() -> Int {
        lock.withLock {
            defer { count = 0 }
            return count
        }
    }
}
