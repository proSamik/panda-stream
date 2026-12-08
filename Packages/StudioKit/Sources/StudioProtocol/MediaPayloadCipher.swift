//
//  MediaPayloadCipher.swift
//  StudioProtocol
//
//  Seals/opens one datagram payload, using the header as associated data.
//  The production implementation (AEAD with per-session keys) lives in StudioSecurity;
//  the protocol layer only depends on this abstraction.
//

import Foundation

public protocol MediaPayloadCipher: Sendable {
    /// Bytes added to each payload by sealing (e.g. the 16-byte AEAD tag).
    var overhead: Int { get }
    /// Encrypts `plaintext`. `header.payloadLen` already equals `plaintext.count + overhead`.
    func seal(_ plaintext: Data, header: MediaPacketHeader) throws -> Data
    /// Decrypts and authenticates `ciphertext`; throws if it was tampered with or forged.
    func open(_ ciphertext: Data, header: MediaPacketHeader) throws -> Data
}
