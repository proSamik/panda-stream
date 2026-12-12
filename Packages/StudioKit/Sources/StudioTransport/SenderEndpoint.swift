//
//  SenderEndpoint.swift
//  StudioTransport
//
//  Mac side. Advertises the control service over Bonjour, authenticates iPads,
//  asks the user to approve unknown ones, and sends encrypted media over UDP
//  to the one authorised iPad. Nothing is captured or sent before authorisation.
//

import Foundation
import Network
import StudioClock
import StudioProtocol
import StudioSecurity

public struct SenderEndpointConfiguration: Sendable {
    public var deviceName: String
    /// Publish over Bonjour (off in tests, which connect to localhost directly).
    public var advertise: Bool
    /// Seconds an unknown iPad may wait for the user to click Allow.
    public var pairingTimeout: TimeInterval
    /// Seconds a connection may take to finish the handshake.
    public var handshakeTimeout: TimeInterval
    /// Seconds an authorised iPad may stay silent before the Mac reports that it is still waiting
    /// for its user to confirm the pairing code (a trusted iPad starts within milliseconds).
    public var peerConfirmationGrace: TimeInterval

    public init(deviceName: String, advertise: Bool = true, pairingTimeout: TimeInterval = 60, handshakeTimeout: TimeInterval = 10,
                peerConfirmationGrace: TimeInterval = 2) {
        self.deviceName = deviceName
        self.advertise = advertise
        self.pairingTimeout = pairingTimeout
        self.handshakeTimeout = handshakeTimeout
        self.peerConfirmationGrace = peerConfirmationGrace
    }
}

/// A new iPad wants to pair. Show `code` and let the user decide.
public struct PairingRequest: Sendable, Identifiable {
    public let id = UUID()
    public let deviceName: String
    public let code: String
    public let fingerprint: String
    let decide: @Sendable (Bool) -> Void

    public func approve() { decide(true) }
    public func deny() { decide(false) }
}

public enum SenderEvent: Sendable {
    case pairingRequested(PairingRequest)
    case pairingResolved
    case clientConnected(name: String)
    /// This Mac trusts the iPad, but the iPad has not started the session: it is still asking its
    /// user to check `code` (it no longer trusts this Mac, for example after a reinstall). Show the
    /// code so the user can compare it with the iPad and tap Codes Match there.
    case peerConfirmationPending(name: String, code: String)
    /// The iPad started the session after `peerConfirmationPending`.
    case peerConfirmed
    case clientDisconnected
    case mediaPathReady
    /// Any authorised, non-transport message from the iPad.
    case command(ControlMessage)
}

public final class SenderEndpoint: @unchecked Sendable {
    /// Confined to `queue` — never touched from anywhere else.
    private final class Session: @unchecked Sendable {
        let control: ControlConnection
        var handshake: ServerHandshake
        var keys: SessionKeys?
        var authorized = false
        var packetizer: Packetizer?
        var inboundMedia: MediaCipher?
        var lastBindSeq: UInt32?
        var media: NWConnection?
        var timeout: DispatchWorkItem?
        /// True once the authorised iPad has sent anything: it trusts this Mac and is using the session.
        var peerActive = false
        var peerConfirmationNotice: DispatchWorkItem?
        var reportedPendingConfirmation = false

        init(control: ControlConnection, handshake: ServerHandshake) {
            self.control = control
            self.handshake = handshake
        }
    }

    private struct QueuedFrame {
        let data: Data
        let kind: MediaKind
        let flags: MediaFlags
        let pts: UInt64
    }

    public let queue = DispatchQueue(label: "studiodesk.sender.endpoint", qos: .userInteractive)
    private let identity: DeviceIdentity
    private let trust: TrustStore
    private let configuration: SenderEndpointConfiguration
    private var controlListener: NWListener?
    private var mediaListener: NWListener?
    private var pending: [ObjectIdentifier: Session] = [:]
    private var active: Session?
    private var mediaQueue: [QueuedFrame] = []
    private var isSendingMedia = false

