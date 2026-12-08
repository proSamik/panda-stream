//
//  StudioDeskTests.swift
//  StudioDeskTests
//
//  Created by Samik Choudhury on 08/12/26.
//

import CoreGraphics
import UIKit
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

    @Test func zoomsUpToFiveTimesAndNoFurther() {
        var five = ZoomAnimator(settings: ZoomSettings(level: 5))
        five.enqueue(click(0.5, 0.5, at: 0))
        #expect(abs(run(&five, from: 0, seconds: 1.5).width - 0.2) < 0.01)

        var tooFar = ZoomAnimator(settings: ZoomSettings(level: 9))
        tooFar.enqueue(click(0.5, 0.5, at: 0))
        #expect(abs(run(&tooFar, from: 0, seconds: 1.5).width - 0.2) < 0.01) // clamped to 5×
    }

    @Test func followZoomStaysZoomedOnTheCursor() {
        var animator = ZoomAnimator(settings: ZoomSettings(effect: .zoom, isFollowing: true, followLevel: 2))
        animator.enqueue(CursorUpdate(position: NormalizedPoint(x: 0.3, y: 0.6), ptsMicros: 0, visible: true))
        let crop = run(&animator, from: 0, seconds: 1)
        #expect(abs(crop.width - 0.5) < 0.01)
        #expect(abs(crop.center.x - 0.3) < 0.01 && abs(crop.center.y - 0.6) < 0.01)
        // Never zooms out while following, however long the cursor rests.
        #expect(abs(run(&animator, from: 1_000_000, seconds: 5).width - 0.5) < 0.01)
    }

    @Test func magnifierKeepsFullViewAndExposesLens() {
        var animator = ZoomAnimator(settings: ZoomSettings(effect: .magnifier, isFollowing: true))
        animator.enqueue(CursorUpdate(position: NormalizedPoint(x: 0.4, y: 0.4), ptsMicros: 0, visible: true))
        animator.enqueue(click(0.4, 0.4, at: 10))
        #expect(run(&animator, from: 0, seconds: 1) == .unit)     // clicks don't zoom while following
        #expect(animator.magnifierCenter == NormalizedPoint(x: 0.4, y: 0.4))
    }

    @Test func clickWithMagnifierShowsLensInsteadOfZooming() {
        var animator = ZoomAnimator(settings: ZoomSettings(effect: .magnifier))
        #expect(animator.magnifierCenter == nil)                                   // nothing before a click
        animator.enqueue(click(0.3, 0.7, at: 0))
        #expect(run(&animator, from: 0, seconds: 1) == .unit)                      // no zoom
        #expect(animator.magnifierCenter == NormalizedPoint(x: 0.3, y: 0.7))       // lens at the click
        animator.enqueue(CursorUpdate(position: NormalizedPoint(x: 0.5, y: 0.5), ptsMicros: 1_100_000, visible: true))
        _ = run(&animator, from: 1_000_000, seconds: 0.5)
        #expect(animator.magnifierCenter == NormalizedPoint(x: 0.5, y: 0.5))       // follows the cursor
        _ = run(&animator, from: 1_500_000, seconds: 3)
        #expect(animator.magnifierCenter == nil)                                   // hidden after 2.5 s idle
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

    @Test func aspectFillCropsPortraitCameraIntoLandscapeBox() {
        // A rotated 1080×1920 camera filling a 16:9 picture-in-picture: keep full width, crop height.
        let crop = Compositor.aspectFillCrop(.unit, sourcePixels: CGSize(width: 1_080, height: 1_920),
                                             destination: NormalizedRect(x: 0.76, y: 0.745, width: 0.22, height: 0.22),
                                             targetSize: CGSize(width: 1_920, height: 1_080))
        #expect(abs(crop.width - 1) < 1e-9)
        #expect(abs(crop.height - (1_080.0 / 1_920.0) * (9.0 / 16.0)) < 1e-9)
        #expect(abs(crop.center.y - 0.5) < 1e-9)
    }

    @Test func lensMagnifiesAroundTheCursorAndStaysInFrame() throws {
        let settings = MagnifierSettings(shape: .circle, size: 0.32, magnification: 2)
        let size = CGSize(width: 1_920, height: 1_080)
        let lens = try #require(Compositor.lensGeometry(center: NormalizedPoint(x: 0.5, y: 0.5), settings: settings,
                                                        layer: .unit, crop: .unit, targetSize: size))
        #expect(abs(lens.destination.height - 0.32) < 1e-9)
        #expect(abs(lens.destination.width * 1_920 - lens.destination.height * 1_080) < 1e-6)   // a true circle
        #expect(abs(lens.crop.width - lens.destination.width / 2) < 1e-9)                      // 2× magnification
        #expect(lens.cornerRadius == 0.5)

        let corner = try #require(Compositor.lensGeometry(center: NormalizedPoint(x: 1, y: 1), settings: settings,
                                                          layer: .unit, crop: .unit, targetSize: size))
        #expect(corner.destination.x + corner.destination.width <= 1 + 1e-9)
        #expect(corner.crop.y + corner.crop.height <= 1 + 1e-9)
        #expect(Compositor.lensGeometry(center: NormalizedPoint(x: 0.1, y: 0.1), settings: settings, layer: .unit,
                                        crop: NormalizedRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5), targetSize: size) == nil)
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

