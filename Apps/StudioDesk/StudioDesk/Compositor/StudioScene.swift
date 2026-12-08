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

    /// Brief: camera bottom-right, 22 % width, rounded.
    nonisolated static let screenWithCamera = StudioScene(id: "screen+camera", name: "Screen + Cam", symbol: "pip", layers: [
        Layer(source: .content(StaticContent(background: .studio))),
        Layer(source: .mac),
        // Camera and program are both 16:9, so 22 % width is also 22 % height.
        Layer(source: .camera, destination: NormalizedRect(x: 0.76, y: 0.745, width: 0.22, height: 0.22),
              cornerRadius: 0.12, borderWidth: 0.004, keepsAspect: false),
    ])

    nonisolated static let cameraOnly = StudioScene(id: "camera", name: "Camera", symbol: "video", layers: [
        Layer(source: .content(StaticContent(background: .black))),
        Layer(source: .camera),
    ])

    nonisolated static let sideBySide = StudioScene(id: "side", name: "Side by Side", symbol: "rectangle.split.2x1", layers: [
        Layer(source: .content(StaticContent(background: .studio))),
        Layer(source: .mac, destination: NormalizedRect(x: 0.02, y: 0.2, width: 0.62, height: 0.6)),
        Layer(source: .camera, destination: NormalizedRect(x: 0.66, y: 0.2, width: 0.32, height: 0.6), cornerRadius: 0.06,
              keepsAspect: false),
    ])

    nonisolated static let beRightBack = StudioScene(id: "brb", name: "Be Right Back", symbol: "pause.rectangle", layers: [
        Layer(source: .content(StaticContent(background: .studio, text: "Be right back"))),
    ])

    nonisolated static let builtIn: [StudioScene] = [.screenOnly, .screenWithCamera, .cameraOnly, .sideBySide, .beRightBack]
}
