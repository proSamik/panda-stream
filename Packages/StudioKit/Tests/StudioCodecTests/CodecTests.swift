//
//  CodecTests.swift
//  StudioCodecTests
//
//  Encode → wire bytes → decode round trips on the real hardware codecs.
//

@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import StudioProtocol
import Testing
@testable import StudioCodec

final class Box<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [T] = []
    func append(_ v: T) { lock.withLock { values.append(v) } }
    var all: [T] { lock.withLock { values } }
}

enum TestPixels {
    /// IOSurface-backed 420v buffer with a horizontal luma gradient (moving with `shift`).
    static func make(width: Int, height: Int, shift: Int) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](), kCVPixelBufferMetalCompatibilityKey: true]
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &buffer)
        let pb = buffer!
        CVPixelBufferLockBaseAddress(pb, [])
        let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        for row in 0 ..< height { for col in 0 ..< width { y[row * yStride + col] = UInt8(16 + (col + shift) % 200) } }
        let uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1)!.assumingMemoryBound(to: UInt8.self)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
        for row in 0 ..< height / 2 { for col in 0 ..< width { uv[row * uvStride + col] = 128 } }
        CVPixelBufferUnlockBaseAddress(pb, [])
        return pb
    }

    static func meanLuma(_ pb: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let w = CVPixelBufferGetWidthOfPlane(pb, 0), h = CVPixelBufferGetHeightOfPlane(pb, 0)
        var sum = 0
        for row in 0 ..< h { for col in 0 ..< w { sum += Int(y[row * stride + col]) } }
        return Double(sum) / Double(w * h)
    }
}

struct VideoCodecTests {
    @Test(arguments: VideoCodec.allCases)
    func encodeDecodeRoundTrip(codec: VideoCodec) async throws {
        let config = VideoConfig(width: 640, height: 360, fps: 30, bitrate: 4_000_000, codec: codec)
        let encoded = Box<EncodedVideoFrame>()
        let encoder = try VideoEncoder(config: config) { encoded.append($0) }
        for i in 0 ..< 15 {
            try encoder.encode(TestPixels.make(width: 640, height: 360, shift: i * 4), ptsMicros: UInt64(i) * 33_333)
        }
        for _ in 0 ..< 100 where encoded.all.count < 15 { try await Task.sleep(for: .milliseconds(20)) }
        let frames = encoded.all
        #expect(frames.count == 15)
        let first = try #require(frames.first)
        #expect(first.isKeyframe)
        #expect(first.flags.contains([.keyframe, .parameterSets]))
        #expect(first.flags.contains(.hevc) == (codec == .hevc))
        #expect(frames.dropFirst().allSatisfy { !$0.isKeyframe }) // 2 s keyframe interval

        let decoded = Box<(Int, Int, Double, UInt64)>()
        let decoder = VideoDecoder { pb, pts in
            decoded.append((CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), TestPixels.meanLuma(pb), pts))
            #expect(CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
            #expect(CVPixelBufferGetIOSurface(pb) != nil)
        }
        for frame in frames { #expect(decoder.decode(frame.data, flags: frame.flags, ptsMicros: frame.ptsMicros)) }
        let out = decoded.all
        #expect(out.count == 15)
        #expect(out.allSatisfy { $0.0 == 640 && $0.1 == 360 })
        let original = TestPixels.meanLuma(TestPixels.make(width: 640, height: 360, shift: 0))
        #expect(abs(out[0].2 - original) < 6)
        #expect(out.map(\.3) == frames.map(\.ptsMicros))
    }

    @Test func forcedKeyframeAndDecoderNeedsParameterSets() async throws {
        let encoded = Box<EncodedVideoFrame>()
        let encoder = try VideoEncoder(config: VideoConfig(width: 320, height: 180, fps: 30, bitrate: 1_000_000, codec: .hevc)) {
            encoded.append($0)
        }
        for i in 0 ..< 4 {
            if i == 3 { encoder.forceKeyframe() }
            try encoder.encode(TestPixels.make(width: 320, height: 180, shift: i), ptsMicros: UInt64(i))
        }
        for _ in 0 ..< 100 where encoded.all.count < 4 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(encoded.all.map(\.isKeyframe) == [true, false, false, true])

        // A decoder that joins mid-stream cannot decode until a keyframe with parameter sets.
        let decoder = VideoDecoder { _, _ in }
        let delta = encoded.all[1]
        #expect(!decoder.decode(delta.data, flags: delta.flags, ptsMicros: 0))
        let key = encoded.all[3]
        #expect(decoder.decode(key.data, flags: key.flags, ptsMicros: 0))
    }

    @Test func rejectsGarbage() {
        let decoder = VideoDecoder { _, _ in Issue.record("should not output") }
        #expect(!decoder.decode(Data([0, 0, 0, 99, 1, 2]), flags: [.keyframe, .parameterSets, .hevc], ptsMicros: 0))
        #expect(!decoder.decode(Data(), flags: [], ptsMicros: 0))
    }

    @Test func nalSplitJoinRoundTrip() throws {
        let units = [Data([0x40, 1, 2]), Data([0x42, 3]), Data([0x26, 4, 5, 6])]
        let joined = NALUnits.join(units)
        #expect(NALUnits.split(joined) == units)
        #expect(NALUnits.split(joined.dropLast()) == nil)
        #expect(NALUnits.isParameterSet(Data([0x40]), codec: .hevc))   // VPS (32)
        #expect(!NALUnits.isParameterSet(Data([0x26]), codec: .hevc))  // IDR slice
        #expect(NALUnits.isParameterSet(Data([0x67]), codec: .h264))   // SPS
        #expect(!NALUnits.isParameterSet(Data([0x65]), codec: .h264))  // IDR
    }
}

struct AACCodecTests {
    private func sine(frames: AVAudioFrameCount) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: AACFormat.pcm, frameCapacity: frames)!
        buffer.frameLength = frames
        for ch in 0 ..< Int(AACFormat.channels) {
            let data = buffer.floatChannelData![ch]
            for i in 0 ..< Int(frames) { data[i] = 0.5 * sin(2 * .pi * 440 * Float(i) / 48_000) }
        }
        return buffer
    }

    @Test func roundTripOneSecond() throws {
        let encoder = try AACEncoder()
        let decoder = try AACDecoder()
        var packets: [Data] = []
        for _ in 0 ..< 48 { packets += encoder.encode(sine(frames: 1_000)) } // 48 000 frames in odd chunks
        #expect(packets.count >= 44 && packets.count <= 47)
        #expect(packets.allSatisfy { $0.count < ProtocolConstants.maxDatagramPayload - 16 })

        var frames: AVAudioFrameCount = 0
        var energy: Float = 0
        for packet in packets {
            for pcm in decoder.decode(packet) {
                frames += pcm.frameLength
                for i in 0 ..< Int(pcm.frameLength) { energy += abs(pcm.floatChannelData![0][i]) }
            }
        }
        #expect(frames >= 44 * 1_024)
        #expect(energy / Float(frames) > 0.1) // ≈ 0.32 for a 0.5-amplitude sine
    }

    @Test func decoderIgnoresOversizedOrEmptyPackets() throws {
        let decoder = try AACDecoder()
        #expect(decoder.decode(Data()).isEmpty)
        #expect(decoder.decode(Data(count: 10_000)).isEmpty)
    }
}
