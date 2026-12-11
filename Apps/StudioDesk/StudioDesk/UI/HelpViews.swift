//
//  HelpViews.swift
//  StudioDesk
//
//  "?" buttons that explain, in plain steps, where first-time streamers find what a
//  field asks for.
//

import SwiftUI

/// A small "?" that opens an explanation in a popover.
struct HelpButton<Content: View>: View {
    let title: String
    let identifier: String
    @ViewBuilder let content: () -> Content
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Image(systemName: "questionmark.circle")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                content()
            }
            .padding(20)
            .frame(width: 400)
            .textCase(nil)
            .solidPopoverBackground()
        }
    }
}

struct StreamKeyHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your stream key tells the platform that the video is yours. Treat it like a password: anyone with it can stream to your channel.")
                .font(.callout)
            HelpSteps(platform: "Twitch", steps: [
                "Open the Twitch Creator Dashboard.",
                "Go to Settings, then Stream.",
                "Copy the Primary Stream key.",
            ], link: "https://dashboard.twitch.tv/settings/stream")
            HelpSteps(platform: "YouTube", steps: [
                "Open YouTube Studio and choose Go live (or Create, then Go live).",
                "Pick Stream (not Webcam).",
                "Copy the Stream key from Stream settings.",
            ], link: "https://studio.youtube.com")
            Text("Paste it here and tap Save Key. It is stored only in this iPad's Keychain.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct YouTubeKeyHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("To show YouTube comments, Panda Stream reads your live chat with your own free Google key. Twitch needs nothing.")
                .font(.callout)
            HelpSteps(platform: "Google Cloud", steps: [
                "Create a project (any name).",
                "In APIs & Services, enable YouTube Data API v3.",
                "In Credentials, create an API key.",
                "Restrict the key to YouTube Data API v3 and to this iOS app.",
            ], link: "https://console.cloud.google.com/apis/library/youtube.googleapis.com")
            Text("The free quota covers about 2 to 3 hours of live chat a day.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct GoogleClientHelp: View {
    private var bundleID: String { Bundle.main.bundleIdentifier ?? "com.prosamik.pandastream" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sign in with Google uses your own free Google OAuth client, so nothing goes through anyone else's server. You only need it to let Panda Stream create your YouTube live events; a stream key works without it.")
                .font(.callout)
            HelpSteps(platform: "Google Cloud", steps: [
                "Create a project (any name).",
                "In APIs & Services, enable YouTube Data API v3.",
                "In OAuth consent screen (Google Auth Platform), choose External and add your Google account under Test users.",
                "In Credentials, create an OAuth client ID of type iOS with the bundle ID \(bundleID).",
                "Copy the client ID (it ends in .apps.googleusercontent.com) and paste it here. iOS clients have no secret; leave that field empty.",
            ], link: "https://console.cloud.google.com/apis/credentials")
            Text("While the consent screen is in testing, Google asks you to sign in again every 7 days.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct HelpSteps: View {
    let platform: String
    let steps: [String]
    let link: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(platform).font(.subheadline.weight(.semibold))
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                Text("\(index + 1). \(step)").font(.callout)
            }
            if let url = URL(string: link) {
                Link("Open \(platform)", destination: url).font(.callout.weight(.semibold))
            }
        }
    }
}
