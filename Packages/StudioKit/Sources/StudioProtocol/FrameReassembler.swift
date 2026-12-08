//
//  FrameReassembler.swift
//  StudioProtocol
//
//  Rebuilds frames from datagrams with "newest frame wins" semantics, independently
//  for every video stream (Mac screen, Mac camera):
//  - at most `maxFramesInFlight` partial frames per stream; the oldest is evicted,
//  - a frame still incomplete 2 frame-intervals after its first fragment is dropped,
//  - stale, duplicate and replayed datagrams are ignored,
//  - after any loss on a stream, its non-key frames are discarded until a keyframe
//    arrives and the caller is told to request one for that stream.
//  Audio packets are single-fragment and delivered immediately.
//
//  Not thread-safe by design: own it from one serial queue.
//

import Foundation

public struct ReassembledFrame: Sendable, Equatable {
    public let kind: MediaKind
    public let frameSeq: UInt32
    public let flags: MediaFlags
    public let ptsMicros: UInt64
    public let payload: Data

    public init(kind: MediaKind, frameSeq: UInt32, flags: MediaFlags, ptsMicros: UInt64, payload: Data) {
        self.kind = kind
        self.frameSeq = frameSeq
        self.flags = flags
        self.ptsMicros = ptsMicros
        self.payload = payload
    }
}

public enum ReassemblerEvent: Sendable, Equatable {
    case frame(ReassembledFrame)
    /// Video on this stream was lost; ask the sender for a keyframe.
    case keyframeNeeded(MediaKind)
}

public struct ReassemblerStats: Sendable, Equatable {
    public var datagrams = 0
    public var rejectedDatagrams = 0
    public var deliveredFrames = 0
    public var droppedFrames = 0

    /// Fraction of video frames lost, 0…1.
    public var lossRatio: Double {
        let total = deliveredFrames + droppedFrames
        return total == 0 ? 0 : Double(droppedFrames) / Double(total)
    }
}

public struct FrameReassembler: Sendable {
    private struct Key: Hashable, Sendable {
        let kind: MediaKind
        let seq: UInt32
    }

    private struct Partial: Sendable {
        let header: MediaPacketHeader
        let firstArrivalMicros: UInt64
        var fragments: [Data?]
        var received = 0
        var isComplete: Bool { received == fragments.count }
    }

    private let cipher: any MediaPayloadCipher
    private let frameTimeoutMicros: UInt64
    private var partials: [Key: Partial] = [:]
    private var lastDelivered: [MediaKind: UInt32] = [:]
    /// Video streams waiting for a keyframe. Every stream starts out waiting.
    private var healthy: Set<MediaKind> = []
    public private(set) var stats = ReassemblerStats()

    /// - Parameters:
    ///   - cipher: opens each payload; forged datagrams are rejected.
    ///   - frameInterval: expected seconds between video frames (timeout = 2 intervals).
    public init(cipher: any MediaPayloadCipher, frameInterval: Double = 1.0 / 30.0) {
        self.cipher = cipher
        self.frameTimeoutMicros = UInt64(max(frameInterval, 1.0 / 240.0) * 2 * 1_000_000)
    }

    /// True until the first keyframe after a loss (or after start-up) is delivered on `kind`.
    public func isAwaitingKeyframe(_ kind: MediaKind) -> Bool { !healthy.contains(kind) }

    public mutating func resetStats() { stats = ReassemblerStats() }

    /// Feeds one datagram. Returns completed frames and loss notifications.
    public mutating func ingest(_ datagram: Data, nowMicros: UInt64) -> [ReassemblerEvent] {
        stats.datagrams += 1
        var events = expire(nowMicros: nowMicros)

        guard let (header, sealed) = try? MediaPacketHeader.parse(datagram: datagram),
              header.kind.isVideo || header.kind.isAudio,
              !isStale(header),
              let payload = try? cipher.open(sealed, header: header) else {
            stats.rejectedDatagrams += 1
            return events
        }

        if header.kind.isAudio {
            guard header.fragCount == 1 else { stats.rejectedDatagrams += 1; return events }
            lastDelivered[header.kind] = header.frameSeq
            events.append(.frame(ReassembledFrame(kind: header.kind, frameSeq: header.frameSeq, flags: header.flags,
                                                  ptsMicros: header.ptsMicros, payload: payload)))
            return events
        }

        events += insertVideo(header: header, payload: payload, nowMicros: nowMicros)
        return events
    }

