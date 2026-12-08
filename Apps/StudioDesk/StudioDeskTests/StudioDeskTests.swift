//
//  StudioDeskTests.swift
//  StudioDeskTests
//
//  Created by Samik Choudhury on 08/12/26.
//

import CoreGraphics
import Foundation
import StudioProtocol
import StudioSecurity
import Testing
@testable import StudioDesk

struct ZoomAnimatorTests {
    private func click(_ x: Double, _ y: Double, at pts: UInt64) -> ClickEvent {
        ClickEvent(position: NormalizedPoint(x: x, y: y), button: .left, ptsMicros: pts)
    }

    /// Runs the animator for `seconds` of displayed Mac time starting at `start`.
    private func run(_ animator: inout ZoomAnimator, from start: UInt64, seconds: Double) -> NormalizedRect {
        var crop = animator.crop
        let steps = Int(seconds * 60)
        for i in 0 ..< steps { crop = animator.advance(displayedPTS: start + UInt64(i) * 16_667, dt: 1 / 60) }
        return crop
    }

    @Test func clickZoomsToLevelCenteredOnClick() {
        var animator = ZoomAnimator()
        animator.enqueue(click(0.5, 0.5, at: 1_000_000))
        let crop = run(&animator, from: 1_000_000, seconds: 1)
        #expect(abs(crop.width - 1 / 1.8) < 0.01)
        #expect(abs(crop.center.x - 0.5) < 0.01 && abs(crop.center.y - 0.5) < 0.01)
    }

    @Test func zoomIsClampedToSourceEdges() {
        var animator = ZoomAnimator()
        animator.enqueue(click(0.99, 0.01, at: 0))
        let crop = run(&animator, from: 0, seconds: 1)
        #expect(crop.x + crop.width <= 1.000_001)
        #expect(crop.y >= 0)
        #expect(abs(crop.x + crop.width - 1) < 0.01) // pinned to the right edge
    }

    @Test func eventWaitsForItsFrame() {
        var animator = ZoomAnimator()
        animator.enqueue(click(0.5, 0.5, at: 5_000_000))
        // Frames before the click: no zoom yet.
        let before = run(&animator, from: 4_000_000, seconds: 0.5)
        #expect(before == .unit)
        // The frame carrying the click's timestamp starts the zoom.
        let after = run(&animator, from: 5_000_000, seconds: 0.5)
        #expect(after.width < 0.9)
    }

    @Test func settlesWithin350ms() {
        var animator = ZoomAnimator()
        animator.enqueue(click(0.3, 0.3, at: 0))
        let crop = run(&animator, from: 0, seconds: 0.35)
        #expect(abs(crop.width - 1 / 1.8) < 0.03)
    }

    @Test func zoomsOutAfterIdle() {
        var animator = ZoomAnimator()
        animator.enqueue(click(0.5, 0.5, at: 0))
        _ = run(&animator, from: 0, seconds: 1)
        #expect(animator.isZoomed)
        let crop = run(&animator, from: 1_000_000, seconds: 3)   // until 4 s > 2.5 s idle
        #expect(!animator.isZoomed)
        #expect(crop.width > 0.98)
    }

    @Test func followsCursorOnlyOutsideDeadZone() {
        var animator = ZoomAnimator()
        animator.enqueue(click(0.5, 0.5, at: 0))
        _ = run(&animator, from: 0, seconds: 1)
        let settled = animator.crop

        animator.enqueue(CursorUpdate(position: NormalizedPoint(x: 0.55, y: 0.5), ptsMicros: 1_000_000, visible: true))
        let inside = run(&animator, from: 1_000_000, seconds: 0.5)
        #expect(abs(inside.x - settled.x) < 0.001) // within the middle 60 %: no move

        animator.enqueue(CursorUpdate(position: NormalizedPoint(x: 0.75, y: 0.5), ptsMicros: 1_500_000, visible: true))
        let outside = run(&animator, from: 1_500_000, seconds: 0.5)
        #expect(outside.x > settled.x + 0.02)
    }

    @Test func disabledNeverZooms() {
        var animator = ZoomAnimator(settings: ZoomSettings(isEnabled: false))
        animator.enqueue(click(0.2, 0.2, at: 0))
        #expect(run(&animator, from: 0, seconds: 0.2) == .unit)
        #expect(animator.pulses.count == 1) // the click ring still shows (it fades after 0.4 s)
        #expect(run(&animator, from: 200_000, seconds: 1) == .unit)
    }

