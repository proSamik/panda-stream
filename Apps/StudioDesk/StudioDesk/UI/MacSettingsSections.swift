//
//  MacSettingsSections.swift
//  StudioDesk
//
//  The Mac part of Settings: find and pair with a Mac, what it captures, screen crop,
//  privacy, quality, Follow and click zoom. Sections only — they live inside Settings.
//

import StudioProtocol
import StudioTransport
import SwiftUI

struct MacSettingsSections: View {
    @Environment(StudioModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            connectionSection
            if model.macName != nil {
                Section("Capture") {
                    Picker("Source", selection: Binding(get: { model.selectedSource }, set: { model.select($0) })) {
                        Text("Main display").tag(SourceSelection?.none)
                        ForEach(model.macSources.displays) { d in
                            Text("🖥 \(d.name)").tag(SourceSelection?.some(.display(id: d.id, excludedBundleIDs: [])))
                        }
                        ForEach(model.macSources.windows) { w in
                            Text("\(w.appName) — \(w.title)").tag(SourceSelection?.some(.window(id: w.id)))
                        }
                    }
                    Button("Refresh Sources", systemImage: "arrow.clockwise") { model.refreshSources() }
                    Toggle("Privacy (black screen)", isOn: Binding(get: { model.isMacPrivate }, set: { model.setMacPrivacy($0) }))
                        .accessibilityIdentifier("macPrivacy")
                    Picker("Mac to iPad quality", selection: $model.quality) {
                        ForEach(QualityPreset.allCases) { Text($0.title).tag($0) }
                    }
                    .onChange(of: model.quality) { model.applyQuality() }
                }
                Section {
                    ScreenCropEditor(crop: $model.screenCrop,
                                     thumbnail: model.macSources.displays.first?.thumbnail)
                } header: {
                    Text("Screen crop")
                } footer: {
                    Text("Drag the corners to stream only part of the Mac screen. To move the crop, touch and hold inside it, then drag. Zoom, Follow and the magnifier stay inside the crop.")
                }
            }
            Section {
                Picker("Cursor effect", selection: $model.zoom.effect) {
                    Text("Zoom").tag(ZoomSettings.CursorEffect.zoom)
                    Text("Magnifier").tag(ZoomSettings.CursorEffect.magnifier)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("cursorEffect")
                Toggle("Follow the cursor all the time (⌘F)", isOn: $model.zoom.isFollowing).accessibilityIdentifier("followEnabled")
                Toggle("React to clicks", isOn: $model.zoom.isEnabled).accessibilityIdentifier("zoomEnabled")
                if model.zoom.effect == .zoom {
                    LevelSlider(title: "Click zoom", value: $model.zoom.level, range: ZoomSettings.levelRange)
                    LevelSlider(title: "Follow zoom", value: $model.zoom.followLevel, range: ZoomSettings.followLevelRange)
                    Toggle("Pan with the cursor while zoomed", isOn: $model.zoom.followsCursor)
                } else {
                    Picker("Lens shape", selection: $model.zoom.magnifier.shape) {
                        ForEach(MagnifierSettings.Shape.allCases) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    LevelSlider(title: "Magnification", value: $model.zoom.magnifier.magnification,
                                range: MagnifierSettings.magnificationRange)
                    LevelSlider(title: "Lens size", value: $model.zoom.magnifier.size, range: MagnifierSettings.sizeRange,
                                format: "%.0f%%", scale: 100)
                }
            } header: {
                Text("Cursor effect")
            } footer: {
                Text("Zoom enlarges the whole picture; Magnifier keeps the full screen and shows a lens around the cursor. Both react to clicks (for 2.5 s) and, with Follow on, track the cursor all the time.")
            }
        }
    }

    @ViewBuilder private var connectionSection: some View {
        Section {
            switch model.macState {
            case let .pairing(code, macName, confirmedHere, approvedByMac):
                PairingCard(code: code, macName: macName, confirmedHere: confirmedHere, approvedByMac: approvedByMac)
            case let .connected(name, _):
                Label("Connected to \(name)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Button("Disconnect", role: .destructive) { model.disconnectMac() }
            case .connecting:
                ProgressView("Connecting…")
            case .disconnected, .none:
                if model.macs.isEmpty {
                    Label("Looking for Macs running Panda Stream Sender…", systemImage: "antenna.radiowaves.left.and.right")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("searchingForMacs")
                }
                ForEach(model.macs) { mac in
                    Button { model.connect(to: mac) } label: { Label(mac.name, systemImage: "macbook") }
                }
            }
        } header: {
            Text("Mac")
        } footer: {
            Text("The Mac's screen travels end-to-end encrypted over your local network only.")
        }
    }
}

private struct PairingCard: View {
    @Environment(StudioModel.self) private var model
    let code: String
    let macName: String
    let confirmedHere: Bool
    let approvedByMac: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pair with “\(macName)”").font(.headline)
            Text("Check that your Mac shows the same code, then confirm on both devices.")
                .font(.callout).foregroundStyle(.secondary)
            Text(code).font(.system(size: 40, weight: .semibold, design: .monospaced))
                .accessibilityIdentifier("pairingCode")
            if confirmedHere {
                Label(approvedByMac ? "Approved" : "Waiting for you to click Allow on the Mac…", systemImage: "hourglass")
            } else {
                HStack {
                    Button("Codes Match") { model.confirmPairing() }.buttonStyle(.borderedProminent)
                    Button("Cancel", role: .cancel) { model.disconnectMac() }
                }
            }
        }
        .padding(.vertical, 6)
    }
}

/// Labelled slider with its value shown — shared by every zoom and lens setting.
private struct LevelSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var format = "%.1f×"
    var scale = 1.0

    var body: some View {
        LabeledContent(title) {
            Slider(value: $value, in: range)
            Text(String(format: format, value * scale)).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
    }
}
