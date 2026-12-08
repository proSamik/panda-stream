//
//  HostClock.swift
//  StudioClock
//
//  One time base for the whole pipeline: the host's monotonic clock in microseconds.
//  ScreenCaptureKit, AVFoundation and CADisplayLink all report host-clock times, so
//  every timestamp the Mac sends (frames, clicks, cursor) is directly comparable.
//

import CoreMedia
import Foundation

public enum HostClock {
    /// Current host time in microseconds (monotonic, does not jump with wall-clock changes).
    @inlinable
    public static func nowMicros() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000
    }

    /// Converts a host-clock `CMTime` (e.g. a capture sample buffer PTS) to microseconds.
    /// Invalid or negative times map to `nil` so callers never send garbage timestamps.
    public static func micros(from time: CMTime) -> UInt64? {
        guard time.isValid, time.isNumeric else { return nil }
        let seconds = time.seconds
        guard seconds.isFinite, seconds >= 0 else { return nil }
        return UInt64((seconds * 1_000_000).rounded())
    }

    /// Converts microseconds back to a `CMTime` with microsecond precision.
    public static func time(fromMicros micros: UInt64) -> CMTime {
        CMTime(value: CMTimeValue(micros), timescale: 1_000_000)
    }
}
