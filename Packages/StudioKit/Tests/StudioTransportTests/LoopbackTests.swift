//
//  LoopbackTests.swift
//  StudioTransportTests
//
//  Sender and receiver in one process over localhost: handshake, pairing on both
//  sides, UDP bind, encrypted media delivery, commands and unauthorised peers.
//

import Foundation
import Network
import StudioProtocol
import StudioSecurity
import Testing
@testable import StudioTransport

/// Thread-safe recorder that lets a test await a condition.
final class Recorder<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []

    func append(_ item: T) { lock.withLock { items.append(item) } }
    var all: [T] { lock.withLock { items } }

    func wait(timeout: TimeInterval = 5, until predicate: ([T]) -> Bool) async -> Bool {
        let deadline = Date.now + timeout
        while Date.now < deadline {
            if predicate(all) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return predicate(all)
    }
}

@Suite(.serialized)
struct LoopbackTests {
    struct Rig {
        let sender: SenderEndpoint
        let receiver: ReceiverSession
        let senderEvents = Recorder<SenderEvent>()
        let states = Recorder<ReceiverState>()
        let frames = Recorder<ReassembledFrame>()
        let messages = Recorder<ControlMessage>()
        let macTrust: TrustStore
        let ipadTrust: TrustStore
    }

    private func makeRig(macTrust: TrustStore = TrustStore(store: InMemorySecureStore()),
                         ipadTrust: TrustStore = TrustStore(store: InMemorySecureStore()),
                         ipadIdentity: DeviceIdentity = .ephemeral(),
                         macIdentity: DeviceIdentity = .ephemeral(),
                         confirmationGrace: TimeInterval = 2,
                         existing: SenderEndpoint? = nil) async throws -> Rig {
        let sender = existing ?? SenderEndpoint(identity: macIdentity, trust: macTrust,
                                                configuration: .init(deviceName: "Test Mac", advertise: false,
                                                                     peerConfirmationGrace: confirmationGrace))
        let rig: Rig
        if existing == nil {
            sender.displayInfo = { DisplayInfo(width: 2_560, height: 1_440, scale: 2) }
            await withCheckedContinuation { continuation in
                try! sender.start { continuation.resume() }
            }
        }
        let port = try #require(sender.controlPort)
        let receiver = ReceiverSession(identity: ipadIdentity, trust: ipadTrust, deviceName: "Test iPad",
                                       endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!))
        rig = Rig(sender: sender, receiver: receiver, macTrust: macTrust, ipadTrust: ipadTrust)
        sender.onEvent = { [events = rig.senderEvents] in events.append($0) }
        receiver.onStateChange = { [states = rig.states] in states.append($0) }
        receiver.onFrame = { [frames = rig.frames] in frames.append($0) }
        receiver.onMessage = { [messages = rig.messages] in messages.append($0) }
        receiver.start()
        return rig
    }

    private func pairingRequest(_ rig: Rig) async -> PairingRequest? {
        _ = await rig.senderEvents.wait { $0.contains { if case .pairingRequested = $0 { true } else { false } } }
        return rig.senderEvents.all.lazy.compactMap { if case let .pairingRequested(r) = $0 { r } else { nil } }.first
    }

    private func isConnected(_ s: ReceiverState) -> Bool { if case .connected = s { true } else { false } }
    private func isPending(_ e: SenderEvent) -> Bool { if case .peerConfirmationPending = e { true } else { false } }

    @Test func firstPairingNeedsBothSidesThenStreams() async throws {
        let rig = try await makeRig()
        defer { rig.sender.stop(); rig.receiver.cancel() }

        let request = try #require(await pairingRequest(rig))
        #expect(request.deviceName == "Test iPad")

        // iPad shows the same code and is not connected yet.
        #expect(await rig.states.wait { $0.contains { if case let .pairing(code, _, _, _) = $0 { code == request.code } else { false } } })
        request.approve()
        try await Task.sleep(for: .milliseconds(200))
        #expect(!rig.states.all.contains(where: isConnected)) // still needs confirmation on the iPad

        rig.receiver.confirmPairing()
        #expect(await rig.states.wait { $0.contains(where: isConnected) })
        #expect(await rig.senderEvents.wait { $0.contains { if case .mediaPathReady = $0 { true } else { false } } })
        #expect(rig.macTrust.devices.count == 1)
        #expect(rig.ipadTrust.devices.count == 1)

        // Media: a multi-fragment keyframe arrives intact.
        let frame = Data((0 ..< 20_000).map { UInt8(truncatingIfNeeded: $0 * 7) })
        rig.sender.sendMedia(frame, kind: .video, flags: [.keyframe, .hevc], ptsMicros: 1_234)
        #expect(await rig.frames.wait { $0.contains { $0.payload == frame && $0.ptsMicros == 1_234 } })

        // Commands both ways.
        rig.sender.send(.click(ClickEvent(position: .init(x: 0.5, y: 0.5), button: .left, ptsMicros: 9)))
        #expect(await rig.messages.wait { $0.contains { if case .click = $0 { true } else { false } } })
        rig.receiver.send(.privacy(true))
        #expect(await rig.senderEvents.wait { $0.contains { if case .command(.privacy(true)) = $0 { true } else { false } } })
    }

    @Test func trustedDevicesReconnectWithoutPrompt() async throws {
        let ipad = DeviceIdentity.ephemeral(), mac = DeviceIdentity.ephemeral()
        let macTrust = TrustStore(store: InMemorySecureStore()), ipadTrust = TrustStore(store: InMemorySecureStore())
        try macTrust.trust(TrustedDevice(publicKey: ipad.publicKey, name: "Test iPad"))
        try ipadTrust.trust(TrustedDevice(publicKey: mac.publicKey, name: "Test Mac"))

        let rig = try await makeRig(macTrust: macTrust, ipadTrust: ipadTrust, ipadIdentity: ipad, macIdentity: mac,
                                    confirmationGrace: 0.3)
        defer { rig.sender.stop(); rig.receiver.cancel() }
        #expect(await rig.states.wait { $0.contains(where: isConnected) })
        #expect(!rig.senderEvents.all.contains { if case .pairingRequested = $0 { true } else { false } })
        // Both sides trust each other, so the Mac never reports a pending code.
        try await Task.sleep(for: .milliseconds(600))
        #expect(!rig.senderEvents.all.contains(where: isPending))
    }

    /// The Mac still trusts the iPad, but the iPad lost its trust in the Mac (reinstall, other
    /// signing): the iPad shows a code and waits. The Mac must say so and show the same code,
    /// not "connected", until the user taps Codes Match on the iPad.
    @Test func macReportsWhenTheIPadAsksToPairAgain() async throws {
        let ipad = DeviceIdentity.ephemeral(), mac = DeviceIdentity.ephemeral()
        let macTrust = TrustStore(store: InMemorySecureStore())
        try macTrust.trust(TrustedDevice(publicKey: ipad.publicKey, name: "Test iPad"))

        let rig = try await makeRig(macTrust: macTrust, ipadIdentity: ipad, macIdentity: mac, confirmationGrace: 0.3)
        defer { rig.sender.stop(); rig.receiver.cancel() }

        #expect(await rig.senderEvents.wait { $0.contains(where: isPending) })
        let macCode = rig.senderEvents.all.lazy.compactMap { if case let .peerConfirmationPending(_, code) = $0 { code } else { nil } }.first
        let ipadCode = rig.states.all.lazy.compactMap { if case let .pairing(code, _, _, _) = $0 { code } else { nil } }.first
        #expect(macCode != nil && macCode == ipadCode)
        #expect(!rig.senderEvents.all.contains { if case .pairingRequested = $0 { true } else { false } })
        #expect(!rig.states.all.contains(where: isConnected))

        rig.receiver.confirmPairing()
        #expect(await rig.states.wait { $0.contains(where: isConnected) })
        #expect(await rig.senderEvents.wait { $0.contains { if case .peerConfirmed = $0 { true } else { false } } })
        #expect(rig.ipadTrust.devices.count == 1)
    }

    @Test func deniedPairingDisconnects() async throws {
        let rig = try await makeRig()
        defer { rig.sender.stop(); rig.receiver.cancel() }
        let request = try #require(await pairingRequest(rig))
        request.deny()
        #expect(await rig.states.wait { $0.contains { if case .disconnected = $0 { true } else { false } } })
        #expect(rig.macTrust.devices.isEmpty)
    }

    @Test func secondIPadIsTurnedAwayWhileOneIsConnected() async throws {
        let ipad = DeviceIdentity.ephemeral(), mac = DeviceIdentity.ephemeral()
        let macTrust = TrustStore(store: InMemorySecureStore()), ipadTrust = TrustStore(store: InMemorySecureStore())
        try macTrust.trust(TrustedDevice(publicKey: ipad.publicKey, name: "Test iPad"))
        try ipadTrust.trust(TrustedDevice(publicKey: mac.publicKey, name: "Test Mac"))
        let first = try await makeRig(macTrust: macTrust, ipadTrust: ipadTrust, ipadIdentity: ipad, macIdentity: mac)
        defer { first.sender.stop(); first.receiver.cancel() }
        #expect(await first.states.wait { $0.contains(where: isConnected) })

        let intruder = try await makeRig(macTrust: macTrust, existing: first.sender)
        defer { intruder.receiver.cancel() }
        #expect(await intruder.states.wait { $0.contains { if case .disconnected = $0 { true } else { false } } })
        #expect(!intruder.states.all.contains(where: isConnected))
    }

    @Test func plaintextCommandsAreRejected() async throws {
        let sender = SenderEndpoint(identity: .ephemeral(), trust: TrustStore(store: InMemorySecureStore()),
                                    configuration: .init(deviceName: "Test Mac", advertise: false))
        await withCheckedContinuation { c in try! sender.start { c.resume() } }
        defer { sender.stop() }
        let events = Recorder<SenderEvent>()
        sender.onEvent = { events.append($0) }

        // A raw TCP client skips the handshake and sends "start" in clear text.
        let raw = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: sender.controlPort!)!, using: .tcp)
        let closed = Recorder<Bool>()
        raw.stateUpdateHandler = { if case .ready = $0 {
            raw.send(content: try! ControlFraming.frame(try! ControlMessage.start.jsonData()), completion: .idempotent)
            raw.receive(minimumIncompleteLength: 1, maximumLength: 1_024) { _, _, complete, error in
                if complete || error != nil { closed.append(true) }
            }
        } }
        raw.start(queue: .global())
        #expect(await closed.wait { !$0.isEmpty })
        #expect(events.all.isEmpty)
        raw.cancel()
    }
}
