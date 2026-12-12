//
//  StudioModel.swift
//  StudioDesk
//
//  The iPad command center. Every input merges here — Mac screen, camera, audio,
//  static layers — and one program goes out over RTMPS. Owns the 30 fps render
//  loop, scene switching, auto-zoom, Mac control and Go Live.
//

import AVFoundation
import MetalKit
import Observation
import os
import StudioClock
import StudioProtocol
import StudioSecurity
import StudioTransport
import UIKit

@MainActor
@Observable
final class StudioModel {
    // MARK: Scenes
    private(set) var scenes: [StudioScene]
    private(set) var programSceneID: String
    var crossfades = true
    private var transition: (from: StudioScene, start: CFTimeInterval)?
    static let crossfadeDuration: CFTimeInterval = 0.3

    // MARK: Mac
    private(set) var macs: [DiscoveredMac] = []
    private(set) var macState: ReceiverState?
    private(set) var macName: String?
    private(set) var macSources = SourceList()
    /// What the Mac is capturing; `nil` = the Mac's main display (its default).
    private(set) var selectedSource: SourceSelection?
    private(set) var senderState: SenderState = .idle
    private(set) var roundTripMillis: Double?
    private(set) var macFPS = 0
    private(set) var macLossPercent = 0.0
    private(set) var isMacPrivate = false
    var quality: QualityPreset = .sharp1440p60
    var zoom = ZoomSettings() {
        didSet {
            animator.settings = zoom
            Self.zoomPreference.save(zoom)
        }
    }
    private static let zoomPreference = StoredPreference<ZoomSettings>(key: "zoomSettings.v2")

    /// Part of the Mac screen that is streamed (full screen by default).
    /// Values are clamped where they are produced (the editor, loading) — never inside didSet,
    /// which with @Observable would re-enter the setter forever.
    var screenCrop = ScreenCrop() {
        didSet {
            Self.cropPreference.save(screenCrop)
            animator.reset()
        }
    }
    private static let cropPreference = StoredPreference<ScreenCrop>(key: "screenCrop.v1")

    // MARK: Camera & microphone choice (Mac or iPad)
    /// `nil` until the Mac's devices are known: then the MacBook camera becomes the default.
    private(set) var cameraChoice: DeviceChoice?
    private(set) var micChoice: DeviceChoice = .iPad(id: nil)
    /// Mac system audio is streamed by default; turning it off stops capture on the Mac.
    var macSystemAudio = true {
        didSet {
            Self.systemAudioPreference.save(macSystemAudio)
            mac?.session.send(.setSystemAudio(macSystemAudio))
            applyAudioSettings()
        }
    }
    private(set) var macDevices = DeviceList()
    private(set) var iPadCameraName: String?
    private(set) var iPadCameraState: SourceState = .unavailable("Starting…")
    private var iPadCameraFPS = 0
    private var macCameraFPS = 0
    private static let cameraPreference = StoredPreference<DeviceChoice>(key: "cameraChoice.v1")
    private static let micPreference = StoredPreference<DeviceChoice>(key: "micChoice.v1")
    private static let systemAudioPreference = StoredPreference<Bool>(key: "macSystemAudio.v1")

    // MARK: Audio
    var micGain: Float = 1 { didSet { applyAudioSettings() } }
    var macGain: Float = 1 { didSet { applyAudioSettings() } }
    var micMuted = false { didSet { applyAudioSettings() } }
    var macMuted = false { didSet { applyAudioSettings() } }
    var syncOffsetMillis = 0.0 { didSet { audio.setSyncOffset(millis: syncOffsetMillis) } }
    private(set) var levels = AudioMixer.Levels()
    /// Level of whichever microphone is chosen.
    var micLevel: Float { micChoice.isMac ? levels.macMic : levels.iPadMic }

