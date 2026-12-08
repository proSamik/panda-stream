//
//  PipelineLoopbackTests.swift
//  StudioKitIntegrationTests
//
//  The brief's "loopback mode": hardware encode → encrypted UDP over localhost →
//  reassembly → hardware decode, sender and receiver in one process.
//

import CoreVideo
import Foundation
import Network
import StudioClock
import StudioCodec
import StudioProtocol
import StudioSecurity
import Testing
import StudioTransport

final class Collector<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [T] = []
    func append(_ v: T) { lock.withLock { values.append(v) } }
    var all: [T] { lock.withLock { values } }
    func wait(_ seconds: Double = 5, until ok: ([T]) -> Bool) async -> Bool {
        for _ in 0 ..< Int(seconds * 50) where !ok(all) { try? await Task.sleep(for: .milliseconds(20)) }
        return ok(all)
    }
}

struct PipelineLoopbackTests {
    @Test func encodedFramesArriveDecodedWithLowLatency() async throws {
        let ipad = DeviceIdentity.ephemeral(), mac = DeviceIdentity.ephemeral()
        let macTrust = TrustStore(store: InMemorySecureStore()), ipadTrust = TrustStore(store: InMemorySecureStore())
        try macTrust.trust(TrustedDevice(publicKey: ipad.publicKey, name: "iPad"))
        try ipadTrust.trust(TrustedDevice(publicKey: mac.publicKey, name: "Mac"))

        let sender = SenderEndpoint(identity: mac, trust: macTrust, configuration: .init(deviceName: "Mac", advertise: false))
        let mediaReady = Collector<Bool>()
        let keyframeRequests = Collector<Bool>()
        sender.onEvent = { event in
            if case .mediaPathReady = event { mediaReady.append(true) }
            if case .command(.requestKeyframe(.video)) = event { keyframeRequests.append(true) }
        }
        await withCheckedContinuation { c in try! sender.start { c.resume() } }
        defer { sender.stop() }

        let decodedLatencies = Collector<Double>()
        let decoder = VideoDecoder { _, pts in
            decodedLatencies.append(Double(HostClock.nowMicros() - pts) / 1_000)
        }
        let receiver = ReceiverSession(identity: ipad, trust: ipadTrust, deviceName: "iPad",
                                       endpoint: .hostPort(host: "127.0.0.1", port: .init(rawValue: sender.controlPort!)!))
        receiver.onFrame = { frame in
            guard frame.kind == .video else { return }
            decoder.decode(frame.payload, flags: frame.flags, ptsMicros: frame.ptsMicros)
        }
        receiver.start()
        defer { receiver.cancel() }
        #expect(await mediaReady.wait { !$0.isEmpty })
        #expect(await keyframeRequests.wait { !$0.isEmpty }) // receiver asks for a keyframe on start

        let encoder = try VideoEncoder(config: VideoConfig(width: 1_280, height: 720, fps: 60, bitrate: 8_000_000, codec: .hevc)) {
            sender.sendMedia($0.data, kind: .video, flags: $0.flags, ptsMicros: $0.ptsMicros)
        }
        for i in 0 ..< 30 {
            try encoder.encode(Self.frame(shift: i), ptsMicros: HostClock.nowMicros())
            try await Task.sleep(for: .milliseconds(16))
        }
        #expect(await decodedLatencies.wait { $0.count >= 25 })
        let sorted = decodedLatencies.all.sorted()
        let median = sorted[sorted.count / 2]
        #expect(median < 80, "median capture→decode latency \(median) ms")
    }

    private static func frame(shift: Int) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1_280, 720, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        for plane in 0 ..< 2 {
            let base = CVPixelBufferGetBaseAddressOfPlane(pb!, plane)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pb!, plane), h = CVPixelBufferGetHeightOfPlane(pb!, plane)
            for row in 0 ..< h { for col in 0 ..< stride { base[row * stride + col] = plane == 0 ? UInt8((col + shift * 8) % 220) : 128 } }
        }
        CVPixelBufferUnlockBaseAddress(pb!, [])
        return pb!
    }
}
