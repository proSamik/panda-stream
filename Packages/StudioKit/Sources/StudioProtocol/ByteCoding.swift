//
//  ByteCoding.swift
//  StudioProtocol
//
//  Big-endian integer writing/reading shared by the media header and control framing.
//

import Foundation

public enum ByteCodingError: Error, Equatable, Sendable {
    case truncated
}

extension Data {
    /// Appends `value` in network (big-endian) byte order.
    @inlinable
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}

/// Sequential big-endian reader over a byte buffer. Never reads out of bounds.
struct ByteReader {
    private let data: Data
    private(set) var offset: Data.Index

    init(_ data: Data) {
        self.data = data
        self.offset = data.startIndex
    }

    var remaining: Int { data.endIndex - offset }

    mutating func read<T: FixedWidthInteger>(_: T.Type = T.self) throws(ByteCodingError) -> T {
        let size = MemoryLayout<T>.size
        guard remaining >= size else { throw .truncated }
        var value: T = 0
        for byte in data[offset ..< offset + size] {
            value = (value << 8) | T(byte)
        }
        offset += size
        return value
    }

    mutating func readBytes(_ count: Int) throws(ByteCodingError) -> Data {
        guard count >= 0, remaining >= count else { throw .truncated }
        defer { offset += count }
        return data[offset ..< offset + count]
    }
}
