//
//  FrameReassembler.swift
//  StudioProtocol
//
//  Rebuilds frames from datagrams with "newest frame wins" semantics:
//  - at most `maxFramesInFlight` partial frames; the oldest is evicted,
//  - a frame still incomplete 2 frame-intervals after its first fragment is dropped,
//  - stale, duplicate and replayed datagrams are ignored,
//  - after any video loss, non-key frames are discarded until a keyframe arrives
//    and the caller is told to request one.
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
    /// Video was lost; ask the sender for a keyframe.
    case keyframeNeeded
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
    private struct Partial {
        let header: MediaPacketHeader
        let firstArrivalMicros: UInt64
        var fragments: [Data?]
        var received = 0
        var isComplete: Bool { received == fragments.count }
    }

    private let cipher: any MediaPayloadCipher
    private let frameTimeoutMicros: UInt64
    private var partials: [UInt32: Partial] = [:]
    private var lastDelivered: [MediaKind: UInt32] = [:]
    private var awaitingKeyframe = true
    public private(set) var stats = ReassemblerStats()
    /// True until the first keyframe after a loss (or after start-up) is delivered.
    public var isAwaitingKeyframe: Bool { awaitingKeyframe }

    /// - Parameters:
    ///   - cipher: opens each payload; forged datagrams are rejected.
    ///   - frameInterval: expected seconds between video frames (timeout = 2 intervals).
    public init(cipher: any MediaPayloadCipher, frameInterval: Double = 1.0 / 30.0) {
        self.cipher = cipher
        self.frameTimeoutMicros = UInt64(max(frameInterval, 1.0 / 240.0) * 2 * 1_000_000)
    }

    public mutating func resetStats() { stats = ReassemblerStats() }

    /// Feeds one datagram. Returns completed frames and loss notifications.
    public mutating func ingest(_ datagram: Data, nowMicros: UInt64) -> [ReassemblerEvent] {
        stats.datagrams += 1
        var events = expire(nowMicros: nowMicros)

        guard let (header, sealed) = try? MediaPacketHeader.parse(datagram: datagram),
              header.kind != .bind,
              !isStale(header),
              let payload = try? cipher.open(sealed, header: header) else {
            stats.rejectedDatagrams += 1
            return events
        }

        if header.kind == .audio {
            guard header.fragCount == 1 else { stats.rejectedDatagrams += 1; return events }
            lastDelivered[.audio] = header.frameSeq
            events.append(.frame(ReassembledFrame(kind: .audio, frameSeq: header.frameSeq, flags: header.flags,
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
        return markLoss(frames: expired.count)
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
        var events: [ReassemblerEvent] = []
        var partial: Partial
        if let existing = partials[header.frameSeq] {
            // Every fragment of a frame must agree on the frame-level fields.
            guard existing.header.fragCount == header.fragCount, existing.header.flags == header.flags,
                  existing.header.ptsMicros == header.ptsMicros else {
                stats.rejectedDatagrams += 1
                return events
            }
            partial = existing
        } else {
            if partials.count >= ProtocolConstants.maxFramesInFlight,
               let oldest = partials.keys.min(by: { Self.isNewer($1, than: $0) }) {
                partials[oldest] = nil
                events += markLoss(frames: 1)
            }
            partial = Partial(header: header, firstArrivalMicros: nowMicros,
                              fragments: Array(repeating: nil, count: Int(header.fragCount)))
        }

        let index = Int(header.fragIndex)
        guard partial.fragments[index] == nil else { return events } // duplicate
        partial.fragments[index] = payload
        partial.received += 1

        guard partial.isComplete else {
            partials[header.frameSeq] = partial
            return events
        }
        partials[header.frameSeq] = nil
        events += deliverVideo(partial)
        return events
    }

    private mutating func deliverVideo(_ partial: Partial) -> [ReassemblerEvent] {
        let header = partial.header
        let isKey = header.flags.contains(.keyframe)
        var events: [ReassemblerEvent] = []

        // Frames that never arrived at all (a gap in sequence numbers) are loss too.
        if let last = lastDelivered[.video], header.frameSeq &- last > 1, !isKey {
            events += markLoss(frames: Int(min(header.frameSeq &- last &- 1, 1_000)))
        }
        // Anything older than this frame can no longer be shown.
        partials = partials.filter { Self.isNewer($0.key, than: header.frameSeq) }
        lastDelivered[.video] = header.frameSeq

        if awaitingKeyframe && !isKey {
            stats.droppedFrames += 1
            return events + [.keyframeNeeded]
        }
        awaitingKeyframe = false
        stats.deliveredFrames += 1

        var payload = Data(capacity: partial.fragments.reduce(0) { $0 + ($1?.count ?? 0) })
        partial.fragments.forEach { payload.append($0!) }
        events.append(.frame(ReassembledFrame(kind: .video, frameSeq: header.frameSeq, flags: header.flags,
                                              ptsMicros: header.ptsMicros, payload: payload)))
        return events
    }

    /// Every loss reports `.keyframeNeeded`; callers rate-limit the actual request
    /// (see `isAwaitingKeyframe` to re-request if the keyframe itself is lost).
    private mutating func markLoss(frames: Int) -> [ReassemblerEvent] {
        stats.droppedFrames += frames
        awaitingKeyframe = true
        return [.keyframeNeeded]
    }
}