    // MARK: Output
    var destination = StreamDestination() {
        didSet {
            refreshKeyState()
            Self.destinationPreference.save(destination)
        }
    }
    private static let destinationPreference = StoredPreference<StreamDestination>(key: "streamDestination.v1")
    /// Video bitrate chosen per platform (raw value by platform); unset means the platform's recommendation.
    private var streamBitrates: [String: Int] = [:] {
        didSet { Self.bitratePreference.save(streamBitrates) }
    }
    private static let bitratePreference = StoredPreference<[String: Int]>(key: "streamBitrate.v1")
    /// Video bitrate of the stream for the current platform; used from the next Go Live.
    var streamBitrate: StreamBitrate {
        get {
            streamBitrates[destination.platform.rawValue].flatMap(StreamBitrate.init(rawValue:))
                ?? .recommended(for: destination.platform)
        }
        set { streamBitrates[destination.platform.rawValue] = newValue.rawValue }
    }
    private(set) var hasStreamKey = false
    private(set) var publishState: Publisher.State = .idle
    private(set) var liveSince: Date?
    private(set) var publishStats = Publisher.Stats()
    private(set) var thermalState = ProcessInfo.processInfo.thermalState
    /// This app's memory footprint and CPU, refreshed every second (Settings ▸ Diagnostics).
    private(set) var resources = ResourceMonitor.Sample(memoryMB: 0, cpuPercent: 0)
    private(set) var banner: String?
    /// Optional Google sign-in: creates the YouTube live event, confirms YouTube receives the
    /// stream and reads its chat.
    let youtubeAccount: YouTubeAccount
    /// What YouTube reports while live; nil when not streaming to YouTube or not signed in.
    private(set) var youtubeIngest: IngestStatus?
    /// The YouTube event viewers watch (link, chat) — created or reused on Go Live.
    private(set) var youtubeEvent: YouTubeEvent?
    /// Set while the event is being prepared, or with the reason it couldn't be.
    private(set) var youtubeEventProblem: String?
    private(set) var isPreparingYouTubeEvent = false
    /// Title and visibility of events StudioDesk creates.
    var youtubeEventSettings = YouTubeEventSettings() {
        didSet { Self.youtubeEventPreference.save(youtubeEventSettings) }
    }
    private static let youtubeEventPreference = StoredPreference<YouTubeEventSettings>(key: "youtubeEvent.v1")
    private var goLiveTask: Task<Void, Never>?

    // MARK: Live chat (streamer only, never in the program)
    let chat: LiveChat
    var showsChat = false

    // MARK: Plumbing
    /// Raw inputs (left column) and the merged program (right column).
    let macView: MetalLayerView
    let cameraView: MetalLayerView
    let programView: MetalLayerView
    private let compositor: Compositor?
    private let camera: CameraSource
    private let audio = AudioMixer()
    private let publisher = Publisher()
    private let browser = MacBrowser()
    private let keys: StreamKeyStore
    private var ingestMonitor: YouTubeIngestMonitor?
    private let identity: DeviceIdentity?
    private let trust: TrustStore
    private let isUITesting: Bool
    private var mac: MacScreenSource?
    private var animator = ZoomAnimator()
    private var cursorTexture: MTLTexture?
    private var cursorImage: CursorImage?
    /// The user chose Disconnect: don't silently reconnect until they pick a Mac again.
    private var userDisconnected = false
    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    /// Agent (MCP) requests for a picture of the next program frame.
    private var snapshotWaiters: [UUID: (width: Int, done: CheckedContinuation<Data?, Never>)] = [:]
    /// MCP endpoint for AI agents; created in `start()`, off until enabled in Settings.
    private(set) var agent: StudioAgent?
    private var statsTimer: Timer?
    private var lastMacName: String? {
        get { UserDefaults.standard.string(forKey: "lastMacName") }
        set { UserDefaults.standard.set(newValue, forKey: "lastMacName") }
    }

    var programScene: StudioScene { scene(programSceneID) }
    var isLive: Bool { publishState != .idle }
    /// From tapping Go Live until End — includes preparing the YouTube event and connecting.
    var isOnAir: Bool { liveSince != nil || isLive }

    var isPairing: Bool {
        if case .pairing = macState { true } else { false }
    }

    /// What a monitor showing the Mac layer should say while there is no Mac picture.
    var macPlaceholder: String? {
        guard macFPS == 0 else { return nil }
        switch macState {
        case .none, .disconnected:
            return macs.isEmpty ? "Looking for your Mac… Open Panda Stream Sender on the same Wi-Fi."
                                : "Tap the Mac button to connect to \(macs[0].name)."
        case .connecting:
            return "Connecting to the Mac…"
        case .pairing:
            return "Check the pairing code on both screens."
        case .connected:
            return senderState == .permissionMissing
                ? "On the Mac, allow Screen Recording for Panda Stream Sender, then reopen it."
                : "Waiting for the Mac’s screen…"
        }
    }

    // MARK: Chosen camera status (for the monitor and health chip)

    var cameraName: String? {
        switch cameraChoice {
        case let .mac(id): macDevices.cameras.first { $0.id == id }?.name ?? "Mac camera"
        case .iPad, .none: iPadCameraName
        case .off: "Camera off"
        }
    }

    var cameraState: SourceState {
        switch cameraChoice {
        case .mac: macCameraFPS > 0 ? .live : macName == nil ? .unavailable("Waiting for the Mac…") : .waiting
        case .iPad, .none: iPadCameraState
        case .off: .unavailable("Camera off — tap to choose one")
        }
    }

