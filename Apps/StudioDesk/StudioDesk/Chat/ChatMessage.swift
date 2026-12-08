//
//  ChatMessage.swift
//  StudioDesk
//
//  One live comment from Twitch or YouTube, and the bounded log the panel shows.
//  Shown to the streamer only — never drawn into the program.
//

import Foundation

nonisolated struct ChatMessage: Identifiable, Hashable, Sendable {
    enum Platform: String, Sendable, CaseIterable {
        case twitch = "Twitch"
        case youtube = "YouTube"
    }

    let id: String
    let platform: Platform
    let author: String
    let text: String
    /// Author colour as `#RRGGBB` when the platform provides one.
    let color: String?
    let isModerator: Bool
    let date: Date

    init(id: String, platform: Platform, author: String, text: String, color: String? = nil,
         isModerator: Bool = false, date: Date = .now) {
        self.id = "\(platform.rawValue):\(id)"
        self.platform = platform
        self.author = String(author.prefix(60))
        self.text = String(text.prefix(500))
        self.color = color
        self.isModerator = isModerator
        self.date = date
    }
}

/// Newest messages, de-duplicated, capped so a busy chat never grows memory.
nonisolated struct ChatLog: Sendable {
    static let capacity = 300

    private(set) var messages: [ChatMessage] = []
    private var seen: Set<String> = []

    mutating func append(_ new: [ChatMessage]) {
        for message in new where seen.insert(message.id).inserted {
            messages.append(message)
        }
        if messages.count > Self.capacity {
            let overflow = messages.prefix(messages.count - Self.capacity)
            overflow.forEach { seen.remove($0.id) }
            messages.removeFirst(overflow.count)
        }
    }

    mutating func clear() {
        messages.removeAll()
        seen.removeAll()
    }
}

/// Connection state of one platform, shown in the panel header.
nonisolated enum ChatStatus: Equatable, Sendable {
    case off
    case connecting
    case live(String)
    case waiting(String)
    case failed(String)

    var text: String {
        switch self {
        case .off: "Off"
        case .connecting: "Connecting…"
        case let .live(detail), let .waiting(detail), let .failed(detail): detail
        }
    }
}
