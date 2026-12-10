//
//  DiagnosticsSection.swift
//  StudioDesk
//
//  Live health numbers in Settings: what the iPad itself is using and how the Mac
//  feed is doing. Useful when something feels slow.
//

import SwiftUI

struct DiagnosticsSection: View {
    @Environment(StudioModel.self) private var model

    var body: some View {
        Section {
            row("iPad memory", String(format: "%.0f MB", model.resources.memoryMB))
            row("iPad CPU", String(format: "%.0f%%", model.resources.cpuPercent))
            row("iPad temperature", thermal)
            row("Mac screen", model.macName == nil ? "Not connected" : "\(model.macFPS) fps")
            row("Camera", "\(model.cameraFPS) fps")
            row("Round trip", model.roundTripMillis.map { String(format: "%.0f ms", $0) } ?? "Not measured")
            if model.isLive {
                row("Upload", "\(model.publishStats.bitsPerSecond / 1_000) kbps")
                row("Dropped frames", "\(model.publishStats.droppedFrames)")
            }
        } header: {
            Text("Diagnostics")
        } footer: {
            Text("Updated every second. Memory is what iPadOS counts for Panda Stream.")
        }
        .accessibilityIdentifier("diagnostics")
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).monospacedDigit() }
    }

    private var thermal: String {
        switch model.thermalState {
        case .nominal: "Normal"
        case .fair: "Warm"
        case .serious: "Hot, lower the quality"
        case .critical: "Too hot, end the stream soon"
        @unknown default: "Unknown"
        }
    }
}
