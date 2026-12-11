//
//  PairingPromptView.swift
//  StudioSender
//
//  Shown when an unknown iPad asks to pair. The user must compare the code with
//  the one on the iPad before allowing it — this is what defeats impostors.
//

import StudioTransport
import SwiftUI

struct PairingPromptView: View {
    @Environment(SenderController.self) private var controller
    let request: PairingRequest

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.shield")
                .font(.system(size: 40))
                .foregroundStyle(.tint)
            Text("“\(request.deviceName)” wants to see your screen")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Allow only if the iPad shows this same code:")
                .foregroundStyle(.secondary)
            Text(request.code)
                .font(.system(size: 44, weight: .semibold, design: .monospaced))
                .accessibilityIdentifier("pairingCode")
            Text("Device ID \(request.fingerprint)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            HStack {
                Button("Don’t Allow", role: .cancel) { controller.denyPairing() }
                    .keyboardShortcut(.cancelAction)
                // No Return-key default: a stray keypress must never approve a pairing.
                Button("Allow") { controller.approvePairing() }
            }
        }
        .padding(28)
        .frame(width: 380)
    }
}
