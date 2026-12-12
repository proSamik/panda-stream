//
//  StudioDeskApp.swift
//  StudioDesk
//
//  Created by Samik Choudhury on 08/12/26.
//

import StudioAppearance
import SwiftUI

@main
struct StudioDeskApp: App {
    @State private var model = StudioModel()
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .task { model.start() }
                // On the windows, not via preferredColorScheme, so sheets and popovers follow and
                // going back to System works without a relaunch.
                .onAppear { appearance.apply() }
                .onChange(of: appearance) { _, new in new.apply() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.agent?.resume()
                model.didBecomeActive()
            } else {
                model.willResignActive()
            }
        }
    }
}
