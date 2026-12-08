//
//  DeviceCatalog.swift
//  StudioSender
//
//  The Mac's cameras and microphones, as offered to the iPad: built-in, USB (e.g. a
//  DJI Osmo Pocket in webcam mode) and iPhone via Continuity Camera.
//

@preconcurrency import AVFoundation
import StudioProtocol

nonisolated enum DeviceCatalog {
    static func cameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    static func microphones() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
                                         mediaType: .audio, position: .unspecified).devices
    }

    static func list() -> DeviceList {
        DeviceList(cameras: cameras().map(info), microphones: microphones().map(info))
    }

    /// The built-in FaceTime camera, falling back to the first camera found.
    static func defaultCameraID() -> String? {
        let all = cameras()
        return (all.first { $0.deviceType == .builtInWideAngleCamera } ?? all.first)?.uniqueID
    }

    static func device(_ id: String?, in devices: [AVCaptureDevice]) -> AVCaptureDevice? {
        guard let id else { return nil }
        return devices.first { $0.uniqueID == id }
    }

    static func kind(of type: AVCaptureDevice.DeviceType) -> CaptureDeviceInfo.Kind {
        switch type {
        case .builtInWideAngleCamera, .microphone: .builtIn
        case .continuityCamera: .continuity
        default: .external
        }
    }

    private static func info(_ device: AVCaptureDevice) -> CaptureDeviceInfo {
        CaptureDeviceInfo(id: device.uniqueID, name: device.localizedName, kind: kind(of: device.deviceType))
    }
}
