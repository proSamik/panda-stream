//
//  ClockOffsetEstimator.swift
//  StudioClock
//
//  Estimates round-trip time and the remote clock offset from ping/pong samples
//  (NTP-style). Only used to *display* latency — media timing never depends on it,
//  because every event carries the Mac's own timestamp.
//

public struct ClockOffsetEstimator: Sendable {
    public struct Sample: Sendable, Equatable {
        /// Round-trip time in microseconds.
        public let rttMicros: UInt64
        /// remoteClock − localClock, in microseconds.
        public let offsetMicros: Int64
    }

    private let capacity: Int
    private var samples: [Sample] = []

    public init(capacity: Int = 16) {
        precondition(capacity > 0, "capacity must be positive")
        self.capacity = capacity
    }

    /// Records one exchange.
    /// - Parameters:
    ///   - sentAt: local time the ping left.
    ///   - remoteAt: remote time stamped into the pong.
    ///   - receivedAt: local time the pong arrived.
    /// - Returns: the sample, or `nil` when the times are inconsistent (clock went backwards).
    @discardableResult
    public mutating func add(sentAt: UInt64, remoteAt: UInt64, receivedAt: UInt64) -> Sample? {
        guard receivedAt >= sentAt else { return nil }
        let rtt = receivedAt - sentAt
        let midpoint = sentAt + rtt / 2
        let offset = Int64(bitPattern: remoteAt &- midpoint)
        let sample = Sample(rttMicros: rtt, offsetMicros: offset)
        samples.append(sample)
        if samples.count > capacity { samples.removeFirst(samples.count - capacity) }
        return sample
    }

    /// The sample with the lowest RTT in the window — the least affected by queuing delay.
    public var best: Sample? { samples.min { $0.rttMicros < $1.rttMicros } }

    /// Most recent RTT, for a live readout.
    public var latestRTTMicros: UInt64? { samples.last?.rttMicros }

    public mutating func reset() { samples.removeAll(keepingCapacity: true) }
}