struct SourceChoiceTests {
    private let devices = DeviceList(
        cameras: [CaptureDeviceInfo(id: "dji", name: "DJI Osmo Pocket 4", kind: .external),
                  CaptureDeviceInfo(id: "facetime", name: "FaceTime HD Camera", kind: .builtIn)],
        microphones: [CaptureDeviceInfo(id: "mic", name: "MacBook Air Microphone", kind: .builtIn)])

    @Test func defaultCameraIsTheMacBookCamera() {
        #expect(SourceChoices.defaultCamera(from: devices) == .mac(id: "facetime"))
        #expect(SourceChoices.defaultCamera(from: DeviceList()) == .iPad(id: nil))   // no Mac → iPad camera
    }

    @Test func rememberedChoicesSurviveOrFallBack() {
        let fallback = SourceChoices.defaultCamera(from: devices)
        #expect(SourceChoices.resolve(.mac(id: "dji"), available: devices.cameras, fallback: fallback) == .mac(id: "dji"))
        #expect(SourceChoices.resolve(.mac(id: "unplugged"), available: devices.cameras, fallback: fallback) == fallback)
        #expect(SourceChoices.resolve(.iPad(id: "front"), available: devices.cameras, fallback: fallback) == .iPad(id: "front"))
        #expect(SourceChoices.resolve(.off, available: devices.cameras, fallback: fallback) == .off)
        #expect(SourceChoices.resolve(nil, available: devices.cameras, fallback: fallback) == fallback)
    }

    @Test func onlyTheChosenMicrophoneIsHeard() {
        #expect(SourceChoices.microphoneVolumes(choice: .mac(id: "mic"), gain: 0.8, muted: false) == (iPad: 0, mac: 0.8))
        #expect(SourceChoices.microphoneVolumes(choice: .iPad(id: nil), gain: 0.8, muted: false) == (iPad: 0.8, mac: 0))
        #expect(SourceChoices.microphoneVolumes(choice: .mac(id: "mic"), gain: 0.8, muted: true) == (iPad: 0, mac: 0))
        #expect(SourceChoices.microphoneVolumes(choice: .off, gain: 1, muted: false) == (iPad: 0, mac: 0))
    }

    @Test func macSelectionMatchesChoice() {
        #expect(DeviceChoice.mac(id: "dji").macSelection == DeviceSelection(deviceID: "dji"))
        #expect(DeviceChoice.iPad(id: nil).macSelection == .off)   // Mac camera stops when the iPad's is used
        #expect(DeviceChoice.off.macSelection == .off)
    }

    @Test func choicesPersistAsJSON() throws {
        for choice in [DeviceChoice.mac(id: "x"), .iPad(id: nil), .iPad(id: "y"), .off] {
            #expect(try JSONDecoder().decode(DeviceChoice.self, from: JSONEncoder().encode(choice)) == choice)
        }
    }
}

struct LiveChatTests {
    @Test func parsesTwitchMessageWithTags() throws {
        let line = "@badges=moderator/1;color=#1E90FF;display-name=Viewer_1;id=abc-123;mod=1 :viewer_1!viewer_1@viewer_1.tmi.twitch.tv PRIVMSG #licofis :hello world: nice stream"
        guard case let .message(message) = TwitchIRC.parse(line) else { Issue.record("not a message"); return }
        #expect(message.author == "Viewer_1")
        #expect(message.text == "hello world: nice stream")
        #expect(message.color == "#1E90FF")
        #expect(message.isModerator)
        #expect(message.platform == .twitch)
        #expect(message.id == "Twitch:abc-123")
    }

