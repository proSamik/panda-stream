//
//  StudioScene.swift
//  StudioDesk
//
//  Scene graph: a scene is an ordered list of layers (back to front). Pure data,
//  stored as JSON. Geometry is normalised 0…1 of the 16:9 program frame.
//

import CoreGraphics
import Foundation
import StudioProtocol

nonisolated struct RGBAColor: Codable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    static let black = RGBAColor(red: 0, green: 0, blue: 0)
    static let white = RGBAColor(red: 1, green: 1, blue: 1)
    static let studio = RGBAColor(red: 0.07, green: 0.08, blue: 0.11)

    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

nonisolated struct StaticContent: Codable, Hashable, Sendable {
    var background: RGBAColor
    var foreground: RGBAColor = .white
    var text: String?
    /// File name of a user image in Application Support (e.g. a custom Be Right Back screen).
    /// Drawn to fill the frame instead of the text. A new upload gets a new name.
    var imageFile: String?
}

nonisolated enum LayerSource: Codable, Hashable, Sendable {
    case mac
    case camera
    case content(StaticContent)
}

nonisolated struct Layer: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var source: LayerSource
    /// Where the layer is drawn in the program frame.
    var destination: NormalizedRect = .unit
    /// Which part of the source is shown (auto-zoom drives this for the Mac layer).
    var crop: NormalizedRect = .unit
    var opacity: Double = 1
    /// Corner radius as a fraction of the layer's shorter side.
    var cornerRadius: Double = 0
    var borderWidth: Double = 0
    var borderColor: RGBAColor = .white
    /// Fit the source inside `destination` keeping its aspect ratio (letterbox).
    var keepsAspect = true
}

nonisolated struct StudioScene: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var symbol: String
    var layers: [Layer]
}

extension StudioScene {
    nonisolated static let screenOnly = StudioScene(id: "screen", name: "Screen", symbol: "macbook", layers: [
        Layer(source: .content(StaticContent(background: .studio))),
        Layer(source: .mac),
    ])

    /// Brief: camera bottom-right, 22 % width, rounded, no border.
    nonisolated static let screenWithCamera = StudioScene(id: "screen+camera", name: "Screen + Cam", symbol: "pip", layers: [
        Layer(source: .content(StaticContent(background: .studio))),
        Layer(source: .mac),
        // Camera and program are both 16:9, so 22 % width is also 22 % height.
        Layer(source: .camera, destination: NormalizedRect(x: 0.76, y: 0.745, width: 0.22, height: 0.22),
              cornerRadius: 0.12, keepsAspect: false),
    ])

    nonisolated static let cameraOnly = StudioScene(id: "camera", name: "Camera", symbol: "video", layers: [
        Layer(source: .content(StaticContent(background: .black))),
        Layer(source: .camera),
    ])

    /// Tight margins and a small gap so both sources are as large as the frame allows.
    nonisolated static let sideBySide = StudioScene(id: "side", name: "Side by Side", symbol: "rectangle.split.2x1", layers: [
        Layer(source: .content(StaticContent(background: .studio))),
        Layer(source: .mac, destination: NormalizedRect(x: 0.01, y: 0.08, width: 0.655, height: 0.84)),
        Layer(source: .camera, destination: NormalizedRect(x: 0.675, y: 0.08, width: 0.315, height: 0.84), cornerRadius: 0.04,
              keepsAspect: false),
    ])

    nonisolated static let beRightBack = StudioScene(id: "brb", name: "Be Right Back", symbol: "pause.rectangle", layers: [
        Layer(source: .content(StaticContent(background: .studio, text: "Be right back"))),
    ])

    nonisolated static let builtIn: [StudioScene] = [.screenOnly, .screenWithCamera, .cameraOnly, .sideBySide, .beRightBack]

    /// Bumped whenever the built-in scenes change, so older saved copies are replaced.
    nonisolated static let builtInVersion = 2
}

extension StudioScene {
    /// The top-most movable layer (anything not covering the whole frame) under `point` (0…1).
    nonisolated func movableLayer(at point: CGPoint) -> Layer.ID? {
        layers.last { $0.destination != .unit && $0.destination.cgRect.contains(point) }?.id
    }

    /// Moves a layer's destination so it starts at `origin`, kept fully inside the frame.
    nonisolated mutating func move(_ id: Layer.ID, to origin: CGPoint) {
        update(id) { layer in
            let d = layer.destination
            layer.destination = NormalizedRect(x: min(max(origin.x, 0), 1 - d.width),
                                               y: min(max(origin.y, 0), 1 - d.height),
                                               width: d.width, height: d.height)
        }
    }

    /// Smallest size a movable layer can be resized to, so it can't be lost.
    nonisolated static let minimumLayerSize = 0.08

    /// Changes one layer in place (DRY for move, resize and crop).
    nonisolated mutating func update(_ id: Layer.ID, _ change: (inout Layer) -> Void) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        change(&layers[index])
    }
}
