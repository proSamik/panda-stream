//
//  StudioSenderTests.swift
//  StudioSenderTests
//
//  Created by Samik Choudhury on 08/12/26.
//

import CoreGraphics
import StudioProtocol
import Testing
@testable import StudioSender

struct AdaptiveBitrateTests {
    @Test func cutsBy25PercentAfterThreeLossySeconds() {
        var abr = AdaptiveBitrate(cap: 15_000_000)
        #expect(abr.record(lossPercent: 5) == nil)
        #expect(abr.record(lossPercent: 5) == nil)
        #expect(abr.record(lossPercent: 5) == 11_250_000)
        #expect(abr.current == 11_250_000)
    }

    @Test func intermittentLossDoesNotCut() {
        var abr = AdaptiveBitrate(cap: 15_000_000)
        for loss in [5.0, 5, 1, 5, 5, 0.5] { #expect(abr.record(lossPercent: loss) == nil) }
    }

    @Test func raises10PercentAfterTenCleanSecondsUpToCap() {
        var abr = AdaptiveBitrate(cap: 10_000_000)
        for _ in 0 ..< 3 { _ = abr.record(lossPercent: 10) } // → 7.5 Mbps
        for _ in 0 ..< 9 { #expect(abr.record(lossPercent: 0) == nil) }
        #expect(abr.record(lossPercent: 0) == 8_250_000)
        for _ in 0 ..< 40 { _ = abr.record(lossPercent: 0) }
        #expect(abr.current == 10_000_000) // never above the cap
    }

    @Test func neverBelowMinimum() {
        var abr = AdaptiveBitrate(cap: 1_200_000)
        for _ in 0 ..< 30 { _ = abr.record(lossPercent: 50) }
        #expect(abr.current == VideoConfig.bitrateRange.lowerBound)
    }

    @Test func resetAppliesNewCap() {
        var abr = AdaptiveBitrate(cap: 15_000_000)
        abr.reset(cap: 6_000_000)
        #expect(abr.current == 6_000_000)
        #expect(abr.cap == 6_000_000)
    }
}

struct ScreenGeometryTests {
    @Test func flipsAppKitToCoreGraphics() {
        #expect(ScreenGeometry.cgPoint(fromAppKit: CGPoint(x: 10, y: 900), primaryScreenHeight: 956) == CGPoint(x: 10, y: 56))
    }

    @Test func normalizesInsideSourceOnly() {
        let frame = CGRect(x: 100, y: 50, width: 200, height: 100)
        #expect(ScreenGeometry.normalized(CGPoint(x: 200, y: 100), in: frame) == NormalizedPoint(x: 0.5, y: 0.5))
        #expect(ScreenGeometry.normalized(CGPoint(x: 100, y: 50), in: frame) == NormalizedPoint(x: 0, y: 0))
        #expect(ScreenGeometry.normalized(CGPoint(x: 99, y: 60), in: frame) == nil)   // clicks outside are ignored
        #expect(ScreenGeometry.normalized(CGPoint(x: 150, y: 60), in: .zero) == nil)
    }

    @Test func secondaryDisplayWithNegativeOrigin() {
        let external = CGRect(x: -482, y: -1_080, width: 2_560, height: 1_080)
        let point = ScreenGeometry.normalized(CGPoint(x: 798, y: -540), in: external)
        #expect(point == NormalizedPoint(x: 0.5, y: 0.5))
    }

    @Test func outputSizeFitsLimitWithoutUpscaling() {
        let retina = CGSize(width: 2_940, height: 1_912)
        let limit = CGSize(width: 2_560, height: 1_440)
        let out = ScreenGeometry.outputSize(sourcePixels: retina, limit: limit)
        #expect(out.width <= 2_560 && out.height <= 1_440)
        #expect(Int(out.width) % 2 == 0 && Int(out.height) % 2 == 0)
        #expect(abs(out.width / out.height - retina.width / retina.height) < 0.01)

        let small = ScreenGeometry.outputSize(sourcePixels: CGSize(width: 1_280, height: 720), limit: limit)
        #expect(small == CGSize(width: 1_280, height: 720))
    }
}
