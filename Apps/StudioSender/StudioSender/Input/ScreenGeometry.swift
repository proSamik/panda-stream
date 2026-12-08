//
//  ScreenGeometry.swift
//  StudioSender
//
//  Converts global mouse positions into 0…1 coordinates of the captured source.
//  AppKit uses a bottom-left origin on the primary screen; ScreenCaptureKit and
//  Core Graphics use a top-left origin — this is the only place that knows both.
//

import CoreGraphics
import StudioProtocol

nonisolated enum ScreenGeometry {
    /// AppKit global point → Core Graphics global point.
    static func cgPoint(fromAppKit point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    /// Position inside `sourceFrame` (CG global coordinates) as 0…1, or `nil` when outside.
    static func normalized(_ point: CGPoint, in sourceFrame: CGRect) -> NormalizedPoint? {
        guard sourceFrame.width > 0, sourceFrame.height > 0, sourceFrame.contains(point) else { return nil }
        return NormalizedPoint(x: (point.x - sourceFrame.minX) / sourceFrame.width,
                               y: (point.y - sourceFrame.minY) / sourceFrame.height)
    }

    /// Output pixel size: the source's native pixels, scaled down to fit `limit`
    /// (never up), with even dimensions as the encoders require.
    static func outputSize(sourcePixels: CGSize, limit: CGSize) -> CGSize {
        guard sourcePixels.width > 0, sourcePixels.height > 0 else { return CGSize(width: 1_280, height: 720) }
        let scale = min(1, limit.width / sourcePixels.width, limit.height / sourcePixels.height)
        let even = { (value: CGFloat) in CGFloat(max(2, Int(value.rounded()) & ~1)) }
        return CGSize(width: even(sourcePixels.width * scale), height: even(sourcePixels.height * scale))
    }
}
