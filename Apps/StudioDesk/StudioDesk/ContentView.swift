//
//  ContentView.swift
//  StudioDesk
//
//  Created by Samik Choudhury on 08/12/26.
//
//  Studio layout. Landscape: inputs on the left (Mac screen, camera, audio), the Stream
//  Preview, scene buttons and chat on the right. Portrait: Stream Preview (and chat) first,
//  then inputs, scenes, audio. Go Live is always in the top bar.
//

import SwiftUI

struct ContentView: View {
    @Environment(StudioModel.self) private var model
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
                if geometry.size.width >= geometry.size.height {
                    landscape(width: geometry.size.width, height: geometry.size.height)
                } else {
                    portrait(size: geometry.size)
                }
            }
            .animation(.snappy, value: model.showsChat)
        }
        .padding()
        .sheet(isPresented: $showingSettings) { SettingsView() }
        // A new Mac wants pairing: bring the code up without a hunt.
        .onChange(of: model.isPairing) { _, pairing in
            if pairing { showingSettings = true }
        }
    }

    /// Landscape: inputs on the left (2/5); on the right the Stream Preview, scene buttons,
    /// and — when open — the live chat underneath.
    private func landscape(width: CGFloat, height: CGFloat) -> some View {
        let spacing: CGFloat = 16
        return HStack(alignment: .top, spacing: spacing) {
            VStack(alignment: .leading, spacing: 12) {
                macSource
                cameraSource
                AudioStrips()
            }
            .frame(width: (width - spacing) * 0.4)
            if model.showsChat {
                // Chat gets 70 % of the column; preview and small scene icons share the rest.
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 8) {
                        program
                        SceneBar(compact: true)
                    }
                    .frame(height: height * 0.3 - 10)
                    ChatPanel().frame(height: height * 0.7)
                }
                .frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    program
                    SceneBar().frame(maxHeight: .infinity, alignment: .top)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// Portrait: the Stream Preview first, then the inputs side by side, scene buttons, audio.
    /// With chat open, the first row takes 70 % of the height and the chat 55 % of its width.
    /// Scrolls only if the window is too short for everything.
    private func portrait(size: CGSize) -> some View {
        ViewThatFits(in: .vertical) {
            portraitRows(size: size)
            ScrollView { portraitRows(size: size) }
        }
    }

    private func portraitRows(size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.showsChat {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        program
                        SceneBar(compact: true)
                    }
                    .frame(width: (size.width - 16) * 0.45)
                    ChatPanel()
                }
                .frame(height: size.height * 0.7)
            } else {
                program
            }
            HStack(alignment: .top, spacing: 16) {
                macSource
                cameraSource
            }
            if !model.showsChat {
                SceneBar()
                    .frame(minHeight: 120, maxHeight: .infinity)
            }
            AudioStrips()
        }
    }

    /// Mac screen as it arrives; the Change button opens the display/window picker.
    private var macSource: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonitorView(title: "Mac Screen", sceneName: "", view: model.macView, placeholder: model.macPlaceholder,
                        identifier: "mac", changeAction: { showingScreenPicker = true })
                .popover(isPresented: $showingScreenPicker) { ScreenSourcePicker().environment(model) }
            MacHealthChip()
        }
    }

    /// Chosen camera as it arrives; the Change button opens the Mac / iPad / off picker.
    private var cameraSource: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonitorView(title: "Camera", sceneName: model.cameraName ?? "", view: model.cameraView,
                        placeholder: model.cameraPlaceholder, placeholderSymbol: "video", identifier: "camera",
                        changeAction: { showingCameraPicker = true })
                .popover(isPresented: $showingCameraPicker) { CameraPicker().environment(model) }
            CameraHealthChip()
        }
    }

    /// What goes out to the stream. Movable layers (the camera bubble) can be dragged.
    private var program: some View {
        MonitorView(title: "Stream Preview", sceneName: model.programScene.name, view: model.programView,
                    isProgram: true, isLive: model.isLive,
                    placeholder: model.showsMac(model.programScene) ? model.macPlaceholder : nil,
                    identifier: "program", allowsLayerDragging: true)
            .layoutPriority(1)
    }

    /// Always-visible controls: the main action (Go Live) is never hidden in an overflow menu.
    private var topBar: some View {
        HStack(spacing: 12) {
            if !isCompact {
                Text("StudioDesk").font(.title3.weight(.bold))
            }
            Group {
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
            Label(model.zoom.effect == .magnifier ? "Magnifier" : "Follow",
                  systemImage: model.zoom.effect == .magnifier ? "magnifyingglass.circle" : "scope")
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
