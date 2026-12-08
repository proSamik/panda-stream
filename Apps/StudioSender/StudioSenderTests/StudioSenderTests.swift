//
//  StudioSenderTests.swift
//  StudioSenderTests
//
//  Created by Samik Choudhury on 08/12/26.
//

@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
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

struct DeviceCatalogTests {
    @Test func deviceTypesMapToKinds() {
        #expect(DeviceCatalog.kind(of: .builtInWideAngleCamera) == .builtIn)
        #expect(DeviceCatalog.kind(of: .microphone) == .builtIn)
        #expect(DeviceCatalog.kind(of: .continuityCamera) == .continuity)
        #expect(DeviceCatalog.kind(of: .external) == .external)   // e.g. a DJI Osmo Pocket in webcam mode
    }

    @Test func unknownDeviceIDsResolveToNothing() {
        #expect(DeviceCatalog.device("not-a-device", in: DeviceCatalog.cameras()) == nil)
        #expect(DeviceCatalog.device(nil, in: DeviceCatalog.cameras()) == nil)
    }

    @Test func thumbnailsStayUnderTheWireLimit() throws {
        let width = SourceCatalog.thumbnailWidth, height = SourceCatalog.thumbnailWidth * 10 / 16
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for x in stride(from: 0, to: width, by: 7) {   // busy pattern = worst case for JPEG
            context.setFillColor(CGColor(red: Double(x % 255) / 255, green: 0.5, blue: Double((x * 3) % 255) / 255, alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 3, height: height))
        }
        let image = try #require(context.makeImage())
        let jpeg = try #require(SourceCatalog.jpeg(image, maxBytes: SourceThumbnail.maxBytes))
        #expect(jpeg.count <= SourceThumbnail.maxBytes)
    }
}

/// Setting an unsupported frame duration makes AVFoundation throw an uncatchable exception (it crashed
/// with the OBS Virtual Camera), so the camera is only capped when its format supports the rate.
struct CameraFrameRateTests {
    @Test func capsOnlyWhenARangeContainsTheRate() {
        #expect(CameraCapture.supportedFrameDuration(fps: 30, ranges: [(min: 1, max: 60)]) == CMTime(value: 1, timescale: 30))
        #expect(CameraCapture.supportedFrameDuration(fps: 30, ranges: [(min: 30, max: 30)]) == CMTime(value: 1, timescale: 30))
    }

    @Test func leavesFixedOrOtherRatesAlone() {
        #expect(CameraCapture.supportedFrameDuration(fps: 30, ranges: [(min: 60, max: 60)]) == nil)        // fixed 60 fps virtual camera
        #expect(CameraCapture.supportedFrameDuration(fps: 30, ranges: [(min: 29.97, max: 29.97)]) == nil)
        #expect(CameraCapture.supportedFrameDuration(fps: 30, ranges: []) == nil)
    }
}

/// Capture changes must not overlap: a quick iPad reconnect let a slow "stop" finish after the new
/// session's "start", leaving the camera on and the screen off.
@MainActor
struct SerialTaskQueueTests {
    @MainActor final class State {
        var capturing = true
        var startedAfterStop = false
        var log: [String] = []
    }

    @Test func laterJobSeesTheEarlierJobFinished() async {
        let queue = SerialTaskQueue(), state = State()
        let stop = Task { @MainActor in
            await queue.run {
                try? await Task.sleep(for: .milliseconds(50))   // ScreenCaptureKit taking its time to stop
                state.capturing = false
            }
        }
        await Task.yield()
        let start = Task { @MainActor in
            await queue.run {
                state.startedAfterStop = !state.capturing        // decides from the state when it runs
                state.capturing = true
            }
        }
        await stop.value
        await start.value
        #expect(state.startedAfterStop)
        #expect(state.capturing)
    }

    @Test func jobsRunInOrderWithoutOverlap() async {
        let queue = SerialTaskQueue(), state = State()
        var tasks: [Task<Void, Never>] = []
        for index in 0 ..< 5 {
            tasks.append(Task { @MainActor in
                await queue.run {
                    state.log.append("start \(index)")
                    try? await Task.sleep(for: .milliseconds(5))
                    state.log.append("end \(index)")
                }
            })
            await Task.yield()
        }
        for task in tasks { await task.value }
        #expect(state.log == (0 ..< 5).flatMap { ["start \($0)", "end \($0)"] })
    }
}
