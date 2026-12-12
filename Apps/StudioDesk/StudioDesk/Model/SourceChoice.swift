//
//  SourceChoice.swift
//  StudioDesk
//
//  Which camera and microphone feed the studio. Either can come from the Mac (built-in,
//  USB webcam such as a DJI, iPhone via Continuity Camera) or from the iPad itself.
//  Pure value types — the rules are unit tested.
//

import Foundation
import StudioProtocol

nonisolated enum DeviceChoice: Codable, Hashable, Sendable {
    case mac(id: String)
    case iPad(id: String?)   // nil = the iPad's automatic choice
    case off

    var macDeviceID: String? {
        if case let .mac(id) = self { id } else { nil }
    }

    var isMac: Bool { macDeviceID != nil }

    var isIPad: Bool {
        if case .iPad = self { true } else { false }
    }

    /// What the Mac should capture for this choice.
    var macSelection: DeviceSelection { DeviceSelection(deviceID: macDeviceID) }
}

nonisolated enum SourceChoices {
    /// Default camera: the Mac's built-in camera when a Mac offers one, else the iPad's.
    static func defaultCamera(from devices: DeviceList) -> DeviceChoice {
        let mac = devices.cameras.first { $0.kind == .builtIn } ?? devices.cameras.first
        return mac.map { .mac(id: $0.id) } ?? .iPad(id: nil)
    }

    /// The camera once the Mac lists its devices (on every connect and reconnect). The user's
    /// choice is kept; with no choice yet, the iPad camera already on screen is kept rather than
    /// switching to the Mac's. Only a remembered Mac camera that is no longer there falls back.
    static func camera(keeping choice: DeviceChoice?, devices: DeviceList) -> DeviceChoice {
        resolve(choice ?? .iPad(id: nil), available: devices.cameras, fallback: defaultCamera(from: devices))
    }

    /// A remembered Mac device that is no longer connected falls back to the default.
    static func resolve(_ choice: DeviceChoice?, available devices: [CaptureDeviceInfo],
                        fallback: DeviceChoice) -> DeviceChoice {
        switch choice {
        case let .mac(id) where devices.contains { $0.id == id }: choice!
        case .iPad, .off: choice!
        default: fallback
        }
    }

    /// Mixer volume for each input: only the chosen microphone is heard.
    static func microphoneVolumes(choice: DeviceChoice, gain: Float, muted: Bool) -> (iPad: Float, mac: Float) {
        let volume = muted ? 0 : gain
        return (choice.isIPad ? volume : 0, choice.isMac ? volume : 0)
    }
}
