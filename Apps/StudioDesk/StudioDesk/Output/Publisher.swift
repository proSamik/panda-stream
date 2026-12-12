//
//  Publisher.swift
//  StudioDesk
//
//  RTMPS publishing with HaishinKit: H.264 High 1080p30 CBR at the bitrate chosen in
//  Settings (6 Mbps for Twitch by default, 10 Mbps elsewhere), keyframe every 2 s, AAC 160 kbps.
//  Frames go through bounded "newest wins" buffers — the render loop never waits.
//  Reconnects with backoff when the connection drops.
//

@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import HaishinKit
import os
import RTMPHaishinKit
import VideoToolbox

nonisolated final class Publisher: @unchecked Sendable {
    enum State: Equatable, Sendable {
        case idle
        case connecting
        case live
        case reconnecting(attempt: Int, delay: TimeInterval)
        case failed(String)
    }

    struct Stats: Equatable, Sendable {
        var droppedFrames = 0
        var bitsPerSecond = 0
    }

    private struct VideoItem: @unchecked Sendable { let sample: CMSampleBuffer }
    private struct AudioItem: @unchecked Sendable { let buffer: AVAudioPCMBuffer; let time: AVAudioTime }

    static func videoSettings(bitRate: Int) -> VideoCodecSettings {
        VideoCodecSettings(
            videoSize: CGSize(width: 1_920, height: 1_080), bitRate: bitRate,
            profileLevel: kVTProfileLevel_H264_High_AutoLevel as String, scalingMode: .trim, bitRateMode: .constant,
            maxKeyFrameIntervalDuration: 2, allowFrameReordering: false, isLowLatencyRateControlEnabled: false,
            isHardwareAcceleratedEnabled: true, expectedFrameRate: 30)
    }
    static let audioSettings = AudioCodecSettings(bitRate: 160_000)

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "StudioDesk", category: "publisher")
    private let lock = NSLock()
    private var connection: RTMPConnection?
    private var stream: RTMPStream?
    private var videoInput: AsyncStream<VideoItem>.Continuation?
    private var audioInput: AsyncStream<AudioItem>.Continuation?
    private var tasks: [Task<Void, Never>] = []
    private var wantsLive = false
    private var format: CMVideoFormatDescription?
    private var storedStats = Stats()

    /// Delivered on the main actor.
    var onState: (@MainActor @Sendable (State) -> Void)?

    var stats: Stats { lock.withLock { storedStats } }

    // MARK: - Lifecycle

    func start(url: String, key: String, bitRate: Int) {
        lock.withLock { wantsLive = true; storedStats = Stats() }
        let task = Task { [weak self] in
            guard let self else { return }
            await run(url: url, key: key, bitRate: bitRate)
        }
        lock.withLock { tasks.append(task) }
    }

    func stop() {
        let (tasks, connection) = lock.withLock { () -> ([Task<Void, Never>], RTMPConnection?) in
            wantsLive = false
            videoInput?.finish()
            audioInput?.finish()
            videoInput = nil
            audioInput = nil
            defer { self.tasks.removeAll(); self.connection = nil; self.stream = nil }
            return (self.tasks, self.connection)
        }
        tasks.forEach { $0.cancel() }
        Task { try? await connection?.close() }
        report(.idle)
    }

    // MARK: - Media input (any thread)

    func append(video pixelBuffer: CVPixelBuffer, pts: CMTime) {
        guard let input = lock.withLock({ videoInput }), let sample = makeSample(pixelBuffer, pts: pts) else { return }
        if case .dropped = input.yield(VideoItem(sample: sample)) {
            lock.withLock { storedStats.droppedFrames += 1 }
        }
    }

    func append(audio buffer: AVAudioPCMBuffer, when time: AVAudioTime) {
        lock.withLock { audioInput }?.yield(AudioItem(buffer: buffer, time: time))
    }

    func countDroppedFrame() {
        lock.withLock { storedStats.droppedFrames += 1 }
    }

    // MARK: - Private

    private func run(url: String, key: String, bitRate: Int) async {
        var attempt = 0
        while lock.withLock({ wantsLive }), !Task.isCancelled {
            report(.connecting)
            do {
                try await connectAndPublish(url: url, key: key, bitRate: bitRate)
                attempt = 0
                report(.live)
                await waitUntilClosed()
            } catch {
                logger.error("publish failed: \(error.localizedDescription, privacy: .public)")
            }
            guard lock.withLock({ wantsLive }), !Task.isCancelled else { break }
            let delay = ReconnectPolicy.delay(beforeAttempt: attempt)
            report(.reconnecting(attempt: attempt + 1, delay: delay))
            attempt += 1
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private func connectAndPublish(url: String, key: String, bitRate: Int) async throws {
        let connection = RTMPConnection()
        let stream = RTMPStream(connection: connection)
        try await stream.setVideoSettings(Self.videoSettings(bitRate: bitRate))
        try await stream.setAudioSettings(Self.audioSettings)
        _ = try await connection.connect(url)
        _ = try await stream.publish(key)

        let (videoStream, videoContinuation) = AsyncStream.makeStream(of: VideoItem.self, bufferingPolicy: .bufferingNewest(3))
        let (audioStream, audioContinuation) = AsyncStream.makeStream(of: AudioItem.self, bufferingPolicy: .bufferingNewest(32))
        let feeders = [
            Task { for await item in videoStream { await stream.append(item.sample) } },
            Task { for await item in audioStream { await stream.append(item.buffer, when: item.time) } },
            Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    let bytes = await stream.info.currentBytesPerSecond
                    self?.lock.withLock { self?.storedStats.bitsPerSecond = bytes * 8 }
                }
            },
        ]
        lock.withLock {
            self.connection = connection
            self.stream = stream
            videoInput = videoContinuation
            audioInput = audioContinuation
            tasks += feeders
        }
    }

    private func waitUntilClosed() async {
        guard let connection = lock.withLock({ connection }) else { return }
        for await status in await connection.status {
            if [RTMPConnection.Code.connectClosed.rawValue, RTMPConnection.Code.connectFailed.rawValue].contains(status.code) {
                return
            }
        }
    }

    private func report(_ state: State) {
        let handler = onState
        Task { @MainActor in handler?(state) }
    }

    /// Wraps a composited program buffer for the encoder. The format description is
    /// created once and reused while the buffer geometry stays the same.
    private func makeSample(_ pixelBuffer: CVPixelBuffer, pts: CMTime) -> CMSampleBuffer? {
        let format = lock.withLock { () -> CMVideoFormatDescription? in
            if let existing = self.format, CMVideoFormatDescriptionMatchesImageBuffer(existing, imageBuffer: pixelBuffer) {
                return existing
            }
            var created: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescriptionOut: &created)
            self.format = created
            return created
        }
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        return sample
    }
}
