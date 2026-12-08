//
//  ContentView.swift
//  StudioDesk
//
//  Created by Samik Choudhury on 08/12/26.
//
//  Studio layout: Preview | Program on top, scenes, health and audio below,
//  Go Live in the toolbar, Mac controls and settings in side sheets.
//

import SwiftUI

struct ContentView: View {
    @Environment(StudioModel.self) private var model
    @State private var showingMac = false
    @State private var showingSettings = false

    var body: some View {
        VStack(spacing: 16) {
            topBar
            if let banner = model.banner {
                BannerView(text: banner) { model.dismissBanner() }
            }
            HStack(alignment: .top, spacing: 16) {
                MonitorView(title: "Preview", sceneName: model.previewScene.name, view: model.previewView)
                MonitorView(title: "Program", sceneName: model.programScene.name, view: model.programView,
                            isProgram: true, isLive: model.isLive)
            }
            SceneBar()
            HealthBar()
            Spacer(minLength: 0)
        }
        .padding()
        .sheet(isPresented: $showingMac) {
            NavigationStack {
                MacPanel()
                    .navigationTitle("Mac")
                    .toolbar { Button("Done") { showingMac = false }.accessibilityIdentifier("doneMac") }
            }
        }
        .sheet(isPresented: $showingSettings) { SettingsView() }
    }

    /// Always-visible controls: the main action (Go Live) is never hidden in an overflow menu.
    private var topBar: some View {
        HStack(spacing: 12) {
            Text("StudioDesk").font(.title3.weight(.bold))
            Button("Mac", systemImage: "macbook") { showingMac = true }
                .accessibilityIdentifier("openMacPanel")
            Button("Settings", systemImage: "gearshape") { showingSettings = true }
                .accessibilityIdentifier("openSettings")
            Spacer()
            LiveControls()
        }
        .buttonStyle(.bordered)
    }
}

private struct BannerView: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).font(.callout)
            Spacer()
            Button("Dismiss", action: dismiss)
        }
        .padding(12)
        .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("banner")
    }
}

#Preview {
    ContentView()
        .environment(StudioModel(isUITesting: true))
}
