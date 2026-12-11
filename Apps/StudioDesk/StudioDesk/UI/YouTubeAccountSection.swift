//
//  YouTubeAccountSection.swift
//  StudioDesk
//
//  Settings ▸ YouTube account: optional Google sign-in with the user's own Google OAuth client.
//  Go Live then creates (or reuses) the YouTube live event with the title and visibility below,
//  shows its link, reads its chat and shows "LIVE" only once YouTube confirms it is receiving
//  the stream. Streaming with a stream key needs none of this.
//

import AuthenticationServices
import SwiftUI

struct YouTubeAccountSection: View {
    @Environment(StudioModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var isSigningIn = false
    @State private var error: String?
    @State private var clientIDDraft = ""
    @State private var clientSecretDraft = ""
    @State private var clientError: String?
    @State private var showClient = false

    var body: some View {
        @Bindable var model = model
        let account = model.youtubeAccount
        Section {
            if account.isSignedIn {
                Label(account.channelName.map { "Signed in: \($0)" } ?? "Signed in with Google",
                      systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                    .accessibilityIdentifier("googleSignedIn")
                if account.canManageEvents {
                    LabeledContent("Live event title") {
                        TextField("Panda Stream Live", text: $model.youtubeEventSettings.title)
                            .multilineTextAlignment(.trailing)
                    }
                    Picker("Visibility", selection: $model.youtubeEventSettings.privacy) {
                        ForEach(YouTubePrivacy.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("youtubePrivacy")
                } else {
                    Label("Sign in again so Panda Stream can create your YouTube live events.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.callout)
                }
                Button("Use a Different Google Account") {
                    account.signOut()
                    signIn()
                }
                .disabled(isSigningIn)
                Button("Sign Out of Google", role: .destructive) {
                    account.signOut()
                    model.checkYouTubeIngest()
                }
                .accessibilityIdentifier("googleSignOut")
            } else if account.isAvailable {
                Button {
                    signIn()
                } label: {
                    if isSigningIn { ProgressView() } else { Label("Sign in with Google", systemImage: "person.crop.circle.badge.checkmark") }
                }
                .disabled(isSigningIn)
                .accessibilityIdentifier("googleSignIn")
            } else {
                Text("To sign in, first add your own Google OAuth client below. Streaming with a stream key works without it.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
            DisclosureGroup(isExpanded: $showClient) {
                TextField("Client ID", text: $clientIDDraft, prompt: Text("123-abc.apps.googleusercontent.com"))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("googleClientID")
                SecureField("Client secret (optional)", text: $clientSecretDraft)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("googleClientSecret")
                Button("Save Client") { saveClient() }
                    .disabled(clientIDDraft.trimmingCharacters(in: .whitespaces).isEmpty
                              || (clientIDDraft == account.clientID && clientSecretDraft == account.clientSecret))
                    .accessibilityIdentifier("saveGoogleClient")
                if account.hasOwnClient {
                    Button("Remove Client", role: .destructive) {
                        account.removeClient()
                        loadDrafts()
                        model.checkYouTubeIngest()
                    }
                }
                if let clientError { Text(clientError).foregroundStyle(.red).font(.caption) }
            } label: {
                HStack {
                    Text("Your Google OAuth client")
                    Spacer()
                    HelpButton(title: "How do I get a Google OAuth client?", identifier: "googleClientHelp") { GoogleClientHelp() }
                }
            }
            .accessibilityIdentifier("googleClientGroup")
        } header: {
            Text("YouTube account (optional)")
        } footer: {
            Text("Go Live creates your YouTube live event with this title and visibility (or uses one you made in YouTube Studio), shows its link, reads its chat, and says “LIVE” only once YouTube receives your video. Panda Stream only uses YouTube’s live-streaming features; it never changes or deletes your videos. Your Google client and sign-in are stored only in this iPad’s Keychain and are sent only to Google.")
        }
        .task(id: account.isSignedIn) {
            if account.isSignedIn, account.channelName == nil { await account.loadChannelName() }
        }
        .onAppear {
            loadDrafts()
            showClient = !account.isAvailable
        }
    }

    private func loadDrafts() {
        clientIDDraft = model.youtubeAccount.clientID
        clientSecretDraft = model.youtubeAccount.clientSecret
        clientError = nil
    }

    private func saveClient() {
        do {
            try model.youtubeAccount.setClient(id: clientIDDraft, secret: clientSecretDraft)
            loadDrafts()
            showClient = false
        } catch {
            clientError = error.localizedDescription
        }
    }

    private func signIn() {
        isSigningIn = true
        error = nil
        Task {
            defer { isSigningIn = false }
            do {
                try await model.youtubeAccount.signIn { url, scheme in
                    try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: scheme,
                                                                    preferredBrowserSession: .ephemeral)
                }
                model.checkYouTubeIngest()
            } catch let failure as ASWebAuthenticationSessionError where failure.code == .canceledLogin {
                // The user closed the sign-in sheet.
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Under the saved stream key: asks YouTube which of the signed-in channel's streams owns it.
struct YouTubeKeyCheck: View {
    @Environment(StudioModel.self) private var model
    @State private var result: Result<String, Error>?

    var body: some View {
        let account = model.youtubeAccount
        Group {
            if !account.isSignedIn {
                Label("Sign in with Google above to check this key with YouTube.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            } else {
                switch result {
                case nil:
                    Label("Checking the key with YouTube…", systemImage: "hourglass").foregroundStyle(.secondary)
                case let .success(name)?:
                    Label("YouTube: key “\(name)” is on \(account.channelName ?? "your channel")", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                case let .failure(error)?:
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        }
        .font(.callout)
        .accessibilityIdentifier("youtubeKeyCheck")
        .task(id: "\(account.isSignedIn)-\(model.hasStreamKey)") {
            result = nil
            guard account.isSignedIn, model.hasStreamKey else { return }
            result = await model.checkYouTubeKey()
        }
    }
}
