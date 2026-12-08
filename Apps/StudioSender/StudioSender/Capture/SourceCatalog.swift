//
//  SourceCatalog.swift
//  StudioSender
//
//  Lists what can be captured and turns the iPad's `SourceSelection` into a
//  ScreenCaptureKit filter. StudioSender's own windows are never offered.
//

import CoreGraphics
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import StudioProtocol
import UniformTypeIdentifiers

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
    /// Thumbnails for every display and the first windows (each ≤ 24 KB JPEG, ~320 px wide).
    static let maxWindowThumbnails = 24
    static let thumbnailWidth = 320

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

    /// `list(from:)` plus small previews, captured in parallel. Thumbnails are best effort:
    /// a source that can't be captured is still listed, just without a picture.
    static func listWithThumbnails(from content: SCShareableContent) async -> SourceList {
        var list = list(from: content)
        let displayFilters = content.displays.map { ($0.displayID, SCContentFilter(display: $0, excludingWindows: [])) }
        let windowFilters = list.windows.prefix(maxWindowThumbnails).compactMap { source -> (UInt32, SCContentFilter)? in
            content.windows.first { $0.windowID == source.id }.map { (source.id, SCContentFilter(desktopIndependentWindow: $0)) }
        }
        async let displayShots = thumbnails(displayFilters)
        async let windowShots = thumbnails(windowFilters)
        let (displays, windows) = await (displayShots, windowShots)
        for index in list.displays.indices { list.displays[index].thumbnail = displays[list.displays[index].id] }
        for index in list.windows.indices { list.windows[index].thumbnail = windows[list.windows[index].id] }
        return list
    }

    private static func thumbnails(_ filters: [(UInt32, SCContentFilter)]) async -> [UInt32: Data] {
        await withTaskGroup(of: (UInt32, Data?).self) { group in
            for (id, filter) in filters {
                group.addTask { (id, await thumbnail(of: filter)) }
            }
            var result: [UInt32: Data] = [:]
            for await (id, data) in group { result[id] = data }
            return result
        }
    }

    private static func thumbnail(of filter: SCContentFilter) async -> Data? {
        let configuration = SCStreamConfiguration()
        let aspect = filter.contentRect.height / max(filter.contentRect.width, 1)
        configuration.width = thumbnailWidth
        configuration.height = max(2, Int(CGFloat(thumbnailWidth) * aspect))
        configuration.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) else {
            return nil
        }
        return jpeg(image, maxBytes: SourceThumbnail.maxBytes)
    }

    /// Smallest-acceptable JPEG under `maxBytes` (quality steps down until it fits).
    static func jpeg(_ image: CGImage, maxBytes: Int) -> Data? {
        for quality in [0.6, 0.45, 0.3, 0.2, 0.1] {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            if data.length <= maxBytes { return data as Data }
        }
        return nil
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