    var cameraFPS: Int { cameraChoice?.isMac == true ? macCameraFPS : iPadCameraFPS }

    /// What the camera monitor should say while there is no camera picture.
    var cameraPlaceholder: String? {
        switch cameraState {
        case .live: nil
        case .waiting: "Starting \(cameraName ?? "the camera")…"
        case let .unavailable(reason): reason
        }
    }

    func showsMac(_ scene: StudioScene) -> Bool { scene.layers.contains { $0.source == .mac } }

    init(isUITesting: Bool = ProcessInfo.processInfo.arguments.contains("-UITesting")) {
        self.isUITesting = isUITesting
        let store: any SecureStore = isUITesting
            ? InMemorySecureStore()
            : KeychainStore(service: (Bundle.main.bundleIdentifier ?? "StudioDesk") + ".security")
        keys = isUITesting ? StreamKeyStore(store: InMemorySecureStore()) : .standard()
        trust = TrustStore(store: store)
        chat = LiveChat(keychain: isUITesting ? InMemorySecureStore()
                                              : KeychainStore(service: (Bundle.main.bundleIdentifier ?? "StudioDesk") + ".chat"))
        youtubeAccount = YouTubeAccount(
            keychain: isUITesting ? InMemorySecureStore()
                                  : KeychainStore(service: (Bundle.main.bundleIdentifier ?? "StudioDesk") + ".google"),
            clientID: isUITesting ? nil : Bundle.main.infoDictionary?["StudioDeskGoogleClientID"] as? String)
        identity = try? DeviceIdentity.loadOrCreate(in: store)
        scenes = isUITesting ? StudioScene.builtIn : SceneStore.standard.load()
        programSceneID = StudioScene.screenWithCamera.id
        compositor = Compositor()
        camera = CameraSource()
        macView = MetalLayerView(device: compositor?.device, drawableSize: CGSize(width: 960, height: 540))
        cameraView = MetalLayerView(device: compositor?.device, drawableSize: CGSize(width: 960, height: 540))
        programView = MetalLayerView(device: compositor?.device)
        destination = Self.destinationPreference.load() ?? destination
        streamBitrates = Self.bitratePreference.load() ?? [:]
        youtubeEventSettings = Self.youtubeEventPreference.load() ?? youtubeEventSettings
        if !isUITesting { seedLocalStreamKey() }
        refreshKeyState()
        zoom = Self.zoomPreference.load() ?? zoom
        if let saved = Self.cropPreference.load() { screenCrop = ScreenCrop(rect: ScreenCrop.clamped(saved.rect)) }
        cameraChoice = Self.cameraPreference.load()
        micChoice = Self.micPreference.load() ?? micChoice
        macSystemAudio = Self.systemAudioPreference.load() ?? true
        wireUp()
    }

    // MARK: - Lifecycle

    func start() {
        startRenderLoop()
        if agent == nil {
            agent = StudioAgent(model: self, keychain: isUITesting
                ? InMemorySecureStore()
                : KeychainStore(service: (Bundle.main.bundleIdentifier ?? "StudioDesk") + ".agent"))
        }
        guard !isUITesting else {
            iPadCameraState = .unavailable("Camera disabled in UI tests")
            return
        }
        browser.start()
        try? audio.start()
        applyCamera()
        applyMicrophone()
    }

    // MARK: - Scenes

    /// One tap on a scene button = cut (or a 300 ms crossfade) to that scene on Program.
    func cut(to id: String) {
        guard id != programSceneID, scenes.contains(where: { $0.id == id }) else { return }
        if crossfades { transition = (programScene, CACurrentMediaTime()) }
        programSceneID = id
    }

    func resetScenes() {
        scenes = StudioScene.builtIn
        saveScenes()
    }

    func saveScenes() {
        guard !isUITesting else { return }
        try? SceneStore.standard.save(scenes)
    }

    // MARK: Dragging layers on the Stream Preview

    func movableLayer(at point: CGPoint) -> Layer.ID? { programScene.movableLayer(at: point) }

    func layer(_ id: Layer.ID) -> Layer? {
        programScene.layers.first { $0.id == id }
    }

    func layerDestination(_ id: Layer.ID) -> NormalizedRect? { layer(id)?.destination }

    /// Live while dragging; `saveScenes()` when the drag ends.
    func moveLayer(_ id: Layer.ID, to origin: CGPoint) {
        guard let index = scenes.firstIndex(where: { $0.id == programSceneID }) else { return }
        scenes[index].move(id, to: origin)
    }

