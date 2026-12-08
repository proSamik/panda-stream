//
//  Packetizer.swift
//  StudioProtocol
//
//  Splits one encoded frame (video access unit or audio packet) into sealed
//  datagrams of at most `mediaHeaderSize + maxDatagramPayload` bytes.
//

import Foundation

public enum PacketizerError: Error, Equatable, Sendable {
    case emptyFrame
    case frameTooLarge
}

public struct Packetizer: Sendable {
    private let cipher: any MediaPayloadCipher
    private var nextSeq: [MediaKind: UInt32] = [:]

    /// Plaintext bytes carried by one datagram.
    public var maxChunk: Int { ProtocolConstants.maxDatagramPayload - cipher.overhead }

    public init(cipher: any MediaPayloadCipher) {
        precondition(cipher.overhead < ProtocolConstants.maxDatagramPayload, "cipher overhead too large")
        self.cipher = cipher
    }

    /// Fragments and seals `frame`. Each call consumes one sequence number for `kind`.
    public mutating func packetize(_ frame: Data, kind: MediaKind, flags: MediaFlags = [],
                                   ptsMicros: UInt64) throws -> [Data] {
        guard !frame.isEmpty else { throw PacketizerError.emptyFrame }
        let chunk = maxChunk
        let count = (frame.count + chunk - 1) / chunk
        guard count <= Int(ProtocolConstants.maxFragmentsPerFrame) else { throw PacketizerError.frameTooLarge }

        let seq = nextSeq[kind, default: 0]
        nextSeq[kind] = seq &+ 1

        var datagrams: [Data] = []
        datagrams.reserveCapacity(count)
        var start = frame.startIndex
        for index in 0 ..< count {
            let end = min(start + chunk, frame.endIndex)
            let plaintext = frame[start ..< end]
            let header = MediaPacketHeader(kind: kind, flags: flags, frameSeq: seq,
                                           fragIndex: UInt16(index), fragCount: UInt16(count),
                                           ptsMicros: ptsMicros,
                                           payloadLen: UInt16(plaintext.count + cipher.overhead))
            var datagram = header.encoded
            datagram.append(try cipher.seal(plaintext, header: header))
            datagrams.append(datagram)
            start = end
        }
        return datagrams
    }
}
