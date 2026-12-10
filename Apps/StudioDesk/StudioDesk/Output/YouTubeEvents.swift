//
//  YouTubeEvents.swift
//  StudioDesk
//
//  Go Live on YouTube the way OBS does with a connected account: find the YouTube stream that
//  owns the stream key, reuse an upcoming event already bound to it (e.g. made in YouTube
//  Studio) or create one (title, visibility, auto-start/stop) and bind it. YouTube then starts
//  the event as soon as video arrives and ends it when the video stops.
//  Without this, a stream key whose last event has ended has nowhere to go: YouTube receives
//  the video but viewers see "offline".
//

import Foundation

nonisolated struct YouTubeEvent: Equatable, Sendable {
    let id: String
    let title: String
    let privacy: YouTubePrivacy
    let liveChatID: String?

    var url: URL { URL(string: "https://youtube.com/live/\(id)")! }
}

nonisolated enum YouTubePrivacy: String, CaseIterable, Codable, Identifiable, Sendable {
    case unlisted, `private`, `public`

    var id: String { rawValue }
    var title: String {
        switch self {
        case .unlisted: "Unlisted"
        case .private: "Private"
        case .public: "Public"
        }
    }
}

/// Title and visibility for events StudioDesk creates. Remembered between launches.
nonisolated struct YouTubeEventSettings: Codable, Equatable, Sendable {
    var title = "Panda Stream Live"
    var privacy = YouTubePrivacy.unlisted
}

nonisolated struct YouTubeEvents: Sendable {
    struct Stream: Equatable, Sendable { let id: String; let title: String }

    enum Failure: LocalizedError, Equatable {
        case keyNotOnAccount
        case needsPermission
        case api(String)

        var errorDescription: String? {
            switch self {
            case .keyNotOnAccount: "This stream key isn’t on the YouTube channel you signed in with."
            case .needsPermission: "Sign in with Google again to let Panda Stream create YouTube live events."
            case let .api(message): message
            }
        }
    }

    /// Returns an access token; `true` forces a refresh (after a 401).
    let token: @Sendable (_ forceRefresh: Bool) async throws -> String

    // MARK: - Responses

    struct StreamList: Decodable, Sendable {
        let items: [Item]?
        struct Item: Decodable, Sendable { let id: String; let snippet: Snippet?; let cdn: CDN? }
        struct Snippet: Decodable, Sendable { let title: String? }
        struct CDN: Decodable, Sendable { let ingestionInfo: Ingestion? }
        struct Ingestion: Decodable, Sendable { let streamName: String? }
    }

    struct BroadcastList: Decodable, Sendable { let items: [Broadcast]? }
    struct Broadcast: Decodable, Sendable {
        let id: String
        let snippet: Snippet?
        let status: Status?
        let contentDetails: Details?
        struct Snippet: Decodable, Sendable { let title: String?; let liveChatId: String? }
        struct Status: Decodable, Sendable { let privacyStatus: String?; let lifeCycleStatus: String? }
        struct Details: Decodable, Sendable { let boundStreamId: String? }

        var event: YouTubeEvent {
            YouTubeEvent(id: id, title: snippet?.title ?? "", privacy: YouTubePrivacy(rawValue: status?.privacyStatus ?? "") ?? .unlisted,
                         liveChatID: snippet?.liveChatId)
        }
    }

    // MARK: - Pure helpers (tested)

    static func stream(in list: StreamList, key: String) -> Stream? {
        list.items?.first { $0.cdn?.ingestionInfo?.streamName == key }.map { Stream(id: $0.id, title: $0.snippet?.title ?? "") }
    }

    /// An event that will go live when video arrives on `streamID`.
    static func reusable(in list: BroadcastList, streamID: String) -> Broadcast? {
        list.items?.first { $0.contentDetails?.boundStreamId == streamID && ["created", "ready"].contains($0.status?.lifeCycleStatus ?? "") }
    }

    static func insertBody(_ settings: YouTubeEventSettings, now: Date) throws -> Data {
        let title = settings.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let body: [String: Any] = [
            "snippet": ["title": String((title.isEmpty ? YouTubeEventSettings().title : title).prefix(100)),
                        "scheduledStartTime": ISO8601DateFormatter().string(from: now)],
            "status": ["privacyStatus": settings.privacy.rawValue, "selfDeclaredMadeForKids": false],
            "contentDetails": ["enableAutoStart": true, "enableAutoStop": true],
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    // MARK: - API

    /// The YouTube stream (by its name in Studio) that this key belongs to, or nil.
    func stream(forKey key: String) async throws -> Stream? {
        let list: StreamList = try await call("GET", "liveStreams", ["part": "id,snippet,cdn", "mine": "true", "maxResults": "50"])
        return Self.stream(in: list, key: key)
    }

    /// The event viewers will see once video arrives — reused or newly created and bound.
    func prepare(key: String, settings: YouTubeEventSettings, now: Date = .now) async throws -> YouTubeEvent {
        guard let stream = try await stream(forKey: key) else { throw Failure.keyNotOnAccount }
        let upcoming: BroadcastList = try await call("GET", "liveBroadcasts", ["part": "id,snippet,status,contentDetails",
                                                                              "broadcastStatus": "upcoming", "maxResults": "50"])
        if let existing = Self.reusable(in: upcoming, streamID: stream.id) { return existing.event }
        let created: Broadcast = try await call("POST", "liveBroadcasts", ["part": "id,snippet,status,contentDetails"],
                                                body: Self.insertBody(settings, now: now))
        let _: Broadcast = try await call("POST", "liveBroadcasts/bind", ["id": created.id, "streamId": stream.id, "part": "id,contentDetails"])
        return created.event
    }

    /// The `liveBroadcasts/transition` query that ends event `id`.
    static func endQuery(id: String) -> [String: String] {
        ["broadcastStatus": "complete", "id": id, "part": "id,status"]
    }

    /// Ends the event now. Fails harmlessly if it never went live (it stays "ready" and the
    /// next Go Live reuses it) or YouTube already ended it.
    func end(id: String) async throws {
        let _: Broadcast = try await call("POST", "liveBroadcasts/transition", Self.endQuery(id: id))
    }

    private func call<T: Decodable>(_ method: String, _ path: String, _ query: [String: String], body: Data? = nil,
                                    retrying: Bool = true) async throws -> T {
        var components = URLComponents(url: YouTubeAPI.base.appending(path: path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.setValue("Bearer " + (try await token(!retrying)), forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, retrying { return try await call(method, path, query, body: body, retrying: false) }
        guard (200 ..< 300).contains(status) else {
            let error = try? YouTubeAPI.decoder().decode(YouTubeAPI.ErrorBody.self, from: data)
            let reason = error?.error.errors?.first?.reason ?? ""
            let scopeProblem = status == 403 && (error?.error.message ?? "").localizedCaseInsensitiveContains("scope")
            if reason == "insufficientPermissions" || scopeProblem {
                throw Failure.needsPermission
            }
            throw Failure.api(error?.error.message ?? "YouTube returned an error (\(status)).")
        }
        return try YouTubeAPI.decoder().decode(T.self, from: data)
    }
}
