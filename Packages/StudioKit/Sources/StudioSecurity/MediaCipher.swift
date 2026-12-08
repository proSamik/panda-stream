//
//  MediaCipher.swift
//  StudioSecurity
//
//  ChaCha20-Poly1305 for UDP media. Datagrams can be lost or reordered, so the nonce
//  is derived from the (authenticated) header: kind ‖ frameSeq ‖ fragIndex, which is
//  unique for every datagram sent under one session key. Each direction has its own key.
//

import CryptoKit
import Foundation
import StudioProtocol

public struct MediaCipher: MediaPayloadCipher {
    private let key: SymmetricKey

    init(key: SymmetricKey) {
        self.key = key
    }

    public var overhead: Int { AEAD.tagSize }

    public func seal(_ plaintext: Data, header: MediaPacketHeader) throws -> Data {
        try AEAD.seal(plaintext, key: key, nonce: Self.nonce(for: header), aad: header.encoded)
    }

    public func open(_ ciphertext: Data, header: MediaPacketHeader) throws -> Data {
        try AEAD.open(ciphertext, key: key, nonce: Self.nonce(for: header), aad: header.encoded)
    }

    /// [kind, 0, 0, 0, frameSeq(4), fragIndex(2), 0, 0]
    static func nonce(for header: MediaPacketHeader) -> ChaChaPoly.Nonce {
        AEAD.nonce([header.kind.rawValue, 0, 0, 0] + AEAD.bigEndianBytes(header.frameSeq)
            + AEAD.bigEndianBytes(header.fragIndex) + [0, 0])
    }
}
