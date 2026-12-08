//
//  StudioClockTests.swift
//  StudioClockTests
//

import CoreMedia
import Testing
@testable import StudioClock

struct HostClockTests {
    @Test func isMonotonic() {
        let a = HostClock.nowMicros()
        let b = HostClock.nowMicros()
        #expect(b >= a)
    }

    @Test func convertsCMTime() {
        #expect(HostClock.micros(from: CMTime(value: 3, timescale: 2)) == 1_500_000)
        #expect(HostClock.micros(from: .invalid) == nil)
        #expect(HostClock.micros(from: CMTime(value: -1, timescale: 1)) == nil)
        #expect(HostClock.micros(from: HostClock.time(fromMicros: 123_456)) == 123_456)
    }
}

struct ClockOffsetEstimatorTests {
    @Test func computesRTTAndOffset() throws {
        var estimator = ClockOffsetEstimator()
        // Local sends at 1000, remote clock is +500 ahead, 10 µs each way.
        let added = estimator.add(sentAt: 1_000, remoteAt: 1_510, receivedAt: 1_020)
        let sample = try #require(added)
        #expect(sample.rttMicros == 20)
        #expect(sample.offsetMicros == 500)
    }

    @Test func negativeOffset() throws {
        var estimator = ClockOffsetEstimator()
        let added = estimator.add(sentAt: 10_000, remoteAt: 2_000, receivedAt: 10_100)
        let sample = try #require(added)
        #expect(sample.offsetMicros == -8_050)
    }

    @Test func bestIsLowestRTTWithinWindow() {
        var estimator = ClockOffsetEstimator(capacity: 2)
        estimator.add(sentAt: 0, remoteAt: 0, receivedAt: 5)      // rtt 5 — will fall out of the window
        estimator.add(sentAt: 0, remoteAt: 0, receivedAt: 50)
        estimator.add(sentAt: 0, remoteAt: 0, receivedAt: 30)
        #expect(estimator.best?.rttMicros == 30)
        #expect(estimator.latestRTTMicros == 30)
    }

    @Test func rejectsBackwardsTime() {
        var estimator = ClockOffsetEstimator()
        #expect(estimator.add(sentAt: 10, remoteAt: 0, receivedAt: 5) == nil)
    }
}
