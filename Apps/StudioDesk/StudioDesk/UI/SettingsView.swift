//
//  SettingsView.swift
//  StudioDesk
//
//  Streaming destination and key (Keychain), audio sync and transitions.
//

import SwiftUI

struct SettingsView: View {
    @Environment(StudioModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var keyDraft = ""
    @State private var keyError: String?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Picker("Platform", selection: $model.destination.platform) {
                        ForEach(StreamDestination.Platform.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("platformPicker")
                    if model.destination.platform == .custom {
                        TextField("rtmps://server/app", text: $model.destination.customURL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    } else {
                        LabeledContent("Server", value: model.destination.url)
                    }
                    validationLabel
                } header: {
                    Text("Destination")
                }

                Section {
                    if model.hasStreamKey {
                        Label("Stream key saved in Keychain", systemImage: "key.fill")
                            .accessibilityIdentifier("streamKeySaved")
                        Button("Remove Stream Key", role: .destructive) { model.removeStreamKey() }
                    } else {
                        SecureField("Stream key", text: $keyDraft)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit(saveKey)
                            .accessibilityIdentifier("streamKeyField")
                        Button("Save Key") { saveKey() }
                            .disabled(keyDraft.isEmpty)
                            .accessibilityIdentifier("saveStreamKey")
                    }
                    if let keyError { Text(keyError).foregroundStyle(.red).font(.caption) }
                } header: {
                    Text("Stream Key")
                } footer: {
                    Text("Your key is stored only in this iPad's Keychain and is sent only to the server above.")
                }

                Section("Audio") {
                    LabeledContent("Lip-sync offset") {
                        Slider(value: $model.syncOffsetMillis, in: -200 ... 200, step: 10)
                        Text("\(Int(model.syncOffsetMillis)) ms").monospacedDigit().frame(width: 70, alignment: .trailing)
                    }
                }

                Section("Scenes") {
                    Toggle("Crossfade (300 ms)", isOn: $model.crossfades)
                    Button("Reset Built-in Scenes", role: .destructive) { model.resetScenes() }
                }

                Section("About") {
                    LabeledContent("License", value: "GNU AGPL-3.0")
                    Text("StudioDesk is open source. No analytics, no tracking, no accounts.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .toolbar { Button("Done") { dismiss() }.accessibilityIdentifier("doneSettings") }
        }
    }

    @ViewBuilder private var validationLabel: some View {
        switch model.destination.validation {
        case .valid(encrypted: true):
            Label("Encrypted (RTMPS)", systemImage: "lock.fill").foregroundStyle(.green).font(.caption)
        case .valid(encrypted: false):
            Label("Not encrypted — your stream key is sent in clear text. Use rtmps:// if possible.", systemImage: "lock.open.fill")
                .foregroundStyle(.orange).font(.caption)
        case let .invalid(reason):
            Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.caption)
        }
    }

    private func saveKey() {
        do {
            try model.saveStreamKey(keyDraft)
            keyDraft = ""
            keyError = nil
        } catch {
            keyError = error.localizedDescription
        }
    }
}
