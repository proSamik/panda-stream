//
//  StudioDeskApp.swift
//  StudioDesk
//
//  Created by Samik Choudhury on 08/12/26.
//

import SwiftUI

@main
struct StudioDeskApp: App {
    @State private var model = StudioModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .preferredColorScheme(.dark)
                .task { model.start() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.agent?.resume() } else { model.willResignActive() }
        }
    }
}
