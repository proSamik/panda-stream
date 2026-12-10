//
//  AppAppearanceTests.swift
//  StudioAppearanceTests
//

import Foundation
import SwiftUI
import Testing
@testable import StudioAppearance

struct AppAppearanceTests {
    @Test func systemFollowsTheDevice() {
        #expect(AppAppearance.system.colorScheme == nil)
        #expect(AppAppearance.light.colorScheme == .light)
        #expect(AppAppearance.dark.colorScheme == .dark)
    }

    @Test func offersSystemLightDarkInOrder() {
        #expect(AppAppearance.allCases.map(\.title) == ["System", "Light", "Dark"])
    }

    @Test func storedDefaultsToSystem() throws {
        let defaults = try #require(UserDefaults(suiteName: "AppAppearanceTests.\(UUID().uuidString)"))
        #expect(AppAppearance.stored(in: defaults) == .system)
        defaults.set("dark", forKey: AppAppearance.storageKey)
        #expect(AppAppearance.stored(in: defaults) == .dark)
        defaults.set("sepia", forKey: AppAppearance.storageKey)
        #expect(AppAppearance.stored(in: defaults) == .system)
    }

    #if canImport(AppKit) && !canImport(UIKit)
    @Test func macAppearanceNames() {
        #expect(AppAppearance.system.appearanceName == nil)
        #expect(AppAppearance.light.appearanceName == .aqua)
        #expect(AppAppearance.dark.appearanceName == .darkAqua)
    }
    #endif
}
