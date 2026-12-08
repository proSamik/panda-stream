//
//  AudioPacketEncoder.swift
//  StudioCodec
//
//  Captured audio (CMSampleBuffer from ScreenCaptureKit or AVCapture) → AAC packets.
//  Rebuilds the AAC encoder when the input format changes (e.g. switching microphones).
//  Shared by the Mac's system-audio and microphone paths.
//

@preconcurrency import AVFoundation
import CoreMedia

public final class AudioPacketEncoder: @unchecked Sendable {
    private var format: AVAudioFormat?
    private var encoder: AACEncoder?

    public init() {}

    /// Returns zero or more AAC packets. Call from one serial queue.
    public func encode(_ sample: CMSampleBuffer) -> [Data] {
        guard let pcm = AVAudioPCMBuffer.make(from: sample) else { return [] }
        if format != pcm.format {
            format = pcm.format
            encoder = try? AACEncoder(inputFormat: pcm.format)
        }
        return encoder?.encode(pcm) ?? []
    }
}

public extension AVAudioPCMBuffer {
    /// Copies a captured audio sample buffer into a PCM buffer of the same format.
    static func make(from sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = sample.formatDescription, sample.numSamples > 0,
              let format = AVAudioFormat(cmAudioFormatDescription: description) as AVAudioFormat?,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples))
        else { return nil }
        buffer.frameLength = buffer.frameCapacity
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(sample.numSamples),
                                                                  into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }
}
