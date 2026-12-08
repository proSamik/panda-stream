//
//  AudioMixer.swift
//  StudioDesk
//
//  AVAudioEngine mix of the USB/iPad microphone and the Mac's system audio:
//    mic ─▶ delay ─▶ gain ─┐
//                          ├─▶ program ─▶ (tap → publisher) ─▶ main mixer (muted: no feedback)
//    mac ─▶ delay ─▶ gain ─┘
//  Per-input gain, mute, level meters and a ±200 ms lip-sync offset.
//

@preconcurrency import AVFoundation
import Foundation
import StudioCodec

/// Positive offset delays the Mac audio; negative delays the microphone.
nonisolated enum AudioSync {
    static let range = -200.0 ... 200.0
    static let gainRange: ClosedRange<Float> = 0 ... 2

    static func delays(offsetMillis: Double) -> (mic: TimeInterval, mac: TimeInterval) {
        let clamped = min(max(offsetMillis, range.lowerBound), range.upperBound) / 1_000
        return (mic: max(0, -clamped), mac: max(0, clamped))
    }

    static func volume(gain: Float, muted: Bool) -> Float {
        muted ? 0 : min(max(gain, gainRange.lowerBound), gainRange.upperBound)
    }

    /// RMS of the first channel, 0…1.
    static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0 ..< Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        return min(1, (sum / Float(buffer.frameLength)).squareRoot())
    }
}

nonisolated final class AudioMixer: @unchecked Sendable {
    struct Levels: Equatable, Sendable {
        var mic: Float = 0
        var mac: Float = 0
    }

    /// One input strip: delay (lip-sync) → gain. Shared by both inputs.
    private struct Channel {
        let delay = AVAudioUnitDelay()
        let gain = AVAudioMixerNode()

        init() {
            delay.wetDryMix = 100
            delay.feedback = 0
            delay.lowPassCutoff = 20_000
            delay.delayTime = 0
        }
    }

    private let engine = AVAudioEngine()
    private let macPlayer = AVAudioPlayerNode()
    private let mic = Channel()
    private let mac = Channel()
    private let program = AVAudioMixerNode()
    private let lock = NSLock()
    private var storedLevels = Levels()
    private var isRunning = false

    /// Mixed program audio for the publisher, called on an audio thread.
    var onProgramAudio: (@Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void)?

    var levels: Levels { lock.withLock { storedLevels } }

    func start() throws {
        guard !isRunning else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try session.setPreferredSampleRate(AACFormat.sampleRate)
        // Prefer a USB microphone (the webcam's) over the built-in one.
        if let usb = session.availableInputs?.first(where: { $0.portType == .usbAudio }) {
            try? session.setPreferredInput(usb)
        }
        try session.setActive(true)

        [macPlayer, program, mic.delay, mic.gain, mac.delay, mac.gain].forEach(engine.attach)
        let micFormat = engine.inputNode.outputFormat(forBus: 0)
        if micFormat.sampleRate > 0 {
            connect(engine.inputNode, through: mic, format: micFormat) { $0.mic = $1 }
        }
        connect(macPlayer, through: mac, format: AACFormat.pcm) { $0.mac = $1 }
        engine.connect(program, to: engine.mainMixerNode, format: AACFormat.pcm)
        engine.mainMixerNode.outputVolume = 0

        program.installTap(onBus: 0, bufferSize: AACFormat.framesPerPacket, format: AACFormat.pcm) { [weak self] buffer, time in
            self?.onProgramAudio?(buffer, time)
        }
        try engine.start()
        macPlayer.play()
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        [program, mic.gain, mac.gain].forEach { $0.removeTap(onBus: 0) }
        engine.stop()
        isRunning = false
    }

    func setMic(gain: Float, muted: Bool) { mic.gain.outputVolume = AudioSync.volume(gain: gain, muted: muted) }
    func setMac(gain: Float, muted: Bool) { mac.gain.outputVolume = AudioSync.volume(gain: gain, muted: muted) }

    func setSyncOffset(millis: Double) {
        let delays = AudioSync.delays(offsetMillis: millis)
        mic.delay.delayTime = delays.mic
        mac.delay.delayTime = delays.mac
    }

    /// Decoded Mac system audio, played as it arrives.
    func schedule(mac buffer: AVAudioPCMBuffer) {
        guard isRunning else { return }
        macPlayer.scheduleBuffer(buffer)
    }

    // MARK: - Private

    private func connect(_ source: AVAudioNode, through channel: Channel, format: AVAudioFormat,
                         meter: @escaping @Sendable (inout Levels, Float) -> Void) {
        engine.connect(source, to: channel.delay, format: format)
        engine.connect(channel.delay, to: channel.gain, format: format)
        engine.connect(channel.gain, to: program, format: format)
        channel.gain.installTap(onBus: 0, bufferSize: 2_048, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            let level = AudioSync.level(of: buffer)
            lock.withLock { meter(&storedLevels, level) }
        }
    }
}
