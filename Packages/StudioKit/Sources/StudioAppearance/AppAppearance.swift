//
//  AppAppearance.swift
//  StudioAppearance
//
//  System / Light / Dark for both apps. Stored in UserDefaults under one key and applied
//  app-wide: every iPad window, and on the Mac every window including the menu-bar panel.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

public enum AppAppearance: String, CaseIterable, Identifiable, Codable, Sendable {
    case system, light, dark

    /// UserDefaults key, for `@AppStorage(AppAppearance.storageKey)`.
    public static let storageKey = "appearance.v1"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// nil follows the system.
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// The saved choice, or System when nothing (or something unknown) is saved.
    public static func stored(in defaults: UserDefaults = .standard) -> AppAppearance {
        defaults.string(forKey: storageKey).flatMap(AppAppearance.init(rawValue:)) ?? .system
    }

    #if canImport(UIKit)
    public var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    /// Overrides every window of the app, so sheets and popovers follow too.
    @MainActor public func apply() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = interfaceStyle }
        }
    }
    #elseif canImport(AppKit)
    public var appearanceName: NSAppearance.Name? {
        switch self {
        case .system: nil
        case .light: .aqua
        case .dark: .darkAqua
        }
    }

    /// Sets the whole app's appearance, menu-bar panel included.
    @MainActor public func apply() {
        NSApp?.appearance = appearanceName.flatMap(NSAppearance.init(named:))
    }
    #endif
}
