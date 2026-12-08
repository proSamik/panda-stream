//
//  TestCiphers.swift
//  StudioProtocolTests
//
//  Deterministic stand-ins for the AEAD cipher so protocol logic is tested in isolation.
//  (Production code always uses StudioSecurity's MediaCipher.)
//

import Foundation
import StudioProtocol

/// No encryption — exercises fragmentation and reassembly only.
struct PassthroughCipher: MediaPayloadCipher {
    var overhead: Int { 0 }
    func seal(_ plaintext: Data, header: MediaPacketHeader) throws -> Data { plaintext }
    func open(_ ciphertext: Data, header: MediaPacketHeader) throws -> Data { ciphertext }
}

/// Appends a 4-byte checksum of header+payload so tampering is detectable, like a real tag.
struct ChecksumCipher: MediaPayloadCipher {
    struct Forged: Error {}
    var overhead: Int { 4 }

    private func tag(_ payload: Data, _ header: MediaPacketHeader) -> Data {
        var sum: UInt32 = 2_166_136_261
        for byte in header.encoded + payload { sum = (sum ^ UInt32(byte)) &* 16_777_619 }
        return withUnsafeBytes(of: sum.bigEndian) { Data($0) }
    }

    func seal(_ plaintext: Data, header: MediaPacketHeader) throws -> Data { plaintext + tag(plaintext, header) }

    func open(_ ciphertext: Data, header: MediaPacketHeader) throws -> Data {
        guard ciphertext.count >= 4 else { throw Forged() }
        let body = ciphertext.prefix(ciphertext.count - 4)
        guard ciphertext.suffix(4) == tag(Data(body), header) else { throw Forged() }
        return Data(body)
    }
}

extension Data {
    /// Deterministic pseudo-random bytes for test frames.
    static func pattern(count: Int, seed: UInt8 = 7) -> Data {
        Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) })
    }
}
