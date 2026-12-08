//
//  RectEditing.swift
//  StudioDesk
//
//  Shared geometry for direct manipulation: resizing a rect by a corner, panning and
//  zooming a crop. Used by the screen-crop editor and the camera bubble on the Stream
//  Preview. Pure functions — unit tested.
//

import CoreGraphics
import StudioProtocol

nonisolated enum Corner: CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight

    func point(in frame: CGRect) -> CGPoint {
        switch self {
        case .topLeft: CGPoint(x: frame.minX, y: frame.minY)
        case .topRight: CGPoint(x: frame.maxX, y: frame.minY)
        case .bottomLeft: CGPoint(x: frame.minX, y: frame.maxY)
        case .bottomRight: CGPoint(x: frame.maxX, y: frame.maxY)
        }
    }

    /// Moves this corner by (dx, dy) keeping the opposite corner fixed, inside 0…1,
    /// never smaller than `minimum` in either direction.
    func resize(_ r: NormalizedRect, dx: Double, dy: Double, minimum: Double) -> NormalizedRect {
        var minX = r.x, minY = r.y, maxX = r.x + r.width, maxY = r.y + r.height
        // Only the dragged edges move; each stops at the frame and at `minimum` from the fixed edge.
        switch self {
        case .topLeft, .bottomLeft: minX = min(max(minX + dx, 0), maxX - minimum)
        case .topRight, .bottomRight: maxX = max(min(maxX + dx, 1), minX + minimum)
        }
        switch self {
        case .topLeft, .topRight: minY = min(max(minY + dy, 0), maxY - minimum)
        case .bottomLeft, .bottomRight: maxY = max(min(maxY + dy, 1), minY + minimum)
        }
        return NormalizedRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

nonisolated enum CropEditing {
    /// Smallest part of a source a layer may show (10 % in each direction = up to 10× zoom).
    static let minimumCrop = 0.1

    /// Dragging the picture by (dx, dy) of the layer's own size moves the crop the other way,
    /// so the image follows the finger.
    static func pan(_ crop: NormalizedRect, dx: Double, dy: Double) -> NormalizedRect {
        NormalizedRect(x: min(max(crop.x - dx * crop.width, 0), 1 - crop.width),
                       y: min(max(crop.y - dy * crop.height, 0), 1 - crop.height),
                       width: crop.width, height: crop.height)
    }

    /// Pinch: `scale` > 1 zooms in (smaller crop) around the crop's centre.
    static func zoom(_ crop: NormalizedRect, by scale: Double) -> NormalizedRect {
        guard scale > 0 else { return crop }
        let width = min(max(crop.width / scale, minimumCrop), 1)
        let height = min(max(crop.height / scale, minimumCrop), 1)
        let center = crop.center
        return NormalizedRect(x: min(max(center.x - width / 2, 0), 1 - width),
                              y: min(max(center.y - height / 2, 0), 1 - height),
                              width: width, height: height)
    }
}
