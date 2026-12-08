//
//  TwitchChat.swift
//  StudioDesk
//
//  Reads a Twitch channel's chat anonymously over Twitch's public IRC WebSocket
//  (`justinfanNNNNN` login): no account, no token, read-only. Reconnects with backoff.
//

import Foundation

nonisolated enum TwitchIRC {
    enum Line: Equatable, Sendable {
        case ping(String)
        case message(ChatMessage)
        case other
    }

    /// Channel names are 1…25 of a–z, 0–9 and _. Anything else is rejected.
    static func channel(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "@", with: "").replacingOccurrences(of: "#", with: "")
        guard (1 ... 25).contains(name.count),
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
        return name
    }

    /// Parses one IRC line (with IRCv3 tags).
    static func parse(_ line: String) -> Line {
        if line.hasPrefix("PING") { return .ping(String(line.dropFirst(5))) }
        var rest = Substring(line)
        var tags: [String: String] = [:]
        if rest.hasPrefix("@"), let space = rest.firstIndex(of: " ") {
            for pair in rest[rest.index(after: rest.startIndex) ..< space].split(separator: ";") {
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                tags[String(parts[0])] = parts.count > 1 ? unescape(String(parts[1])) : ""
            }
            rest = rest[rest.index(after: space)...]
        }
        guard rest.hasPrefix(":"), let commandStart = rest.firstIndex(of: " ") else { return .other }
        let prefix = rest[rest.index(after: rest.startIndex) ..< commandStart]
        let afterPrefix = rest[rest.index(after: commandStart)...]
        guard afterPrefix.hasPrefix("PRIVMSG "), let textStart = afterPrefix.range(of: " :") else { return .other }
        let text = String(afterPrefix[textStart.upperBound...])
        let login = String(prefix.split(separator: "!").first ?? "")
        let author = tags["display-name"].flatMap { $0.isEmpty ? nil : $0 } ?? login
        let id = tags["id"] ?? UUID().uuidString
        let isMod = tags["mod"] == "1" || (tags["badges"] ?? "").contains("broadcaster")
        let color = tags["color"].flatMap { $0.hasPrefix("#") && $0.count == 7 ? $0 : nil }
        return .message(ChatMessage(id: id, platform: .twitch, author: author, text: text, color: color, isModerator: isMod))
    }

    private static func unescape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\s", with: " ").replacingOccurrences(of: "\\:", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }
}

/// One anonymous connection to a channel's chat.
nonisolated final class TwitchChatClient: @unchecked Sendable {
    static let url = URL(string: "wss://irc-ws.chat.twitch.tv:443")!

    private let channel: String
    private let onMessages: @Sendable ([ChatMessage]) -> Void
    private let onStatus: @Sendable (ChatStatus) -> Void
    private var task: Task<Void, Never>?

    init(channel: String, onMessages: @escaping @Sendable ([ChatMessage]) -> Void,
         onStatus: @escaping @Sendable (ChatStatus) -> Void) {
        self.channel = channel
        self.onMessages = onMessages
        self.onStatus = onStatus
    }

    func start() {
        task?.cancel()
        task = Task { [channel, onMessages, onStatus] in
            var attempt = 0
            while !Task.isCancelled {
                onStatus(.connecting)
                let socket = URLSession.shared.webSocketTask(with: Self.url)
                socket.resume()
                do {
                    for line in ["CAP REQ :twitch.tv/tags", "PASS SCHMOOPIIE",
                                 "NICK justinfan\(Int.random(in: 10_000 ... 99_999))", "JOIN #\(channel)"] {
                        try await socket.send(.string(line))
                    }
                    onStatus(.live("#\(channel)"))
                    attempt = 0
                    // Stopping closes the socket at once instead of waiting for the next message.
                    try await withTaskCancellationHandler {
                        while !Task.isCancelled {
                            guard case let .string(text) = try await socket.receive() else { continue }
                            var batch: [ChatMessage] = []
                            for line in text.split(separator: "\r\n") {
                                switch TwitchIRC.parse(String(line)) {
                                case let .ping(server): try await socket.send(.string("PONG \(server)"))
                                case let .message(message): batch.append(message)
                                case .other: break
                                }
                            }
                            if !batch.isEmpty { onMessages(batch) }
                        }
                    } onCancel: {
                        socket.cancel(with: .goingAway, reason: nil)
                    }
                } catch {
                    socket.cancel(with: .goingAway, reason: nil)
                    guard !Task.isCancelled else { break }
                    let delay = ReconnectPolicy.delay(beforeAttempt: attempt)
                    attempt += 1
                    onStatus(.waiting("Reconnecting in \(Int(delay)) s…"))
                    try? await Task.sleep(for: .seconds(delay))
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        onStatus(.off)
    }
}
