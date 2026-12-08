//
//  AACCodec.swift
//  StudioCodec
//
//  AAC-LC, 48 kHz stereo, 128 kbps. One raw AAC packet (1,024 samples) per datagram —
//  both ends know the format, so no ADTS headers are sent.
//

@preconcurrency import AVFoundation
import Foundation

public enum AACFormat {
    public static let sampleRate = 48_000.0
    public static let channels: AVAudioChannelCount = 2
    public static let bitrate = 128_000
    public static let framesPerPacket: AVAudioFrameCount = 1_024

    /// Float32, non-interleaved PCM: what the encoder accepts and the decoder produces.
    public static let pcm = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!

    public static let aac: AVAudioFormat = {
        var description = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatMPEG4AAC,
                                                      mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: framesPerPacket,
                                                      mBytesPerFrame: 0, mChannelsPerFrame: channels, mBitsPerChannel: 0,
                                                      mReserved: 0)
        return AVAudioFormat(streamDescription: &description)!
    }()
}

public enum AudioCodecError: Error, Sendable {
    case converterUnavailable
}

/// Feeds an `AVAudioConverter` one buffer at a time (shared by encoder and decoder).
private func convert(_ converter: AVAudioConverter, input: AVAudioBuffer, into makeOutput: () -> AVAudioBuffer,
                     collect: (AVAudioBuffer) -> Void) {
    nonisolated(unsafe) var supplied = false
    while true {
        let output = makeOutput()
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return input
        }
        guard status == .haveData || status == .inputRanDry else { return }
        collect(output)
        if status == .inputRanDry { return }
    }
}

public final class AACEncoder: @unchecked Sendable {
    private let converter: AVAudioConverter

    /// - Parameter inputFormat: format of the PCM that will be passed to `encode`.
    public init(inputFormat: AVAudioFormat = AACFormat.pcm) throws {
        guard let converter = AVAudioConverter(from: inputFormat, to: AACFormat.aac) else { throw AudioCodecError.converterUnavailable }
        converter.bitRate = AACFormat.bitrate
        self.converter = converter
    }

    /// Returns zero or more complete AAC packets.
    public func encode(_ buffer: AVAudioPCMBuffer) -> [Data] {
        var packets: [Data] = []
        let maxSize = max(converter.maximumOutputPacketSize, 1_536)
        convert(converter, input: buffer, into: {
            AVAudioCompressedBuffer(format: AACFormat.aac, packetCapacity: 1, maximumPacketSize: maxSize)
        }, collect: { output in
            guard let compressed = output as? AVAudioCompressedBuffer, compressed.packetCount > 0, compressed.byteLength > 0 else { return }
            packets.append(Data(bytes: compressed.data, count: Int(compressed.byteLength)))
        })
        return packets
    }
}

public final class AACDecoder: @unchecked Sendable {
    private let converter: AVAudioConverter

    public init() throws {
        guard let converter = AVAudioConverter(from: AACFormat.aac, to: AACFormat.pcm) else { throw AudioCodecError.converterUnavailable }
        self.converter = converter
    }

    /// Decodes one AAC packet into float PCM (may return nothing while priming).
    public func decode(_ packet: Data) -> [AVAudioPCMBuffer] {
        guard !packet.isEmpty, packet.count <= 8_192 else { return [] }
        let input = AVAudioCompressedBuffer(format: AACFormat.aac, packetCapacity: 1, maximumPacketSize: packet.count)
        packet.withUnsafeBytes { input.data.copyMemory(from: $0.baseAddress!, byteCount: packet.count) }
        input.byteLength = UInt32(packet.count)
        input.packetCount = 1
        input.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0,
                                                                         mDataByteSize: UInt32(packet.count))
        var buffers: [AVAudioPCMBuffer] = []
        convert(converter, input: input, into: {
            AVAudioPCMBuffer(pcmFormat: AACFormat.pcm, frameCapacity: AACFormat.framesPerPacket)!
        }, collect: { output in
            guard let pcm = output as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return }
            buffers.append(pcm)
        })
        return buffers
    }
}