    /// Drops partial frames older than the timeout. Call periodically even without traffic.
    public mutating func expire(nowMicros: UInt64) -> [ReassemblerEvent] {
        let expired = partials.filter { nowMicros &- $0.value.firstArrivalMicros > frameTimeoutMicros }.keys
        guard !expired.isEmpty else { return [] }
        expired.forEach { partials[$0] = nil }
        return Set(expired.map(\.kind)).flatMap { kind in
            markLoss(kind, frames: expired.filter { $0.kind == kind }.count)
        }
    }

    // MARK: - Private

    private func isStale(_ header: MediaPacketHeader) -> Bool {
        guard let last = lastDelivered[header.kind] else { return false }
        return !Self.isNewer(header.frameSeq, than: last)
    }

    /// Serial-number comparison (RFC 1982) so sequence wrap-around keeps working.
    public static func isNewer(_ seq: UInt32, than other: UInt32) -> Bool {
        seq != other && (seq &- other) < UInt32(1 << 31)
    }

    private mutating func insertVideo(header: MediaPacketHeader, payload: Data, nowMicros: UInt64) -> [ReassemblerEvent] {
        let kind = header.kind
        let key = Key(kind: kind, seq: header.frameSeq)
        var events: [ReassemblerEvent] = []
        var partial: Partial
        if let existing = partials[key] {
            // Every fragment of a frame must agree on the frame-level fields.
            guard existing.header.fragCount == header.fragCount, existing.header.flags == header.flags,
                  existing.header.ptsMicros == header.ptsMicros else {
                stats.rejectedDatagrams += 1
                return events
            }
            partial = existing
        } else {
            let inFlight = partials.keys.filter { $0.kind == kind }
            if inFlight.count >= ProtocolConstants.maxFramesInFlight,
               let oldest = inFlight.min(by: { Self.isNewer($1.seq, than: $0.seq) }) {
                partials[oldest] = nil
                events += markLoss(kind, frames: 1)
            }
            partial = Partial(header: header, firstArrivalMicros: nowMicros,
                              fragments: Array(repeating: nil, count: Int(header.fragCount)))
        }

        let index = Int(header.fragIndex)
        guard partial.fragments[index] == nil else { return events } // duplicate
        partial.fragments[index] = payload
        partial.received += 1

        guard partial.isComplete else {
            partials[key] = partial
            return events
        }
        partials[key] = nil
        events += deliverVideo(partial)
        return events
    }

    private mutating func deliverVideo(_ partial: Partial) -> [ReassemblerEvent] {
        let header = partial.header
        let kind = header.kind
        let isKey = header.flags.contains(.keyframe)
        var events: [ReassemblerEvent] = []

        // Frames that never arrived at all (a gap in sequence numbers) are loss too.
        if let last = lastDelivered[kind], header.frameSeq &- last > 1, !isKey {
            events += markLoss(kind, frames: Int(min(header.frameSeq &- last &- 1, 1_000)))
        }
        // Anything older than this frame on the same stream can no longer be shown.
        partials = partials.filter { $0.key.kind != kind || Self.isNewer($0.key.seq, than: header.frameSeq) }
        lastDelivered[kind] = header.frameSeq

        if !healthy.contains(kind) && !isKey {
            stats.droppedFrames += 1
            return events + [.keyframeNeeded(kind)]
        }
        healthy.insert(kind)
        stats.deliveredFrames += 1

        var payload = Data(capacity: partial.fragments.reduce(0) { $0 + ($1?.count ?? 0) })
        partial.fragments.forEach { payload.append($0!) }
        events.append(.frame(ReassembledFrame(kind: kind, frameSeq: header.frameSeq, flags: header.flags,
                                              ptsMicros: header.ptsMicros, payload: payload)))
        return events
    }

    /// Every loss reports `.keyframeNeeded`; callers rate-limit the actual request
    /// (see `isAwaitingKeyframe` to re-request if the keyframe itself is lost).
    private mutating func markLoss(_ kind: MediaKind, frames: Int) -> [ReassemblerEvent] {
        stats.droppedFrames += frames
        healthy.remove(kind)
        return [.keyframeNeeded(kind)]
    }
}
