//
//  AdaptiveBitrate.swift
//  StudioSender
//
//  Brief rule: loss > 2 % for 3 s → cut bitrate by 25 %.
//  Loss = 0 % for 10 s → raise it by 10 %, up to the configured cap.
//  Fed once per second by the iPad's `stats` message.
//

import StudioProtocol

nonisolated struct AdaptiveBitrate: Sendable, Equatable {
    static let lossThreshold = 2.0
    static let secondsBeforeCut = 3
    static let secondsBeforeRaise = 10
    static let cutFactor = 0.75
    static let raiseFactor = 1.10

    private(set) var cap: Int
    private(set) var current: Int
    private var lossySeconds = 0
    private var cleanSeconds = 0

    init(cap: Int) {
        self.cap = Self.clamp(cap)
        self.current = self.cap
    }

    /// Records one second of receiver stats. Returns the new bitrate when it changes.
    mutating func record(lossPercent: Double) -> Int? {
        if lossPercent > Self.lossThreshold {
            lossySeconds += 1
            cleanSeconds = 0
        } else if lossPercent == 0 {
            cleanSeconds += 1
            lossySeconds = 0
        } else {
            lossySeconds = 0
            cleanSeconds = 0
        }

        if lossySeconds >= Self.secondsBeforeCut {
            lossySeconds = 0
            return apply(Int(Double(current) * Self.cutFactor))
        }
        if cleanSeconds >= Self.secondsBeforeRaise, current < cap {
            cleanSeconds = 0
            return apply(min(cap, Int(Double(current) * Self.raiseFactor)))
        }
        return nil
    }

    /// A new quality preset from the iPad resets the cap and the current rate.
    mutating func reset(cap: Int) {
        self = AdaptiveBitrate(cap: cap)
    }

    private mutating func apply(_ value: Int) -> Int? {
        let next = Self.clamp(value)
        guard next != current else { return nil }
        current = next
        return next
    }

    private static func clamp(_ value: Int) -> Int {
        min(max(value, VideoConfig.bitrateRange.lowerBound), VideoConfig.bitrateRange.upperBound)
    }
}
