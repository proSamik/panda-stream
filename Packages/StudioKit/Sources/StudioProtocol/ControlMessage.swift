//
//  ControlMessage.swift
//  StudioProtocol
//
//  Every message on the TCP control channel, encoded as JSON
//  `{"type": "<case>", "payload": {...}}`.
//

import Foundation

public enum ControlMessage: Sendable, Equatable {
    // Handshake (plain text)
    case hello(ClientHello)
    case helloAck(ServerHello)
    case auth(ClientAuth)
    // Session (encrypted from here on)
    case pairing(PairingState)
    case sessionReady(SessionInfo)
    case listSources
    case sources(SourceList)
    case selectSource(SourceSelection)
    case setVideoConfig(VideoConfig)
    case start
    case stop
    case privacy(Bool)
    /// Ask for a keyframe on one video stream (`.video` screen, `.cameraVideo` camera).
    case requestKeyframe(MediaKind)
    // v2: Mac cameras, microphones and system audio
    case listDevices
    case devices(DeviceList)
    case setCamera(DeviceSelection)
    case setMicrophone(DeviceSelection)
    case setSystemAudio(Bool)
    case stats(ReceiverStats)
    case senderState(SenderState)
    case ping(Ping)
    case pong(Pong)
    case cursor(CursorUpdate)
    case cursorImage(CursorImage)
    case click(ClickEvent)
    case error(ProtocolErrorInfo)

    /// Wire name of the message.
    public var type: String {
        switch self {
        case .hello: "hello"
        case .helloAck: "helloAck"
        case .auth: "auth"
        case .pairing: "pairing"
        case .sessionReady: "sessionReady"
        case .listSources: "listSources"
        case .sources: "sources"
        case .selectSource: "selectSource"
        case .setVideoConfig: "setVideoConfig"
        case .start: "start"
        case .stop: "stop"
        case .privacy: "privacy"
        case .requestKeyframe: "requestKeyframe"
        case .listDevices: "listDevices"
        case .devices: "devices"
        case .setCamera: "setCamera"
        case .setMicrophone: "setMicrophone"
        case .setSystemAudio: "setSystemAudio"
        case .stats: "stats"
        case .senderState: "senderState"
        case .ping: "ping"
        case .pong: "pong"
        case .cursor: "cursor"
        case .cursorImage: "cursorImage"
        case .click: "click"
        case .error: "error"
        }
    }

    /// Handshake messages are the only ones allowed before the channel is encrypted.
    public var isHandshake: Bool {
        switch self {
        case .hello, .helloAck, .auth: true
        default: false
        }
    }
}

extension ControlMessage: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case payload
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        func payload<T: Decodable>(_: T.Type = T.self) throws -> T { try c.decode(T.self, forKey: .payload) }

        switch type {
        case "hello": self = .hello(try payload())
        case "helloAck": self = .helloAck(try payload())
        case "auth": self = .auth(try payload())
        case "pairing": self = .pairing(try payload())
        case "sessionReady": self = .sessionReady(try payload())
        case "listSources": self = .listSources
        case "sources": self = .sources(try payload())
        case "selectSource": self = .selectSource(try payload())
        case "setVideoConfig": self = .setVideoConfig(try payload())
        case "start": self = .start
        case "stop": self = .stop
        case "privacy": self = .privacy(try payload())
        case "requestKeyframe": self = .requestKeyframe(try payload())
        case "listDevices": self = .listDevices
        case "devices": self = .devices(try payload())
        case "setCamera": self = .setCamera(try payload())
        case "setMicrophone": self = .setMicrophone(try payload())
        case "setSystemAudio": self = .setSystemAudio(try payload())
        case "stats": self = .stats(try payload())
        case "senderState": self = .senderState(try payload())
        case "ping": self = .ping(try payload())
        case "pong": self = .pong(try payload())
        case "cursor": self = .cursor(try payload())
        case "cursorImage": self = .cursorImage(try payload())
        case "click": self = .click(try payload())
        case "error": self = .error(try payload())
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown message type")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        switch self {
        case let .hello(p): try c.encode(p, forKey: .payload)
        case let .helloAck(p): try c.encode(p, forKey: .payload)
        case let .auth(p): try c.encode(p, forKey: .payload)
        case let .pairing(p): try c.encode(p, forKey: .payload)
        case let .sessionReady(p): try c.encode(p, forKey: .payload)
        case let .sources(p): try c.encode(p, forKey: .payload)
        case let .selectSource(p): try c.encode(p, forKey: .payload)
        case let .setVideoConfig(p): try c.encode(p, forKey: .payload)
        case let .privacy(p): try c.encode(p, forKey: .payload)
        case let .stats(p): try c.encode(p, forKey: .payload)
        case let .senderState(p): try c.encode(p, forKey: .payload)
        case let .ping(p): try c.encode(p, forKey: .payload)
        case let .pong(p): try c.encode(p, forKey: .payload)
        case let .cursor(p): try c.encode(p, forKey: .payload)
        case let .cursorImage(p): try c.encode(p, forKey: .payload)
        case let .click(p): try c.encode(p, forKey: .payload)
        case let .error(p): try c.encode(p, forKey: .payload)
        case let .requestKeyframe(p): try c.encode(p, forKey: .payload)
        case let .devices(p): try c.encode(p, forKey: .payload)
        case let .setCamera(p): try c.encode(p, forKey: .payload)
        case let .setMicrophone(p): try c.encode(p, forKey: .payload)
        case let .setSystemAudio(p): try c.encode(p, forKey: .payload)
        case .listSources, .listDevices, .start, .stop: break
        }
    }
}

public extension ControlMessage {
    /// JSON body for the wire (no length prefix).
    func jsonData() throws -> Data {
        try JSONEncoder().encode(self)
    }

    init(jsonData: Data) throws {
        self = try JSONDecoder().decode(ControlMessage.self, from: jsonData)
    }
}
