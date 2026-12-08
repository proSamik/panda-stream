//
//  ControlChannelCipher.swift
//  StudioSecurity
//
//  ChaCha20-Poly1305 for control messages after the handshake. TCP is ordered,
//  so each direction uses an implicit 64-bit counter nonce: a replayed, dropped,
//  reordered or modified message fails to open and the connection is closed.
//

import CryptoKit
import Foundation

public enum ChannelCipherError: Error, Equatable, Sendable {
    case authenticationFailed
    case counterExhausted
}

public struct ControlChannelCipher: Sendable {
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0

    init(sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.sendKey = sendKey
        self.receiveKey = receiveKey
    }

    public mutating func seal(_ plaintext: Data) throws(ChannelCipherError) -> Data {
        let nonce = try Self.nextNonce(&sendCounter)
        guard let sealed = try? AEAD.seal(plaintext, key: sendKey, nonce: nonce) else { throw .authenticationFailed }
        return sealed
    }

    public mutating func open(_ sealed: Data) throws(ChannelCipherError) -> Data {
        let nonce = try Self.nextNonce(&receiveCounter)
        guard let plaintext = try? AEAD.open(sealed, key: receiveKey, nonce: nonce) else { throw .authenticationFailed }
        return plaintext
    }

    /// [0, 0, 0, 0, counter(8)] — then advances the counter. Never reuses a nonce.
    private static func nextNonce(_ counter: inout UInt64) throws(ChannelCipherError) -> ChaChaPoly.Nonce {
        guard counter < .max else { throw .counterExhausted }
        defer { counter += 1 }
        return AEAD.nonce([0, 0, 0, 0] + AEAD.bigEndianBytes(counter))
    }
}
