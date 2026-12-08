//
//  ControlPayloads.swift
//  StudioProtocol
//
//  Payload types carried by `ControlMessage`. Everything that arrives from the network
//  is untrusted: numeric fields are clamped by `validated()` / custom decoders.
//

import Foundation

// MARK: - Handshake (plain text, before keys exist — see StudioSecurity/Handshake)

/// iPad → Mac. The ephemeral key is only *committed to* here and revealed in `ClientAuth`,
/// which stops a man-in-the-middle from grinding keys to fake a matching pairing code.
public struct ClientHello: Codable, Sendable, Equatable {
    public var protocolVersion: UInt8
    public var deviceName: String
    /// Long-term Ed25519 identity public key (32 bytes).
    public var identityKey: Data
    /// SHA-256(ephemeralKey ‖ nonce) (32 bytes).
    public var commitment: Data

    public init(protocolVersion: UInt8 = ProtocolConstants.version, deviceName: String, identityKey: Data, commitment: Data) {
        self.protocolVersion = protocolVersion
        self.deviceName = deviceName
        self.identityKey = identityKey
        self.commitment = commitment
    }
}

/// Mac → iPad.
public struct ServerHello: Codable, Sendable, Equatable {
    public var protocolVersion: UInt8
    public var deviceName: String
    public var identityKey: Data
    /// X25519 ephemeral public key (32 bytes).
    public var ephemeralKey: Data
    /// 32 random bytes.
    public var nonce: Data
    /// Ed25519 signature over the transcript so far.
    public var signature: Data

    public init(protocolVersion: UInt8 = ProtocolConstants.version, deviceName: String, identityKey: Data,
                ephemeralKey: Data, nonce: Data, signature: Data) {
        self.protocolVersion = protocolVersion
        self.deviceName = deviceName
        self.identityKey = identityKey
        self.ephemeralKey = ephemeralKey
        self.nonce = nonce
        self.signature = signature
    }
}

/// iPad → Mac. Reveals the committed ephemeral key and signs the full transcript.
public struct ClientAuth: Codable, Sendable, Equatable {
    public var ephemeralKey: Data
    public var nonce: Data
    public var signature: Data

    public init(ephemeralKey: Data, nonce: Data, signature: Data) {
        self.ephemeralKey = ephemeralKey
        self.nonce = nonce
        self.signature = signature
    }
}

// MARK: - Session

public enum PairingState: String, Codable, Sendable {
    /// Known device — no prompt needed.
    case trusted
    /// New device — the Mac user must compare the code and click Allow.
    case awaitingApproval
    case approved
    case denied
}

public struct DisplayInfo: Codable, Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var scale: Double

    public init(width: Int, height: Int, scale: Double) {
        self.width = width
        self.height = height
        self.scale = scale
    }
}

/// Mac → iPad after the device is trusted: where to send the UDP bind and what's on screen.
public struct SessionInfo: Codable, Sendable, Equatable {
    public var mediaPort: UInt16
    public var display: DisplayInfo

    public init(mediaPort: UInt16, display: DisplayInfo) {
        self.mediaPort = mediaPort
        self.display = display
    }
}

// MARK: - Sources

/// Small JPEG preview of a capture source (v2). Oversized thumbnails are discarded on arrival.
public enum SourceThumbnail {
    public static let maxBytes = 24 * 1024

    static func validated(_ data: Data?) -> Data? {
        guard let data, !data.isEmpty, data.count <= maxBytes else { return nil }
        return data
    }
}

public struct DisplaySource: Codable, Sendable, Hashable, Identifiable {
    public var id: UInt32
    public var name: String
    public var width: Int
    public var height: Int
    public var thumbnail: Data?

    public init(id: UInt32, name: String, width: Int, height: Int, thumbnail: Data? = nil) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.thumbnail = SourceThumbnail.validated(thumbnail)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UInt32.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
                  width: try c.decode(Int.self, forKey: .width), height: try c.decode(Int.self, forKey: .height),
                  thumbnail: try c.decodeIfPresent(Data.self, forKey: .thumbnail))
    }
}

public struct WindowSource: Codable, Sendable, Hashable, Identifiable {
    public var id: UInt32
    public var appName: String
    public var title: String
    public var thumbnail: Data?

    public init(id: UInt32, appName: String, title: String, thumbnail: Data? = nil) {
        self.id = id
        self.appName = appName
        self.title = title
        self.thumbnail = SourceThumbnail.validated(thumbnail)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UInt32.self, forKey: .id), appName: try c.decode(String.self, forKey: .appName),
                  title: try c.decode(String.self, forKey: .title),
                  thumbnail: try c.decodeIfPresent(Data.self, forKey: .thumbnail))
    }
}

public struct AppSource: Codable, Sendable, Hashable, Identifiable {
    public var id: String { bundleID }
    public var bundleID: String
    public var name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

public struct SourceList: Codable, Sendable, Equatable {
    public var displays: [DisplaySource]
    public var windows: [WindowSource]
    public var apps: [AppSource]

    public init(displays: [DisplaySource] = [], windows: [WindowSource] = [], apps: [AppSource] = []) {
        self.displays = displays
        self.windows = windows
        self.apps = apps
    }
}

public enum SourceSelection: Codable, Sendable, Hashable {
    case display(id: UInt32, excludedBundleIDs: [String])
    case window(id: UInt32)
}

// MARK: - Mac cameras and microphones (v2)

public struct CaptureDeviceInfo: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case builtIn
        case external
        case continuity
    }

    public var id: String
    public var name: String
    public var kind: Kind

    public init(id: String, name: String, kind: Kind) {
        self.id = String(id.prefix(256))
        self.name = String(name.prefix(80))
        self.kind = kind
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
                  kind: try c.decode(Kind.self, forKey: .kind))
    }
}

