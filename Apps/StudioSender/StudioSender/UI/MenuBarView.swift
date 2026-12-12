//
//  MenuBarView.swift
//  StudioSender
//
//  Menu-bar menu: status, current source, bitrate and quick controls. It is a real
//  native menu (MenuBarExtra's .menu style), so items get the system highlight,
//  keyboard navigation and the system look in Light and Dark.
//

import StudioTransport
import SwiftUI

struct MenuBarView: View {
    @Environment(SenderController.self) private var controller
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            // Informational lines: disabled items, read again each time the menu opens.
            Button {} label: { Label(controller.status.title, systemImage: controller.menuBarSymbol) }
                .disabled(true)
            Text("Source: \(controller.sourceName)")
            Text("Bitrate: \(controller.bitrate > 0 ? "\(controller.bitrate / 1_000_000) Mbps" : "—")")
            Text("Loss: \(String(format: "%.1f %%", controller.lossPercent))")

            if case let .iPadConfirmingCode(_, code) = controller.status {
                Text("Check the iPad shows \(code), then tap Codes Match there")
            }

            if let request = controller.pairingRequest {
                Divider()
                // No Return-key shortcut: a stray keypress must never approve a pairing.
                Button("Allow “\(request.deviceName)” (code \(request.code))", systemImage: "checkmark.shield") {
                    controller.approvePairing()
                }
                Button("Don’t Allow", systemImage: "xmark.shield") { controller.denyPairing() }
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
        // Menus drop SF Symbols unless asked: show each item's icon next to its title.
        .labelStyle(.titleAndIcon)
    }
}

extension SenderController {
    var menuBarSymbol: String {
        if isPrivate { return "eye.slash" }
        switch status {
        case .streaming: return "record.circle"
        case .connected: return "ipad.landscape"
        case .iPadConfirmingCode: return "lock.shield"
        case .failed: return "exclamationmark.triangle"
        default: return "rectangle.on.rectangle"
        }
    }
}
