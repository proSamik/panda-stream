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

    @Test func streamBitrateFollowsThePlatform() {
        #expect(StreamBitrate.recommended(for: .twitch) == .mbps6)
        #expect(StreamBitrate.recommended(for: .youtube) == .mbps10)
        #expect(StreamBitrate.recommended(for: .custom) == .mbps10)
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

    /// A reconnect lists the Mac's devices again; that must never change the camera on screen.
    @Test func reconnectKeepsTheCameraOnScreen() {
        #expect(SourceChoices.camera(keeping: nil, devices: devices) == .iPad(id: nil))   // iPad camera stays
        #expect(SourceChoices.camera(keeping: .iPad(id: "front"), devices: devices) == .iPad(id: "front"))
        #expect(SourceChoices.camera(keeping: .mac(id: "dji"), devices: devices) == .mac(id: "dji"))
        #expect(SourceChoices.camera(keeping: .off, devices: devices) == .off)
        #expect(SourceChoices.camera(keeping: .mac(id: "unplugged"), devices: devices) == .mac(id: "facetime"))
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

struct YouTubeIngestTests {
    private let clientID = "123-abc.apps.googleusercontent.com"

    @Test func googleClientIDMustBeAnIOSClient() {
        #expect(GoogleOAuth(clientID: nil) == nil)
        #expect(GoogleOAuth(clientID: "") == nil)
        #expect(GoogleOAuth(clientID: "$(STUDIODESK_GOOGLE_CLIENT_ID)") == nil)
        #expect(GoogleOAuth(clientID: ".apps.googleusercontent.com") == nil)
        let oauth = GoogleOAuth(clientID: " \(clientID) ")
        #expect(oauth?.callbackScheme == "com.googleusercontent.apps.123-abc")
        #expect(oauth?.redirectURI == "com.googleusercontent.apps.123-abc:/oauth2redirect")
    }

    @Test func authorizationRequestUsesPKCEAndYouTubeScope() throws {
        let request = try #require(GoogleOAuth(clientID: clientID)).authorizationRequest()
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        #expect(value("scope") == "https://www.googleapis.com/auth/youtube")
        #expect(value("prompt") == "select_account consent")
        #expect(value("code_challenge_method") == "S256")
        #expect(value("code_challenge") == GoogleOAuth.challenge(for: request.verifier))
        #expect(value("state") == request.state)
        #expect(request.verifier.count >= 43)                        // RFC 7636 minimum
        #expect(!request.url.absoluteString.contains("secret"))
    }

    @Test func pkceChallengeMatchesRFC7636Example() {
        #expect(GoogleOAuth.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
                == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func redirectMustCarryOurState() throws {
        let ok = URL(string: "com.googleusercontent.apps.123-abc:/oauth2redirect?state=s1&code=c1")!
        #expect(try GoogleOAuth.code(from: ok, expectedState: "s1") == "c1")
        #expect(throws: GoogleOAuth.Failure.stateMismatch) { try GoogleOAuth.code(from: ok, expectedState: "other") }
        let denied = URL(string: "com.googleusercontent.apps.123-abc:/oauth2redirect?state=s1&error=access_denied")!
        #expect(throws: GoogleOAuth.Failure.denied("access_denied")) { try GoogleOAuth.code(from: denied, expectedState: "s1") }
    }

    private func list(_ json: String) throws -> IngestStatus.StreamList {
        try JSONDecoder().decode(IngestStatus.StreamList.self, from: Data(json.utf8))
    }

    @Test func statusComesFromTheStreamWithOurKey() throws {
        let streams = try list("""
        {"items":[
          {"cdn":{"ingestionInfo":{"streamName":"other-key"}},"status":{"streamStatus":"active","healthStatus":{"status":"good"}}},
          {"cdn":{"ingestionInfo":{"streamName":"my-key"}},"status":{"streamStatus":"active","healthStatus":{"status":"bad"}}}
        ]}
        """)
        #expect(IngestStatus.from(streams, streamKey: "my-key") == .receiving(.bad))
        #expect(IngestStatus.from(streams, streamKey: "other-key") == .receiving(.good))
        #expect(IngestStatus.from(streams, streamKey: "missing") == .otherAccount)
    }

    @Test func inactiveStreamIsNotLive() throws {
        let ready = try list(#"{"items":[{"cdn":{"ingestionInfo":{"streamName":"k"}},"status":{"streamStatus":"ready"}}]}"#)
        #expect(IngestStatus.from(ready, streamKey: "k") == .waiting)
        let noHealth = try list(#"{"items":[{"cdn":{"ingestionInfo":{"streamName":"k"}},"status":{"streamStatus":"active"}}]}"#)
        #expect(IngestStatus.from(noHealth, streamKey: "k") == .receiving(.noData))
        #expect(IngestStatus.from(try list("{}"), streamKey: "k") == .otherAccount)
    }

    @Test func chatRetriesNetworkErrorsOnly() {
        #expect(YouTubeAPI.isTransient(URLError(.timedOut)))
        #expect(YouTubeAPI.isTransient(URLError(.networkConnectionLost)))
        #expect(!YouTubeAPI.isTransient(URLError(.badServerResponse)))
        #expect(!YouTubeAPI.isTransient(URLError(.userAuthenticationRequired)))
    }

    @MainActor @Test func accountIsHiddenWithoutClientIDAndSignsOutCleanly() throws {
        let store = InMemorySecureStore()
        #expect(!YouTubeAccount(keychain: store, clientID: nil).isAvailable)
        try store.set(Data("refresh".utf8), for: "google-refresh-token")
        let account = YouTubeAccount(keychain: store, clientID: clientID)
        #expect(account.isAvailable && account.isSignedIn)
        #expect(!account.canManageEvents)                            // read-only sign-in from before
        account.signOut()
        #expect(!account.isSignedIn)
        #expect(try store.data(for: "google-refresh-token") == nil)
    }

    @Test func clientSecretIsOptionalAndOnlySentWhenSet() {
        #expect(GoogleOAuth(clientID: "bad id.apps.googleusercontent.com") == nil)
        let plain = GoogleOAuth(clientID: clientID, clientSecret: "  ")
        #expect(plain?.clientSecret == nil)
        #expect(plain?.withSecret(["a": "1"]) == ["a": "1"])
        let withSecret = GoogleOAuth(clientID: clientID, clientSecret: " s3 ")
        #expect(withSecret?.withSecret(["a": "1"]) == ["a": "1", "client_secret": "s3"])
        #expect(withSecret?.authorizationRequest().url.absoluteString.contains("s3") == false)
    }

    @MainActor @Test func ownClientIsSavedInTheKeychainAndWinsOverTheBuildDefault() throws {
        let store = InMemorySecureStore()
        let account = YouTubeAccount(keychain: store, clientID: nil)
        #expect(!account.isAvailable && !account.hasOwnClient)
        #expect(throws: YouTubeAccount.ClientError.self) { try account.setClient(id: "nope", secret: "") }
        try account.setClient(id: " 999-own.apps.googleusercontent.com ", secret: "sec")
        #expect(account.isAvailable && account.hasOwnClient)
        #expect(account.oauth?.callbackScheme == "com.googleusercontent.apps.999-own")
        let reopened = YouTubeAccount(keychain: store, clientID: clientID)
        #expect(reopened.clientID == "999-own.apps.googleusercontent.com" && reopened.clientSecret == "sec")

        try store.set(Data("refresh".utf8), for: "google-refresh-token")
        let signedIn = YouTubeAccount(keychain: store, clientID: nil)
        #expect(signedIn.isSignedIn)
        try signedIn.setClient(id: "999-own.apps.googleusercontent.com", secret: "")   // same client: stays signed in
        #expect(signedIn.isSignedIn && signedIn.clientSecret.isEmpty)
        try signedIn.setClient(id: "777-other.apps.googleusercontent.com", secret: "")  // another client: signs out
        #expect(!signedIn.isSignedIn)
        signedIn.removeClient()
        #expect(!signedIn.isAvailable)
        #expect(try store.data(for: YouTubeAccount.clientIDAccount) == nil)
    }

    @MainActor @Test func managingNeedsTheYouTubeScope() throws {
        #expect(GoogleOAuth.allowsManaging("https://www.googleapis.com/auth/youtube"))
        #expect(GoogleOAuth.allowsManaging("openid https://www.googleapis.com/auth/youtube.force-ssl"))
        #expect(!GoogleOAuth.allowsManaging("https://www.googleapis.com/auth/youtube.readonly"))
        #expect(!GoogleOAuth.allowsManaging(nil))
        let store = InMemorySecureStore()
        try store.set(Data("refresh".utf8), for: "google-refresh-token")
        try store.set(Data("https://www.googleapis.com/auth/youtube".utf8), for: "google-granted-scope")
        let account = YouTubeAccount(keychain: store, clientID: clientID)
        #expect(account.canManageEvents)
        account.signOut()
        #expect(!account.canManageEvents)
        #expect(try store.data(for: "google-granted-scope") == nil)
    }

    @Test func eventsFindTheStreamOwningOurKey() throws {
        let streams = try JSONDecoder().decode(YouTubeEvents.StreamList.self, from: Data("""
        {"items":[{"id":"s1","snippet":{"title":"Default stream key"},"cdn":{"ingestionInfo":{"streamName":"aaaa"}}},
                  {"id":"s2","snippet":{"title":"new ipad"},"cdn":{"ingestionInfo":{"streamName":"bbbb"}}}]}
        """.utf8))
        #expect(YouTubeEvents.stream(in: streams, key: "bbbb") == .init(id: "s2", title: "new ipad"))
        #expect(YouTubeEvents.stream(in: streams, key: "cccc") == nil)
    }

    @Test func eventsReuseOnlyAWaitingEventOnOurStream() throws {
        let list = try JSONDecoder().decode(YouTubeEvents.BroadcastList.self, from: Data("""
        {"items":[
          {"id":"done","status":{"lifeCycleStatus":"complete"},"contentDetails":{"boundStreamId":"s2"}},
          {"id":"other","status":{"lifeCycleStatus":"ready"},"contentDetails":{"boundStreamId":"s1"}},
          {"id":"mine","snippet":{"title":"Studio event","liveChatId":"chat1"},
           "status":{"lifeCycleStatus":"ready","privacyStatus":"private"},"contentDetails":{"boundStreamId":"s2"}}
        ]}
        """.utf8))
        let event = try #require(YouTubeEvents.reusable(in: list, streamID: "s2")?.event)
        #expect(event == YouTubeEvent(id: "mine", title: "Studio event", privacy: .private, liveChatID: "chat1"))
        #expect(event.url.absoluteString == "https://youtube.com/live/mine")
        #expect(YouTubeEvents.reusable(in: list, streamID: "s3")?.id == nil)
    }

    @Test func newEventsStartAndStopWithTheVideo() throws {
        let data = try YouTubeEvents.insertBody(YouTubeEventSettings(title: "  ", privacy: .public), now: Date(timeIntervalSince1970: 0))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        #expect(json["snippet"]?["title"] as? String == "Panda Stream Live")      // blank title falls back
        #expect(json["snippet"]?["scheduledStartTime"] as? String == "1970-01-01T00:00:00Z")
        #expect(json["status"]?["privacyStatus"] as? String == "public")
        #expect(json["contentDetails"]?["enableAutoStart"] as? Bool == true)
        #expect(json["contentDetails"]?["enableAutoStop"] as? Bool == true)
        #expect(YouTubeEventSettings().privacy == .unlisted)
        let long = try YouTubeEvents.insertBody(YouTubeEventSettings(title: String(repeating: "x", count: 150)), now: .now)
        let longJSON = try #require(try JSONSerialization.jsonObject(with: long) as? [String: [String: Any]])
        #expect((longJSON["snippet"]?["title"] as? String)?.count == 100)       // YouTube's limit
    }

    @Test func endingAnEventCompletesIt() {
        #expect(YouTubeEvents.endQuery(id: "abc") == ["broadcastStatus": "complete", "id": "abc", "part": "id,status"])
    }
}

struct AgentMCPTests {
    private func router(_ calls: AgentCallLog = AgentCallLog()) -> MCPRouter {
        MCPRouter(name: "studiodesk", title: "StudioDesk", version: "1", instructions: "hi",
                  tools: StudioAgent.tools, token: "secret",
                  call: { name, args in await calls.add(name, args); return .text("ran \(name)") })
    }

    private func post(_ body: String, auth: String? = "Bearer secret", origin: String? = nil, path: String = "/mcp") -> HTTPRequest {
        var headers = ["content-type": "application/json"]
        headers["authorization"] = auth
        headers["origin"] = origin
        return HTTPRequest(method: "POST", path: path, headers: headers, body: Data(body.utf8))
    }

    private func json(_ response: HTTPResponse) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: response.body) as? [String: Any])
    }

    @Test func refusesWrongTokenBrowsersAndOtherPaths() async {
        let r = router()
        let body = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
        #expect(await r.handle(post(body, auth: nil)).status == 401)
        #expect(await r.handle(post(body, auth: "Bearer nope!!")).status == 401)
        #expect(await r.handle(post(body, origin: "https://evil.example")).status == 403)
        #expect(await r.handle(post(body, path: "/other")).status == 404)
        #expect(await r.handle(post(body)).status == 200)
        #expect(!MCPRouter.isAuthorized("Bearer ", token: ""))
    }

    @Test func initializeEchoesVersionAndListsTools() async throws {
        let r = router()
        let initReply = try json(await r.handle(post(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"claude-code"}}}"#)))
        let result = try #require(initReply["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2025-11-25")
        #expect(await r.handle(post(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)).status == 202)
        let list = try json(await r.handle(post(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)))
        let tools = try #require((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.count == StudioAgent.tools.count)
        #expect(tools.allSatisfy { ($0["inputSchema"] as? [String: Any])?["type"] as? String == "object" })
    }

    @Test func toolCallsReachTheAppAndUnknownToolsFail() async throws {
        let calls = AgentCallLog()
        let r = router(calls)
        let reply = try json(await r.handle(post(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"switch_scene","arguments":{"id":"camera"}}}"#)))
        let content = try #require((reply["result"] as? [String: Any])?["content"] as? [[String: Any]])
        #expect(content.first?["text"] as? String == "ran switch_scene")
        #expect(await calls.names == ["switch_scene"])
        let unknown = try json(await r.handle(post(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"rm_rf"}}"#)))
        #expect((unknown["error"] as? [String: Any])?["code"] as? Int == -32602)
    }

    @Test func parsesRequestsOnlyWhenTheBodyIsComplete() {
        let head = "POST /mcp HTTP/1.1\r\nContent-Length: 4\r\nAuthorization: Bearer x\r\n\r\n"
        #expect(HTTPServer.parse(Data((head + "ab").utf8)) == nil)
        let request = HTTPServer.parse(Data((head + "abcd").utf8))
        #expect(request?.path == "/mcp")
        #expect(request?.headers["authorization"] == "Bearer x")
        #expect(request?.body == Data("abcd".utf8))
    }
}

actor AgentCallLog {
    private(set) var names: [String] = []
    func add(_ name: String, _ arguments: Data) { names.append(name) }
}

