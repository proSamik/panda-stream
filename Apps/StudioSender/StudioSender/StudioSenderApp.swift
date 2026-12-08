//
//  StudioSenderApp.swift
//  StudioSender
//
//  Created by Samik Choudhury on 08/12/26.
//

import SwiftUI

@main
struct StudioSenderApp: App {
    @State private var controller = SenderController()

    var body: some Scene {
        // Main window: permissions, pairing and trusted devices. Opens on launch.
        Window("StudioSender", id: "main") {
            ContentView()
                .environment(controller)
        }
        .windowResizability(.contentSize)

        // Always-available status and quick controls in the menu bar.
        MenuBarExtra {
            MenuBarView()
                .environment(controller)
        } label: {
            Image(systemName: controller.menuBarSymbol)
                .accessibilityLabel("StudioSender")
        }
        .menuBarExtraStyle(.window)
    }
}
