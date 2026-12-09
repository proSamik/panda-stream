//
//  YouTubeIngest.swift
//  StudioDesk
//
//  While streaming to YouTube, asks YouTube every 20 s whether it is receiving our video
//  (liveStreams.list, 1 quota unit). The stream is matched to the stream key on this iPad;
//  the key never leaves the device for this — only the comparison happens here.
//

import Foundation

nonisolated enum IngestStatus: Equatable, Sendable {
    enum Health: String, Sendable { case good, ok, bad, noData }

    /// Signed in, no answer from YouTube yet.
    case checking
    /// YouTube has the stream but isn't getting video (yet).
    case waiting
    /// YouTube is receiving the stream.
    case receiving(Health)
    /// No stream on the signed-in account uses this stream key.
    case otherAccount
    case failed(String)

    struct StreamList: Decodable, Sendable {
        let items: [Item]?
        struct Item: Decodable, Sendable { let cdn: CDN?; let status: Status? }
        struct CDN: Decodable, Sendable { let ingestionInfo: Ingestion? }
        struct Ingestion: Decodable, Sendable { let streamName: String? }
        struct Status: Decodable, Sendable { let streamStatus: String?; let healthStatus: HealthStatus? }
        struct HealthStatus: Decodable, Sendable { let status: String? }
    }

    static func from(_ list: StreamList, streamKey: String) -> IngestStatus {
        guard let stream = list.items?.first(where: { $0.cdn?.ingestionInfo?.streamName == streamKey }) else {
            return .otherAccount
        }
        guard stream.status?.streamStatus == "active" else { return .waiting }
        return .receiving(Health(rawValue: stream.status?.healthStatus?.status ?? "") ?? .noData)
    }
}

nonisolated final class YouTubeIngestMonitor: @unchecked Sendable {
    static let interval: Duration = .seconds(20)

    private let streamKey: String
    private let token: @Sendable (_ forceRefresh: Bool) async throws -> String
    private let onStatus: @Sendable (IngestStatus) -> Void
    private var task: Task<Void, Never>?

    init(streamKey: String, token: @escaping @Sendable (Bool) async throws -> String,
         onStatus: @escaping @Sendable (IngestStatus) -> Void) {
        self.streamKey = streamKey
        self.token = token
        self.onStatus = onStatus
    }

    func start() {
        task?.cancel()
        task = Task { [self] in
            onStatus(.checking)
            while !Task.isCancelled {
                do {
                    onStatus(IngestStatus.from(try await fetch(), streamKey: streamKey))
                } catch is CancellationError {
                    return
                } catch {
                    onStatus(.failed(error.localizedDescription))
                }
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func fetch(retrying: Bool = true) async throws -> IngestStatus.StreamList {
        var components = URLComponents(url: YouTubeAPI.base.appending(path: "liveStreams"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "part", value: "cdn,status"), URLQueryItem(name: "mine", value: "true"),
                                 URLQueryItem(name: "maxResults", value: "50")]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer " + (try await token(!retrying)), forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, retrying { return try await fetch(retrying: false) }   // token revoked or expired early
        guard (200 ..< 300).contains(status) else {
            let body = try? YouTubeAPI.decoder().decode(YouTubeAPI.ErrorBody.self, from: data)
            throw YouTubeAPI.Failure.api(body?.error.message ?? "YouTube returned an error.", reason: body?.error.errors?.first?.reason)
        }
        return try YouTubeAPI.decoder().decode(IngestStatus.StreamList.self, from: data)
    }
}
