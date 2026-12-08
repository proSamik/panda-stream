//
//  YouTubeChat.swift
//  StudioDesk
//
//  Reads a YouTube live chat with the user's own YouTube Data API v3 key:
//  handle → channel → current live video → live chat → poll messages at the interval
//  YouTube asks for. Finding the live video costs ~100 quota units, so it is done once
//  (with a few retries while the stream starts), never continuously. The key is sent only
//  to googleapis.com, never logged, and requests carry the app's bundle ID so the key can
//  be restricted to this app in Google Cloud.
//

import Foundation

nonisolated enum YouTubeAPI {
    static let base = URL(string: "https://www.googleapis.com/youtube/v3/")!

    struct ChannelList: Decodable { let items: [Item]?; struct Item: Decodable { let id: String } }
    struct SearchList: Decodable { let items: [Item]?; struct Item: Decodable { let id: ID }; struct ID: Decodable { let videoId: String? } }
    struct VideoList: Decodable {
        let items: [Item]?
        struct Item: Decodable { let liveStreamingDetails: Details? }
        struct Details: Decodable { let activeLiveChatId: String? }
    }
    struct MessageList: Decodable {
        let nextPageToken: String?
        let pollingIntervalMillis: Int?
        let items: [Item]
        struct Item: Decodable {
            let id: String
            let snippet: Snippet
            let authorDetails: Author
        }
        struct Snippet: Decodable { let displayMessage: String?; let publishedAt: Date? }
        struct Author: Decodable { let displayName: String; let isChatOwner: Bool?; let isChatModerator: Bool? }
    }
    struct ErrorBody: Decodable { let error: Detail; struct Detail: Decodable { let message: String; let errors: [Reason]? }; struct Reason: Decodable { let reason: String? } }

    enum Failure: LocalizedError, Equatable {
        case missingKey
        case notFound(String)
        case api(String, reason: String?)

        var errorDescription: String? {
            switch self {
            case .missingKey: "Add your YouTube Data API key in Settings."
            case let .notFound(what): what
            case let .api(message, _): message
            }
        }
    }

    /// Accepts a video ID or any YouTube video/live URL.
    static func videoID(from input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let isID = { (s: Substring) in s.count == 11 && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }
        if isID(Substring(text)) { return text }
        guard let url = URLComponents(string: text), let host = url.host?.lowercased(),
              host.hasSuffix("youtube.com") || host == "youtu.be" else { return nil }
        if let v = url.queryItems?.first(where: { $0.name == "v" })?.value, isID(Substring(v)) { return v }
        return url.path.split(separator: "/").last(where: isID).map(String.init)
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func messages(from list: MessageList) -> [ChatMessage] {
        list.items.compactMap { item in
            guard let text = item.snippet.displayMessage, !text.isEmpty else { return nil }
            return ChatMessage(id: item.id, platform: .youtube, author: item.authorDetails.displayName, text: text,
                               isModerator: item.authorDetails.isChatOwner == true || item.authorDetails.isChatModerator == true,
                               date: item.snippet.publishedAt ?? .now)
        }
    }
}

nonisolated final class YouTubeChatClient: @unchecked Sendable {
    static let findAttempts = 10
    static let findRetry: Duration = .seconds(60)
    static let minimumPoll: Duration = .seconds(2)

    private let apiKey: String
    private let handle: String
    private let videoInput: String?
    private let onMessages: @Sendable ([ChatMessage]) -> Void
    private let onStatus: @Sendable (ChatStatus) -> Void
    private var task: Task<Void, Never>?

    init(apiKey: String, handle: String, videoInput: String?, onMessages: @escaping @Sendable ([ChatMessage]) -> Void,
         onStatus: @escaping @Sendable (ChatStatus) -> Void) {
        self.apiKey = apiKey
        self.handle = handle
        self.videoInput = videoInput
        self.onMessages = onMessages
        self.onStatus = onStatus
    }

    func start() {
        task?.cancel()
        task = Task { [self] in
            do {
                onStatus(.connecting)
                let chatID = try await findLiveChat()
                try await poll(chatID)
            } catch is CancellationError {
            } catch {
                onStatus(.failed(error.localizedDescription))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        onStatus(.off)
    }

    // MARK: - Private

    private func findLiveChat() async throws -> String {
        guard !apiKey.isEmpty else { throw YouTubeAPI.Failure.missingKey }
        if let input = videoInput, !input.isEmpty {
            guard let id = YouTubeAPI.videoID(from: input) else { throw YouTubeAPI.Failure.notFound("That isn’t a YouTube video link.") }
            return try await liveChatID(videoID: id)
        }
        let channels: YouTubeAPI.ChannelList = try await get("channels", ["part": "id", "forHandle": handle])
        guard let channelID = channels.items?.first?.id else { throw YouTubeAPI.Failure.notFound("No YouTube channel \(handle).") }
        for attempt in 1 ... Self.findAttempts {
            let search: YouTubeAPI.SearchList = try await get("search", ["part": "id", "channelId": channelID,
                                                                         "eventType": "live", "type": "video"])
            if let videoID = search.items?.first?.id.videoId { return try await liveChatID(videoID: videoID) }
            onStatus(.waiting("\(handle) isn’t live yet — checking again (\(attempt)/\(Self.findAttempts))"))
            try await Task.sleep(for: Self.findRetry)
        }
        throw YouTubeAPI.Failure.notFound("\(handle) isn’t live. Paste the video link in Settings to connect.")
    }

    private func liveChatID(videoID: String) async throws -> String {
        let videos: YouTubeAPI.VideoList = try await get("videos", ["part": "liveStreamingDetails", "id": videoID])
        guard let chat = videos.items?.first?.liveStreamingDetails?.activeLiveChatId else {
            throw YouTubeAPI.Failure.notFound("That video has no live chat right now.")
        }
        return chat
    }

    private func poll(_ chatID: String) async throws {
        var pageToken: String?
        onStatus(.live(handle))
        while !Task.isCancelled {
            var query = ["liveChatId": chatID, "part": "snippet,authorDetails", "maxResults": "200"]
            query["pageToken"] = pageToken
            let page: YouTubeAPI.MessageList = try await get("liveChat/messages", query)
            pageToken = page.nextPageToken
            let messages = YouTubeAPI.messages(from: page)
            if !messages.isEmpty { onMessages(messages) }
            let wait = Duration.milliseconds(page.pollingIntervalMillis ?? 5_000)
            try await Task.sleep(for: max(wait, Self.minimumPoll))
        }
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String]) async throws -> T {
        var components = URLComponents(url: YouTubeAPI.base.appending(path: path), resolvingAgainstBaseURL: false)!
        components.queryItems = (query.merging(["key": apiKey]) { $1 }).map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            let body = try? YouTubeAPI.decoder().decode(YouTubeAPI.ErrorBody.self, from: data)
            throw YouTubeAPI.Failure.api(body?.error.message ?? "YouTube returned an error.", reason: body?.error.errors?.first?.reason)
        }
        return try YouTubeAPI.decoder().decode(T.self, from: data)
    }
}
