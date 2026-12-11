//
//  GoogleOAuth.swift
//  StudioDesk
//
//  "Sign in with Google" for installed apps: OAuth 2.0 authorization code + PKCE, with the
//  user's own Google OAuth client (iOS type; a client secret is optional and sent only if given).
//  ASWebAuthenticationSession catches the reversed-client-ID redirect itself, so the scheme
//  needs no Info.plist registration. Asks for the YouTube scope so StudioDesk can create the live event (title, visibility),
//  bind it to the stream key, confirm YouTube receives the stream and read its chat — like OBS
//  with a connected account. Only live-streaming endpoints are used. Tokens go only to Google
//  and are never logged.
//

import CryptoKit
import Foundation

nonisolated struct GoogleOAuth: Sendable {
    static let scope = "https://www.googleapis.com/auth/youtube"
    static let authorizeURL = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    static let revokeURL = URL(string: "https://oauth2.googleapis.com/revoke")!
    private static let clientSuffix = ".apps.googleusercontent.com"

    /// An iOS OAuth client ID from Google Cloud, e.g. `123-abc.apps.googleusercontent.com`.
    let clientID: String
    /// Only some client types have one; iOS clients don't. Sent in the token requests when set.
    let clientSecret: String?

    init?(clientID: String?, clientSecret: String? = nil) {
        guard let id = clientID?.trimmingCharacters(in: .whitespacesAndNewlines), Self.isValidClientID(id) else { return nil }
        self.clientID = id
        let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.clientSecret = secret.isEmpty ? nil : secret
    }

    /// Whether `id` looks like a Google OAuth client ID (`<number>-<id>.apps.googleusercontent.com`).
    static func isValidClientID(_ id: String) -> Bool {
        let name = id.dropLast(clientSuffix.count)
        return id.hasSuffix(clientSuffix) && !name.isEmpty
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// Google's redirect scheme for iOS clients: the client ID reversed.
    var callbackScheme: String { "com.googleusercontent.apps." + clientID.dropLast(Self.clientSuffix.count) }
    var redirectURI: String { callbackScheme + ":/oauth2redirect" }

    struct Request: Sendable {
        let url: URL
        let verifier: String
        let state: String
    }

    struct Tokens: Decodable, Sendable {
        let accessToken: String
        let expiresIn: Int
        let refreshToken: String?
        /// Space-separated scopes Google actually granted.
        let scope: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
            case scope
        }
    }

    enum Failure: LocalizedError, Equatable {
        case stateMismatch
        case denied(String)
        case expired
        case server(String)

        var errorDescription: String? {
            switch self {
            case .stateMismatch: "Google sign-in was interrupted. Please try again."
            case let .denied(reason): "Google sign-in didn’t finish (\(reason))."
            case .expired: "Your Google sign-in expired. Sign in again in Settings."
            case let .server(message): message
            }
        }
    }

    func authorizationRequest() -> Request {
        let verifier = Self.randomToken(bytes: 32), state = Self.randomToken(bytes: 16)
        var components = URLComponents(url: Self.authorizeURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scope),
            URLQueryItem(name: "code_challenge", value: Self.challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            // Always show Google's account chooser, so a different account can be picked.
            URLQueryItem(name: "prompt", value: "select_account consent"),
        ]
        return Request(url: components.url!, verifier: verifier, state: state)
    }

    /// Whether a granted scope list allows creating live events (not just reading).
    static func allowsManaging(_ grantedScope: String?) -> Bool {
        (grantedScope ?? "").split(separator: " ").contains { $0 == scope || $0 == scope + ".force-ssl" }
    }

    /// The authorization code in Google's redirect, once `state` proves it answers our request.
    static func code(from callback: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        guard value("state") == expectedState else { throw Failure.stateMismatch }
        if let error = value("error") { throw Failure.denied(error) }
        guard let code = value("code"), !code.isEmpty else { throw Failure.denied("no code") }
        return code
    }

    func exchange(code: String, verifier: String) async throws -> Tokens {
        try await post(Self.tokenURL, withSecret(["client_id": clientID, "code": code, "code_verifier": verifier,
                                                  "redirect_uri": redirectURI, "grant_type": "authorization_code"]))
    }

    func refresh(_ refreshToken: String) async throws -> Tokens {
        try await post(Self.tokenURL, withSecret(["client_id": clientID, "refresh_token": refreshToken, "grant_type": "refresh_token"]))
    }

    /// The token request's fields, plus `client_secret` when the client has one.
    func withSecret(_ fields: [String: String]) -> [String: String] {
        guard let clientSecret else { return fields }
        return fields.merging(["client_secret": clientSecret]) { $1 }
    }

    /// Best effort: tells Google to forget this app's access.
    static func revoke(_ token: String) async {
        var request = URLRequest(url: revokeURL)
        request.httpMethod = "POST"
        request.httpBody = formBody(["token": token])
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        _ = try? await URLSession.shared.data(for: request)
    }

    // MARK: - Helpers

    /// PKCE S256: base64url(SHA-256(verifier)).
    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func randomToken(bytes: Int) -> String {
        base64URL(Data((0 ..< bytes).map { _ in UInt8.random(in: .min ... .max) }))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formBody(_ fields: [String: String]) -> Data {
        var components = URLComponents()
        components.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // `+` is not escaped by URLComponents but means a space in form bodies.
        return Data((components.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
    }

    private struct ErrorBody: Decodable {
        let error: String
        let errorDescription: String?
        enum CodingKeys: String, CodingKey { case error; case errorDescription = "error_description" }
    }

    private func post(_ url: URL, _ fields: [String: String]) async throws -> Tokens {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Self.formBody(fields)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
            if body?.error == "invalid_grant" { throw Failure.expired }
            throw Failure.server(body?.errorDescription ?? body?.error ?? "Google sign-in failed.")
        }
        return try JSONDecoder().decode(Tokens.self, from: data)
    }
}
