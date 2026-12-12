//
//  CaptureEngine.swift
//  StudioSender
//
//  ScreenCaptureKit → VideoToolbox → network, with no copies and no compositing.
//  • Only `.complete` frames are encoded; when the screen is idle the last frame
//    is re-sent at 5 fps so the iPad keeps receiving.
//  • Privacy mode immediately encodes a black frame and stops capturing entirely.
//  • System audio from the same stream is encoded to AAC (on by default, switchable).
//

import AVFoundation
import CoreMedia
import Foundation
import os
@preconcurrency import ScreenCaptureKit
import StudioClock
import StudioCodec
import StudioProtocol

nonisolated final class CaptureEngine: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Output: Sendable {
        var video: @Sendable (EncodedVideoFrame) -> Void
        var audio: @Sendable (_ aac: Data, _ ptsMicros: UInt64) -> Void
        var stopped: @Sendable (_ error: String?) -> Void
    }

    static let idleRepeatInterval: TimeInterval = 0.2 // 5 fps

    private let queue = DispatchQueue(label: "studiosender.capture", qos: .userInteractive)
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "StudioSender", category: "capture")
    private let output: Output

    // Confined to `queue`.
    private var stream: SCStream?
    private var source: CaptureSource?
    private var config = VideoConfig.default
    private var encoder: VideoEncoder?
    private let audioEncoder = AudioPacketEncoder()
    /// Mac system audio is on by default; the iPad can switch it off (then it is not even captured).
    private var capturesSystemAudio = true
    private var lastFrame: CVPixelBuffer?
    private var blackFrame: CVPixelBuffer?
    private var lastEncodeMicros: UInt64 = 0
    private var idleTimer: DispatchSourceTimer?
    private var privacy = false

    init(output: Output) {
        self.output = output
    }

    // MARK: - Control (async, safe from the main actor)

    func start(source: CaptureSource, config: VideoConfig) async throws {
        try await perform {
            self.source = source
            self.config = config.validated()
            try self.makeEncoder()
            self.startIdleTimer()
        }
        if !(await isPrivate) { try await startStream() }
    }

    func stop() async {
        await stopStream()
        await perform {
            self.idleTimer?.cancel()
            self.idleTimer = nil
            self.encoder = nil
            self.lastFrame = nil
        }
    }

    func update(source: CaptureSource) async throws {
        let running = await perform { self.stream != nil }
        try await perform {
            self.source = source
            self.lastFrame = nil
            try self.makeEncoder()
        }
        if running {
            await stopStream()
            try await startStream()
        }
    }

    func update(config: VideoConfig) async throws {
        let running = await perform { self.stream != nil }
        try await perform {
            self.config = config.validated()
            try self.makeEncoder()
        }
        if running {
            await stopStream()
            try await startStream()
        }
    }

    /// Privacy on: black frame right now, then stop capturing. Off: capture resumes.
    func setPrivacy(_ enabled: Bool) async throws {
        let hasSource = await perform { () -> Bool in
            self.privacy = enabled
            if enabled { self.lastFrame = nil; self.encodeBlack() }
            return self.encoder != nil
        }
        guard hasSource else { return }
        if enabled { await stopStream() } else { try await startStream() }
    }

    func forceKeyframe() { queue.async { self.encoder?.forceKeyframe() } }

    /// Turns Mac system audio on or off; a running stream is reconfigured in place.
    func setSystemAudio(_ enabled: Bool) async {
        let update = await perform { () -> (SCStream, SCStreamConfiguration)? in
            self.capturesSystemAudio = enabled
            guard let stream = self.stream, let encoder = self.encoder else { return nil }
            return (stream, Self.streamConfiguration(width: encoder.config.width, height: encoder.config.height,
                                                     fps: encoder.config.fps, audio: enabled))
        }
        guard let (stream, configuration) = update else { return }
        try? await stream.updateConfiguration(configuration)
    }
    func setBitrate(_ bps: Int) { queue.async { self.encoder?.setBitrate(bps) } }

    var outputSize: CGSize {
        get async { await perform { self.encoder.map { CGSize(width: $0.config.width, height: $0.config.height) } ?? .zero } }
    }

    private var isPrivate: Bool { get async { await perform { self.privacy } } }

    // MARK: - Stream

    private func startStream() async throws {
        guard let (filter, configuration) = await perform({ () -> (SCContentFilter, SCStreamConfiguration)? in
            // One screen stream at a time: a second one for the same source fails to start.
            guard self.stream == nil, let source = self.source, let encoder = self.encoder else { return nil }
            return (source.filter, Self.streamConfiguration(width: encoder.config.width, height: encoder.config.height,
                                                            fps: encoder.config.fps, audio: self.capturesSystemAudio))
        }) else { return }
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try await stream.startCapture()
        await perform { self.stream = stream }
        logger.info("capture started")
    }

    private func stopStream() async {
        guard let stream = await perform({ () -> SCStream? in defer { self.stream = nil }; return self.stream }) else { return }
        try? await stream.stopCapture()
        logger.info("capture stopped")
    }

    static func streamConfiguration(width: Int, height: Int, fps: Int, audio: Bool) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        configuration.queueDepth = 3
        configuration.showsCursor = false // the iPad redraws the cursor
        configuration.scalesToFit = true
        configuration.capturesAudio = audio
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = Int(AACFormat.sampleRate)
        configuration.channelCount = Int(AACFormat.channels)
        return configuration
    }

    // MARK: - SCStreamOutput (on `queue`)

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen: handleScreen(sampleBuffer)
        case .audio: handleAudio(sampleBuffer)
        default: break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let stopped = ObjectIdentifier(stream)
        queue.async {
            guard let current = self.stream, ObjectIdentifier(current) == stopped else { return }
            self.stream = nil
            self.output.stopped(error.localizedDescription)
        }
    }

    private func handleScreen(_ sample: CMSampleBuffer) {
        guard !privacy, Self.isComplete(sample), let pixelBuffer = sample.imageBuffer,
              let pts = HostClock.micros(from: sample.presentationTimeStamp) else { return }
        lastFrame = pixelBuffer
        encode(pixelBuffer, pts: pts)
    }

    private func handleAudio(_ sample: CMSampleBuffer) {
        guard !privacy, capturesSystemAudio, let pts = HostClock.micros(from: sample.presentationTimeStamp) else { return }
        for packet in audioEncoder.encode(sample) { output.audio(packet, pts) }
    }

    // MARK: - Encoding helpers (on `queue`)

    private func makeEncoder() throws {
        guard let source else { return }
        let size = ScreenGeometry.outputSize(sourcePixels: source.pixelSize,
                                             limit: CGSize(width: config.width, height: config.height))
        var effective = config
        effective.width = Int(size.width)
        effective.height = Int(size.height)
        let output = output
        encoder = try VideoEncoder(config: effective) { output.video($0) }
        blackFrame = Self.makeBlackFrame(width: effective.width, height: effective.height)
        encoder?.forceKeyframe()
    }

    private func encode(_ pixelBuffer: CVPixelBuffer, pts: UInt64) {
        do {
            try encoder?.encode(pixelBuffer, ptsMicros: pts)
            lastEncodeMicros = HostClock.nowMicros()
        } catch {
            logger.error("encode failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func encodeBlack() {
        guard let blackFrame else { return }
        encoder?.forceKeyframe()
        encode(blackFrame, pts: HostClock.nowMicros())
    }

    private func startIdleTimer() {
        idleTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.idleRepeatInterval, repeating: Self.idleRepeatInterval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = HostClock.nowMicros()
            guard now &- lastEncodeMicros >= UInt64(Self.idleRepeatInterval * 1_000_000) else { return }
            if privacy { encodeBlack() } else if let lastFrame { encode(lastFrame, pts: now) }
        }
        timer.resume()
        idleTimer = timer
    }

    private func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    private func perform<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    // MARK: - Static helpers

    private static func isComplete(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete
    }

    /// Allocated once per output size — never per frame.
    private static func makeBlackFrame(width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()]
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                  attributes as CFDictionary, &buffer) == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        for (plane, value) in [(0, UInt8(16)), (1, UInt8(128))] { // video-range black, neutral chroma
            guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { continue }
            memset(base, Int32(value), CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane))
        }
        return buffer
    }
}
