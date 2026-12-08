//
//  ContentView.swift
//  StudioDesk
//
//  Created by Samik Choudhury on 08/12/26.
//
//  Studio layout. Landscape: inputs on the left (Mac screen, camera, audio), the merged
//  program and scene buttons on the right. Portrait: program first, then inputs, scenes,
//  audio. Go Live is always in the top bar.
//

import SwiftUI

struct ContentView: View {
    @Environment(StudioModel.self) private var model
    @State private var showingMac = false
    @State private var showingSettings = false
    @State private var showingScreenPicker = false
    @State private var showingCameraPicker = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// iPadOS windows can be resized down to phone-like sizes; adapt instead of overflowing.
    private var isCompact: Bool { sizeClass == .compact }

    var body: some View {
        VStack(spacing: 16) {
            topBar
            if let banner = model.banner {
                BannerView(text: banner) { model.dismissBanner() }
            }
            // The iPad decides the shape: landscape = two columns, portrait = rows.
            GeometryReader { geometry in
                Group {
                    if geometry.size.width >= geometry.size.height {
                        landscape(width: geometry.size.width)
                    } else {
                        portrait
                    }
                }
                // Live comments float over the studio (never in the program).
                .overlay(alignment: .topTrailing) {
                    if model.showsChat {
                        ChatPanel()
                            .frame(width: min(380, geometry.size.width * 0.9), height: geometry.size.height * 0.85)
                            .shadow(radius: 12)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(.snappy, value: model.showsChat)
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
        // A new Mac wants pairing: bring the code up without a hunt.
        .onChange(of: model.isPairing) { _, pairing in
            if pairing { showingMac = true }
        }
    }

    /// Landscape: inputs on the left (2/5), the merged program on the right (3/5).
    private func landscape(width: CGFloat) -> some View {
        let spacing: CGFloat = 16
        return HStack(alignment: .top, spacing: spacing) {
            VStack(alignment: .leading, spacing: 12) {
                macSource
                cameraSource
                AudioStrips()
            }
            .frame(width: (width - spacing) * 0.4)
            VStack(alignment: .leading, spacing: 16) {
                program
                SceneBar().frame(maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Portrait: the program first, then the inputs side by side, then scene buttons that take
    /// the remaining height, then audio. Scrolls only if the window is too short for all of it.
    private var portrait: some View {
        ViewThatFits(in: .vertical) {
            portraitRows
            ScrollView { portraitRows }
        }
    }

    private var portraitRows: some View {
        VStack(alignment: .leading, spacing: 16) {
            program
            HStack(alignment: .top, spacing: 16) {
                macSource
                cameraSource
            }
            SceneBar()
                .frame(minHeight: 120, maxHeight: .infinity)
            AudioStrips()
        }
    }

    /// Mac screen as it arrives; tap to choose display or window (floating widget).
    private var macSource: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonitorView(title: "Mac Screen", sceneName: model.macName == nil ? "" : "Tap to choose",
                        view: model.macView, placeholder: model.macPlaceholder, identifier: "mac")
                .contentShape(Rectangle())
                .onTapGesture { showingScreenPicker = true }
                .popover(isPresented: $showingScreenPicker) { ScreenSourcePicker().environment(model) }
            MacHealthChip()
        }
    }

    /// Chosen camera as it arrives; tap to choose Mac, iPad or off.
    private var cameraSource: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonitorView(title: "Camera", sceneName: model.cameraName ?? "Tap to choose", view: model.cameraView,
                        placeholder: model.cameraPlaceholder, placeholderSymbol: "video", identifier: "camera")
                .contentShape(Rectangle())
                .onTapGesture { showingCameraPicker = true }
                .popover(isPresented: $showingCameraPicker) { CameraPicker().environment(model) }
            CameraHealthChip()
        }
    }

    /// What goes out to the stream.
    private var program: some View {
        MonitorView(title: "Program", sceneName: model.programScene.name, view: model.programView,
                    isProgram: true, isLive: model.isLive,
                    placeholder: model.showsMac(model.programScene) ? model.macPlaceholder : nil,
                    identifier: "program")
            .layoutPriority(1)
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
                FollowToggle()
                ChatToggle()
            }
            .labelStyle(isCompact ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
            Spacer(minLength: 8)
            LiveControls(isCompact: isCompact)
        }
        .buttonStyle(.bordered)
    }
}

/// Follow the Mac cursor (zoom or magnifier). ⌘F on a hardware keyboard, like Subclip Live.
private struct FollowToggle: View {
    @Environment(StudioModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Toggle(isOn: $model.zoom.isFollowing) {
            Label(model.zoom.followMode == .magnifier ? "Magnifier" : "Follow",
                  systemImage: model.zoom.followMode == .magnifier ? "magnifyingglass.circle" : "scope")
        }
        .toggleStyle(.button)
        .tint(model.zoom.isFollowing ? .accentColor : nil)
        .keyboardShortcut("f", modifiers: .command)
        .accessibilityIdentifier("followToggle")
    }
}

/// Shows or hides the live comments panel.
private struct ChatToggle: View {
    @Environment(StudioModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Toggle(isOn: $model.showsChat) {
            Label("Chat", systemImage: "bubble.left.and.bubble.right")
        }
        .toggleStyle(.button)
        .accessibilityIdentifier("chatToggle")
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