    @Test func twitchPingAndOtherLines() {
        #expect(TwitchIRC.parse("PING :tmi.twitch.tv") == .ping(":tmi.twitch.tv"))
        #expect(TwitchIRC.parse(":tmi.twitch.tv 001 justinfan1 :Welcome") == .other)
        #expect(TwitchIRC.parse("garbage") == .other)
        #expect(TwitchIRC.parse("@color=bogus :a!a@a PRIVMSG #c :x").messageColor == nil)   // invalid colour ignored
    }

    @Test func twitchChannelNamesAreSanitised() {
        #expect(TwitchIRC.channel("@Licofis") == "licofis")
        #expect(TwitchIRC.channel(" #licofis ") == "licofis")
        #expect(TwitchIRC.channel("bad name") == nil)
        #expect(TwitchIRC.channel("x\r\nJOIN #evil") == nil)        // no IRC injection
        #expect(TwitchIRC.channel(String(repeating: "a", count: 26)) == nil)
    }

    @Test func youtubeVideoLinks() {
        #expect(YouTubeAPI.videoID(from: "dQw4w9WgXcQ") == "dQw4w9WgXcQ")
        #expect(YouTubeAPI.videoID(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1") == "dQw4w9WgXcQ")
        #expect(YouTubeAPI.videoID(from: "https://youtu.be/dQw4w9WgXcQ") == "dQw4w9WgXcQ")
        #expect(YouTubeAPI.videoID(from: "https://www.youtube.com/live/dQw4w9WgXcQ?si=x") == "dQw4w9WgXcQ")
        #expect(YouTubeAPI.videoID(from: "https://evil.example.com/watch?v=dQw4w9WgXcQ") == nil)
        #expect(YouTubeAPI.videoID(from: "not a link") == nil)
    }

    @Test func youtubeMessagesDecode() throws {
        let json = """
        {"nextPageToken":"p2","pollingIntervalMillis":4000,"items":[
          {"id":"m1","snippet":{"displayMessage":"first!","publishedAt":"2026-12-08T10:00:00Z"},
           "authorDetails":{"displayName":"Ana","isChatOwner":false,"isChatModerator":true}},
          {"id":"m2","snippet":{"publishedAt":"2026-12-08T10:00:01Z"},"authorDetails":{"displayName":"Sys"}}]}
        """
        let page = try YouTubeAPI.decoder().decode(YouTubeAPI.MessageList.self, from: Data(json.utf8))
        let messages = YouTubeAPI.messages(from: page)
        #expect(page.pollingIntervalMillis == 4_000)
        #expect(messages.count == 1)                      // entries without text are skipped
        #expect(messages.first?.author == "Ana")
        #expect(messages.first?.isModerator == true)
        #expect(messages.first?.platform == .youtube)
    }

    @Test func chatLogDeduplicatesAndCaps() {
        var log = ChatLog()
        let one = ChatMessage(id: "1", platform: .twitch, author: "a", text: "x")
        log.append([one, one])
        #expect(log.messages.count == 1)
        log.append((0 ..< ChatLog.capacity + 50).map { ChatMessage(id: "n\($0)", platform: .youtube, author: "b", text: "y") })
        #expect(log.messages.count == ChatLog.capacity)
        #expect(log.messages.last?.id == "YouTube:n\(ChatLog.capacity + 49)")
    }

    @Test func youtubeHandlesNormalise() {
        #expect(LiveChat.normalizedHandle("samikpro") == "@samikpro")
        #expect(LiveChat.normalizedHandle("@samikpro") == "@samikpro")
        #expect(LiveChat.normalizedHandle("https://www.youtube.com/@samikpro") == "@samikpro")
        #expect(LiveChat.normalizedHandle("  ") == "")
    }
}

private extension TwitchIRC.Line {
    var messageColor: String? {
        if case let .message(message) = self { message.color } else { nil }
    }
}

struct StudioUXTests {
    @Test func screenCropMapsBothWays() throws {
        let crop = ScreenCrop(rect: NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 0.5))
        #expect(crop.toCropped(NormalizedPoint(x: 0.75, y: 0.25)) == NormalizedPoint(x: 0.5, y: 0.5))
        #expect(crop.toCropped(NormalizedPoint(x: 0.25, y: 0.25)) == nil)                  // outside the crop
        #expect(crop.toFull(NormalizedPoint(x: 0.5, y: 0.5)) == NormalizedPoint(x: 0.75, y: 0.25))
        let zoom = crop.toFull(NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        #expect(zoom == NormalizedRect(x: 0.625, y: 0.125, width: 0.25, height: 0.25))
        let tiny = ScreenCrop.clamped(NormalizedRect(x: 0.99, y: 0.99, width: 0.01, height: 0.01))
        #expect(abs(tiny.width - ScreenCrop.minimumSize) < 1e-9)                         // grown to the minimum…
        #expect(tiny.x + tiny.width <= 1 + 1e-9)                                          // …and kept on screen
    }

