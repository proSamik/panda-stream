//
//  ReconnectPolicy.swift
//  StudioDesk
//
//  Brief: reconnect after 1, 2, 4, 8 s, then every 10 s.
//

import Foundation

nonisolated enum ReconnectPolicy {
    static let schedule: [TimeInterval] = [1, 2, 4, 8]
    static let steadyInterval: TimeInterval = 10

    /// Delay before reconnect attempt `attempt` (0-based).
    static func delay(beforeAttempt attempt: Int) -> TimeInterval {
        attempt < schedule.count ? schedule[max(attempt, 0)] : steadyInterval
    }
}
