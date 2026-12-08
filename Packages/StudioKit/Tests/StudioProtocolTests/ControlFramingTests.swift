//
//  ControlFramingTests.swift
//  StudioProtocolTests
//

import Foundation
import Testing
@testable import StudioProtocol

struct ControlFramingTests {
    @Test func prefixesBigEndianLength() throws {
        let framed = try ControlFraming.frame(Data([0xAA, 0xBB]))
        #expect([UInt8](framed) == [0, 0, 0, 2, 0xAA, 0xBB])
    }

    @Test func decodesAcrossArbitraryChunkBoundaries() throws {
        let bodies = (1 ... 5).map { Data.pattern(count: $0 * 37, seed: UInt8($0)) }
        let stream = try bodies.reduce(Data()) { $0 + (try ControlFraming.frame($1)) }

        var decoder = ControlFrameDecoder()
        var out: [Data] = []
        var index = stream.startIndex
        var step = 1
        while index < stream.endIndex {   // feed 1, 2, 3 … byte chunks
            let end = min(index + step, stream.endIndex)
            out += try decoder.append(stream[index ..< end])
            index = end
            step += 1
        }
        #expect(out == bodies)
    }

    @Test func rejectsOversizedLengthBeforeBuffering() {
        var decoder = ControlFrameDecoder()
        let evil = Data([0xFF, 0xFF, 0xFF, 0xFF])
        #expect(throws: ControlFramingError.messageTooLarge(Int(UInt32.max))) { try decoder.append(evil) }
    }

    @Test func refusesToFrameOversizedBody() {
        #expect(throws: ControlFramingError.self) {
            try ControlFraming.frame(Data(count: ProtocolConstants.maxControlMessageSize + 1))
        }
    }
}