public struct DeviceList: Codable, Sendable, Equatable {
    public static let maxDevices = 32

    public var cameras: [CaptureDeviceInfo]
    public var microphones: [CaptureDeviceInfo]

    public init(cameras: [CaptureDeviceInfo] = [], microphones: [CaptureDeviceInfo] = []) {
        self.cameras = Array(cameras.prefix(Self.maxDevices))
        self.microphones = Array(microphones.prefix(Self.maxDevices))
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(cameras: try c.decode([CaptureDeviceInfo].self, forKey: .cameras),
                  microphones: try c.decode([CaptureDeviceInfo].self, forKey: .microphones))
    }
}

/// Which Mac camera or microphone to stream; `deviceID == nil` turns it off.
public struct DeviceSelection: Codable, Sendable, Hashable {
    public var deviceID: String?

    public static let off = DeviceSelection(deviceID: nil)

    public init(deviceID: String?) {
        self.deviceID = deviceID.map { String($0.prefix(256)) }
    }
}

// MARK: - Quality

public enum VideoCodec: String, Codable, Sendable, CaseIterable {
    case hevc
    case h264
}

public struct VideoConfig: Codable, Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var fps: Int
    public var bitrate: Int
    public var codec: VideoCodec

    public static let allowedFPS = [30, 60]
    public static let bitrateRange = 1_000_000 ... 50_000_000
    public static let maxWidth = 2_560

    /// Brief default: 1440p60 HEVC at 15 Mbps.
    public static let `default` = VideoConfig(width: 2_560, height: 1_440, fps: 60, bitrate: 15_000_000, codec: .hevc)

    public init(width: Int, height: Int, fps: Int, bitrate: Int, codec: VideoCodec) {
        self.width = width
        self.height = height
        self.fps = fps
        self.bitrate = bitrate
        self.codec = codec
    }

    /// Clamps untrusted values into what the encoder supports. Dimensions are kept even.
    public func validated() -> VideoConfig {
        let w = min(max(width, 320), Self.maxWidth) & ~1
        let h = min(max(height, 180), 1_600) & ~1
        let f = Self.allowedFPS.min { abs($0 - fps) < abs($1 - fps) } ?? 30
        let b = min(max(bitrate, Self.bitrateRange.lowerBound), Self.bitrateRange.upperBound)
        return VideoConfig(width: w, height: h, fps: f, bitrate: b, codec: codec)
    }
}

// MARK: - Telemetry

public struct ReceiverStats: Codable, Sendable, Equatable {
    /// 0…100
    public var lossPercent: Double
    public var jitterMillis: Double
    public var decodeMillis: Double

    public init(lossPercent: Double, jitterMillis: Double, decodeMillis: Double) {
        self.lossPercent = lossPercent
        self.jitterMillis = jitterMillis
        self.decodeMillis = decodeMillis
    }
}

public struct Ping: Codable, Sendable, Equatable {
    public var sentMicros: UInt64
    public init(sentMicros: UInt64) { self.sentMicros = sentMicros }
}

public struct Pong: Codable, Sendable, Equatable {
    public var echoedMicros: UInt64
    public var replyMicros: UInt64
    public init(echoedMicros: UInt64, replyMicros: UInt64) {
        self.echoedMicros = echoedMicros
        self.replyMicros = replyMicros
    }
}

public enum SenderState: String, Codable, Sendable {
    case idle
    case streaming
    case paused
    case privacy
    case permissionMissing
}

// MARK: - Input events (Mac → iPad, timestamps are Mac host micros)

public struct CursorUpdate: Codable, Sendable, Equatable {
    public var position: NormalizedPoint
    public var ptsMicros: UInt64
    public var visible: Bool

    public init(position: NormalizedPoint, ptsMicros: UInt64, visible: Bool) {
        self.position = position
        self.ptsMicros = ptsMicros
        self.visible = visible
    }
}

public struct CursorImage: Codable, Sendable, Equatable {
    public static let maxPNGBytes = 256 * 1024

    public var png: Data
    /// Hotspot in 0…1 of the image.
    public var hotspot: NormalizedPoint
    /// Size in points on the Mac, to scale the sprite consistently.
    public var pointWidth: Double
    public var pointHeight: Double

    public init(png: Data, hotspot: NormalizedPoint, pointWidth: Double, pointHeight: Double) {
        self.png = png
        self.hotspot = hotspot
        self.pointWidth = pointWidth
        self.pointHeight = pointHeight
    }

    public var isValid: Bool {
        !png.isEmpty && png.count <= Self.maxPNGBytes &&
            (1 ... 512).contains(pointWidth) && (1 ... 512).contains(pointHeight)
    }
}

public enum MouseButton: String, Codable, Sendable {
    case left
    case right
}

public struct ClickEvent: Codable, Sendable, Equatable {
    public var position: NormalizedPoint
    public var button: MouseButton
    public var ptsMicros: UInt64

    public init(position: NormalizedPoint, button: MouseButton, ptsMicros: UInt64) {
        self.position = position
        self.button = button
        self.ptsMicros = ptsMicros
    }
}

public struct ProtocolErrorInfo: Codable, Sendable, Equatable {
    public enum Code: String, Codable, Sendable {
        case versionMismatch
        case notAuthorized
        case pairingDenied
        case busy
        case captureFailed
        case permissionMissing
        case invalidRequest
    }

    public var code: Code
    public var message: String

    public init(code: Code, message: String) {
        self.code = code
        self.message = String(message.prefix(500))
    }
}
