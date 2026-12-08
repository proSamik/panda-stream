//
//  Handshake.swift
//  StudioSecurity
//
//  Authenticated key exchange between the iPad (client) and the Mac (server).
//
//    1. iPad → hello    { identityKey_C, commitment = SHA256(eph_C ‖ nonce_C) }
//    2. Mac  → helloAck { identityKey_S, eph_S, nonce_S, sig_S(transcript₁) }
//    3. iPad → auth     { eph_C, nonce_C, sig_C(transcript₂) }
//
//  • Signatures bind each side's long-term Ed25519 identity to its ephemeral X25519 key.
//  • Session keys = HKDF(X25519(eph_C, eph_S), salt: transcript₂) — fresh per connection
//    (forward secrecy), separate key per direction and per channel.
//  • First-time pairing shows a 6-digit code derived from the transcript on BOTH screens.
//    Because the iPad commits to its ephemeral key before seeing the Mac's, a
//    man-in-the-middle cannot grind keys to make the two codes match (1 in 10⁶ per attempt).
//

import CryptoKit
import Foundation
import StudioProtocol

public enum HandshakeError: Error, Equatable, Sendable {
    case versionMismatch(UInt8)
    case malformedField(String)
    case badSignature
    case commitmentMismatch
    case keyAgreementFailed
}

public enum HandshakeRole: Sendable {
    case client // iPad
    case server // Mac
}

/// Result of a successful handshake.
public struct SessionKeys: Sendable {
    public let role: HandshakeRole
    public let peerIdentityKey: Data
    public let peerName: String
    /// Short code both users compare when pairing for the first time, e.g. "042 917".
    public let pairingCode: String

    let clientToServerControl: SymmetricKey
    let serverToClientControl: SymmetricKey
    let clientToServerMedia: SymmetricKey
    let serverToClientMedia: SymmetricKey

    public func makeControlCipher() -> ControlChannelCipher {
        role == .client
            ? ControlChannelCipher(sendKey: clientToServerControl, receiveKey: serverToClientControl)
            : ControlChannelCipher(sendKey: serverToClientControl, receiveKey: clientToServerControl)
    }

    /// Cipher for datagrams this side sends (Mac: media; iPad: UDP bind).
    public func makeOutboundMediaCipher() -> MediaCipher {
        MediaCipher(key: role == .client ? clientToServerMedia : serverToClientMedia)
    }

    /// Cipher for datagrams this side receives.
    public func makeInboundMediaCipher() -> MediaCipher {
        MediaCipher(key: role == .client ? serverToClientMedia : clientToServerMedia)
    }
}

// MARK: - Transcript

/// Unambiguous, length-prefixed hash input. Never hash JSON (not canonical).
struct Transcript {
    private var bytes = Data("StudioDesk handshake v\(ProtocolConstants.version)".utf8)

    mutating func add(_ label: String, _ value: Data) {
        for part in [Data(label.utf8), value] {
            bytes.append(contentsOf: AEAD.bigEndianBytes(UInt32(part.count)))
            bytes.append(part)
        }
    }

    mutating func add(_ label: String, _ value: String) { add(label, Data(value.utf8)) }

    var digest: Data { Data(SHA256.hash(data: bytes)) }

    func signingInput(for role: HandshakeRole) -> Data {
        Data((role == .server ? "server-signature" : "client-signature").utf8) + digest
    }
}

private enum Field {
    static let keyLength = 32
    static let nonceLength = 32
    static let signatureLength = 64

    static func check(_ data: Data, length: Int, _ name: String) throws(HandshakeError) {
        guard data.count == length else { throw .malformedField(name) }
    }

    static func randomNonce() -> Data {
        Data(SymmetricKey(size: .bits256).withUnsafeBytes { Array($0) })
    }

    static func commitment(ephemeralKey: Data, nonce: Data) -> Data {
        Data(SHA256.hash(data: ephemeralKey + nonce))
    }
}

private func deriveKeys(role: HandshakeRole, privateKey: Curve25519.KeyAgreement.PrivateKey, peerEphemeral: Data,
                        transcript: Transcript, peerIdentity: Data, peerName: String) throws(HandshakeError) -> SessionKeys {
    let shared: SharedSecret
    do {
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerEphemeral)
        shared = try privateKey.sharedSecretFromKeyAgreement(with: peer)
    } catch {
        throw .keyAgreementFailed
    }
    let salt = transcript.digest
    func key(_ label: String) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data(label.utf8), outputByteCount: 32)
    }
    let codeBytes = key("pairing-code").withUnsafeBytes { Array($0.prefix(4)) }
    let codeValue = codeBytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } % 1_000_000
    let digits = String(format: "%06u", codeValue)
    let code = "\(digits.prefix(3)) \(digits.suffix(3))"

    return SessionKeys(role: role, peerIdentityKey: peerIdentity, peerName: peerName, pairingCode: code,
                       clientToServerControl: key("c2s control"), serverToClientControl: key("s2c control"),
                       clientToServerMedia: key("c2s media"), serverToClientMedia: key("s2c media"))
}

// MARK: - Client (iPad)

