//
//  StudioSenderApp.swift
//  StudioSender
//
//  Created by Samik Choudhury on 08/12/26.
//

import StudioAppearance
import StudioTransport
import SwiftUI

@main
struct StudioSenderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var controller = SenderController()

    var body: some Scene {
        // Main window: permissions, pairing and trusted devices. Opens on launch.
        Window("Panda Stream Sender", id: "main") {
            ContentView()
                .environment(controller)
        }
        .windowResizability(.contentSize)

        // Always-available status and quick controls in the menu bar. UI-test copies stay out
        // of the menu bar so they never sit next to the real app's icon.
        MenuBarExtra(isInserted: .constant(!controller.isUITesting)) {
            MenuBarView()
                .environment(controller)
        } label: {
            MenuBarLabel()
                .environment(controller)
        }
        .menuBarExtraStyle(.menu)
    }
}

/// The menu-bar icon. It is always alive, so it is where a pairing request opens the
/// main window — the user must see the code even if they closed that window.
private struct MenuBarLabel: View {
    @Environment(SenderController.self) private var controller
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: controller.menuBarSymbol)
            .accessibilityLabel("Panda Stream Sender")
            .onChange(of: controller.pairingRequest?.id) { _, id in
                guard id != nil else { return }
                openWindow(id: "main")
                NSApp.activate()
            }
    }
}

/// StudioSender is a menu-bar app: closing its window must not quit it, or the iPad
/// would lose the Mac. Quit from the menu bar instead.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppAppearance.stored().apply()      // before any window or the menu-bar menu draws
        // A menu-bar menu takes the menu bar's look, not the app's. Give it the app's
        // Appearance setting each time it opens (nil, for System, keeps the menu bar's).
        NotificationCenter.default.addObserver(self, selector: #selector(menuWillShow(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
    }

    @objc private func menuWillShow(_ note: Notification) {
        (note.object as? NSMenu)?.appearance = NSApp.appearance
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
