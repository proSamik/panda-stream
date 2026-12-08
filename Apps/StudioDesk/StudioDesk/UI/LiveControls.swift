//
//  LiveControls.swift
//  StudioDesk
//
//  Go Live / End (with confirmation), live timer and output status.
//

import SwiftUI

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
            if !isCompact { statusText }
            if model.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
                Label("Hot", systemImage: "thermometer.high").foregroundStyle(.red).font(.caption.weight(.bold))
            }
            Button(model.isLive ? "End" : "Go Live", systemImage: model.isLive ? "stop.fill" : "dot.radiowaves.left.and.right") {
                if model.isLive { confirmingEnd = true } else { confirmingStart = true }
            }
            .buttonStyle(.borderedProminent)
            .tint(model.isLive ? .gray : .red)
            .fixedSize()
            .disabled(!model.isLive && !model.canGoLive)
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
