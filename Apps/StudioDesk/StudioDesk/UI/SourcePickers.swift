//
//  SourcePickers.swift
//  StudioDesk
//
//  Floating widgets opened from the left column: what the Mac captures (with live
//  thumbnails), which camera and which microphone feed the studio, and the Mac's
//  system-audio switch. Every input can come from the Mac or from the iPad.
//

import StudioProtocol
import SwiftUI
import UIKit

extension View {
    /// Popovers are see-through glass by default: what is behind (the black Stream Preview,
    /// the red scene button) bleeds into the text. A solid surface keeps them crisp in Light and Dark.
    func solidPopoverBackground() -> some View {
        presentationBackground(Color(uiColor: .systemBackground))
    }
}

// MARK: - Mac screen

struct ScreenSourcePicker: View {
    @Environment(StudioModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if model.macName == nil {
                    ContentUnavailableView("No Mac connected", systemImage: "macbook",
                                           description: Text("Open Panda Stream Sender on your Mac, on the same Wi-Fi."))
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(model.macSources.displays) { display in
                            ThumbnailCard(title: display.name, subtitle: "\(display.width) × \(display.height)",
                                          symbol: "display", image: display.thumbnail,
                                          isSelected: isSelected(.display(id: display.id, excludedBundleIDs: []))) {
                                model.select(.display(id: display.id, excludedBundleIDs: []))
                            }
                        }
                        ForEach(model.macSources.windows) { window in
                            ThumbnailCard(title: window.title, subtitle: window.appName, symbol: "macwindow",
                                          image: window.thumbnail, isSelected: isSelected(.window(id: window.id))) {
                                model.select(.window(id: window.id))
                            }
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Mac screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Toggle("Privacy", systemImage: "eye.slash", isOn: Binding(get: { model.isMacPrivate },
                                                                               set: { model.setMacPrivacy($0) }))
                        .toggleStyle(.button)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Refresh", systemImage: "arrow.clockwise") { model.refreshSources() }
                    Button("Done") { dismiss() }.accessibilityIdentifier("donePicker")
                }
            }
        }
        .frame(minWidth: 420, minHeight: 420)
        .accessibilityIdentifier("screenPicker")
        .onAppear { model.refreshSources() }
    }

    private func isSelected(_ selection: SourceSelection) -> Bool {
        if let current = model.selectedSource { return current == selection }
        if case let .display(id, _) = selection { return id == model.macSources.displays.first?.id }
        return false
    }
}

private struct ThumbnailCard: View {
    let title: String
    let subtitle: String
    let symbol: String
    let image: Data?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(.black)
                    if let image, let picture = UIImage(data: image) {
                        Image(uiImage: picture).resizable().scaledToFit()
                    } else {
                        Image(systemName: symbol).font(.title).foregroundStyle(.secondary)
                    }
                }
                .aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3) }
                Text(title).font(.caption.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Camera

struct CameraPicker: View {
    @Environment(StudioModel.self) private var model

    var body: some View {
        DevicePickerList(title: "Camera", identifier: "cameraPicker",
                         mac: model.macDevices.cameras.map { ($0.id, $0.name, $0.kind.symbol(isCamera: true)) },
                         iPad: { model.iPadCameras.map { ($0.id, $0.name, "ipad") } },
                         choice: model.cameraChoice, choose: model.chooseCamera, refresh: model.refreshDevices)
    }
}

// MARK: - Microphone + Mac system audio

struct MicrophonePicker: View {
    @Environment(StudioModel.self) private var model

    var body: some View {
        @Bindable var model = model
        DevicePickerList(title: "Microphone", identifier: "micPicker",
                         mac: model.macDevices.microphones.map { ($0.id, $0.name, $0.kind.symbol(isCamera: false)) },
                         iPad: { model.iPadMicrophones.map { ($0.id, $0.name, "ipad") } },
                         choice: model.micChoice, choose: model.chooseMicrophone, refresh: model.refreshDevices) {
            Section {
                Toggle("Mac system audio", isOn: $model.macSystemAudio)
                    .accessibilityIdentifier("macSystemAudioToggle")
            } footer: {
                Text("Sound playing on the Mac (videos, apps, notifications). On by default; turning it off stops capturing it on the Mac.")
            }
        }
    }
}

// MARK: - Shared list

/// One list shape for cameras and microphones: Mac devices, iPad devices, Off.
private struct DevicePickerList<Extra: View>: View {
    typealias Device = (id: String, name: String, symbol: String)

    let title: String
    let identifier: String
    let mac: [Device]
    /// Read on every redraw, so Refresh picks up newly connected iPad devices.
    let iPad: () -> [Device]
    let choice: DeviceChoice?
    let choose: (DeviceChoice) -> Void
    /// Re-lists devices (plugged in or removed since the picker opened).
    let refresh: () -> Void
    @ViewBuilder var extra: () -> Extra
    @Environment(\.dismiss) private var dismiss
    /// Bumped by Refresh so iPad devices (not observable) are read again.
    @State private var generation = 0

    init(title: String, identifier: String, mac: [Device], iPad: @escaping () -> [Device], choice: DeviceChoice?,
         choose: @escaping (DeviceChoice) -> Void, refresh: @escaping () -> Void,
         @ViewBuilder extra: @escaping () -> Extra = { EmptyView() }) {
        self.title = title
        self.identifier = identifier
        self.mac = mac
        self.iPad = iPad
        self.choice = choice
        self.choose = choose
        self.refresh = refresh
        self.extra = extra
    }

    var body: some View {
        NavigationStack {
            List {
                extra()
                Section("Mac") {
                    if mac.isEmpty {
                        Text("Connect to your Mac to use its \(title.lowercased())s.").foregroundStyle(.secondary)
                    }
                    ForEach(mac, id: \.id) { device in
                        PickerRow(name: device.name, symbol: device.symbol, isSelected: choice == .mac(id: device.id)) {
                            choose(.mac(id: device.id))
                        }
                    }
                }
                Section("iPad") {
                    PickerRow(name: "Automatic", symbol: "wand.and.stars", isSelected: choice == .iPad(id: nil)) {
                        choose(.iPad(id: nil))
                    }
                    ForEach(iPad(), id: \.id) { device in
                        PickerRow(name: device.name, symbol: device.symbol, isSelected: choice == .iPad(id: device.id)) {
                            choose(.iPad(id: device.id))
                        }
                    }
                }
                Section {
                    PickerRow(name: "Off", symbol: "nosign", isSelected: choice == .off) { choose(.off) }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .id(generation)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Refresh", systemImage: "arrow.clockwise") { refresh(); generation += 1 }
                        .accessibilityIdentifier("refreshDevices")
                    Button("Done") { dismiss() }.accessibilityIdentifier("donePicker")
                }
            }
        }
        .onAppear(perform: refresh)
        .frame(minWidth: 360, minHeight: 440)
        .accessibilityIdentifier(identifier)
    }
}

private struct PickerRow: View {
    let name: String
    let symbol: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Label(name, systemImage: symbol)
                Spacer()
                if isSelected { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private extension CaptureDeviceInfo.Kind {
    func symbol(isCamera: Bool) -> String {
        switch self {
        case .builtIn: isCamera ? "laptopcomputer" : "mic"
        case .external: isCamera ? "web.camera" : "mic.badge.plus"
        case .continuity: "iphone"
        }
    }
}
