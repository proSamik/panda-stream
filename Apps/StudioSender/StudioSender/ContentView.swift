//
//  ContentView.swift
//  StudioSender
//
//  Created by Samik Choudhury on 08/12/26.
//
//  Main window: what the app is doing, the Screen Recording permission,
//  pairing approval, the list of trusted iPads and the appearance.
//

import StudioAppearance
import StudioSecurity
import SwiftUI

struct ContentView: View {
    @Environment(SenderController.self) private var controller
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    var body: some View {
        Form {
            Section {
                LabeledContent("Status") {
                    Text(controller.status.title)
                        .accessibilityIdentifier("status")
                }
                if case let .iPadConfirmingCode(name, code) = controller.status {
                    IPadConfirmingCodeRow(name: name, code: code)
                }
                LabeledContent("This Mac", value: controller.deviceName)
                LabeledContent("Source", value: controller.sourceName)
            } header: {
                Text("Panda Stream Sender")
            } footer: {
                Text("Open Panda Stream on your iPad. It finds this Mac automatically on the same Wi-Fi.")
            }

            Section("Permissions") {
                PermissionRow(granted: controller.hasScreenPermission,
                              title: "Screen Recording",
                              detail: "Needed to send your screen to your iPad.") {
                    controller.requestScreenPermission()
                }
            }

            Section {
                if controller.trustedDevices.isEmpty {
                    Text("No iPads paired yet.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("noTrustedDevices")
                }
                ForEach(controller.trustedDevices) { device in
                    TrustedDeviceRow(device: device) { controller.forget(device) }
                }
            } header: {
                Text("Trusted iPads")
            } footer: {
                Text("Only iPads you approved can see your screen. Everything is end-to-end encrypted and never leaves your local network.")
                    .accessibilityIdentifier("securityNote")
            }

            Section("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("appearancePicker")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(item: Binding(get: { controller.pairingRequest }, set: { _ in })) { request in
            PairingPromptView(request: request)
        }
        .onAppear { controller.refreshPermission() }
        .onChange(of: appearance) { _, new in new.apply() }
    }
}

/// This Mac still trusts the iPad, but the iPad no longer trusts this Mac and shows a pairing code.
/// Show the same code here so the user can compare before tapping Codes Match on the iPad.
private struct IPadConfirmingCodeRow: View {
    let name: String
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("“\(name)” no longer trusts this Mac and is showing a pairing code. Nothing is sent until you confirm it on the iPad.")
                .foregroundStyle(.secondary)
            Text(code)
                .font(.system(size: 34, weight: .semibold, design: .monospaced))
                .accessibilityIdentifier("iPadPairingCode")
            Text("If the iPad shows this same code, tap Codes Match on the iPad. If it shows a different code, tap Cancel on the iPad.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

private struct PermissionRow: View {
    let granted: Bool
    let title: String
    let detail: String
    let request: () -> Void

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? .green : .orange)
            VStack(alignment: .leading) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button("Allow…", action: request)
                    .accessibilityIdentifier("allowScreenRecording")
            }
        }
    }
}

private struct TrustedDeviceRow: View {
    let device: TrustedDevice
    let forget: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "ipad.landscape")
            VStack(alignment: .leading) {
                Text(device.name)
                Text(device.fingerprint).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Forget", role: .destructive, action: forget)
        }
    }
}

#Preview {
    ContentView()
        .environment(SenderController(isUITesting: true))
}
