//
//  HandshakeTests.swift
//  StudioSecurityTests
//

import Foundation
import StudioProtocol
import Testing
@testable import StudioSecurity

struct HandshakeTests {
    let ipad = DeviceIdentity.ephemeral()
    let mac = DeviceIdentity.ephemeral()

    /// Runs the full 3-message exchange.
    private func handshake(client: DeviceIdentity? = nil, server: DeviceIdentity? = nil,
                           tamperServer: (inout ServerHello) -> Void = { _ in },
                           tamperAuth: (inout ClientAuth) -> Void = { _ in }) throws -> (SessionKeys, SessionKeys) {
        var c = ClientHandshake(identity: client ?? ipad, deviceName: "iPad Pro")
        var s = ServerHandshake(identity: server ?? mac, deviceName: "MacBook Air")
        var serverHello = try s.receive(c.makeHello())
        tamperServer(&serverHello)
        var (auth, clientKeys) = try c.receive(serverHello)
        tamperAuth(&auth)
        let serverKeys = try s.receive(auth)
        return (clientKeys, serverKeys)
    }

    @Test func bothSidesAgreeOnCodeAndIdentities() throws {
        let (client, server) = try handshake()
        #expect(client.pairingCode == server.pairingCode)
        #expect(client.pairingCode.count == 7) // "123 456"
        #expect(client.peerIdentityKey == mac.publicKey)
        #expect(server.peerIdentityKey == ipad.publicKey)
        #expect(server.peerName == "iPad Pro")
        #expect(client.peerName == "MacBook Air")
    }

    @Test func freshKeysEverySession() throws {
        let (a, _) = try handshake()
        let (b, _) = try handshake()
        var ca = a.makeControlCipher(), cb = b.makeControlCipher()
        #expect(try ca.seal(Data("x".utf8)) != (try cb.seal(Data("x".utf8))))
    }

    @Test func controlChannelWorksBothWays() throws {
        let (client, server) = try handshake()
        var c = client.makeControlCipher(), s = server.makeControlCipher()
        for i in 0 ..< 5 {
            let msg = Data("message \(i)".utf8)
            #expect(try s.open(c.seal(msg)) == msg)
            #expect(try c.open(s.seal(msg)) == msg)
        }
    }

    @Test func controlChannelRejectsReplayReorderAndTamper() throws {
        let (client, server) = try handshake()
        var c = client.makeControlCipher()
        let m0 = try c.seal(Data("start".utf8))
        let m1 = try c.seal(Data("stop".utf8))

        var replay = server.makeControlCipher()
        _ = try replay.open(m0)
        #expect(throws: ChannelCipherError.authenticationFailed) { try replay.open(m0) }

        var reorder = server.makeControlCipher()
        #expect(throws: ChannelCipherError.authenticationFailed) { try reorder.open(m1) }

        var tamper = server.makeControlCipher()
        var bad = m0
        bad[0] ^= 1
        #expect(throws: ChannelCipherError.authenticationFailed) { try tamper.open(bad) }

        var short = server.makeControlCipher()
        #expect(throws: ChannelCipherError.authenticationFailed) { try short.open(Data([1, 2])) }
    }

    @Test func directionsUseDifferentKeys() throws {
        let (client, _) = try handshake()
        var c = client.makeControlCipher()
        var loopback = client.makeControlCipher()
        // A client cannot open its own messages: reflection attacks fail.
        #expect(throws: ChannelCipherError.authenticationFailed) { try loopback.open(c.seal(Data("hi".utf8))) }
    }

    @Test func mediaCipherRoundTripAndAuthenticatesHeader() throws {
        let (client, server) = try handshake()
        var packetizer = Packetizer(cipher: server.makeOutboundMediaCipher())
        var reassembler = FrameReassembler(cipher: client.makeInboundMediaCipher())
        let frame = Data((0 ..< 5_000).map { UInt8(truncatingIfNeeded: $0) })
        let datagrams = try packetizer.packetize(frame, kind: .video, flags: .keyframe, ptsMicros: 7)
        let events = datagrams.flatMap { reassembler.ingest($0, nowMicros: 0) }
        #expect(events.contains(.frame(ReassembledFrame(kind: .video, frameSeq: 0, flags: .keyframe, ptsMicros: 7, payload: frame))))

        // Ciphertext is not the plaintext.
        #expect(!datagrams[0].dropFirst(ProtocolConstants.mediaHeaderSize).starts(with: frame.prefix(32)))
    }

    @Test func mediaFromAnotherSessionIsRejected() throws {
        let (_, server) = try handshake()
        let (otherClient, _) = try handshake()
        var packetizer = Packetizer(cipher: server.makeOutboundMediaCipher())
        var reassembler = FrameReassembler(cipher: otherClient.makeInboundMediaCipher())
        let d = try packetizer.packetize(Data([1, 2, 3]), kind: .video, flags: .keyframe, ptsMicros: 0)
        #expect(reassembler.ingest(d[0], nowMicros: 0).isEmpty)
        #expect(reassembler.stats.rejectedDatagrams == 1)
    }

    @Test func rejectsForgedServerSignature() {
        #expect(throws: HandshakeError.badSignature) {
            try handshake(tamperServer: { $0.signature[0] ^= 1 })
        }
    }

    @Test func rejectsImpersonatedServerIdentity() {
        // Attacker swaps in their own identity key but cannot sign for it with the Mac's key.
        let attacker = DeviceIdentity.ephemeral()
        #expect(throws: HandshakeError.badSignature) {
            try handshake(tamperServer: { $0.identityKey = attacker.publicKey })
        }
    }

    @Test func rejectsSwappedServerEphemeral() {
        #expect(throws: HandshakeError.badSignature) {
            try handshake(tamperServer: { $0.ephemeralKey = Curve25519PublicKeyStub.random() })
        }
    }

    @Test func rejectsForgedClientSignature() {
        #expect(throws: HandshakeError.badSignature) {
            try handshake(tamperAuth: { $0.signature[5] ^= 1 })
        }
    }

    @Test func rejectsBrokenCommitment() {
        #expect(throws: HandshakeError.commitmentMismatch) {
            try handshake(tamperAuth: { $0.nonce[0] ^= 1 })
        }
    }

    @Test func rejectsVersionMismatch() {
        var s = ServerHandshake(identity: mac, deviceName: "Mac")
        var c = ClientHandshake(identity: ipad, deviceName: "iPad")
        var hello = c.makeHello()
        hello.protocolVersion = 99
        #expect(throws: HandshakeError.versionMismatch(99)) { try s.receive(hello) }
    }

    @Test func rejectsMalformedKeys() {
        var s = ServerHandshake(identity: mac, deviceName: "Mac")
        let hello = ClientHello(deviceName: "x", identityKey: Data(count: 31), commitment: Data(count: 32))
        #expect(throws: HandshakeError.malformedField("client identity")) { try s.receive(hello) }
    }

    @Test func authBeforeHelloIsRejected() {
        let s = ServerHandshake(identity: mac, deviceName: "Mac")
        let auth = ClientAuth(ephemeralKey: Data(count: 32), nonce: Data(count: 32), signature: Data(count: 64))
        #expect(throws: HandshakeError.self) { try s.receive(auth) }
    }
}

enum Curve25519PublicKeyStub {
    static func random() -> Data { Data((0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) }) }
}
