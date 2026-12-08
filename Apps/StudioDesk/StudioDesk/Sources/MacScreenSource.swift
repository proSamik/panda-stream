//
//  MacScreenSource.swift
//  StudioDesk
//
//  StudioKit receiver → hardware decode → newest-frame box. Also decodes the Mac's
//  system audio and forwards input events (cursor, clicks) to the studio.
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
        var audio: @Sendable (AVAudioPCMBuffer, UInt64) -> Void
        var roundTrip: @Sendable (Double) -> Void
    }

    let session: ReceiverSession
    private let frames = LatestFrame()
    private let decoder: VideoDecoder
    private let audioDecoder = try? AACDecoder()

    init(mac: DiscoveredMac, identity: DeviceIdentity, trust: TrustStore, deviceName: String, callbacks: Callbacks) {
        let frames = frames
        decoder = VideoDecoder { pixelBuffer, pts in frames.store(SourceFrame(pixelBuffer: pixelBuffer, ptsMicros: pts)) }
        session = ReceiverSession(identity: identity, trust: trust, deviceName: deviceName, endpoint: mac.endpoint)
        session.onStateChange = callbacks.state
        session.onMessage = callbacks.message
        session.onRoundTrip = callbacks.roundTrip
        // Runs on the session's serial queue: decode synchronously, newest frame wins.
        session.onFrame = { [decoder, audioDecoder, session] frame in
            switch frame.kind {
            case .video:
                if !decoder.decode(frame.payload, flags: frame.flags, ptsMicros: frame.ptsMicros) {
                    session.send(.requestKeyframe)
                }
                session.decodeMillis = decoder.lastDecodeMillis
            case .audio:
                audioDecoder?.decode(frame.payload).forEach { callbacks.audio($0, frame.ptsMicros) }
            case .bind:
                break
            }
        }
    }

    func start() { session.start() }

    func stop() {
        session.cancel()
        frames.clear()
    }

    func latestFrame() -> SourceFrame? { frames.load() }
    func takeFrameCount() -> Int { frames.takeCount() }
}
