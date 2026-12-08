//
//  ControlFraming.swift
//  StudioProtocol
//
//  TCP framing: 4-byte big-endian length, then the body. Bodies larger than
//  `maxControlMessageSize` are a protocol violation and close the connection.
//

import Foundation

public enum ControlFramingError: Error, Equatable, Sendable {
    case messageTooLarge(Int)
}

public enum ControlFraming {
    public static let lengthPrefixSize = 4

    public static func frame(_ body: Data) throws(ControlFramingError) -> Data {
        guard body.count <= ProtocolConstants.maxControlMessageSize else { throw .messageTooLarge(body.count) }
        var out = Data(capacity: lengthPrefixSize + body.count)
        out.appendBigEndian(UInt32(body.count))
        out.append(body)
        return out
    }
}

/// Incremental de-framer: feed arbitrary TCP chunks, get whole bodies out.
public struct ControlFrameDecoder: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ chunk: Data) throws(ControlFramingError) -> [Data] {
        buffer.append(chunk)
        var bodies: [Data] = []
        while buffer.count >= ControlFraming.lengthPrefixSize {
            var reader = ByteReader(buffer)
            let length = Int((try? reader.read(UInt32.self)) ?? 0)
            guard length <= ProtocolConstants.maxControlMessageSize else {
                buffer.removeAll()
                throw .messageTooLarge(length)
            }
            let total = ControlFraming.lengthPrefixSize + length
            guard buffer.count >= total else { break }
            bodies.append(Data(buffer[buffer.startIndex + ControlFraming.lengthPrefixSize ..< buffer.startIndex + total]))
            buffer.removeFirst(total)
        }
        if buffer.isEmpty { buffer = Data() } // re-base indices
        return bodies
    }
}