    static let maxPendingConnections = 4
    static let maxQueuedFrames = 2

    /// Delivered on `queue`.
    public var onEvent: (@Sendable (SenderEvent) -> Void)?
    /// Describes the captured display for `sessionReady`. Called on `queue`.
    public var displayInfo: @Sendable () -> DisplayInfo = { DisplayInfo(width: 0, height: 0, scale: 1) }

    public private(set) var controlPort: UInt16?
    public private(set) var mediaPort: UInt16?

    public init(identity: DeviceIdentity, trust: TrustStore, configuration: SenderEndpointConfiguration) {
        self.identity = identity
        self.trust = trust
        self.configuration = configuration
    }

    // MARK: - Lifecycle

    /// Starts both listeners; calls `ready` on `queue` once their ports are known.
    public func start(ready: (@Sendable () -> Void)? = nil) throws {
        let control = try NWListener(using: NetworkParameters.control())
        let media = try NWListener(using: NetworkParameters.media())
        if configuration.advertise {
            control.service = NWListener.Service(name: configuration.deviceName, type: ProtocolConstants.bonjourControlService)
        }
        control.newConnectionHandler = { [weak self] in self?.accept($0) }
        media.newConnectionHandler = { [weak self] in self?.acceptMedia($0) }

        controlListener = control
        mediaListener = media
        for listener in [control, media] {
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.listenerBecameReady(ready)
                case let .failed(error):
                    Log.transport.error("listener failed: \(error.localizedDescription, privacy: .public)")
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private var readyListenerCount = 0

    private func listenerBecameReady(_ ready: (@Sendable () -> Void)?) {
        readyListenerCount += 1
        guard readyListenerCount == 2 else { return }
        controlPort = controlListener?.port?.rawValue
        mediaPort = mediaListener?.port?.rawValue
        ready?()
    }

    public func stop() {
        queue.async { [self] in
            controlListener?.cancel()
            mediaListener?.cancel()
            pending.values.forEach { $0.control.cancel() }
            pending.removeAll()
            if let active { drop(active) }
        }
    }

    /// Disconnects the current iPad (e.g. after the user revokes it).
    public func disconnect() {
        queue.async { [self] in if let active { drop(active) } }
    }

    // MARK: - Sending

    /// Sends a control message to the authorised iPad. Safe from any thread.
    public func send(_ message: ControlMessage) {
        queue.async { [self] in
            guard let active, active.authorized else { return }
            active.control.send(message)
        }
    }

    /// Queues an encoded frame. If more than 2 frames of the same video stream are waiting,
    /// that stream's oldest non-key frame is dropped — the newest frame wins. Safe from any thread.
    public func sendMedia(_ frame: Data, kind: MediaKind, flags: MediaFlags = [], ptsMicros: UInt64) {
        queue.async { [self] in
            guard active?.media != nil else { return }
            mediaQueue.append(QueuedFrame(data: frame, kind: kind, flags: flags, pts: ptsMicros))
            // Per video stream: more than 2 waiting → drop that stream's oldest non-key frame.
            while kind.isVideo, mediaQueue.filter({ $0.kind == kind }).count > Self.maxQueuedFrames,
                  let index = mediaQueue.firstIndex(where: { $0.kind == kind && !$0.flags.contains(.keyframe) }) {
                mediaQueue.remove(at: index)
            }
            pumpMedia()
        }
    }

    public var hasMediaPath: Bool { queue.sync { active?.media != nil } }

    private func pumpMedia() {
        guard !isSendingMedia, !mediaQueue.isEmpty, let session = active, let media = session.media else { return }
        let frame = mediaQueue.removeFirst()
        guard let datagrams = try? session.packetizer?.packetize(frame.data, kind: frame.kind, flags: frame.flags,
                                                                 ptsMicros: frame.pts) else { return pumpMedia() }
        isSendingMedia = true
        media.batch {
            for (index, datagram) in datagrams.enumerated() {
                let isLast = index == datagrams.count - 1
                media.send(content: datagram, completion: .contentProcessed { [weak self] _ in
                    guard isLast, let self else { return }
                    isSendingMedia = false
                    pumpMedia()
                })
            }
        }
    }

    // MARK: - Control connections

    private func accept(_ connection: NWConnection) {
        guard pending.count < Self.maxPendingConnections else { return connection.cancel() }
        let control = ControlConnection(connection: connection, queue: queue)
        let session = Session(control: control, handshake: ServerHandshake(identity: identity, deviceName: configuration.deviceName))
        let key = ObjectIdentifier(session)
        pending[key] = session

        control.onMessage = { [weak self, weak session] message in
            guard let self, let session else { return }
            handle(message, from: session)
        }
        control.onClose = { [weak self, weak session] _ in
            guard let self, let session else { return }
            closed(session)
        }
        scheduleTimeout(for: session, after: configuration.handshakeTimeout)
        control.start()
    }

    private func handle(_ message: ControlMessage, from session: Session) {
        if session.authorized { markPeerActive(session) }
        do {
            switch message {
            case let .hello(hello):
                session.control.send(.helloAck(try session.handshake.receive(hello)))
            case let .auth(auth):
                let keys = try session.handshake.receive(auth)
                session.keys = keys
                session.control.installCipher(keys.makeControlCipher())
                authenticated(session, keys: keys)
            case let .ping(ping) where session.authorized:
                session.control.send(.pong(Pong(echoedMicros: ping.sentMicros, replyMicros: HostClock.nowMicros())))
            case _ where session.authorized:
                onEvent?(.command(message))
            default:
                session.control.send(.error(ProtocolErrorInfo(code: .notAuthorized, message: "Pair this iPad first.")))
            }
        } catch {
            if case .versionMismatch = error {
                session.control.send(.error(ProtocolErrorInfo(code: .versionMismatch,
                                                              message: "Update Panda Stream and Panda Stream Sender to the same version.")))
            }
            session.control.cancel()
        }
    }

    private func authenticated(_ session: Session, keys: SessionKeys) {
        if let active, active !== session {
            // The same iPad reconnecting replaces its stale session; anyone else is turned away.
            guard active.keys?.peerIdentityKey == keys.peerIdentityKey else {
                session.control.send(.error(ProtocolErrorInfo(code: .busy, message: "Another iPad is connected.")))
                return session.control.cancel()
            }
            drop(active)
        }
        active = session
        pending[ObjectIdentifier(session)] = nil

        if trust.isTrusted(keys.peerIdentityKey) {
            session.control.send(.pairing(.trusted))
            authorize(session, keys: keys)
            return
        }

        session.control.send(.pairing(.awaitingApproval))
        scheduleTimeout(for: session, after: configuration.pairingTimeout)
        let request = PairingRequest(deviceName: keys.peerName, code: keys.pairingCode,
                                     fingerprint: DeviceIdentity.fingerprint(of: keys.peerIdentityKey)) { [weak self, weak session] approved in
            guard let self, let session else { return }
            queue.async { self.resolvePairing(session, keys: keys, approved: approved) }
        }
        onEvent?(.pairingRequested(request))
    }

    private func resolvePairing(_ session: Session, keys: SessionKeys, approved: Bool) {
        guard active === session, !session.authorized else { return }
        onEvent?(.pairingResolved)
        guard approved else {
            session.control.send(.pairing(.denied))
            return session.control.cancel()
        }
        do {
            try trust.trust(TrustedDevice(publicKey: keys.peerIdentityKey, name: keys.peerName))
            session.control.send(.pairing(.approved))
            authorize(session, keys: keys)
        } catch {
            session.control.cancel()
        }
    }

    private func authorize(_ session: Session, keys: SessionKeys) {
        session.timeout?.cancel()
        session.authorized = true
        session.packetizer = Packetizer(cipher: keys.makeOutboundMediaCipher())
        session.inboundMedia = keys.makeInboundMediaCipher()
        session.control.send(.sessionReady(SessionInfo(mediaPort: mediaPort ?? 0, display: displayInfo())))
        onEvent?(.clientConnected(name: keys.peerName))
        // An iPad that trusts this Mac answers at once (key-frame request, UDP bind). Silence means it
        // is still showing its pairing code, so say that instead of a plain "connected".
        let notice = DispatchWorkItem { [weak self, weak session] in
            guard let self, let session, active === session, !session.peerActive else { return }
            session.reportedPendingConfirmation = true
            onEvent?(.peerConfirmationPending(name: keys.peerName, code: keys.pairingCode))
        }
        session.peerConfirmationNotice = notice
        queue.asyncAfter(deadline: .now() + configuration.peerConfirmationGrace, execute: notice)
    }

    private func markPeerActive(_ session: Session) {
        guard !session.peerActive else { return }
        session.peerActive = true
        session.peerConfirmationNotice?.cancel()
        session.peerConfirmationNotice = nil
        if session.reportedPendingConfirmation, active === session { onEvent?(.peerConfirmed) }
    }

    private func scheduleTimeout(for session: Session, after seconds: TimeInterval) {
        session.timeout?.cancel()
        let work = DispatchWorkItem { [weak session] in
            guard let session, !session.authorized else { return }
            session.control.cancel()
        }
        session.timeout = work
        queue.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func closed(_ session: Session) {
        pending[ObjectIdentifier(session)] = nil
        guard active === session else { return }
        let wasAuthorized = session.authorized
        let wasPairing = !session.authorized && session.keys != nil
        teardown(session)
        if wasPairing { onEvent?(.pairingResolved) }
        if wasAuthorized { onEvent?(.clientDisconnected) }
    }

    private func drop(_ session: Session) {
        session.control.cancel() // onClose → closed(_:) cleans up
    }

    private func teardown(_ session: Session) {
        session.timeout?.cancel()
        session.peerConfirmationNotice?.cancel()
        session.media?.cancel()
        session.media = nil
        if active === session {
            active = nil
            mediaQueue.removeAll()
            isSendingMedia = false
        }
    }

    // MARK: - UDP media path

    private func acceptMedia(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveBind(on: connection)
    }

    /// Accepts only authenticated bind datagrams from the authorised iPad's own host.
    private func receiveBind(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            guard error == nil, let data, let session = active, session.authorized,
                  let cipher = session.inboundMedia,
                  let (header, sealed) = try? MediaPacketHeader.parse(datagram: data),
                  header.kind == .bind,
                  session.lastBindSeq.map({ FrameReassembler.isNewer(header.frameSeq, than: $0) }) ?? true,
                  (try? cipher.open(sealed, header: header)) != nil,
                  Self.sameHost(connection, session.control) else {
                if self.active?.media !== connection { connection.cancel() }
                return
            }
            session.lastBindSeq = header.frameSeq
            markPeerActive(session)
            if session.media !== connection {
                session.media?.cancel()
                session.media = connection
                Log.transport.notice("media path ready")
                onEvent?(.mediaPathReady)
            }
            receiveBind(on: connection) // keep-alives
        }
    }

    private static func sameHost(_ media: NWConnection, _ control: ControlConnection) -> Bool {
        guard case let .hostPort(mediaHost, _) = media.endpoint, let controlHost = control.remoteHost else { return false }
        let same = HostAddress.key(mediaHost) == HostAddress.key(controlHost)
        if !same {
            Log.transport.error("UDP bind from \(String(describing: mediaHost), privacy: .private) rejected: control is \(String(describing: controlHost), privacy: .private)")
        }
        return same
    }
}