    /// Resize (corner handles) or crop (pan / pinch) a layer of the scene on air, live.
    func updateLayer(_ id: Layer.ID, _ change: (inout Layer) -> Void) {
        guard let index = scenes.firstIndex(where: { $0.id == programSceneID }) else { return }
        scenes[index].update(id, change)
    }

    // MARK: Custom Be Right Back image

    var beRightBackImage: String? { beRightBackContent?.imageFile }

    /// Stores the picture (downscaled to 1920 px, JPEG) and shows it on the Be Right Back scene.
    func setBeRightBackImage(_ data: Data) throws {
        guard let jpeg = ImageResizer.jpeg(from: data, maxPixelSize: 1_920) else { throw StudioError.unreadableImage }
        let store = SceneStore.standard
        try FileManager.default.createDirectory(at: store.imagesDirectory, withIntermediateDirectories: true)
        let name = "brb-\(UUID().uuidString).jpg"
        try jpeg.write(to: store.imagesDirectory.appending(path: name), options: .atomic)
        replaceBeRightBackImage(with: name)
    }

    func removeBeRightBackImage() { replaceBeRightBackImage(with: nil) }

    private var beRightBackContent: StaticContent? {
        guard let scene = scenes.first(where: { $0.id == StudioScene.beRightBack.id }),
              case let .content(content) = scene.layers.first?.source else { return nil }
        return content
    }

    private func replaceBeRightBackImage(with name: String?) {
        guard let sceneIndex = scenes.firstIndex(where: { $0.id == StudioScene.beRightBack.id }),
              case var .content(content) = scenes[sceneIndex].layers.first?.source else { return }
        if let old = content.imageFile {   // the previous picture is no longer needed
            try? FileManager.default.removeItem(at: SceneStore.standard.imagesDirectory.appending(path: old))
        }
        content.imageFile = name
        scenes[sceneIndex].layers[0].source = .content(content)
        saveScenes()
    }

    private func scene(_ id: String) -> StudioScene {
        scenes.first { $0.id == id } ?? scenes.first ?? .screenOnly
    }

    // MARK: - Mac

    func connect(to discovered: DiscoveredMac) {
        guard let identity else { return showBanner("Keychain unavailable.") }
        userDisconnected = false
        mac?.stop()
        animator.reset()
        lastMacName = discovered.name
        let source = MacScreenSource(mac: discovered, identity: identity, trust: trust, deviceName: UIDevice.current.name,
                                     callbacks: .init(
                                         state: onMain { $0.macStateChanged($1) },
                                         message: onMain { $0.handle($1) },
                                         audio: { [audio] kind, buffer in
                                             audio.schedule(buffer, on: kind == .micAudio ? .macMic : .macSystem)
                                         },
                                         roundTrip: onMain { $0.roundTripMillis = $1 }))
        mac = source
        macState = .connecting
        source.start()
    }

    func disconnectMac() {
        userDisconnected = true
        mac?.stop()
        mac = nil
        macState = nil
        macName = nil
    }

    func confirmPairing() { mac?.session.confirmPairing() }

    func select(_ selection: SourceSelection?) {
        selectedSource = selection
        // "Main display" goes back to the first display the Mac listed (its main one).
        let chosen = selection ?? macSources.displays.first.map { .display(id: $0.id, excludedBundleIDs: []) }
        if let chosen { mac?.session.send(.selectSource(chosen)) }
    }
    func refreshSources() { mac?.session.send(.listSources) }

    /// Asks the Mac for its cameras and microphones again; iPad devices are read fresh on every redraw.
    func refreshDevices() { mac?.session.send(.listDevices) }

    func setMacPrivacy(_ enabled: Bool) {
        isMacPrivate = enabled
        mac?.session.send(.privacy(enabled))
    }

    func applyQuality() {
        mac?.session.send(.setVideoConfig(quality.config))
        mac?.session.frameInterval = 1 / Double(quality.config.fps)
    }

    private func macStateChanged(_ state: ReceiverState) {
        macState = state
        switch state {
        case let .connected(name, _):
            macName = name
            if banner == Self.reconnectingBanner { banner = nil }
            applyQuality()
            mac?.session.send(.listSources)
            mac?.session.send(.listDevices)
            mac?.session.send(.setSystemAudio(macSystemAudio))
            applyCamera()
            applyMicrophone()
            mac?.session.send(.start)
        case let .disconnected(reason):
            macName = nil
            // Refusals and version problems need the user; anything else just reconnects.
            let needsUser = reason.contains("declined") || reason.contains("update") || reason.contains("Version")
            showBanner(needsUser ? reason : Self.reconnectingBanner)
            retryConnection(after: reason)
        default:
            break
        }
    }

    private static let reconnectingBanner = "Lost the connection to the Mac — reconnecting…"

