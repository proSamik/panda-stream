//
//  NormalizedGeometry.swift
//  StudioProtocol
//
//  Positions in 0…1 of the captured source. Values from the network are clamped and
//  NaN/∞ are replaced, so a bad peer can never push geometry out of range.
//

import CoreGraphics

@inline(__always)
func clampUnit(_ value: Double) -> Double {
    value.isFinite ? min(max(value, 0), 1) : 0
}

public struct NormalizedPoint: Codable, Sendable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = clampUnit(x)
        self.y = clampUnit(y)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(x: try c.decode(Double.self, forKey: .x), y: try c.decode(Double.self, forKey: .y))
    }

    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

public struct NormalizedRect: Codable, Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public static let unit = NormalizedRect(x: 0, y: 0, width: 1, height: 1)

    public init(x: Double, y: Double, width: Double, height: Double) {
        let cx = clampUnit(x), cy = clampUnit(y)
        self.x = cx
        self.y = cy
        self.width = min(clampUnit(width), 1 - cx)
        self.height = min(clampUnit(height), 1 - cy)
    }

    public init(_ rect: CGRect) {
        self.init(x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(x: try c.decode(Double.self, forKey: .x), y: try c.decode(Double.self, forKey: .y),
                  width: try c.decode(Double.self, forKey: .width), height: try c.decode(Double.self, forKey: .height))
    }

    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    public var center: NormalizedPoint { NormalizedPoint(x: x + width / 2, y: y + height / 2) }
}
