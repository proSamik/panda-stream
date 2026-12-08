//
//  ReceiverSession.swift
//  StudioTransport
//
//  iPad side of one connection to a Mac: handshake, pairing confirmation,
//  UDP bind, reassembly, keyframe requests, ping and receiver stats.
//

import Foundation
import Network
import StudioClock
import StudioProtocol
import StudioSecurity

public enum ReceiverState: Sendable, Equatable {
    case connecting
    /// First time with this Mac: both users must check that `code` matches.
    case pairing(code: String, macName: String, confirmedHere: Bool, approvedByMac: Bool)
    case connected(macName: String, info: SessionInfo)
    case disconnected(reason: String)
}

public final class ReceiverSession: @unchecked Sendable {
    public let queue = DispatchQueue(label: "studiodesk.receiver.session", qos: .userInteractive)

    private let identity: DeviceIdentity
    private let trust: TrustStore
    private let control: ControlConnection
    private var handshake: ClientHandshake
    private var keys: SessionKeys?
    private var media: NWConnection?
    private var bindPacketizer: Packetizer?
    private var reassembler: FrameReassembler?
    private var timer: DispatchSourceTimer?
    private var clock = ClockOffsetEstimator()
    private var lastKeyframeRequest: [MediaKind: UInt64] = [:]
    /// When each stream last delivered a datagram — keyframes are only re-requested for live streams.
    private var lastSeen: [MediaKind: UInt64] = [:]
    private var lastMediaArrival: UInt64 = 0
    private var interArrivalJitter: Double = 0
    private var sessionInfo: SessionInfo?
    private var confirmedHere = false
    private var approvedByMac = false
    /// The Mac said it is waiting for its user to click Allow.
    private var macIsAsking = false

    public private(set) var state: ReceiverState = .connecting {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    // Callbacks, delivered on `queue`.
    public var onStateChange: (@Sendable (ReceiverState) -> Void)?
    /// Authorised application messages from the Mac (sources, cursor, clicks, …).
    public var onMessage: (@Sendable (ControlMessage) -> Void)?
    public var onFrame: (@Sendable (ReassembledFrame) -> Void)?
    /// Measured round trip, milliseconds.
    public var onRoundTrip: (@Sendable (Double) -> Void)?

    /// Expected seconds between video frames (sets the reassembly timeout).
    public var frameInterval: Double = 1.0 / 30.0
    /// Decode time reported back to the Mac in `stats`; set by the decoder.
    public var decodeMillis: Double = 0

    static let keyframeRequestInterval: UInt64 = 250_000
    static let streamSilenceTimeout: UInt64 = 2_000_000
    static let bindInterval: TimeInterval = 1

    public init(identity: DeviceIdentity, trust: TrustStore, deviceName: String, endpoint: NWEndpoint) {
        self.identity = identity
        self.trust = trust
        self.handshake = ClientHandshake(identity: identity, deviceName: deviceName)
        self.control = ControlConnection(connection: NWConnection(to: endpoint, using: NetworkParameters.control()), queue: queue)
    }

    public func start() {
        queue.async { [self] in
            control.onReady = { [weak self] in
                guard let self else { return }
                control.send(.hello(handshake.makeHello()))
            }
            control.onMessage = { [weak self] in self?.handle($0) }
            control.onClose = { [weak self] reason in self?.finish("\(reason)") }
            control.start()
        }
    }

    public func cancel() {
        queue.async { [self] in
            control.cancel()
            finish("cancelled")
        }
    }

    /// The user checked that the code on the iPad matches the one on the Mac.
    public func confirmPairing() {
        queue.async { [self] in
            guard let keys, case .pairing = state else { return }
            confirmedHere = true
            try? trust.trust(TrustedDevice(publicKey: keys.peerIdentityKey, name: keys.peerName))
            advance()
        }
    }

    /// Sends a message to the Mac once the session is connected. Safe from any thread.
    public func send(_ message: ControlMessage) {
        queue.async { [self] in
            guard case .connected = state else { return }
            control.send(message)
        }
    }

    // MARK: - Control

    private func handle(_ message: ControlMessage) {
        switch message {
        case let .helloAck(server):
            do {
                let (auth, keys) = try handshake.receive(server)
                control.send(.auth(auth))
                control.installCipher(keys.makeControlCipher())
                self.keys = keys
                confirmedHere = trust.isTrusted(keys.peerIdentityKey)
            } catch {
                control.cancel()
                finish(error == .versionMismatch(server.protocolVersion) ? "Version mismatch — update both apps." : "Handshake failed.")
            }
        case let .pairing(pairing):
            switch pairing {
            case .trusted, .approved: approvedByMac = true
            case .denied: return finish("The Mac declined pairing.")
            case .awaitingApproval: macIsAsking = true
            }
            advance()
        case let .sessionReady(info):
            sessionInfo = info
            advance()
        case let .pong(pong):
            if let sample = clock.add(sentAt: pong.echoedMicros, remoteAt: pong.replyMicros, receivedAt: HostClock.nowMicros()) {
                onRoundTrip?(Double(sample.rttMicros) / 1_000)
            }
        case let .error(info) where info.code == .busy || info.code == .versionMismatch:
            finish(info.message)
        default:
            guard case .connected = state else { return }
            onMessage?(message)
        }
    }

    /// Moves to `.connected` only when the Mac approved AND (the Mac was already trusted
    /// OR the user confirmed the code here).
    private func advance() {
        guard let keys else { return }
        guard approvedByMac, confirmedHere, let info = sessionInfo else {
            // Show the pairing code only when someone actually has to confirm it — not for the
            // instant between the handshake and a trusted Mac's "trusted" reply.
            if !confirmedHere || macIsAsking {
                state = .pairing(code: keys.pairingCode, macName: keys.peerName, confirmedHere: confirmedHere, approvedByMac: approvedByMac)
            }
            return
        }
        guard case .connected = state else {
            state = .connected(macName: keys.peerName, info: info)
            openMedia(info: info, keys: keys)
            return
        }
    }

    private func finish(_ reason: String) {
        timer?.cancel()
        timer = nil
        media?.cancel()
        media = nil
        if case .disconnected = state { return }
        state = .disconnected(reason: reason)
    }

    // MARK: - Media

    private func openMedia(info: SessionInfo, keys: SessionKeys) {
        guard let host = control.remoteHost, let port = NWEndpoint.Port(rawValue: info.mediaPort) else {
            return finish("Mac did not provide a media address.")
        }
        bindPacketizer = Packetizer(cipher: keys.makeOutboundMediaCipher())
        reassembler = FrameReassembler(cipher: keys.makeInboundMediaCipher(), frameInterval: frameInterval)
        let connection = NWConnection(host: host, port: port, using: NetworkParameters.media())
        media = connection
        connection.start(queue: queue)
        receiveMedia(on: connection)
        sendBind()
        startTimer()
        control.send(.requestKeyframe(.video))
    }

    private func sendBind() {
        guard let media, let datagram = try? bindPacketizer?.packetize(Data("bind".utf8), kind: .bind, ptsMicros: HostClock.nowMicros()).first else { return }
        media.send(content: datagram, completion: .idempotent)
    }

    private func receiveMedia(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self, error == nil, media === connection else { return }
            if let data { ingest(data) }
            receiveMedia(on: connection)
        }
    }

