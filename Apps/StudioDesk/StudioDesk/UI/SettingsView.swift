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
    @State private var youtubeKeyDraft = ""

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

                liveChatSection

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

    @ViewBuilder private var liveChatSection: some View {
        @Bindable var chat = model.chat
        Section {
            LabeledContent("Twitch channel") {
                TextField("channel", text: $chat.settings.twitchChannel)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().multilineTextAlignment(.trailing)
            }
            LabeledContent("YouTube handle") {
                TextField("@handle", text: $chat.settings.youtubeHandle)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().multilineTextAlignment(.trailing)
            }
            LabeledContent("YouTube video (optional)") {
                TextField("link or ID", text: $chat.settings.youtubeVideo)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().multilineTextAlignment(.trailing)
            }
            if chat.hasYouTubeKey {
                Label("YouTube API key saved in Keychain", systemImage: "key.fill")
                Button("Remove YouTube API Key", role: .destructive) { chat.removeYouTubeKey() }
            } else {
                SecureField("YouTube Data API v3 key", text: $youtubeKeyDraft)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit { chat.saveYouTubeKey(youtubeKeyDraft); youtubeKeyDraft = "" }
                Button("Save Key") { chat.saveYouTubeKey(youtubeKeyDraft); youtubeKeyDraft = "" }
                    .disabled(youtubeKeyDraft.isEmpty)
            }
        } header: {
            Text("Live chat")
        } footer: {
            Text("Twitch chat is read anonymously — no key needed. YouTube needs your own YouTube Data API v3 key (Google Cloud). Finding your live stream uses ~100 quota units, so it happens once; pasting the video link skips it. Comments are shown only to you.")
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
