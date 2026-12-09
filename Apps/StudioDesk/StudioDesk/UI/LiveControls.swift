//
//  LiveControls.swift
//  StudioDesk
//
//  Go Live / End (with confirmation), live timer, output status and — when signed in with
//  Google — the YouTube event's link and whether YouTube confirms it is receiving the stream.
//

import SwiftUI
import UIKit

struct LiveControls: View {
    @Environment(StudioModel.self) private var model
    @State private var confirmingStart = false
    @State private var confirmingEnd = false
    /// Narrow windows stack the output status under the button.
    var isCompact = false

    var body: some View {
        // Narrow windows: status moves under the button instead of disappearing.
        if isCompact {
            VStack(alignment: .trailing, spacing: 4) {
                controls
                statusText.lineLimit(1)
            }
        } else {
            controls
        }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            if let since = model.liveSince {
                Text(since, style: .timer)
                    .font(.headline.monospacedDigit())
                    .accessibilityIdentifier("liveTimer")
            }
            if let event = model.youtubeEvent, model.isOnAir { YouTubeEventLink(event: event) }
            if let ingest = model.youtubeIngest { YouTubeIngestBadge(status: ingest) }
            if !isCompact { statusText }
            if model.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
                Label("Hot", systemImage: "thermometer.high").foregroundStyle(.red).font(.caption.weight(.bold))
            }
            Button(model.isOnAir ? "End" : "Go Live", systemImage: model.isOnAir ? "stop.fill" : "dot.radiowaves.left.and.right") {
                if model.isOnAir { confirmingEnd = true } else { confirmingStart = true }
            }
            .buttonStyle(.borderedProminent)
            .tint(model.isOnAir ? .gray : .red)
            .fixedSize()
            .disabled(!model.isOnAir && !model.canGoLive)
            .accessibilityIdentifier("goLive")
        }
        .confirmationDialog("Go live on \(model.destination.platform.title)?", isPresented: $confirmingStart, titleVisibility: .visible) {
            Button("Go Live", role: .destructive) { model.goLive() }
        } message: {
            Text("Your program will be visible to viewers.")
        }
        .confirmationDialog("End the stream?", isPresented: $confirmingEnd, titleVisibility: .visible) {
            Button("End Stream", role: .destructive) { model.endStream() }
        }
    }

    @ViewBuilder private var statusText: some View {
        if model.isPreparingYouTubeEvent {
            Text("Creating YouTube event…").font(.caption)
        } else if let problem = model.youtubeEventProblem, model.isOnAir {
            Text(problem).font(.caption).foregroundStyle(.orange).lineLimit(2)
                .accessibilityIdentifier("youtubeEventProblem")
        } else {
            publishStatusText
        }
    }

    @ViewBuilder private var publishStatusText: some View {
        let stats = model.publishStats
        switch model.publishState {
        case .idle:
            Text(model.canGoLive ? "Ready" : "Add a stream key in Settings")
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("outputStatus")
        case .connecting:
            Text("Connecting…").font(.caption)
        case .live:
            Text("\(stats.bitsPerSecond / 1_000) kbps   \(stats.droppedFrames) dropped").font(.caption.monospacedDigit())
        case let .reconnecting(attempt, delay):
            Text("Reconnecting (#\(attempt), \(Int(delay)) s)…").font(.caption).foregroundStyle(.orange)
        case let .failed(message):
            Text(message).font(.caption).foregroundStyle(.red)
        }
    }
}

/// The watch link of the YouTube event: copy, share or open it.
struct YouTubeEventLink: View {
    let event: YouTubeEvent

    var body: some View {
        Menu {
            Button("Copy Link", systemImage: "doc.on.doc") { UIPasteboard.general.url = event.url }
            ShareLink(item: event.url)
            Link(destination: event.url) { Label("Open on YouTube", systemImage: "safari") }
        } label: {
            Label(event.privacy.title, systemImage: "link").font(.caption.weight(.semibold))
        }
        .accessibilityIdentifier("youtubeEventLink")
    }
}

/// "LIVE" only when YouTube says it is receiving the stream; otherwise what YouTube sees.
struct YouTubeIngestBadge: View {
    let status: IngestStatus

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.15), in: Capsule())
            .accessibilityIdentifier("youtubeIngest")
    }

    private var title: String {
        switch status {
        case .checking: "Checking YouTube…"
        case .waiting: "YouTube: waiting for video"
        case .receiving(.bad): "LIVE · poor connection"
        case .receiving: "LIVE on YouTube"
        case .otherAccount: "Key not on this Google account"
        case .failed: "YouTube check failed"
        }
    }

    private var symbol: String {
        switch status {
        case .receiving(.bad), .failed, .otherAccount: "exclamationmark.triangle.fill"
        case .receiving: "dot.radiowaves.left.and.right"
        case .checking, .waiting: "hourglass"
        }
    }

    private var color: Color {
        switch status {
        case .receiving(.good), .receiving(.ok), .receiving(.noData): .red
        case .receiving(.bad), .failed, .otherAccount: .orange
        case .checking, .waiting: .secondary
        }
    }
}
