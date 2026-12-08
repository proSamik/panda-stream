//
//  ControlMessageTests.swift
//  StudioProtocolTests
//

import Foundation
import Testing
@testable import StudioProtocol

struct ControlMessageTests {
    static let samples: [ControlMessage] = [
        .hello(ClientHello(deviceName: "iPad", identityKey: Data(repeating: 1, count: 32), commitment: Data(repeating: 2, count: 32))),
        .helloAck(ServerHello(deviceName: "Mac", identityKey: Data(repeating: 3, count: 32), ephemeralKey: Data(repeating: 4, count: 32),
                              nonce: Data(repeating: 5, count: 32), signature: Data(repeating: 6, count: 64))),
        .auth(ClientAuth(ephemeralKey: Data(repeating: 7, count: 32), nonce: Data(repeating: 8, count: 32), signature: Data(repeating: 9, count: 64))),
        .pairing(.awaitingApproval),
        .sessionReady(SessionInfo(mediaPort: 50_000, display: DisplayInfo(width: 2_940, height: 1_912, scale: 2))),
        .listSources,
        .sources(SourceList(displays: [DisplaySource(id: 1, name: "Built-in", width: 2_940, height: 1_912)],
                            windows: [WindowSource(id: 7, appName: "Xcode", title: "Studio")],
                            apps: [AppSource(bundleID: "com.apple.dt.Xcode", name: "Xcode")])),
        .selectSource(.display(id: 1, excludedBundleIDs: ["com.1password.1password"])),
        .selectSource(.window(id: 7)),
        .setVideoConfig(.default),
        .start, .stop, .privacy(true), .requestKeyframe,
        .stats(ReceiverStats(lossPercent: 1.5, jitterMillis: 3, decodeMillis: 4)),
        .senderState(.streaming),
        .ping(Ping(sentMicros: 1)), .pong(Pong(echoedMicros: 1, replyMicros: 2)),
        .cursor(CursorUpdate(position: NormalizedPoint(x: 0.5, y: 0.25), ptsMicros: 10, visible: true)),
        .cursorImage(CursorImage(png: Data([0x89, 0x50]), hotspot: NormalizedPoint(x: 0, y: 0), pointWidth: 16, pointHeight: 16)),
        .click(ClickEvent(position: NormalizedPoint(x: 0.1, y: 0.9), button: .left, ptsMicros: 11)),
        .error(ProtocolErrorInfo(code: .busy, message: "Another iPad is connected")),
    ]

    @Test(arguments: samples)
    func roundTripsThroughJSON(message: ControlMessage) throws {
        let decoded = try ControlMessage(jsonData: try message.jsonData())
        #expect(decoded == message)
    }

    @Test func usesTypeDiscriminator() throws {
        let json = try JSONSerialization.jsonObject(with: try ControlMessage.start.jsonData()) as? [String: Any]
        #expect(json?["type"] as? String == "start")
    }

    @Test func unknownTypeFailsToDecode() {
        #expect(throws: DecodingError.self) { try ControlMessage(jsonData: Data(#"{"type":"rm -rf"}"#.utf8)) }
    }

    @Test func onlyHandshakeMessagesAreHandshake() {
        #expect(Self.samples.filter(\.isHandshake).count == 3)
    }

    @Test func untrustedGeometryIsClamped() throws {
        let json = #"{"type":"click","payload":{"position":{"x":7,"y":-3},"button":"left","ptsMicros":1}}"#
        guard case let .click(click) = try ControlMessage(jsonData: Data(json.utf8)) else { Issue.record("wrong type"); return }
        #expect(click.position == NormalizedPoint(x: 1, y: 0))

        let rect = NormalizedRect(x: 0.8, y: 0.8, width: 0.5, height: .nan)
        #expect(abs(rect.width - 0.2) < 1e-9)
        #expect(rect.height == 0)
    }

    @Test func videoConfigIsValidated() {
        let wild = VideoConfig(width: 99_999, height: 3, fps: 1_000, bitrate: -5, codec: .h264).validated()
        #expect(wild.width == VideoConfig.maxWidth)
        #expect(wild.height == 180)
        #expect(wild.fps == 60)
        #expect(wild.bitrate == VideoConfig.bitrateRange.lowerBound)
        #expect(VideoConfig(width: 1_921, height: 1_081, fps: 29, bitrate: 6_000_000, codec: .hevc).validated().width == 1_920)
    }

    @Test func cursorImageLimits() {
        #expect(!CursorImage(png: Data(count: CursorImage.maxPNGBytes + 1), hotspot: .init(x: 0, y: 0), pointWidth: 16, pointHeight: 16).isValid)
        #expect(!CursorImage(png: Data([1]), hotspot: .init(x: 0, y: 0), pointWidth: 0, pointHeight: 16).isValid)
    }

    @Test func errorMessagesAreTruncated() {
        #expect(ProtocolErrorInfo(code: .busy, message: String(repeating: "x", count: 10_000)).message.count == 500)
    }
}
