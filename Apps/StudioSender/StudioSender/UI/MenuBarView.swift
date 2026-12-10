//
//  MenuBarView.swift
//  StudioSender
//
//  Menu-bar panel: status, current source, bitrate and quick controls.
//

import StudioTransport
import SwiftUI

struct MenuBarView: View {
    @Environment(SenderController.self) private var controller
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(controller.status.title, systemImage: controller.menuBarSymbol)
                .font(.headline)
            Group {
                LabeledContent("Source", value: controller.sourceName)
                LabeledContent("Bitrate", value: controller.bitrate > 0 ? "\(controller.bitrate / 1_000_000) Mbps" : "—")
                LabeledContent("Loss", value: String(format: "%.1f %%", controller.lossPercent))
            }
            .font(.callout)

            if let request = controller.pairingRequest {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("“\(request.deviceName)” wants to pair").font(.callout.weight(.semibold))
                    Text("Allow only if the iPad shows:").font(.caption).foregroundStyle(.secondary)
                    Text(request.code).font(.system(.title, design: .monospaced).weight(.semibold))
                    HStack {
                        Button("Don’t Allow") { controller.denyPairing() }
                        Button("Allow") { controller.approvePairing() }.buttonStyle(.borderedProminent)
                    }
                }
            }

            Divider()

            Button(controller.isPaused ? "Resume" : "Pause", systemImage: controller.isPaused ? "play.fill" : "pause.fill") {
                controller.togglePause()
            }
            Toggle("Privacy (send black frame)", isOn: Binding(get: { controller.isPrivate }, set: { _ in controller.togglePrivacy() }))
            Button("Open Panda Stream Sender…", systemImage: "macwindow") {
                openWindow(id: "main")
                NSApp.activate()
            }

            Divider()

            Button("Quit Panda Stream Sender", systemImage: "power") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .buttonStyle(.borderless)
        .padding(14)
        .frame(width: 280)
    }
}

extension SenderController {
    var menuBarSymbol: String {
        if isPrivate { return "eye.slash" }
        switch status {
        case .streaming: return "record.circle"
        case .connected: return "ipad.landscape"
        case .failed: return "exclamationmark.triangle"
        default: return "rectangle.on.rectangle"
        }
    }
}