    @Test func cameraBubbleDragsAndStaysInFrame() throws {
        var scene = StudioScene.screenWithCamera
        let bubble = try #require(scene.movableLayer(at: CGPoint(x: 0.85, y: 0.85)))
        #expect(scene.movableLayer(at: CGPoint(x: 0.2, y: 0.2)) == nil)                     // the full-frame screen is not movable
        scene.move(bubble, to: CGPoint(x: 0.05, y: 0.1))
        #expect(scene.layers.last?.destination == NormalizedRect(x: 0.05, y: 0.1, width: 0.22, height: 0.22))
        scene.move(bubble, to: CGPoint(x: 5, y: -3))
        let d = try #require(scene.layers.last?.destination)
        #expect(abs(d.x + d.width - 1) < 1e-9 && d.y == 0)
    }

    @Test func outdatedSavedScenesFallBackToBuiltIn() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "scenes.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(StudioScene.builtIn).write(to: url)      // v1 format: a bare array
        #expect(SceneStore(url: url).load() == StudioScene.builtIn)
    }

    @Test func sideBySideUsesTightMargins() {
        let layers = StudioScene.sideBySide.layers
        #expect(layers[1].destination.x <= 0.01 + 1e-9)
        #expect(layers[2].destination.x - (layers[1].destination.x + layers[1].destination.width) <= 0.011)
    }

    @Test func picturesAreDownscaledForTheBeRightBackScreen() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4_000, height: 3_000))
        let big = renderer.jpegData(withCompressionQuality: 0.9) { context in
            UIColor.orange.setFill(); context.fill(CGRect(x: 0, y: 0, width: 4_000, height: 3_000))
        }
        let small = try #require(ImageResizer.jpeg(from: big, maxPixelSize: 1_920))
        let image = try #require(UIImage(data: small))
        #expect(max(image.size.width * image.scale, image.size.height * image.scale) <= 1_920)
        #expect(ImageResizer.jpeg(from: Data("not an image".utf8), maxPixelSize: 100) == nil)
    }

    @Test func resourceMonitorReportsRealNumbers() {
        let sample = ResourceMonitor.sample()
        #expect(sample.memoryMB > 1)
        #expect(sample.cpuPercent >= 0)
    }
}

struct BubbleEditingTests {
    private let bubble = NormalizedRect(x: 0.7, y: 0.7, width: 0.2, height: 0.2)

    @Test func cornerResizeKeepsOppositeCornerFixed() {
        let bigger = Corner.topLeft.resize(bubble, dx: -0.1, dy: -0.1, minimum: 0.08)
        #expect(abs(bigger.width - 0.3) < 1e-9 && abs(bigger.x + bigger.width - 0.9) < 1e-9)   // bottom-right fixed
        let tiny = Corner.bottomRight.resize(bubble, dx: -0.5, dy: -0.5, minimum: 0.08)
        #expect(abs(tiny.width - 0.08) < 1e-9 && abs(tiny.x - 0.7) < 1e-9)                                  // never smaller than 8 %
        let huge = Corner.bottomRight.resize(bubble, dx: 1, dy: 1, minimum: 0.08)
        #expect(huge.x + huge.width <= 1 + 1e-9)                                                 // never off-frame
    }

    @Test func cropPanFollowsTheFinger() {
        let crop = NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let moved = CropEditing.pan(crop, dx: 0.2, dy: 0)          // finger right → image right → crop left
        #expect(abs(moved.x - 0.15) < 1e-9)
        #expect(CropEditing.pan(crop, dx: -5, dy: 0).x == 0.5)      // stays inside the camera image
    }

    @Test func pinchZoomsAroundTheCentre() {
        let zoomed = CropEditing.zoom(.unit, by: 2)
        #expect(zoomed == NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        #expect(CropEditing.zoom(zoomed, by: 0.1) == .unit)                            // can't zoom out past the full image
        #expect(abs(CropEditing.zoom(.unit, by: 100).width - CropEditing.minimumCrop) < 1e-9)
    }

    @Test func sceneLayerUpdateIsScopedToOneLayer() throws {
        var scene = StudioScene.screenWithCamera
        let bubbleID = try #require(scene.layers.last?.id)
        scene.update(bubbleID) { $0.crop = NormalizedRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5) }
        #expect(scene.layers.last?.crop.width == 0.5)
        #expect(scene.layers[1].crop == .unit)                     // the screen layer is untouched
    }
}
