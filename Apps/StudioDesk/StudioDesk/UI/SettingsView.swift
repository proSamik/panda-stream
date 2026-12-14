//
//  SettingsView.swift
//  StudioDesk
//
//  YouTube sign-in and stream key first, then destination, Mac, chat, audio and scenes.
//

import PhotosUI
import StudioAppearance
import SwiftUI

struct SettingsView: View {
    @Environment(StudioModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var keyDraft = ""
    @State private var keyError: String?
    @State private var youtubeKeyDraft = ""
    @State private var brbPhoto: PhotosPickerItem?
    @State private var brbError: String?
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    var body: some View {
        @Bindable var model = model
        let brbPickerTitle = model.beRightBackImage == nil ? "Choose a Be Right Back picture…" : "Change the Be Right Back picture…"
        NavigationStack {
            Form {
                if model.destination.platform == .youtube {
                    YouTubeAccountSection()
                }

                Section {
                    if model.hasStreamKey {
                        Label("Stream key saved in Keychain", systemImage: "key.fill")
                            .accessibilityIdentifier("streamKeySaved")
                        if model.destination.platform == .youtube, model.youtubeAccount.isAvailable {
                            YouTubeKeyCheck()
                        }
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
                    HStack {
                        Text("Stream Key")
                        HelpButton(title: "Where do I find my stream key?", identifier: "streamKeyHelp") { StreamKeyHelp() }
                    }
                } footer: {
                    Text("Your key is stored only in this iPad's Keychain and is sent only to the server under Destination.")
                }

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
                    Picker("Video bitrate", selection: $model.streamBitrate) {
                        ForEach(StreamBitrate.allCases) { Text($0.title).tag($0) }
                    }
                    .disabled(model.isOnAir)
                    .accessibilityIdentifier("streamBitratePicker")
                } header: {
                    Text("Destination")
                } footer: {
                    Text("The stream is sent at 1080p, 30 fps. Twitch recommends 6 Mbps or less, YouTube 10 Mbps. A higher bitrate looks sharper but needs a faster upload. It applies from the next Go Live.")
                }

                MacSettingsSections()

                liveChatSection

                Section("Audio") {
                    LabeledContent("Lip-sync offset") {
                        Slider(value: $model.syncOffsetMillis, in: -200 ... 200, step: 10)
                        Text("\(Int(model.syncOffsetMillis)) ms").monospacedDigit().frame(width: 70, alignment: .trailing)
                    }
                }

                Section {
                    Toggle("Crossfade (300 ms)", isOn: $model.crossfades)
                    PhotosPicker(selection: $brbPhoto, matching: .images) {
                        Label(brbPickerTitle, systemImage: "photo")
                    }
                    .accessibilityIdentifier("brbPicker")
                    if model.beRightBackImage != nil {
                        Button("Use the default Be Right Back screen", role: .destructive) { model.removeBeRightBackImage() }
                    }
                    if let brbError { Text(brbError).foregroundStyle(.red).font(.caption) }
                    Button("Reset Built-in Scenes", role: .destructive) { model.resetScenes() }
                } header: {
                    Text("Scenes")
                } footer: {
                    Text("Tip: in Screen + Cam, drag the camera on the Stream Preview to move it.")
                }
                .onChange(of: brbPhoto) { _, item in loadBeRightBack(item) }

                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("appearancePicker")
                }

                if let agent = model.agent { AgentSection(agent: agent) }

                DiagnosticsSection()

                Section {
                    Link(destination: URL(string: "https://github.com/proSamik/panda-stream/releases/latest")!) {
                        Label("Get Panda Stream Sender for Mac", systemImage: "laptopcomputer.and.arrow.down")
                    }
                } header: {
                    Text("Mac App")
                } footer: {
                    Text("Panda Stream Sender captures your Mac's screen, camera and sound and sends them to this iPad. Download it on your Mac from the latest release.")
                }

                Section("About") {
                    Link(destination: URL(string: "https://github.com/proSamik/panda-stream")!) {
                        Label("Source Code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    LabeledContent("License", value: "GNU AGPL-3.0")
                    Text("Panda Stream is open source. No analytics, no tracking. Google sign-in is optional. It only checks your stream and creates, chats in and ends your YouTube live events.")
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
            HStack {
                Text("Live chat")
                HelpButton(title: "How do I get a YouTube API key?", identifier: "youtubeKeyHelp") { YouTubeKeyHelp() }
            }
        } footer: {
            Text("Twitch chat is read anonymously, no key needed. YouTube needs your own YouTube Data API v3 key (tap ? to see how to get one). Finding your live stream uses about 100 quota units, so it happens once; pasting the video link skips it. Comments are shown only to you.")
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

    private func loadBeRightBack(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw StudioError.unreadableImage }
                try model.setBeRightBackImage(data)
                brbError = nil
            } catch {
                brbError = error.localizedDescription
            }
            brbPhoto = nil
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
