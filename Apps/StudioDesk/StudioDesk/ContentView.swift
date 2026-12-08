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
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// iPadOS windows can be resized down to phone-like sizes; adapt instead of overflowing.
    private var isCompact: Bool { sizeClass == .compact }

    var body: some View {
        VStack(spacing: 12) {
            topBar
            ScrollView {
                VStack(spacing: 16) {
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
                }
            }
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
            if !isCompact {
                Text("StudioDesk").font(.title3.weight(.bold))
            }
            Group {
                Button("Mac", systemImage: "macbook") { showingMac = true }
                    .accessibilityIdentifier("openMacPanel")
                Button("Settings", systemImage: "gearshape") { showingSettings = true }
                    .accessibilityIdentifier("openSettings")
            }
            .labelStyle(isCompact ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
            Spacer(minLength: 8)
            LiveControls(isCompact: isCompact)
        }
        .buttonStyle(.bordered)
    }
}

/// Type-erased label style so the top bar can switch styles by size class.
private struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init(_ style: some LabelStyle) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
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
