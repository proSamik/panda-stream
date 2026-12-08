//
//  AudioMixer.swift
//  StudioDesk
//
//  AVAudioEngine mix of every audio input:
//    iPad mic   ─▶ delay ─▶ gain ─┐
//    Mac mic    ─▶ delay ─▶ gain ─┼─▶ program ─▶ (tap → publisher) ─▶ main mixer (muted: no feedback)
//    Mac system ─▶ delay ─▶ gain ─┘
//  Per-input gain, mute, level meters and a ±200 ms lip-sync offset (Mac vs. iPad sources).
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
    enum Input: CaseIterable, Sendable {
        case iPadMic, macMic, macSystem
    }

    struct Levels: Equatable, Sendable {
        var iPadMic: Float = 0
        var macMic: Float = 0
        var macSystem: Float = 0

        subscript(input: Input) -> Float {
            get {
                switch input {
                case .iPadMic: iPadMic
                case .macMic: macMic
                case .macSystem: macSystem
                }
            }
            set {
                switch input {
                case .iPadMic: iPadMic = newValue
                case .macMic: macMic = newValue
                case .macSystem: macSystem = newValue
                }
            }
        }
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
    private let macSystemPlayer = AVAudioPlayerNode()
    private let macMicPlayer = AVAudioPlayerNode()
    private let channels: [Input: Channel] = Dictionary(uniqueKeysWithValues: Input.allCases.map { ($0, Channel()) })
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

        [macSystemPlayer, macMicPlayer, program].forEach(engine.attach)
        channels.values.forEach { engine.attach($0.delay); engine.attach($0.gain) }
        let micFormat = engine.inputNode.outputFormat(forBus: 0)
        if micFormat.sampleRate > 0 {
            connect(engine.inputNode, as: .iPadMic, format: micFormat)
        }
        connect(macMicPlayer, as: .macMic, format: AACFormat.pcm)
        connect(macSystemPlayer, as: .macSystem, format: AACFormat.pcm)
        engine.connect(program, to: engine.mainMixerNode, format: AACFormat.pcm)
        engine.mainMixerNode.outputVolume = 0

        program.installTap(onBus: 0, bufferSize: AACFormat.framesPerPacket, format: AACFormat.pcm) { [weak self] buffer, time in
            self?.onProgramAudio?(buffer, time)
        }
        try engine.start()
        macSystemPlayer.play()
        macMicPlayer.play()
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        program.removeTap(onBus: 0)
        channels.values.forEach { $0.gain.removeTap(onBus: 0) }
        engine.stop()
        isRunning = false
    }

    func setVolume(_ input: Input, gain: Float, muted: Bool) {
        channels[input]?.gain.outputVolume = AudioSync.volume(gain: gain, muted: muted)
    }

    /// Positive offsets delay everything that comes from the Mac; negative ones delay the iPad mic.
    func setSyncOffset(millis: Double) {
        let delays = AudioSync.delays(offsetMillis: millis)
        channels[.iPadMic]?.delay.delayTime = delays.mic
        channels[.macMic]?.delay.delayTime = delays.mac
        channels[.macSystem]?.delay.delayTime = delays.mac
    }

    /// Decoded Mac audio (system audio or microphone), played as it arrives.
    func schedule(_ buffer: AVAudioPCMBuffer, on input: Input) {
        guard isRunning else { return }
        (input == .macMic ? macMicPlayer : macSystemPlayer).scheduleBuffer(buffer)
    }

    // MARK: - Private

    private func connect(_ source: AVAudioNode, as input: Input, format: AVAudioFormat) {
        guard let channel = channels[input] else { return }
        engine.connect(source, to: channel.delay, format: format)
        engine.connect(channel.delay, to: channel.gain, format: format)
        engine.connect(channel.gain, to: program, format: format)
        channel.gain.installTap(onBus: 0, bufferSize: 2_048, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            let level = AudioSync.level(of: buffer)
            lock.withLock { storedLevels[input] = level }
        }
    }
}
