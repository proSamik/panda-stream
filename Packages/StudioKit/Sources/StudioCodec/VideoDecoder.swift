//
//  VideoDecoder.swift
//  StudioCodec
//
//  Real-time hardware decoder. Outputs IOSurface-backed, Metal-compatible 420v
//  pixel buffers that the compositor wraps as textures without copying.
//  Recreates its session whenever the stream's parameter sets change.
//

import CoreMedia
import CoreVideo
import Foundation
import os
import StudioProtocol
import VideoToolbox

public final class VideoDecoder: @unchecked Sendable {
    public typealias Output = @Sendable (_ pixelBuffer: CVPixelBuffer, _ ptsMicros: UInt64) -> Void

    private let output: Output
    private var session: VTDecompressionSession?
    private var format: CMVideoFormatDescription?
    private var parameterSets: [Data] = []
    private let signposter = OSSignposter(subsystem: "app.studiodesk.StudioKit", category: "decode")

    /// Duration of the last decode, milliseconds (reported to the Mac in `stats`).
    public private(set) var lastDecodeMillis: Double = 0

    public init(output: @escaping Output) {
        self.output = output
    }

    deinit {
        if let session { VTDecompressionSessionInvalidate(session) }
    }

    /// Decodes one reassembled access unit synchronously. Call from one serial queue.
    /// Returns `false` when the frame could not be decoded (caller should request a keyframe).
    @discardableResult
    public func decode(_ payload: Data, flags: MediaFlags, ptsMicros: UInt64) -> Bool {
        let codec: VideoCodec = flags.contains(.hevc) ? .hevc : .h264
        guard var units = NALUnits.split(payload), !units.isEmpty else { return false }

        if flags.contains(.parameterSets) {
            let sets = units.filter { NALUnits.isParameterSet($0, codec: codec) }
            units.removeAll { NALUnits.isParameterSet($0, codec: codec) }
            if sets != parameterSets {
                guard let newFormat = NALUnits.formatDescription(from: sets, codec: codec) else { return false }
                parameterSets = sets
                format = newFormat
                resetSession()
            }
        }
        guard let format, !units.isEmpty, let session = session ?? makeSession(format: format) else { return false }
        guard let sample = Self.sampleBuffer(NALUnits.join(units), format: format, ptsMicros: ptsMicros) else { return false }

        let start = DispatchTime.now().uptimeNanoseconds
        let interval = signposter.beginInterval("decode")
        let output = output
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            guard status == noErr, let image else { return }
            output(image, ptsMicros)
        }
        signposter.endInterval("decode", interval)
        lastDecodeMillis = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        if status != noErr { resetSession() }
        return status == noErr
    }

    // MARK: - Private

    private func resetSession() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
    }

    private func makeSession(format: CMVideoFormatDescription) -> VTDecompressionSession? {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
        ]
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil,
                                                  imageBufferAttributes: attributes as CFDictionary,
                                                  outputCallback: nil, decompressionSessionOut: &session)
        guard status == noErr, let session else { return nil }
        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        self.session = session
        return session
    }

    private static func sampleBuffer(_ data: Data, format: CMVideoFormatDescription, ptsMicros: UInt64) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        let length = data.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: length, flags: 0,
                                                 blockBufferOut: &block) == noErr, let block else { return nil }
        let copied = data.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
        }
        guard copied == noErr else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMTime(value: CMTimeValue(ptsMicros), timescale: 1_000_000),
                                        decodeTimeStamp: .invalid)
        var sizes = [length]
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &sizes, sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }
}
