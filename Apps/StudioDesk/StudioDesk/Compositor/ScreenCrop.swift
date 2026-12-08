//
//  ScreenCrop.swift
//  StudioDesk
//
//  Optional crop of the Mac screen (like Subclip Live's screen crop). The zoom animator
//  works inside the cropped area; this is the one place that converts between
//  "full Mac screen" and "cropped area" coordinates.
//

import StudioProtocol

nonisolated struct ScreenCrop: Codable, Equatable, Sendable {
    /// Part of the Mac screen that is shown, in 0…1 of the full screen.
    var rect: NormalizedRect = .unit

    static let minimumSize = 0.1

    var isCropped: Bool { rect != .unit }

    /// Keeps the crop at least 10 % in each direction and inside the screen.
    static func clamped(_ rect: NormalizedRect) -> NormalizedRect {
        let width = max(rect.width, minimumSize), height = max(rect.height, minimumSize)
        return NormalizedRect(x: min(rect.x, 1 - width), y: min(rect.y, 1 - height), width: width, height: height)
    }

    /// Full-screen point → cropped-area point, or `nil` when it is outside the crop.
    func toCropped(_ point: NormalizedPoint) -> NormalizedPoint? {
        let u = (point.x - rect.x) / rect.width, v = (point.y - rect.y) / rect.height
        guard (0 ... 1).contains(u), (0 ... 1).contains(v) else { return nil }
        return NormalizedPoint(x: u, y: v)
    }

    /// Cropped-area point → full-screen point.
    func toFull(_ point: NormalizedPoint) -> NormalizedPoint {
        NormalizedPoint(x: rect.x + point.x * rect.width, y: rect.y + point.y * rect.height)
    }

    /// Cropped-area rect (e.g. the zoom) → full-screen rect (what the compositor samples).
    func toFull(_ inner: NormalizedRect) -> NormalizedRect {
        NormalizedRect(x: rect.x + inner.x * rect.width, y: rect.y + inner.y * rect.height,
                       width: inner.width * rect.width, height: inner.height * rect.height)
    }
}
