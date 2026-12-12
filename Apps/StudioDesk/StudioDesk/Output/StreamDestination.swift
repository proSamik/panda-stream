//
//  StreamDestination.swift
//  StudioDesk
//
//  Where the program goes. Presets use RTMPS (TLS) only. Stream keys are secrets:
//  they live in the Keychain (this device only) and are never logged or saved to files.
//

import Foundation
import StudioSecurity

nonisolated struct StreamDestination: Codable, Hashable, Sendable {
    enum Platform: String, Codable, CaseIterable, Identifiable, Sendable {
        case twitch
        case youtube
        case custom

        var id: String { rawValue }

        var title: String {
            switch self {
            case .twitch: "Twitch"
            case .youtube: "YouTube"
            case .custom: "Custom RTMP(S)"
            }
        }

        var presetURL: String? {
            switch self {
            case .twitch: "rtmps://live.twitch.tv/app"
            case .youtube: "rtmps://a.rtmps.youtube.com/live2"
            case .custom: nil
            }
        }
    }

    enum Validation: Equatable, Sendable {
        case valid(encrypted: Bool)
        case invalid(String)
    }

    var platform: Platform = .twitch
    var customURL = ""

    var url: String { platform.presetURL ?? customURL.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Keychain account for this platform's key.
    var keyAccount: String { "stream-key.\(platform.rawValue)" }

    var validation: Validation { Self.validate(url) }

    static func validate(_ string: String) -> Validation {
        guard let components = URLComponents(string: string), let scheme = components.scheme?.lowercased() else {
            return .invalid("Enter a server URL starting with rtmps://")
        }
        guard ["rtmp", "rtmps"].contains(scheme) else { return .invalid("Only rtmp:// and rtmps:// servers are supported.") }
        guard let host = components.host, !host.isEmpty else { return .invalid("The server URL has no host.") }
        // Credentials belong in the stream key (Keychain), never in a URL that could be shown or logged.
        guard components.user == nil, components.password == nil else { return .invalid("Don’t put a password in the URL.") }
        return .valid(encrypted: scheme == "rtmps")
    }

    static func isPlausibleKey(_ key: String) -> Bool {
        (1 ... 512).contains(key.count) && key.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
    }
}

/// Video bitrate of the stream sent to the destination. The program is always 1080p at 30 fps.
nonisolated enum StreamBitrate: Int, Codable, CaseIterable, Identifiable, Sendable {
    case mbps6 = 6_000_000
    case mbps10 = 10_000_000
    case mbps15 = 15_000_000

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .mbps6: "6 Mbps (Twitch)"
        case .mbps10: "10 Mbps (YouTube 1080p)"
        case .mbps15: "15 Mbps (best quality)"
        }
    }

    /// Twitch recommends 6 Mbps at most; YouTube recommends 10 Mbps for 1080p.
    static func recommended(for platform: StreamDestination.Platform) -> StreamBitrate {
        platform == .twitch ? .mbps6 : .mbps10
    }
}

/// Stream keys in the Keychain — the same audited store used for device identities.
nonisolated struct StreamKeyStore: Sendable {
    let store: any SecureStore

    static func standard() -> StreamKeyStore {
        StreamKeyStore(store: KeychainStore(service: (Bundle.main.bundleIdentifier ?? "StudioDesk") + ".stream-keys"))
    }

    func key(for destination: StreamDestination) -> String? {
        (try? store.data(for: destination.keyAccount)).flatMap { String(data: $0, encoding: .utf8) }
    }

    func save(_ key: String, for destination: StreamDestination) throws {
        try store.set(Data(key.utf8), for: destination.keyAccount)
    }

    func remove(for destination: StreamDestination) throws {
        try store.remove(destination.keyAccount)
    }
}