    /// Network blips and pairing time-outs retry by themselves; a refusal on the Mac does not.
    private func retryConnection(after reason: String) {
        guard !userDisconnected, !reason.contains("declined") else { return }
        let target = macs.first { $0.name == lastMacName }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, let target, !userDisconnected, macName == nil,
                  case .disconnected = macState else { return }
            connect(to: target)
        }
    }

    /// Mac input events arrive in full-screen coordinates; the animator works inside the crop.
    private func enqueue(_ update: CursorUpdate) {
        let inside = screenCrop.toCropped(update.position)
        animator.enqueue(CursorUpdate(position: inside ?? update.position, ptsMicros: update.ptsMicros,
                                      visible: update.visible && inside != nil))
    }

    private func enqueue(_ click: ClickEvent) {
        guard let inside = screenCrop.toCropped(click.position) else { return }   // clicks outside the crop are ignored
        animator.enqueue(ClickEvent(position: inside, button: click.button, ptsMicros: click.ptsMicros))
    }

    private func handle(_ message: ControlMessage) {
        switch message {
        case let .cursor(update): enqueue(update)
        case let .click(click): enqueue(click)
        case let .cursorImage(image): loadCursor(image)
        case let .sources(list): macSources = list
        case let .devices(list): devicesArrived(list)
        case let .senderState(state): senderState = state
        case let .error(info): showBanner(info.message)
        default: break
        }
    }

    /// Decoded once per cursor shape change (not a hot path).
    private func loadCursor(_ image: CursorImage) {
        // Same picture again → nothing to do (decoding a texture on the main thread is not free).
        guard image.isValid, image != cursorImage, let device = compositor?.device else { return }
        cursorImage = image
        cursorTexture = try? MTKTextureLoader(device: device).newTexture(data: image.png, options: [.SRGB: false])
    }

    // MARK: - Camera & microphone choice

    /// iPad cameras and microphones, for the pickers.
    var iPadCameras: [(id: String, name: String)] {
        isUITesting ? [] : CameraSource.availableDevices().map { ($0.uniqueID, $0.localizedName) }
    }

    var iPadMicrophones: [(id: String, name: String)] {
        (AVAudioSession.sharedInstance().availableInputs ?? []).map { ($0.uid, $0.portName) }
    }

    func chooseCamera(_ choice: DeviceChoice) {
        cameraChoice = choice
        Self.cameraPreference.save(choice)
        applyCamera()
    }

    func chooseMicrophone(_ choice: DeviceChoice) {
        micChoice = choice
        Self.micPreference.save(choice)
        applyMicrophone()
    }

    private func devicesArrived(_ list: DeviceList) {
        macDevices = list
        let camera = SourceChoices.camera(keeping: cameraChoice, devices: list)
        if camera != cameraChoice { chooseCamera(camera) }
        let microphone = SourceChoices.resolve(micChoice, available: list.microphones, fallback: .iPad(id: nil))
        if microphone != micChoice { chooseMicrophone(microphone) }
    }

    /// Only the chosen camera runs: the other side is told to stop, saving power and bandwidth.
    private func applyCamera() {
        guard !isUITesting else { return }
        mac?.session.send(.setCamera(cameraChoice?.macSelection ?? .off))
        switch cameraChoice {
        case let .iPad(id): camera.select(deviceID: id)
        case .none: camera.start()
        case .mac, .off: camera.stop()
        }
        if cameraChoice?.isMac != true { mac?.clearCamera() }
    }

    private func applyMicrophone() {
        mac?.session.send(.setMicrophone(micChoice.macSelection))
        if case let .iPad(id?) = micChoice,
           let port = AVAudioSession.sharedInstance().availableInputs?.first(where: { $0.uid == id }) {
            try? AVAudioSession.sharedInstance().setPreferredInput(port)
        }
        applyAudioSettings()
    }

    // MARK: - Audio

    private func applyAudioSettings() {
        let mics = SourceChoices.microphoneVolumes(choice: micChoice, gain: micGain, muted: micMuted)
        audio.setVolume(.iPadMic, gain: mics.iPad, muted: false)
        audio.setVolume(.macMic, gain: mics.mac, muted: false)
        audio.setVolume(.macSystem, gain: macGain, muted: macMuted || !macSystemAudio)
    }

    // MARK: - Go Live

    var canGoLive: Bool {
        guard case .valid = destination.validation else { return false }
        return hasStreamKey
    }

    func saveStreamKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard StreamDestination.isPlausibleKey(trimmed) else { throw StreamKeyError.invalid }
        try keys.save(trimmed, for: destination)
        refreshKeyState()
    }

    /// Local builds only: copy the YouTube key from the git-ignored Config/Secrets.local.xcconfig
    /// into the Keychain once (empty in public builds), and start on YouTube if nothing else is set up.
    private func seedLocalStreamKey() {
        guard let key = Bundle.main.infoDictionary?["StudioDeskYouTubeStreamKey"] as? String,
              StreamDestination.isPlausibleKey(key), !key.hasPrefix("$(") else { return }
        let youtube = StreamDestination(platform: .youtube)
        guard keys.key(for: youtube) == nil, (try? keys.save(key, for: youtube)) != nil else { return }
        if keys.key(for: destination) == nil { destination = youtube }
    }

    func removeStreamKey() {
        try? keys.remove(for: destination)
        refreshKeyState()
    }

    func goLive() {
        guard canGoLive, !isOnAir, let key = keys.key(for: destination) else { return }
        audio.ensureRunning()   // no running engine = no audio track in the stream
        liveSince = .now
        UIApplication.shared.isIdleTimerDisabled = true
        if !chat.isRunning { chat.start() }   // comments appear as soon as the stream is up
        youtubeEvent = nil
        youtubeEventProblem = nil
        let url = destination.url
        let bitRate = streamBitrate.rawValue
        guard destination.platform == .youtube, youtubeAccount.canManageEvents else {
            if destination.platform == .youtube, youtubeAccount.isSignedIn {
                youtubeEventProblem = YouTubeEvents.Failure.needsPermission.errorDescription
            }
            publisher.start(url: url, key: key, bitRate: bitRate)
            checkYouTubeIngest()
            return
        }
        // Like OBS with a connected account: make sure an event is waiting for the video first,
        // so YouTube starts it the moment video arrives. If that fails, stream anyway and say why.
        isPreparingYouTubeEvent = true
        let events = youtubeEvents
        let settings = youtubeEventSettings
        goLiveTask = Task { [weak self] in
            var event: YouTubeEvent?
            var problem: String?
            do { event = try await events.prepare(key: key, settings: settings) } catch { problem = error.localizedDescription }
            guard let self, !Task.isCancelled, liveSince != nil else { return }
            isPreparingYouTubeEvent = false
            youtubeEvent = event
            youtubeEventProblem = problem
            publisher.start(url: url, key: key, bitRate: bitRate)
            checkYouTubeIngest()
            if let event {
                let account = youtubeAccount
                chat.connectYouTube(to: event) { try await account.validAccessToken() }
            }
        }
    }

    /// Checks a stream key against the signed-in YouTube channel (Settings, after saving a key).
    func checkYouTubeKey() async -> Result<String, Error> {
        guard let key = keys.key(for: StreamDestination(platform: .youtube)) else {
            return .failure(YouTubeEvents.Failure.api("No YouTube stream key saved."))
        }
        do {
            guard let stream = try await youtubeEvents.stream(forKey: key) else { return .failure(YouTubeEvents.Failure.keyNotOnAccount) }
            return .success(stream.title)
        } catch {
            return .failure(error)
        }
    }

    private var youtubeEvents: YouTubeEvents {
        let account = youtubeAccount
        return YouTubeEvents { force in try await account.validAccessToken(forceRefresh: force) }
    }

    func endStream() {
        goLiveTask?.cancel()
        goLiveTask = nil
        isPreparingYouTubeEvent = false
        publisher.stop()
        if let event = youtubeEvent, youtubeAccount.canManageEvents {
            let events = youtubeEvents
            Task { try? await events.end(id: event.id) }
        }
        ingestMonitor?.stop()
        ingestMonitor = nil
        youtubeIngest = nil
        liveSince = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// While live on YouTube and signed in with Google, asks YouTube whether it receives the stream.
    /// Also called after signing in mid-stream.
    func checkYouTubeIngest() {
        ingestMonitor?.stop()
        ingestMonitor = nil
        youtubeIngest = nil
        // `isOnAir`, not `isLive`: goLive() calls this before the publisher has reported its state.
        guard isOnAir, destination.platform == .youtube, youtubeAccount.isSignedIn,
              let key = keys.key(for: destination) else { return }
        let account = youtubeAccount
        let monitor = YouTubeIngestMonitor(streamKey: key,
                                           token: { force in try await account.validAccessToken(forceRefresh: force) },
                                           onStatus: onMain { $0.youtubeIngest = $1 })
        ingestMonitor = monitor
        monitor.start()
    }

    /// Called when the app is about to leave the foreground.
    /// Back in the foreground: iPadOS stopped the audio engine while the app was away.
    func didBecomeActive() {
        guard !isUITesting else { return }
        audio.ensureRunning()
    }

    func willResignActive() {
        if isLive { showBanner("Stay in Panda Stream while live — iPadOS pauses the camera and network in the background.") }
    }

    func dismissBanner() { banner = nil }

    /// A note from a connected AI agent, shown to the streamer only.
    func showAgentMessage(_ text: String) { showBanner("Agent: " + text) }

    /// JPEG of the next program frame, at most `maxWidth` wide; nil if none renders within 2 s
    /// (the render loop stops while the app is in the background).
    func programSnapshot(maxWidth: Int) async -> Data? {
        let id = UUID()
        return await withCheckedContinuation { continuation in
            snapshotWaiters[id] = (maxWidth, continuation)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.snapshotWaiters.removeValue(forKey: id)?.done.resume(returning: nil)
            }
        }
    }

    private func refreshKeyState() {
        hasStreamKey = keys.key(for: destination) != nil
    }

    private func showBanner(_ text: String) {
        banner = text
    }

    // MARK: - Render loop

    private func startRenderLoop() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: DisplayLinkTarget { [weak self] link in self?.tick(link) }, selector: #selector(DisplayLinkTarget.fire))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func tick(_ link: CADisplayLink) {
        guard let compositor, let commandBuffer = compositor.makeCommandBuffer() else { return }
        let now = link.timestamp
        let dt = lastTick == 0 ? 1 / 30 : now - lastTick
        lastTick = now

        let macFrame = mac?.latestFrame()
        // Zoom works inside the screen crop; the compositor samples the full-screen rect.
        let zoom = animator.advance(displayedPTS: macFrame?.ptsMicros ?? HostClock.nowMicros(), dt: dt)
        let crop = screenCrop.toFull(zoom)
        let overlay = makeOverlay(crop: crop, macFrame: macFrame)
        let cameraIsMac = cameraChoice?.isMac == true
        let cameraIsOff = cameraChoice == .off
        let frames: (LayerSource) -> SourceFrame? = { [mac, camera] source in
            switch source {
            case .mac: mac?.latestFrame()
            case .camera: cameraIsOff ? nil : cameraIsMac ? mac?.latestCameraFrame() : camera.latestFrame()
            case .content: nil
            }
        }
        var progress = 1.0
        if let transition {
            progress = min(1, (now - transition.start) / Self.crossfadeDuration)
            if progress >= 1 { self.transition = nil }
        }

        // Program → pooled IOSurface buffer (for the encoder) → program monitor.
        var keepAlive: [CVMetalTexture] = []
        let programBuffer = compositor.makeProgramBuffer()
        if let programBuffer, let target = compositor.texture(for: programBuffer, keepAlive: &keepAlive) {
            compositor.encode(scene: programScene, from: transition?.from, progress: progress, frames: frames,
                              overlay: overlay, into: target, commandBuffer: commandBuffer)
            if let drawable = programView.nextDrawable() {
                compositor.present(programBuffer, into: drawable.texture, commandBuffer: commandBuffer)
                commandBuffer.present(drawable)
            }
        } else if isLive {
            publisher.countDroppedFrame()
        }
        // Source monitors: each input exactly as it arrives (no zoom, no overlays).
        for (view, scene) in [(macView, Self.macMonitor), (cameraView, Self.cameraMonitor)] {
            guard let drawable = view.nextDrawable() else { continue }
            compositor.encode(scene: scene, from: nil, progress: 1, frames: frames, overlay: MacOverlay(),
                              into: drawable.texture, commandBuffer: commandBuffer)
            commandBuffer.present(drawable)
        }

        if !snapshotWaiters.isEmpty, let programBuffer {
            let waiters = snapshotWaiters.values.map { UncheckedSendable(value: $0) }
            snapshotWaiters.removeAll()
            let frame = UncheckedSendable(value: programBuffer)
            commandBuffer.addCompletedHandler { _ in
                for waiter in waiters {
                    waiter.value.done.resume(returning: ProgramSnapshot.jpeg(frame.value, maxWidth: waiter.value.width))
                }
            }
        }
        commandBuffer.retainUntilCompleted(keepAlive)
        if isLive, let programBuffer {
            // Hand the finished frame to the encoder once the GPU has written it.
            let publisher = publisher
            let frame = UncheckedSendable(value: programBuffer)
            let pts = CMClockGetTime(CMClockGetHostTimeClock())
            commandBuffer.addCompletedHandler { _ in publisher.append(video: frame.value, pts: pts) }
        }
        commandBuffer.commit()
    }

    private func makeOverlay(crop: NormalizedRect, macFrame: SourceFrame?) -> MacOverlay {
        var overlay = MacOverlay(crop: crop, cursor: animator.cursor.map(screenCrop.toFull), cursorTexture: cursorTexture)
        if let image = cursorImage, let macFrame, case let .connected(_, info) = macState, info.display.width > 0 {
            // Cursor points → captured pixels, then the brief's 1.5× sprite scale.
            let pointsWide = Double(info.display.width) / max(info.display.scale, 1)
            let pixelsPerPoint = Double(CVPixelBufferGetWidth(macFrame.pixelBuffer)) / pointsWide
            overlay.cursorSourceSize = CGSize(width: image.pointWidth * pixelsPerPoint * 1.5,
                                              height: image.pointHeight * pixelsPerPoint * 1.5)
            overlay.cursorHotspot = image.hotspot
        }
        let now = macFrame?.ptsMicros ?? 0
        overlay.pulses = animator.pulses.map { pulse in
            (screenCrop.toFull(pulse.position), min(1, Double(now &- pulse.startMicros) / Double(ZoomAnimator.pulseDuration)))
        }
        overlay.magnifierCenter = animator.magnifierCenter.map(screenCrop.toFull)
        overlay.magnifier = zoom.magnifier
        if isMacPrivate { overlay.cursor = nil; overlay.pulses = []; overlay.magnifierCenter = nil }
        return overlay
    }

    private static let macMonitor = StudioScene(id: "monitor.mac", name: "Mac Screen", symbol: "macbook",
                                                layers: [Layer(source: .mac)])
    private static let cameraMonitor = StudioScene(id: "monitor.camera", name: "Camera", symbol: "video",
                                                   layers: [Layer(source: .camera)])

    // MARK: - Wiring

    private func onMain<Value: Sendable>(_ handler: @escaping @MainActor (StudioModel, Value) -> Void) -> @Sendable (Value) -> Void {
        mainActorCallback(self, handler)
    }

    private func wireUp() {
        browser.onChange = { [weak self] macs in
            guard let self else { return }
            self.macs = macs
            // Connect by itself to the last Mac, or to the only Mac around. Pairing still
            // needs the user to confirm the code on both screens, so this is safe.
            guard mac == nil, !userDisconnected else { return }
            if let match = macs.first(where: { $0.name == lastMacName }) ?? (macs.count == 1 ? macs.first : nil) {
                connect(to: match)
            }
        }
        camera.onChange = { [weak self] name, state in
            self?.iPadCameraName = name
            self?.iPadCameraState = state
        }
        publisher.onState = { [weak self] state in self?.publishState = state }
        audio.onProgramAudio = { [publisher] buffer, time in publisher.append(audio: buffer, when: time) }

        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.thermalState = ProcessInfo.processInfo.thermalState }
        }
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStats() }
        }
    }

    private func refreshStats() {
        macFPS = mac?.takeFrameCount() ?? 0
        iPadCameraFPS = camera.takeFrameCount()
        macCameraFPS = mac?.takeCameraFrameCount() ?? 0
        if iPadCameraFPS > 0 { iPadCameraState = .live }
        levels = audio.levels
        publishStats = publisher.stats
        resources = ResourceMonitor.sample()
    }
}

