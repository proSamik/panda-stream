//
//  AEAD.swift
//  StudioSecurity
//
//  The one place that touches ChaCha20-Poly1305. Wire format is `ciphertext ‖ tag`
//  (the nonce is never sent — both sides derive it). Always returns zero-based `Data`.
//

import CryptoKit
import Foundation

enum AEAD {
    static let tagSize = 16
    static let nonceSize = 12

    struct AuthenticationFailed: Error {}

    static func seal(_ plaintext: Data, key: SymmetricKey, nonce: ChaChaPoly.Nonce, aad: Data = Data()) throws -> Data {
        let box = try ChaChaPoly.seal(plaintext, using: key, nonce: nonce, authenticating: aad)
        var out = Data(capacity: box.ciphertext.count + tagSize)
        out.append(contentsOf: box.ciphertext)
        out.append(contentsOf: box.tag)
        return out
    }

    static func open(_ sealed: Data, key: SymmetricKey, nonce: ChaChaPoly.Nonce, aad: Data = Data()) throws -> Data {
        guard sealed.count >= tagSize else { throw AuthenticationFailed() }
        let box = try ChaChaPoly.SealedBox(nonce: nonce, ciphertext: Data(sealed.dropLast(tagSize)), tag: Data(sealed.suffix(tagSize)))
        return try ChaChaPoly.open(box, using: key, authenticating: aad)
    }

    /// Builds a nonce from exactly 12 bytes.
    static func nonce(_ bytes: [UInt8]) -> ChaChaPoly.Nonce {
        precondition(bytes.count == nonceSize, "nonce must be 12 bytes")
        // Cannot fail for 12 bytes.
        return try! ChaChaPoly.Nonce(data: bytes)
    }

    static func bigEndianBytes<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian) { Array($0) }
    }
}