    @Test func clickPulsesExpire() {
        var animator = ZoomAnimator()
        animator.enqueue(click(0.5, 0.5, at: 0))
        _ = run(&animator, from: 0, seconds: 0.1)
        #expect(animator.pulses.count == 1)
        _ = run(&animator, from: 100_000, seconds: 0.5)
        #expect(animator.pulses.isEmpty)
    }
}

struct SceneTests {
    @Test func builtInScenesMatchBrief() {
        let ids = StudioScene.builtIn.map(\.id)
        #expect(ids == ["screen", "screen+camera", "camera", "side", "brb"])
        let pip = StudioScene.screenWithCamera.layers.last
        #expect(pip?.source == .camera)
        #expect(pip?.destination.width == 0.22)
        #expect((pip?.cornerRadius ?? 0) > 0)
    }

    @Test func scenesRoundTripThroughJSON() throws {
        let data = try JSONEncoder().encode(StudioScene.builtIn)
        #expect(try JSONDecoder().decode([StudioScene].self, from: data) == StudioScene.builtIn)
    }

    @Test func sceneStoreSavesLoadsAndFallsBack() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "scenes.json")
        let store = SceneStore(url: url)
        #expect(store.load() == StudioScene.builtIn)              // nothing saved yet
        var custom = StudioScene.builtIn
        custom[0].name = "My Screen"
        try store.save(custom)
        #expect(store.load().first?.name == "My Screen")
        try Data("not json".utf8).write(to: url)
        #expect(store.load() == StudioScene.builtIn)              // corrupt file → defaults
    }

    @Test func aspectFitLetterboxes() {
        let fit = Compositor.aspectFit(CGSize(width: 1_000, height: 1_000), in: .unit, targetSize: CGSize(width: 1_920, height: 1_080))
        #expect(abs(fit.height - 1) < 1e-9)
        #expect(abs(fit.width - 1_080.0 / 1_920.0) < 1e-9)
        #expect(abs(fit.center.x - 0.5) < 1e-9)
    }
}

struct OutputTests {
    @Test func presetsUseRTMPS() {
        for platform in [StreamDestination.Platform.twitch, .youtube] {
            #expect(StreamDestination(platform: platform).validation == .valid(encrypted: true))
        }
    }

    @Test func customURLValidation() {
        #expect(StreamDestination.validate("rtmp://ingest.example.com/live") == .valid(encrypted: false))
        #expect(StreamDestination.validate("rtmps://ingest.example.com/live") == .valid(encrypted: true))
        if case .valid = StreamDestination.validate("https://example.com") { Issue.record("https must be rejected") }
        if case .valid = StreamDestination.validate("rtmps://user:secret@example.com/app") { Issue.record("credentials in URL") }
        if case .valid = StreamDestination.validate("not a url") { Issue.record("garbage accepted") }
    }

    @Test func streamKeyPlausibility() {
        #expect(StreamDestination.isPlausibleKey("live_123456_abcDEF"))
        #expect(!StreamDestination.isPlausibleKey(""))
        #expect(!StreamDestination.isPlausibleKey("has space"))
        #expect(!StreamDestination.isPlausibleKey(String(repeating: "x", count: 513)))
    }

    @Test func streamKeysArePerPlatformInSecureStore() throws {
        let keys = StreamKeyStore(store: InMemorySecureStore())
        let twitch = StreamDestination(platform: .twitch), youtube = StreamDestination(platform: .youtube)
        try keys.save("tw-key", for: twitch)
        #expect(keys.key(for: twitch) == "tw-key")
        #expect(keys.key(for: youtube) == nil)
        try keys.remove(for: twitch)
        #expect(keys.key(for: twitch) == nil)
    }

    @Test func reconnectBackoff() {
        #expect((0 ..< 7).map(ReconnectPolicy.delay(beforeAttempt:)) == [1, 2, 4, 8, 10, 10, 10])
    }

    @Test func audioSyncOffsets() {
        #expect(AudioSync.delays(offsetMillis: 120) == (mic: 0, mac: 0.12))
        #expect(AudioSync.delays(offsetMillis: -80) == (mic: 0.08, mac: 0))
        #expect(AudioSync.delays(offsetMillis: 999).mac == 0.2)      // clamped to ±200 ms
        #expect(AudioSync.volume(gain: 1.5, muted: true) == 0)
        #expect(AudioSync.volume(gain: 9, muted: false) == 2)
    }

    @Test func qualityPresetsAreValid() {
        for preset in QualityPreset.allCases { #expect(preset.config.validated() == preset.config) }
    }
}