public struct ClientHandshake: Sendable {
    private let identity: DeviceIdentity
    private let deviceName: String
    private let ephemeral = Curve25519.KeyAgreement.PrivateKey()
    private let nonce = Field.randomNonce()
    private var hello: ClientHello?

    public init(identity: DeviceIdentity, deviceName: String) {
        self.identity = identity
        self.deviceName = deviceName
    }

    public mutating func makeHello() -> ClientHello {
        let hello = ClientHello(deviceName: deviceName, identityKey: identity.publicKey,
                                commitment: Field.commitment(ephemeralKey: ephemeral.publicKey.rawRepresentation, nonce: nonce))
        self.hello = hello
        return hello
    }

    /// Verifies the Mac and produces the final message plus session keys.
    public func receive(_ server: ServerHello) throws(HandshakeError) -> (ClientAuth, SessionKeys) {
        guard let hello else { throw .malformedField("hello not sent") }
        guard server.protocolVersion == ProtocolConstants.version else { throw .versionMismatch(server.protocolVersion) }
        try Field.check(server.identityKey, length: Field.keyLength, "server identity")
        try Field.check(server.ephemeralKey, length: Field.keyLength, "server ephemeral")
        try Field.check(server.nonce, length: Field.nonceLength, "server nonce")
        try Field.check(server.signature, length: Field.signatureLength, "server signature")

        var transcript = Transcript.first(hello: hello, server: server)
        guard DeviceIdentity.verify(signature: server.signature, of: transcript.signingInput(for: .server),
                                    publicKey: server.identityKey) else { throw .badSignature }

        let myEphemeral = ephemeral.publicKey.rawRepresentation
        transcript.appendReveal(ephemeralKey: myEphemeral, nonce: nonce)
        let signature: Data
        do { signature = try identity.sign(transcript.signingInput(for: .client)) } catch { throw .badSignature }

        let keys = try deriveKeys(role: .client, privateKey: ephemeral, peerEphemeral: server.ephemeralKey,
                                  transcript: transcript, peerIdentity: server.identityKey, peerName: server.deviceName)
        return (ClientAuth(ephemeralKey: myEphemeral, nonce: nonce, signature: signature), keys)
    }
}

// MARK: - Server (Mac)

public struct ServerHandshake: Sendable {
    private let identity: DeviceIdentity
    private let deviceName: String
    private let ephemeral = Curve25519.KeyAgreement.PrivateKey()
    private let nonce = Field.randomNonce()
    private var pending: (hello: ClientHello, server: ServerHello)?

    public init(identity: DeviceIdentity, deviceName: String) {
        self.identity = identity
        self.deviceName = deviceName
    }

    public mutating func receive(_ hello: ClientHello) throws(HandshakeError) -> ServerHello {
        guard hello.protocolVersion == ProtocolConstants.version else { throw .versionMismatch(hello.protocolVersion) }
        try Field.check(hello.identityKey, length: Field.keyLength, "client identity")
        try Field.check(hello.commitment, length: Field.keyLength, "client commitment")

        var server = ServerHello(deviceName: deviceName, identityKey: identity.publicKey,
                                 ephemeralKey: ephemeral.publicKey.rawRepresentation, nonce: nonce, signature: Data())
        let transcript = Transcript.first(hello: hello, server: server)
        do { server.signature = try identity.sign(transcript.signingInput(for: .server)) } catch { throw .badSignature }
        pending = (hello, server)
        return server
    }

    public func receive(_ auth: ClientAuth) throws(HandshakeError) -> SessionKeys {
        guard let (hello, server) = pending else { throw .malformedField("hello not received") }
        try Field.check(auth.ephemeralKey, length: Field.keyLength, "client ephemeral")
        try Field.check(auth.nonce, length: Field.nonceLength, "client nonce")
        try Field.check(auth.signature, length: Field.signatureLength, "client signature")
        guard Field.commitment(ephemeralKey: auth.ephemeralKey, nonce: auth.nonce) == hello.commitment else {
            throw .commitmentMismatch
        }

        var transcript = Transcript.first(hello: hello, server: server)
        transcript.appendReveal(ephemeralKey: auth.ephemeralKey, nonce: auth.nonce)
        guard DeviceIdentity.verify(signature: auth.signature, of: transcript.signingInput(for: .client),
                                    publicKey: hello.identityKey) else { throw .badSignature }

        return try deriveKeys(role: .server, privateKey: ephemeral, peerEphemeral: auth.ephemeralKey,
                              transcript: transcript, peerIdentity: hello.identityKey, peerName: hello.deviceName)
    }
}

// MARK: - Shared transcript layout (one definition for both sides)

private extension Transcript {
    static func first(hello: ClientHello, server: ServerHello) -> Transcript {
        var t = Transcript()
        t.add("client name", hello.deviceName)
        t.add("client identity", hello.identityKey)
        t.add("client commitment", hello.commitment)
        t.add("server name", server.deviceName)
        t.add("server identity", server.identityKey)
        t.add("server ephemeral", server.ephemeralKey)
        t.add("server nonce", server.nonce)
        return t
    }

    mutating func appendReveal(ephemeralKey: Data, nonce: Data) {
        add("client ephemeral", ephemeralKey)
        add("client nonce", nonce)
    }
}
