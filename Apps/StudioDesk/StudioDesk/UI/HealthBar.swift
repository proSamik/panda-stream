//
//  HealthBar.swift
//  StudioDesk
//
//  Source health chips and audio meters.
//

import StudioTransport
import SwiftUI

struct HealthBar: View {
    @Environment(StudioModel.self) private var model

    var body: some View {
        @Bindable var model = model
        // Side by side when there is room, stacked in narrow windows.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { chips; Spacer(); strips($model) }
            VStack(alignment: .leading, spacing: 10) { HStack(spacing: 12) { chips }; strips($model) }
            VStack(alignment: .leading, spacing: 10) { chips; strips($model) }
        }
    }

    @ViewBuilder private var chips: some View {
        HealthChip(symbol: "macbook", title: macTitle, healthy: model.macName != nil && model.macFPS > 0)
            .accessibilityIdentifier("macHealth")
        HealthChip(symbol: "video", title: cameraTitle, healthy: model.cameraState == .live)
            .accessibilityIdentifier("cameraHealth")
    }

    @ViewBuilder private func strips(_ model: Bindable<StudioModel>) -> some View {
        HStack(spacing: 16) {
            AudioStrip(title: "Mic", level: self.model.levels.mic, gain: model.micGain, muted: model.micMuted)
            AudioStrip(title: "Mac", level: self.model.levels.mac, gain: model.macGain, muted: model.macMuted)
        }
    }

    private var macTitle: String {
        guard model.macName != nil else { return "Mac: not connected" }
        var parts = ["\(model.macFPS) fps"]
        if let rtt = model.roundTripMillis { parts.append(String(format: "%.0f ms", rtt)) }
        return "Mac · " + parts.joined(separator: " · ")
    }

    private var cameraTitle: String {
        switch model.cameraState {
        case .live: "\(model.cameraName ?? "Camera") · \(model.cameraFPS) fps"
        case .waiting: "\(model.cameraName ?? "Camera") · waiting"
        case let .unavailable(reason): reason
        }
    }
}

private struct HealthChip: View {
    let symbol: String
    let title: String
    let healthy: Bool

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background((healthy ? Color.green : Color.orange).opacity(0.18), in: Capsule())
    }
}

private struct AudioStrip: View {
    let title: String
    let level: Float
    @Binding var gain: Float
    @Binding var muted: Bool

    var body: some View {
        HStack(spacing: 8) {
            Button { muted.toggle() } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .accessibilityLabel(muted ? "Unmute \(title)" : "Mute \(title)")
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption2.weight(.bold))
                ProgressView(value: Double(muted ? 0 : min(level * 4, 1)))
                    .tint(level > 0.22 ? .red : .green)
                    .frame(width: 90)
            }
            Slider(value: $gain, in: 0 ... 2).frame(width: 90)
                .accessibilityLabel("\(title) gain")
        }
    }
}
