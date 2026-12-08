//
//  HealthBar.swift
//  StudioDesk
//
//  Source health chips and audio strips, placed under the monitor they describe.
//

import StudioProtocol
import StudioTransport
import SwiftUI

/// Mac: frames per second and round trip.
struct MacHealthChip: View {
    @Environment(StudioModel.self) private var model

    var body: some View {
        HealthChip(symbol: "macbook", title: title, healthy: model.macName != nil && model.macFPS > 0)
            .accessibilityIdentifier("macHealth")
    }

    private var title: String {
        guard model.macName != nil else { return "Not connected" }
        var parts = ["\(model.macFPS) fps"]
        if let rtt = model.roundTripMillis { parts.append(String(format: "%.0f ms", rtt)) }
        return parts.joined(separator: " · ")
    }
}

/// Camera: device name and frames per second.
struct CameraHealthChip: View {
    @Environment(StudioModel.self) private var model

    var body: some View {
        HealthChip(symbol: "video", title: title, healthy: model.cameraState == .live)
            .accessibilityIdentifier("cameraHealth")
    }

    private var title: String {
        switch model.cameraState {
        case .live: "\(model.cameraName ?? "Camera") · \(model.cameraFPS) fps"
        case .waiting: "\(model.cameraName ?? "Camera") · waiting"
        case let .unavailable(reason): reason
        }
    }
}

/// Microphone and Mac audio: meter, mute and gain for each.
struct AudioStrips: View {
    @Environment(StudioModel.self) private var model
    @State private var showingPicker = false

    var body: some View {
        @Bindable var model = model
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { strips($model) }
            VStack(alignment: .leading, spacing: 8) { strips($model) }
        }
        .popover(isPresented: $showingPicker) { MicrophonePicker().environment(model) }
    }

    @ViewBuilder private func strips(_ model: Bindable<StudioModel>) -> some View {
        AudioStrip(title: micTitle, level: self.model.micLevel, gain: model.micGain, muted: model.micMuted) { showingPicker = true }
        AudioStrip(title: self.model.macSystemAudio ? "Mac audio" : "Mac audio off", level: self.model.levels.macSystem,
                   gain: model.macGain, muted: model.macMuted) { showingPicker = true }
    }

    private var micTitle: String {
        switch model.micChoice {
        case let .mac(id): model.macDevices.microphones.first { $0.id == id }?.name ?? "Mac mic"
        case .iPad: "iPad mic"
        case .off: "Mic off"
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
            .lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background((healthy ? Color.green : Color.orange).opacity(0.18), in: Capsule())
    }
}

private struct AudioStrip: View {
    let title: String
    let level: Float
    @Binding var gain: Float
    @Binding var muted: Bool
    /// Opens the microphone / system-audio picker.
    let choose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button { muted.toggle() } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .accessibilityLabel(muted ? "Unmute \(title)" : "Mute \(title)")
            VStack(alignment: .leading, spacing: 4) {
                Button(action: choose) {
                    HStack(spacing: 2) {
                        Text(title).font(.caption2.weight(.bold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("audioPicker.\(title)")
                ProgressView(value: Double(muted ? 0 : min(level * 4, 1)))
                    .tint(level > 0.22 ? .red : .green)
                    .frame(minWidth: 60, maxWidth: 120)
            }
            Slider(value: $gain, in: 0 ... 2)
                .frame(minWidth: 70, maxWidth: 120)
                .accessibilityLabel("\(title) gain")
        }
    }
}
