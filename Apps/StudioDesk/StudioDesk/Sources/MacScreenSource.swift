//
//  MacScreenSource.swift
//  StudioDesk
//
//  Everything that arrives from the Mac over one secure session: the screen and the
//  Mac camera (each hardware-decoded into its own newest-frame box), system audio and
//  microphone audio (decoded to PCM), and input events (cursor, clicks).
//

import AVFoundation
import Foundation
import StudioClock
import StudioCodec
import StudioProtocol
import StudioSecurity
import StudioTransport

nonisolated final class MacScreenSource: VideoSource, @unchecked Sendable {
    struct Callbacks: Sendable {
        var state: @Sendable (ReceiverState) -> Void
        var message: @Sendable (ControlMessage) -> Void
        /// Decoded Mac audio: `.audio` = system audio, `.micAudio` = the Mac's microphone.
        var audio: @Sendable (MediaKind, AVAudioPCMBuffer) -> Void
        var roundTrip: @Sendable (Double) -> Void
    }

    /// One decoded video stream with its own newest-frame box (DRY for screen and camera).
    private final class VideoTrack: @unchecked Sendable {
        let frames = LatestFrame()
        let decoder: VideoDecoder

        init() {
            let frames = frames
            decoder = VideoDecoder { pixelBuffer, pts in frames.store(SourceFrame(pixelBuffer: pixelBuffer, ptsMicros: pts)) }
        }
    }

    let session: ReceiverSession
    private let screen = VideoTrack()
    private let camera = VideoTrack()
    private let systemAudio = try? AACDecoder()
    private let microphone = try? AACDecoder()

    init(mac: DiscoveredMac, identity: DeviceIdentity, trust: TrustStore, deviceName: String, callbacks: Callbacks) {
        session = ReceiverSession(identity: identity, trust: trust, deviceName: deviceName, endpoint: mac.endpoint)
        session.onStateChange = callbacks.state
        session.onMessage = callbacks.message
        session.onRoundTrip = callbacks.roundTrip
        // Runs on the session's serial queue: decode synchronously, newest frame wins.
        session.onFrame = { [screen, camera, systemAudio, microphone, session] frame in
            switch frame.kind {
            case .video, .cameraVideo:
                let track = frame.kind == .video ? screen : camera
                if !track.decoder.decode(frame.payload, flags: frame.flags, ptsMicros: frame.ptsMicros) {
                    session.send(.requestKeyframe(frame.kind))
                }
                if frame.kind == .video { session.decodeMillis = track.decoder.lastDecodeMillis }
            case .audio, .micAudio:
                let decoder = frame.kind == .audio ? systemAudio : microphone
                decoder?.decode(frame.payload).forEach { callbacks.audio(frame.kind, $0) }
            case .bind:
                break
            }
        }
    }

    func start() { session.start() }

    func stop() {
        session.cancel()
        screen.frames.clear()
        camera.frames.clear()
    }

    func latestFrame() -> SourceFrame? { screen.frames.load() }
    func takeFrameCount() -> Int { screen.frames.takeCount() }

    func latestCameraFrame() -> SourceFrame? { camera.frames.load() }
    func takeCameraFrameCount() -> Int { camera.frames.takeCount() }
    func clearCamera() { camera.frames.clear() }
}
