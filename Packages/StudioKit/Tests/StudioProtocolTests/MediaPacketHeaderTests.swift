//
//  MediaPacketHeaderTests.swift
//  StudioProtocolTests
//

import Foundation
import Testing
@testable import StudioProtocol

struct MediaPacketHeaderTests {
    private func sample(payloadLen: UInt16 = 3) -> MediaPacketHeader {
        MediaPacketHeader(kind: .video, flags: [.keyframe, .hevc], frameSeq: 0xDEAD_BEEF,
                          fragIndex: 2, fragCount: 5, ptsMicros: 0x0102_0304_0506_0708, payloadLen: payloadLen)
    }

    @Test func encodesTo24BigEndianBytes() {
        let bytes = [UInt8](sample().encoded)
        #expect(bytes.count == ProtocolConstants.mediaHeaderSize)
        #expect(bytes[0 ... 1] == [0x53, 0x44])          // "SD"
        #expect(bytes[2] == ProtocolConstants.version)
        #expect(bytes[3] == MediaKind.video.rawValue)
        #expect(bytes[4] == 0b101)                        // keyframe | hevc
        #expect(bytes[5] == 0)                            // reserved
        #expect(bytes[6 ... 9] == [0xDE, 0xAD, 0xBE, 0xEF])
        #expect(bytes[10 ... 11] == [0, 2])
        #expect(bytes[12 ... 13] == [0, 5])
        #expect(bytes[14 ... 21] == [1, 2, 3, 4, 5, 6, 7, 8])
        #expect(bytes[22 ... 23] == [0, 3])
    }

    @Test func roundTrips() throws {
        let header = sample()
        let (parsed, payload) = try MediaPacketHeader.parse(datagram: header.encoded + Data([9, 8, 7]))
        #expect(parsed == header)
        #expect(payload == Data([9, 8, 7]))
    }

    @Test func rejectsBadMagic() {
        var bytes = sample().encoded + Data([1, 2, 3])
        bytes[0] = 0x00
        #expect(throws: MediaHeaderError.badMagic) { try MediaPacketHeader.parse(datagram: bytes) }
    }

    @Test func rejectsVersionMismatch() {
        var header = sample()
        header.version = ProtocolConstants.version &+ 1
        #expect(throws: MediaHeaderError.versionMismatch(header.version)) {
            try MediaPacketHeader.parse(datagram: header.encoded + Data([1, 2, 3]))
        }
    }

    @Test func rejectsUnknownKind() {
        var bytes = sample().encoded + Data([1, 2, 3])
        bytes[3] = 99
        #expect(throws: MediaHeaderError.unknownKind(99)) { try MediaPacketHeader.parse(datagram: bytes) }
    }

    @Test func rejectsTruncatedHeader() {
        #expect(throws: MediaHeaderError.truncated) { try MediaPacketHeader.parse(datagram: sample().encoded.prefix(10)) }
    }

    @Test func rejectsLengthMismatch() {
        #expect(throws: MediaHeaderError.payloadLengthMismatch) {
            try MediaPacketHeader.parse(datagram: sample(payloadLen: 3).encoded + Data([1, 2]))
        }
    }

    @Test func rejectsFragmentIndexOutOfRange() {
        var header = sample()
        header.fragIndex = 5
        #expect(throws: MediaHeaderError.badFragment) {
            try MediaPacketHeader.parse(datagram: header.encoded + Data([1, 2, 3]))
        }
    }

    @Test func rejectsHugeFragmentCount() {
        var header = sample()
        header.fragCount = ProtocolConstants.maxFragmentsPerFrame + 1
        #expect(throws: MediaHeaderError.badFragment) {
            try MediaPacketHeader.parse(datagram: header.encoded + Data([1, 2, 3]))
        }
    }
}
