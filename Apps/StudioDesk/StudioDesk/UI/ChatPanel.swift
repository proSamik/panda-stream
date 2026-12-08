//
//  ChatPanel.swift
//  StudioDesk
//
//  Live comments from Twitch and YouTube, newest at the bottom. Visible to the streamer
//  only — the panel floats over the studio and is never part of the program.
//

import SwiftUI

struct ChatPanel: View {
    @Environment(StudioModel.self) private var model

    private var chat: LiveChat { model.chat }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Live chat", systemImage: "bubble.left.and.bubble.right.fill").font(.headline)
                Spacer()
                Button(chat.isRunning ? "Stop" : "Connect") {
                    chat.isRunning ? chat.stop() : chat.start()
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("chatConnect")
            }
            StatusRow(platform: .twitch, status: chat.twitchStatus)
            StatusRow(platform: .youtube, status: chat.youtubeStatus)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if chat.messages.isEmpty {
                            Text(chat.isRunning ? "Waiting for comments…" : "Tap Connect to show comments from your live streams.")
                                .font(.callout).foregroundStyle(.secondary)
                                .accessibilityIdentifier("chatEmpty")
                        }
                        ForEach(chat.messages) { MessageRow(message: $0).id($0.id) }
                    }
                }
                .onChange(of: chat.messages.last?.id) { _, last in
                    if let last { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        // A container keeps its children's own identifiers (and reads well with VoiceOver).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chatPanel")
    }
}

private struct StatusRow: View {
    let platform: ChatMessage.Platform
    let status: ChatStatus

    var body: some View {
        HStack(spacing: 6) {
            PlatformBadge(platform: platform)
            Text(status.text).font(.caption).foregroundStyle(color).lineLimit(2)
        }
    }

    private var color: Color {
        switch status {
        case .live: .green
        case .failed: .red
        case .waiting, .connecting: .orange
        case .off: .secondary
        }
    }
}

private struct MessageRow: View {
    let message: ChatMessage

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            PlatformBadge(platform: message.platform)
            (Text(message.author).bold().foregroundStyle(authorColor)
                + Text(message.isModerator ? " ★" : "").foregroundStyle(.yellow)
                + Text("  ") + Text(message.text))
                .font(.callout)
                .textSelection(.enabled)
        }
    }

    private var authorColor: Color {
        guard let hex = message.color, let value = Int(hex.dropFirst(), radix: 16) else { return .accentColor }
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}

private struct PlatformBadge: View {
    let platform: ChatMessage.Platform

    var body: some View {
        Text(platform == .twitch ? "TW" : "YT")
            .font(.caption2.weight(.heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(platform == .twitch ? Color.purple : Color.red, in: RoundedRectangle(cornerRadius: 4))
            .accessibilityLabel(platform.rawValue)
    }
}
