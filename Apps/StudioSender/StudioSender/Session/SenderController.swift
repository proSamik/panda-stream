//
//  SenderController.swift
//  StudioSender
//
//  Wires the secure endpoint, capture engine and input monitor together and
//  executes the iPad's commands. The single source of truth for the UI.
//

import AppKit
@preconcurrency import AVFoundation
import Observation
import os
@preconcurrency import ScreenCaptureKit
import StudioCodec
import StudioProtocol
import StudioSecurity
import StudioTransport

@MainActor
@Observable
final class SenderController {
    enum Status: Equatable {
        case starting
        case waitingForIPad
        case connected(String)
        /// This Mac trusts the iPad, but the iPad is still showing its pairing code.
        case iPadConfirmingCode(name: String, code: String)
        case streaming(String)
        case failed(String)

        var title: String {
            switch self {
            case .starting: "Starting…"
            case .waitingForIPad: "Waiting for iPad"
            case let .connected(name): "Connected to \(name)"
            case let .iPadConfirmingCode(name, _): "\(name) wants to pair again"
            case let .streaming(name): "Streaming to \(name)"
            case let .failed(message): message
            }
        }
    }

    private(set) var status: Status = .starting
    private(set) var pairingRequest: PairingRequest?
    private(set) var trustedDevices: [TrustedDevice] = []
    private(set) var sourceName = "—"
    private(set) var bitrate = 0
    private(set) var lossPercent = 0.0
    private(set) var isPaused = false
    private(set) var isPrivate = false
    private(set) var hasScreenPermission = CGPreflightScreenCaptureAccess()
    let deviceName: String
    let isUITesting: Bool

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "StudioSender", category: "session")
    private let trust: TrustStore
    private let identity: DeviceIdentity?
    private let captureQueue = SerialTaskQueue()
    private var endpoint: SenderEndpoint?
    private var capture: CaptureEngine?
    private var input: InputMonitor?
    private var abr = AdaptiveBitrate(cap: VideoConfig.default.bitrate)
    private var config = VideoConfig.default
    private var selection: SourceSelection?
    private var source: CaptureSource?
    private var connectedName: String?
    private var iPadWantsStream = false
    private var isCapturing = false
    // Mac camera/microphone chosen on the iPad (nil = off) and the system-audio switch.
    private var cameraID: String?
    private var microphoneID: String?
    private var systemAudio = true
    private var cameraCapture: CameraCapture?
    private var displayInfoBox: SourceInfoBox?

    /// - Parameter isUITesting: keeps secrets in memory and never opens the network
    ///   or starts capture, so UI tests run without permissions. It does NOT relax pairing.
    init(isUITesting: Bool = ProcessInfo.processInfo.arguments.contains("-UITesting")) {
        deviceName = Host.current().localizedName ?? "Mac"
        self.isUITesting = isUITesting
        let store: any SecureStore = isUITesting
            ? InMemorySecureStore()
            : KeychainStore(service: (Bundle.main.bundleIdentifier ?? "StudioSender") + ".security")
        trust = TrustStore(store: store)
        identity = try? DeviceIdentity.loadOrCreate(in: store)
        trustedDevices = trust.devices
        if isUITesting {
            status = .waitingForIPad
        } else {
            startEndpoint()
        }
    }

    // MARK: - User actions

    func approvePairing() { pairingRequest?.approve() }
    func denyPairing() { pairingRequest?.deny() }

    func requestScreenPermission() {
        hasScreenPermission = CGRequestScreenCaptureAccess()
    }

    func refreshPermission() {
        hasScreenPermission = CGPreflightScreenCaptureAccess()
    }

    func forget(_ device: TrustedDevice) {
        try? trust.revoke(device.publicKey)
        trustedDevices = trust.devices
        endpoint?.disconnect()
    }

    func togglePause() {
        isPaused.toggle()
        Task { await syncCapture() }
    }

    func togglePrivacy() {
        Task { await captureQueue.run { [weak self] in guard let self else { return }; await setPrivacy(!isPrivate) } }
    }

    // MARK: - Endpoint

    private func startEndpoint() {
        guard let identity else { return status = .failed("Could not access the Keychain.") }
        let endpoint = SenderEndpoint(identity: identity, trust: trust,
                                      configuration: SenderEndpointConfiguration(deviceName: deviceName))
        endpoint.onEvent = { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        let sourceInfo = SourceInfoBox()
        sourceInfo.value = DisplayInfo(width: Int(CGDisplayPixelsWide(CGMainDisplayID())),
                                       height: Int(CGDisplayPixelsHigh(CGMainDisplayID())), scale: 2)
        endpoint.displayInfo = { sourceInfo.value }
        displayInfoBox = sourceInfo
        do {
            try endpoint.start { [weak self] in Task { @MainActor in self?.status = .waitingForIPad } }
            self.endpoint = endpoint
        } catch {
            status = .failed("Network unavailable: \(error.localizedDescription)")
        }
    }

    private func handle(_ event: SenderEvent) {
        switch event {
        case let .pairingRequested(request):
            pairingRequest = request
            NSApp.activate()
        case .pairingResolved:
            pairingRequest = nil
            trustedDevices = trust.devices
        case let .clientConnected(name):
            connectedName = name
            trustedDevices = trust.devices
            status = .connected(name)
        case .clientDisconnected:
            connectedName = nil
            iPadWantsStream = false
            cameraID = nil
            microphoneID = nil
            systemAudio = true
            Task { await syncCapture() }
            status = .waitingForIPad
        case let .peerConfirmationPending(name, code):
            status = .iPadConfirmingCode(name: name, code: code)
            NSApp.activate()
        case .peerConfirmed:
            if let name = connectedName { status = isCapturing ? .streaming(name) : .connected(name) }
        case .mediaPathReady:
            break
        case let .command(message):
            Task { await execute(message) }
        }
    }

    // MARK: - Commands from the iPad

    private func execute(_ message: ControlMessage) async {
        switch message {
        case .listSources:
            await sendSources()
        case let .selectSource(newSelection):
            selection = newSelection
            await captureQueue.run { [weak self] in await self?.applySource() }
        case let .setVideoConfig(newConfig):
            config = newConfig.validated()
            abr.reset(cap: config.bitrate)
            bitrate = config.bitrate
            await captureQueue.run { [weak self] in await self?.applyConfig() }
        case .start:
            iPadWantsStream = true
            await syncCapture()
        case .stop:
            iPadWantsStream = false
            await syncCapture()
        case let .privacy(enabled):
            await captureQueue.run { [weak self] in await self?.setPrivacy(enabled) }
        case let .requestKeyframe(kind):
            if kind == .cameraVideo { cameraCapture?.forceKeyframe() } else { capture?.forceKeyframe() }
        case .listDevices:
            endpoint?.send(.devices(DeviceCatalog.list()))
        case let .setCamera(selection):
            cameraID = selection.deviceID
            await syncCameraCapture()
        case let .setMicrophone(selection):
            microphoneID = selection.deviceID
            await syncCameraCapture()
        case let .setSystemAudio(enabled):
            systemAudio = enabled
            await capture?.setSystemAudio(enabled)
        case let .stats(stats):
            lossPercent = stats.lossPercent
            if let next = abr.record(lossPercent: stats.lossPercent) {
                bitrate = next
                capture?.setBitrate(next)
            }
        default:
            break
        }
    }

    private func sendSources() async {
        guard ensurePermission() else { return }
        do {
            endpoint?.send(.sources(await SourceCatalog.listWithThumbnails(from: try await SourceCatalog.content())))
        } catch {
            sendError(.captureFailed, error.localizedDescription)
        }
    }

    private func applySource() async {
        guard ensurePermission() else { return }
        do {
            let content = try await SourceCatalog.content()
            guard let chosen = selection ?? SourceCatalog.defaultSelection(in: content),
                  let resolved = SourceCatalog.resolve(chosen, in: content) else {
                return sendError(.invalidRequest, "That source is no longer available.")
            }
            selection = chosen
            source = resolved
            sourceName = resolved.name
            input?.sourceFrame = isPrivate ? nil : resolved.frame
            displayInfoBox?.value = DisplayInfo(width: Int(resolved.pixelSize.width), height: Int(resolved.pixelSize.height),
                                                scale: resolved.scale)
            if isCapturing { try await capture?.update(source: resolved) }
        } catch {
            sendError(.captureFailed, error.localizedDescription)
        }
    }

    /// A new quality from the iPad restarts a running capture with it. Runs on `captureQueue`, so it
    /// can't overlap a stop or start for a reconnecting iPad. Unserialized, the iPad's quality (sent
    /// first on every connect) could restart a capture that was still stopping, and the following
    /// start then opened a second screen stream that failed with "Start stream failed" while the
    /// first one kept streaming.
    private func applyConfig() async {
        guard isCapturing, let capture else { return }
        do {
            try await capture.update(config: config)
        } catch {
            sendError(.captureFailed, error.localizedDescription)
        }
    }

    /// Starts or stops capture so it matches: iPad asked for it AND not paused locally.
    /// Changes run one at a time and each decides from the state when it runs, so a stop that is
    /// still finishing can't undo a start that came after it (quick iPad reconnects).
    private func syncCapture() async {
        await captureQueue.run { [weak self] in await self?.reconcileCapture() }
    }

    private func syncCameraCapture() async {
        await captureQueue.run { [weak self] in await self?.reconcileCamera() }
    }

    private func reconcileCapture() async {
        let shouldCapture = iPadWantsStream && !isPaused && connectedName != nil
        if shouldCapture == isCapturing { return broadcastState() }
        if shouldCapture {
            if source == nil { await applySource() }
            guard let source else { return broadcastState() }
            let capture = capture ?? makeCapture()
            await capture.setSystemAudio(systemAudio)
            do {
                try await capture.start(source: source, config: config)
                isCapturing = true
                bitrate = abr.current
                startInput(frame: source.frame)
                if let name = connectedName { status = .streaming(name) }
            } catch {
                sendError(.captureFailed, error.localizedDescription)
            }
        } else {
            await capture?.stop()
            input?.stop()
            isCapturing = false
            if let name = connectedName { status = .connected(name) }
        }
        await reconcileCamera()
        broadcastState()
    }

    /// Camera and mic run only while the iPad streams, nothing is paused and privacy is off.
    private func reconcileCamera() async {
        let active = iPadWantsStream && !isPaused && !isPrivate && connectedName != nil
        let camera = active ? cameraID : nil
        let microphone = active ? microphoneID : nil
        guard camera != nil || microphone != nil || cameraCapture != nil else { return }
        if camera != nil, !(await AVCaptureDevice.requestAccess(for: .video)) {
            return sendError(.permissionMissing, "Allow Camera for Panda Stream Sender in System Settings ▸ Privacy & Security.")
        }
        if microphone != nil, !(await AVCaptureDevice.requestAccess(for: .audio)) {
            return sendError(.permissionMissing, "Allow Microphone for Panda Stream Sender in System Settings ▸ Privacy & Security.")
        }
        (cameraCapture ?? makeCameraCapture()).configure(cameraID: camera, microphoneID: microphone)
    }

    private func makeCameraCapture() -> CameraCapture {
        let endpoint = endpoint
        let capture = CameraCapture(output: .init(
            video: { frame in endpoint?.sendMedia(frame.data, kind: .cameraVideo, flags: frame.flags, ptsMicros: frame.ptsMicros) },
            audio: { packet, pts in endpoint?.sendMedia(packet, kind: .micAudio, ptsMicros: pts) }))
        cameraCapture = capture
        return capture
    }

    /// Runs on `captureQueue` (it starts and stops the screen stream).
    private func setPrivacy(_ enabled: Bool) async {
        isPrivate = enabled
        input?.sourceFrame = enabled ? nil : source?.frame
        try? await capture?.setPrivacy(enabled)
        await reconcileCamera()
        broadcastState()
    }

    private func makeCapture() -> CaptureEngine {
        let endpoint = endpoint
        let engine = CaptureEngine(output: .init(
            video: { frame in endpoint?.sendMedia(frame.data, kind: .video, flags: frame.flags, ptsMicros: frame.ptsMicros) },
            audio: { packet, pts in endpoint?.sendMedia(packet, kind: .audio, ptsMicros: pts) },
            stopped: { [weak self] message in
                Task { @MainActor in
                    self?.isCapturing = false
                    self?.sendError(.captureFailed, message ?? "Capture stopped.")
                    self?.broadcastState()
                }
            }))
        capture = engine
        return engine
    }

    private func startInput(frame: CGRect) {
        let endpoint = endpoint
        let monitor = input ?? InputMonitor(output: .init(
            cursor: { endpoint?.send(.cursor($0)) },
            cursorImage: { endpoint?.send(.cursorImage($0)) },
            click: { endpoint?.send(.click($0)) }))
        monitor.sourceFrame = isPrivate ? nil : frame
        monitor.start()
        input = monitor
    }

    private func ensurePermission() -> Bool {
        refreshPermission()
        guard hasScreenPermission else {
            sendError(.permissionMissing, "Allow Screen Recording for Panda Stream Sender in System Settings ▸ Privacy & Security.")
            broadcastState()
            return false
        }
        return true
    }

    private func broadcastState() {
        let state: SenderState = !hasScreenPermission ? .permissionMissing
            : isPrivate ? .privacy
            : isPaused ? .paused
            : isCapturing ? .streaming : .idle
        endpoint?.send(.senderState(state))
    }

    private func sendError(_ code: ProtocolErrorInfo.Code, _ message: String) {
        logger.error("\(code.rawValue, privacy: .public): \(message, privacy: .public)")
        endpoint?.send(.error(ProtocolErrorInfo(code: code, message: message)))
    }
}

/// Lets the endpoint read the current display size from its own queue.
nonisolated final class SourceInfoBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = DisplayInfo(width: 0, height: 0, scale: 1)
    var value: DisplayInfo {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
