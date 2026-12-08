//
//  VideoEncoder.swift
//  StudioCodec
//
//  Hardware HEVC/H.264 encoder tuned for latency: real-time, no B-frames,
//  low-latency rate control, keyframe at least every 2 s. The IOSurface-backed
//  capture buffer goes straight in — no copies, no CIImage/CGImage.
//

import CoreMedia
import Foundation
import os
import StudioProtocol
import VideoToolbox

public struct EncodedVideoFrame: Sendable {
    /// Length-prefixed NAL units; parameter sets come first on keyframes.
    public let data: Data
    public let isKeyframe: Bool
    public let codec: VideoCodec
    public let ptsMicros: UInt64

    public var flags: MediaFlags {
        var flags: MediaFlags = codec == .hevc ? [.hevc] : []
        if isKeyframe { flags.formUnion([.keyframe, .parameterSets]) }
        return flags
    }
}

public enum VideoCodecError: Error, Sendable, Equatable {
    case sessionCreation(OSStatus)
    case encode(OSStatus)
}

public final class VideoEncoder: @unchecked Sendable {
    public let config: VideoConfig
    private let session: VTCompressionSession
    private let output: @Sendable (EncodedVideoFrame) -> Void
    private let lock = OSAllocatedUnfairLock(initialState: false) // pending forced keyframe
    private let signposter = OSSignposter(subsystem: "app.studiodesk.StudioKit", category: "encode")

    public init(config: VideoConfig, output: @escaping @Sendable (EncodedVideoFrame) -> Void) throws(VideoCodecError) {
        self.config = config.validated()
        self.output = output
        self.session = try Self.makeSession(config: self.config)
        Self.configure(session, config: self.config)
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    deinit {
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(session)
    }

    /// Requests that the next encoded frame is a keyframe (after loss on the iPad).
    public func forceKeyframe() {
        lock.withLock { $0 = true }
    }

    /// Adaptive bitrate: takes effect on the next frame.
    public func setBitrate(_ bitsPerSecond: Int) {
        let clamped = min(max(bitsPerSecond, VideoConfig.bitrateRange.lowerBound), VideoConfig.bitrateRange.upperBound)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: clamped as CFNumber)
    }

    /// Encodes one frame asynchronously; `output` is called from a VideoToolbox thread.
    public func encode(_ pixelBuffer: CVPixelBuffer, ptsMicros: UInt64) throws(VideoCodecError) {
        let force = lock.withLock { state -> Bool in defer { state = false }; return state }
        let properties: CFDictionary? = force ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let pts = CMTime(value: CMTimeValue(ptsMicros), timescale: 1_000_000)
        let interval = signposter.beginInterval("encode")
        let codec = config.codec
        let output = output
        let signposter = signposter
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: pixelBuffer, presentationTimeStamp: pts,
                                                     duration: .invalid, frameProperties: properties,
                                                     infoFlagsOut: nil) { status, _, sample in
            signposter.endInterval("encode", interval)
            guard status == noErr, let sample, let frame = Self.package(sample, codec: codec, ptsMicros: ptsMicros) else { return }
            output(frame)
        }
        guard status == noErr else { throw .encode(status) }
    }

    // MARK: - Private

    private static func makeSession(config: VideoConfig) throws(VideoCodecError) -> VTCompressionSession {
        let codecType: CMVideoCodecType = config.codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
        func create(lowLatency: Bool) -> (OSStatus, VTCompressionSession?) {
            var spec: [CFString: Any] = [:]
            if #available(iOS 17.4, macOS 10.15, *) {
                spec[kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder] = true
            }
            if lowLatency { spec[kVTVideoEncoderSpecification_EnableLowLatencyRateControl] = true }
            var session: VTCompressionSession?
            let status = VTCompressionSessionCreate(allocator: nil, width: Int32(config.width), height: Int32(config.height),
                                                    codecType: codecType, encoderSpecification: spec as CFDictionary,
                                                    imageBufferAttributes: nil, compressedDataAllocator: nil,
                                                    outputCallback: nil, refcon: nil, compressionSessionOut: &session)
            return (status, session)
        }
        // Low-latency rate control is not available for every codec/OS pair; fall back gracefully.
        var (status, session) = create(lowLatency: true)
        if status != noErr || session == nil { (status, session) = create(lowLatency: false) }
        guard status == noErr, let session else { throw .sessionCreation(status) }
        return session
    }

    private static func configure(_ session: VTCompressionSession, config: VideoConfig) {
        let profile = config.codec == .hevc ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_High_AutoLevel
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ProfileLevel: profile,
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 2,
            kVTCompressionPropertyKey_ExpectedFrameRate: config.fps,
            kVTCompressionPropertyKey_AverageBitRate: config.bitrate,
        ]
        for (key, value) in properties {
            VTSessionSetProperty(session, key: key, value: value as CFTypeRef)
        }
    }

    private static func package(_ sample: CMSampleBuffer, codec: VideoCodec, ptsMicros: UInt64) -> EncodedVideoFrame? {
        guard let block = sample.dataBuffer, let body = try? block.dataBytes() else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let isKeyframe = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        var data = Data()
        if isKeyframe, let format = sample.formatDescription {
            data = NALUnits.join(NALUnits.parameterSets(of: format, codec: codec))
        }
        data.append(body)
        return EncodedVideoFrame(data: data, isKeyframe: isKeyframe, codec: codec, ptsMicros: ptsMicros)
    }
}
