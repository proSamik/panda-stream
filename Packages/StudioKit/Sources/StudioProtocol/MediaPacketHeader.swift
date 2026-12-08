//
//  MediaPacketHeader.swift
//  StudioProtocol
//
//  Fixed 24-byte big-endian header in front of every UDP media datagram:
//
//  | magic 2 | version 1 | kind 1 | flags 1 | reserved 1 | frameSeq 4 |  (frameSeq counts per kind)
//  | fragIndex 2 | fragCount 2 | ptsMicros 8 | payloadLen 2 |
//
//  The header travels in clear text but is authenticated as AEAD associated data,
//  so it cannot be altered without the payload failing to open.
//

import Foundation

public enum MediaKind: UInt8, Codable, Sendable, CaseIterable {
    /// Mac screen.
    case video = 1
    /// Mac system audio.
    case audio = 2
    /// iPad → Mac: associates the iPad's UDP flow with an authenticated control session.
    case bind = 3
    /// Mac camera (built-in, USB webcam such as a DJI, or iPhone via Continuity Camera).
    case cameraVideo = 4
    /// Mac microphone (built-in, USB mic, or a webcam's microphone).
    case micAudio = 5

    public var isVideo: Bool { self == .video || self == .cameraVideo }
    public var isAudio: Bool { self == .audio || self == .micAudio }
}

public struct MediaFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let keyframe = MediaFlags(rawValue: 1 << 0)
    /// Parameter sets (VPS/SPS/PPS) precede the access unit.
    public static let parameterSets = MediaFlags(rawValue: 1 << 1)
    /// Video payload is HEVC; cleared means H.264.
    public static let hevc = MediaFlags(rawValue: 1 << 2)
}

public enum MediaHeaderError: Error, Equatable, Sendable {
    case truncated
    case badMagic
    case versionMismatch(UInt8)
    case unknownKind(UInt8)
    case badFragment
    case payloadLengthMismatch
}

public struct MediaPacketHeader: Sendable, Hashable {
    public var version: UInt8 = ProtocolConstants.version
    public var kind: MediaKind
    public var flags: MediaFlags
    public var frameSeq: UInt32
    public var fragIndex: UInt16
    public var fragCount: UInt16
    public var ptsMicros: UInt64
    public var payloadLen: UInt16

    public init(kind: MediaKind, flags: MediaFlags = [], frameSeq: UInt32, fragIndex: UInt16 = 0,
                fragCount: UInt16 = 1, ptsMicros: UInt64, payloadLen: UInt16) {
        self.kind = kind
        self.flags = flags
        self.frameSeq = frameSeq
        self.fragIndex = fragIndex
        self.fragCount = fragCount
        self.ptsMicros = ptsMicros
        self.payloadLen = payloadLen
    }

    /// The 24 header bytes. Also used verbatim as AEAD associated data.
    public var encoded: Data {
        var data = Data(capacity: ProtocolConstants.mediaHeaderSize)
        data.appendBigEndian(ProtocolConstants.magic)
        data.appendBigEndian(version)
        data.appendBigEndian(kind.rawValue)
        data.appendBigEndian(flags.rawValue)
        data.appendBigEndian(UInt8(0)) // reserved
        data.appendBigEndian(frameSeq)
        data.appendBigEndian(fragIndex)
        data.appendBigEndian(fragCount)
        data.appendBigEndian(ptsMicros)
        data.appendBigEndian(payloadLen)
        return data
    }

    /// Parses and validates a complete datagram, returning the header and its payload.
    public static func parse(datagram: Data) throws(MediaHeaderError) -> (header: MediaPacketHeader, payload: Data) {
        var reader = ByteReader(datagram)
        do {
            guard try reader.read(UInt16.self) == ProtocolConstants.magic else { throw MediaHeaderError.badMagic }
            let version = try reader.read(UInt8.self)
            guard version == ProtocolConstants.version else { throw MediaHeaderError.versionMismatch(version) }
            let rawKind = try reader.read(UInt8.self)
            guard let kind = MediaKind(rawValue: rawKind) else { throw MediaHeaderError.unknownKind(rawKind) }
            let flags = MediaFlags(rawValue: try reader.read(UInt8.self))
            _ = try reader.read(UInt8.self) // reserved
            let frameSeq = try reader.read(UInt32.self)
            let fragIndex = try reader.read(UInt16.self)
            let fragCount = try reader.read(UInt16.self)
            let pts = try reader.read(UInt64.self)
            let payloadLen = try reader.read(UInt16.self)

            guard fragCount > 0, fragCount <= ProtocolConstants.maxFragmentsPerFrame, fragIndex < fragCount else {
                throw MediaHeaderError.badFragment
            }
            guard Int(payloadLen) == reader.remaining, Int(payloadLen) <= ProtocolConstants.maxDatagramPayload else {
                throw MediaHeaderError.payloadLengthMismatch
            }
            let payload = try reader.readBytes(Int(payloadLen))
            let header = MediaPacketHeader(kind: kind, flags: flags, frameSeq: frameSeq, fragIndex: fragIndex,
                                           fragCount: fragCount, ptsMicros: pts, payloadLen: payloadLen)
            return (header, payload)
        } catch let error as MediaHeaderError {
            throw error
        } catch {
            throw .truncated
        }
    }
}
