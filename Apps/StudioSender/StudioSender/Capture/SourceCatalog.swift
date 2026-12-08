//
//  SourceCatalog.swift
//  StudioSender
//
//  Lists what can be captured and turns the iPad's `SourceSelection` into a
//  ScreenCaptureKit filter. StudioSender's own windows are never offered.
//

import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import StudioProtocol

/// Everything the capture engine and input monitor need to know about one source.
nonisolated struct CaptureSource: @unchecked Sendable {
    let selection: SourceSelection
    let filter: SCContentFilter
    let name: String
    /// Native size in pixels.
    let pixelSize: CGSize
    /// Frame in Core Graphics global coordinates (top-left origin), for input mapping.
    let frame: CGRect
    let scale: Double
}

nonisolated enum SourceCatalog {
    static let maxWindows = 100
    static let maxApps = 100

    static func content() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    }

    static func list(from content: SCShareableContent) -> SourceList {
        let ownBundle = Bundle.main.bundleIdentifier
        let displays = content.displays.map {
            DisplaySource(id: $0.displayID, name: displayName($0.displayID), width: $0.width, height: $0.height)
        }
        let windows = content.windows
            .filter { $0.owningApplication?.bundleIdentifier != ownBundle && $0.isOnScreen && $0.frame.width >= 120 && $0.frame.height >= 80 }
            .filter { !($0.title ?? "").isEmpty }
            .prefix(maxWindows)
            .map { WindowSource(id: $0.windowID, appName: String(($0.owningApplication?.applicationName ?? "").prefix(80)),
                                title: String(($0.title ?? "").prefix(120))) }
        let apps = content.applications
            .filter { $0.bundleIdentifier != ownBundle && !$0.bundleIdentifier.isEmpty }
            .sorted { $0.applicationName.localizedCaseInsensitiveCompare($1.applicationName) == .orderedAscending }
            .prefix(maxApps)
            .map { AppSource(bundleID: $0.bundleIdentifier, name: String($0.applicationName.prefix(80))) }
        return SourceList(displays: displays, windows: Array(windows), apps: Array(apps))
    }

    /// The main display, excluding StudioSender itself.
    static func defaultSelection(in content: SCShareableContent) -> SourceSelection? {
        let main = content.displays.first { $0.displayID == CGMainDisplayID() } ?? content.displays.first
        return main.map { .display(id: $0.displayID, excludedBundleIDs: []) }
    }

    static func resolve(_ selection: SourceSelection, in content: SCShareableContent) -> CaptureSource? {
        let ownApps = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        switch selection {
        case let .display(id, excluded):
            guard let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
            let excludedApps = ownApps + content.applications.filter { excluded.contains($0.bundleIdentifier) }
            let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
            return CaptureSource(selection: selection, filter: filter, name: displayName(id),
                                 pixelSize: pixelSize(of: filter), frame: CGDisplayBounds(id),
                                 scale: Double(filter.pointPixelScale))
        case let .window(id):
            guard let window = content.windows.first(where: { $0.windowID == id }),
                  window.owningApplication?.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let name = [window.owningApplication?.applicationName, window.title].compactMap { $0 }.joined(separator: " — ")
            return CaptureSource(selection: selection, filter: filter, name: name, pixelSize: pixelSize(of: filter),
                                 frame: window.frame, scale: Double(filter.pointPixelScale))
        }
    }

    private static func pixelSize(of filter: SCContentFilter) -> CGSize {
        let scale = CGFloat(filter.pointPixelScale)
        return CGSize(width: filter.contentRect.width * scale, height: filter.contentRect.height * scale)
    }

    private static func displayName(_ id: CGDirectDisplayID) -> String {
        if CGDisplayIsBuiltin(id) != 0 { return "Built-in Display" }
        return "Display \(id)"
    }
}
