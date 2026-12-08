//
//  DeviceIdentity.swift
//  StudioSecurity
//
//  Long-term Ed25519 identity of this device. Created once, kept in the Keychain,
//  never leaves the device. Peers remember its public key after pairing.
//

import CryptoKit
import Foundation

public struct DeviceIdentity: Sendable {
    static let account = "device-identity.ed25519"

    let privateKey: Curve25519.Signing.PrivateKey

    public var publicKey: Data { privateKey.publicKey.rawRepresentation }

    /// A short, human-readable fingerprint (for "Trusted devices" lists).
    public var fingerprint: String { Self.fingerprint(of: publicKey) }

    init(privateKey: Curve25519.Signing.PrivateKey) {
        self.privateKey = privateKey
    }

    /// Loads the identity from `store`, creating and saving a new one on first use.
    public static func loadOrCreate(in store: any SecureStore) throws -> DeviceIdentity {
        if let raw = try store.data(for: account),
           let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) {
            return DeviceIdentity(privateKey: key)
        }
        let key = Curve25519.Signing.PrivateKey()
        try store.set(key.rawRepresentation, for: account)
        return DeviceIdentity(privateKey: key)
    }

    /// A throw-away identity (tests, previews).
    public static func ephemeral() -> DeviceIdentity {
        DeviceIdentity(privateKey: Curve25519.Signing.PrivateKey())
    }

    func sign(_ message: Data) throws -> Data {
        try privateKey.signature(for: message)
    }

    static func verify(signature: Data, of message: Data, publicKey: Data) -> Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else { return false }
        return key.isValidSignature(signature, for: message)
    }

    public static func fingerprint(of publicKey: Data) -> String {
        SHA256.hash(data: publicKey).prefix(6).map { String(format: "%02X", $0) }
            .chunked(2).joined(separator: "-")
    }
}

private extension Array where Element == String {
    func chunked(_ size: Int) -> [String] {
        stride(from: 0, to: count, by: size).map { self[$0 ..< Swift.min($0 + size, count)].joined() }
    }
}