enum StudioError: LocalizedError {
    case unreadableImage
    var errorDescription: String? { "That picture couldn’t be read. Try a JPEG, PNG or HEIC photo." }
}

enum StreamKeyError: LocalizedError {
    case invalid
    var errorDescription: String? { "That doesn’t look like a stream key (no spaces, up to 512 characters)." }
}

/// CADisplayLink needs an Objective-C target; this avoids a retain cycle with the model.
private final class DisplayLinkTarget: NSObject {
    private let handler: @MainActor (CADisplayLink) -> Void
    init(handler: @escaping @MainActor (CADisplayLink) -> Void) { self.handler = handler }
    @objc func fire(_ link: CADisplayLink) { MainActor.assumeIsolated { handler(link) } }
}

/// Mac capture quality presets sent with `setVideoConfig`.
nonisolated enum QualityPreset: String, CaseIterable, Identifiable, Sendable {
    case sharp1440p60
    case balanced1080p60
    case light1080p30

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sharp1440p60: "1440p, 60 fps (15 Mbps)"
        case .balanced1080p60: "1080p, 60 fps (10 Mbps)"
        case .light1080p30: "1080p, 30 fps (6 Mbps)"
        }
    }

    var config: VideoConfig {
        switch self {
        case .sharp1440p60: .default
        case .balanced1080p60: VideoConfig(width: 1_920, height: 1_080, fps: 60, bitrate: 10_000_000, codec: .hevc)
        case .light1080p30: VideoConfig(width: 1_920, height: 1_080, fps: 30, bitrate: 6_000_000, codec: .hevc)
        }
    }
}