    private func ingest(_ datagram: Data) {
        let now = HostClock.nowMicros()
        updateJitter(now)
        guard var reassembler else { return }
        let events = reassembler.ingest(datagram, nowMicros: now)
        self.reassembler = reassembler
        handle(events, now: now)
    }

    private func handle(_ events: [ReassemblerEvent], now: UInt64) {
        for event in events {
            switch event {
            case let .frame(frame):
                lastSeen[frame.kind] = now
                onFrame?(frame)
            case let .keyframeNeeded(kind):
                lastSeen[kind] = now
                requestKeyframe(kind, now: now)
            }
        }
    }

    private func requestKeyframe(_ kind: MediaKind, now: UInt64) {
        guard now &- lastKeyframeRequest[kind, default: 0] > Self.keyframeRequestInterval else { return }
        lastKeyframeRequest[kind] = now
        control.send(.requestKeyframe(kind))
    }

    /// RFC 3550-style smoothed inter-arrival jitter, milliseconds.
    private func updateJitter(_ now: UInt64) {
        defer { lastMediaArrival = now }
        guard lastMediaArrival > 0 else { return }
        let delta = Double(now &- lastMediaArrival) / 1_000
        interArrivalJitter += (abs(delta - frameInterval * 1_000) - interArrivalJitter) / 16
    }

    /// Once per second: ping, stats, bind keep-alive, expiry and keyframe retries.
    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.bindInterval, repeating: Self.bindInterval)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    private func tick() {
        let now = HostClock.nowMicros()
        control.send(.ping(Ping(sentMicros: now)))
        sendBind()
        guard var reassembler else { return }
        let expired = reassembler.expire(nowMicros: now)
        let stats = reassembler.stats
        control.send(.stats(ReceiverStats(lossPercent: stats.lossRatio * 100, jitterMillis: interArrivalJitter,
                                          decodeMillis: decodeMillis)))
        reassembler.resetStats()
        self.reassembler = reassembler
        handle(expired, now: now)
        for kind in MediaKind.allCases where kind.isVideo && reassembler.isAwaitingKeyframe(kind) {
            // A stream that was switched off stops asking after 2 s of silence.
            if let seen = lastSeen[kind], now &- seen < Self.streamSilenceTimeout { requestKeyframe(kind, now: now) }
        }
    }
}
