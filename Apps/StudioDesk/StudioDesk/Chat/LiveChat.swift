//
//  LiveChat.swift
//  StudioDesk
//
//  Twitch + YouTube live comments merged into one list for the streamer.
//  Settings are remembered; the YouTube API key lives in the Keychain (this device only).
//  Local builds can pre-fill everything from Config/Secrets.local.xcconfig (git-ignored).
//

import Foundation
import Observation
import StudioSecurity

@MainActor
@Observable
final class LiveChat {
    struct Settings: Codable, Equatable, Sendable {
        var twitchChannel = ""
        var youtubeHandle = ""
        /// Optional: a specific live video link/ID — skips the search (saves quota).
        var youtubeVideo = ""
    }

    private(set) var log = ChatLog()
    private(set) var twitchStatus: ChatStatus = .off
    private(set) var youtubeStatus: ChatStatus = .off
    private(set) var isRunning = false
    var settings: Settings {
        didSet { Self.settingsPreference.save(settings) }
    }

    var messages: [ChatMessage] { log.messages }
    var hasYouTubeKey: Bool { !(youtubeKey ?? "").isEmpty }

    private static let settingsPreference = StoredPreference<Settings>(key: "liveChat.v1")
    private static let keyAccount = "youtube-data-api-key"
    private let keychain: any SecureStore
    private var twitch: TwitchChatClient?
    private var youtube: YouTubeChatClient?

    init(keychain: any SecureStore) {
        self.keychain = keychain
        settings = Self.settingsPreference.load() ?? Settings()
        seedLocalDefaults()
    }

    // MARK: - Control

    func start() {
        stop()
        isRunning = true
        log.clear()
        if let channel = TwitchIRC.channel(settings.twitchChannel) {
            let client = TwitchChatClient(channel: channel, onMessages: onMain { $0.log.append($1) },
                                          onStatus: onMain { $0.twitchStatus = $1 })
            twitch = client
            client.start()
        }
        let handle = Self.normalizedHandle(settings.youtubeHandle)
        if !handle.isEmpty || !settings.youtubeVideo.isEmpty {
            let client = YouTubeChatClient(apiKey: youtubeKey ?? "", handle: handle, videoInput: settings.youtubeVideo,
                                           onMessages: onMain { $0.log.append($1) },
                                           onStatus: onMain { $0.youtubeStatus = $1 })
            youtube = client
            client.start()
        }
    }

    /// YouTube chat of the event StudioDesk created on Go Live: no search, works for unlisted and
    /// private streams, read with the Google sign-in.
    func connectYouTube(to event: YouTubeEvent, token: @escaping @Sendable () async throws -> String) {
        youtube?.stop()
        isRunning = true
        let client = YouTubeChatClient(apiKey: "", handle: "", videoInput: event.id, chatID: event.liveChatID, token: token,
                                       onMessages: onMain { $0.log.append($1) },
                                       onStatus: onMain { $0.youtubeStatus = $1 })
        youtube = client
        client.start()
    }

    func stop() {
        twitch?.stop()
        youtube?.stop()
        twitch = nil
        youtube = nil
        isRunning = false
    }

    // MARK: - YouTube key (Keychain)

    func saveYouTubeKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 200 else { return }
        try? keychain.set(Data(trimmed.utf8), for: Self.keyAccount)
    }

    func removeYouTubeKey() {
        try? keychain.remove(Self.keyAccount)
    }

    private var youtubeKey: String? {
        (try? keychain.data(for: Self.keyAccount)).flatMap { String(data: $0, encoding: .utf8) }
    }

    // MARK: - Helpers

    /// "samikpro", "@samikpro" and "youtube.com/@samikpro" all become "@samikpro".
    nonisolated static func normalizedHandle(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let last = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
        return last.hasPrefix("@") ? last : "@" + last
    }

    /// First launch of a local build: copy the git-ignored defaults (empty in public builds).
    private func seedLocalDefaults() {
        let info = Bundle.main.infoDictionary ?? [:]
        func value(_ key: String) -> String? {
            (info[key] as? String).flatMap { $0.isEmpty || $0.hasPrefix("$(") ? nil : $0 }
        }
        if settings.twitchChannel.isEmpty, let channel = value("StudioDeskTwitchChannel") { settings.twitchChannel = channel }
        if settings.youtubeHandle.isEmpty, let handle = value("StudioDeskYouTubeHandle") { settings.youtubeHandle = handle }
        if !hasYouTubeKey, let key = value("StudioDeskYouTubeAPIKey") { saveYouTubeKey(key) }
    }

    private func onMain<Value: Sendable>(_ apply: @escaping @MainActor (LiveChat, Value) -> Void) -> @Sendable (Value) -> Void {
        mainActorCallback(self, apply)
    }
}
