//
//  ContentView.swift
//  StudioDesk
//
//  Created by Samik Choudhury on 08/12/26.
//
//  Studio layout. Landscape: inputs on the left (Mac screen, camera, audio), the Stream
//  Preview and scene buttons on the right; with chat open, chat takes the right side. Portrait: Stream Preview (and chat) first,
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

    /// Landscape without chat: narrow inputs column (25–35 %) so the Stream Preview and scene
    /// buttons get most of the width and height.
    /// With chat: the Stream Preview, small scene buttons, both inputs side by side and audio
    /// share the left column, sized so they fill the height; chat takes the rest, full height.
    private func landscape(width: CGFloat, height: CGFloat) -> some View {
        let spacing: CGFloat = 16
        return HStack(alignment: .top, spacing: spacing) {
            if model.showsChat {
                VStack(alignment: .leading, spacing: 12) {
                    program
                    SceneBar(compact: true)
                    HStack(alignment: .top, spacing: spacing) {
                        macSource
                        cameraSource
                    }
                    AudioStrips()
                }
                .frame(width: Self.chatLeftWidth(width: width, height: height, spacing: spacing))
                ChatPanel().frame(maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    macSource
                    cameraSource
                    AudioStrips()
                }
                .frame(width: width - spacing - Self.previewWidth(width: width, height: height, spacing: spacing))
                VStack(alignment: .leading, spacing: 16) {
                    program
                    SceneBar()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    /// Without chat: the widest Stream Preview whose 16:9 picture, title and scene buttons
    /// (≈ 26 + 16 + 96) fit `height`; it takes 65–75 % of the width.
    static func previewWidth(width: CGFloat, height: CGFloat, spacing: CGFloat) -> CGFloat {
        let fitting = (height - 138) * 16 / 9
        return min(max(fitting, (width - spacing) * 0.65), (width - spacing) * 0.75)
    }

    /// Widest left column (with chat open) whose 16:9 preview, scene icons, two side-by-side
    /// inputs and audio still fit `height`; between 45 % and 62 % of the width.
    static func chatLeftWidth(width: CGFloat, height: CGFloat, spacing: CGFloat) -> CGFloat {
        // Height = preview (w·9/16 + title) + scene icons + inputs ((w − spacing)/2·9/16 + title + chip)
        //          + audio + gaps. Fixed parts ≈ 26 + 44 + 26 + 40 + 50 + 4·12.
        let fixed: CGFloat = 234
        let perWidth: CGFloat = 9 / 16 + 9 / 32
        let fitting = (height - fixed + spacing * 9 / 32) / perWidth
        return min(max(fitting, (width - spacing) * 0.45), (width - spacing) * 0.62)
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
                .popover(isPresented: $showingScreenPicker) { ScreenSourcePicker().environment(model).solidPopoverBackground() }
            MacHealthChip()
        }
    }

    /// Chosen camera as it arrives; the Change button opens the Mac / iPad / off picker.
    private var cameraSource: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonitorView(title: "Camera", sceneName: model.cameraName ?? "", view: model.cameraView,
                        placeholder: model.cameraPlaceholder, placeholderSymbol: "video", identifier: "camera",
                        changeAction: { showingCameraPicker = true })
                .popover(isPresented: $showingCameraPicker) { CameraPicker().environment(model).solidPopoverBackground() }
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
                Text("Panda Stream").font(.title3.weight(.bold))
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
