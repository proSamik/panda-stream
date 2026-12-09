//
//  YouTubeAccount.swift
//  StudioDesk
//
//  The optional Google sign-in: creates the YouTube live event, confirms YouTube receives the
//  stream and reads its chat. Only the refresh token (and the granted scopes) are kept, in the
//  Keychain (this device only); access tokens stay in memory. Without a Google client ID
//  in the build (Config/Secrets.local.xcconfig) the feature is hidden.
//

import Foundation
import Observation
import StudioSecurity

@MainActor
@Observable
final class YouTubeAccount {
    private(set) var isSignedIn = false
    /// The signed-in YouTube channel's name, so it is clear which account is used.
    private(set) var channelName: String?
    /// False for sign-ins from before StudioDesk asked to manage live events (read-only).
    private(set) var canManageEvents = false
    let oauth: GoogleOAuth?

    var isAvailable: Bool { oauth != nil }

    private static let refreshAccount = "google-refresh-token"
    private static let scopeAccount = "google-granted-scope"
    private let keychain: any SecureStore
    private var accessToken: (value: String, expires: Date)?

    init(keychain: any SecureStore, clientID: String?) {
        self.keychain = keychain
        oauth = GoogleOAuth(clientID: clientID)
        isSignedIn = oauth != nil && refreshToken != nil
        canManageEvents = isSignedIn && GoogleOAuth.allowsManaging(storedScope)
    }

    /// `authenticate` shows Google's sign-in page and returns the redirect URL
    /// (SwiftUI's `webAuthenticationSession`).
    func signIn(authenticate: (URL, String) async throws -> URL) async throws {
        guard let oauth else { return }
        let request = oauth.authorizationRequest()
        let callback = try await authenticate(request.url, oauth.callbackScheme)
        let code = try GoogleOAuth.code(from: callback, expectedState: request.state)
        let tokens = try await oauth.exchange(code: code, verifier: request.verifier)
        guard let refresh = tokens.refreshToken else { throw GoogleOAuth.Failure.denied("no refresh token") }
        try keychain.set(Data(refresh.utf8), for: Self.refreshAccount)
        remember(tokens)
        isSignedIn = true
        await loadChannelName()
    }

    /// Reads the channel name (channels.list, 1 quota unit). Leaves it empty on failure.
    func loadChannelName() async {
        guard isSignedIn, let token = try? await validAccessToken() else { return }
        var components = URLComponents(url: YouTubeAPI.base.appending(path: "channels"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "part", value: "snippet"), URLQueryItem(name: "mine", value: "true")]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let list = try? JSONDecoder().decode(ChannelSnippets.self, from: data) else { return }
        channelName = list.items?.first?.snippet.title ?? "No YouTube channel on this account"
    }

    private struct ChannelSnippets: Decodable {
        let items: [Item]?
        struct Item: Decodable { let snippet: Snippet }
        struct Snippet: Decodable { let title: String }
    }

    func signOut() {
        let token = refreshToken
        try? keychain.remove(Self.refreshAccount)
        try? keychain.remove(Self.scopeAccount)
        accessToken = nil
        channelName = nil
        isSignedIn = false
        canManageEvents = false
        if let token { Task { await GoogleOAuth.revoke(token) } }
    }

    /// A valid access token, refreshed when it is about to expire.
    func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let accessToken, accessToken.expires > .now.addingTimeInterval(60) { return accessToken.value }
        guard let oauth, let refresh = refreshToken else { throw GoogleOAuth.Failure.expired }
        do {
            let tokens = try await oauth.refresh(refresh)
            remember(tokens)
            return tokens.accessToken
        } catch GoogleOAuth.Failure.expired {
            signOut()
            throw GoogleOAuth.Failure.expired
        }
    }

    private func remember(_ tokens: GoogleOAuth.Tokens) {
        accessToken = (tokens.accessToken, .now.addingTimeInterval(TimeInterval(tokens.expiresIn)))
        if let scope = tokens.scope {
            try? keychain.set(Data(scope.utf8), for: Self.scopeAccount)
            canManageEvents = GoogleOAuth.allowsManaging(scope)
        }
    }

    private var storedScope: String? {
        (try? keychain.data(for: Self.scopeAccount)).flatMap { String(data: $0, encoding: .utf8) }
    }

    private var refreshToken: String? {
        (try? keychain.data(for: Self.refreshAccount)).flatMap { String(data: $0, encoding: .utf8) }
    }
}
