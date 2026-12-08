//
//  CameraSource.swift
//  StudioDesk
//
//  USB webcam (e.g. DJI Osmo Pocket in webcam mode) via iPadOS 17 external camera
//  support, falling back to the iPad's own front camera. 1080p30, 420v, late
//  frames discarded, hot-plug aware.
//

@preconcurrency import AVFoundation
import Foundation
import StudioClock

nonisolated final class CameraSource: NSObject, VideoSource, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "studiodesk.camera", qos: .userInteractive)
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let frames = LatestFrame()
    private var observers: [NSObjectProtocol] = []
    private var currentDevice: AVCaptureDevice?
    /// The camera the user picked; `nil` = pick the best one automatically (USB first).
    private var preferredID: String?
    /// Keeps the image level whatever way the iPad (or a built-in camera) is turned.
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?

    /// Called on the main actor when the active device or state changes.
    var onChange: (@MainActor @Sendable (_ name: String?, _ state: SourceState) -> Void)?

    static func availableDevices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .builtInWideAngleCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    override init() {
        super.init()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        output.setSampleBufferDelegate(self, queue: queue)
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                queue.async { self.selectBestDevice() }
            })
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func start() {
        queue.async {
            self.selectBestDevice()
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stop() {
        queue.async {
            self.session.stopRunning()
            self.frames.clear()
        }
    }

    func latestFrame() -> SourceFrame? { frames.load() }
    func takeFrameCount() -> Int { frames.takeCount() }

    // MARK: - Private (on `queue`)

    /// Uses a specific iPad camera from now on (`nil` = automatic). Starts the session if needed.
    func select(deviceID: String?) {
        queue.async {
            self.preferredID = deviceID
            self.selectBestDevice()
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    /// The chosen camera if present, otherwise external (USB/UVC) cameras win over the built-in one.
    private func selectBestDevice() {
        let devices = Self.availableDevices()
        let best = devices.first { $0.uniqueID == preferredID } ?? devices.first { $0.deviceType == .external }
            ?? devices.first { $0.position == .front } ?? devices.first
        guard best?.uniqueID != currentDevice?.uniqueID else { return }

        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
        currentDevice = nil
        if let best, let input = try? AVCaptureDeviceInput(device: best), session.canAddInput(input) {
            session.addInput(input)
            Self.configure1080p30(best)
            currentDevice = best
        }
        session.commitConfiguration()
        observeRotation(of: currentDevice)
        frames.clear()
        notify()
    }

    private func observeRotation(of device: AVCaptureDevice?) {
        rotationObservation = nil
        rotation = device.map { AVCaptureDevice.RotationCoordinator(device: $0, previewLayer: nil) }
        guard let rotation else { return }
        applyRotation(rotation.videoRotationAngleForHorizonLevelCapture)
        rotationObservation = rotation.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] _, change in
            guard let self, let angle = change.newValue else { return }
            queue.async { self.applyRotation(angle) }
        }
    }

    private func applyRotation(_ angle: CGFloat) {
        guard let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    private func notify() {
        let name = currentDevice?.localizedName
        let state: SourceState = currentDevice == nil ? .unavailable("No camera connected") : .waiting
        let onChange = onChange
        Task { @MainActor in onChange?(name, state) }
    }

    /// Picks a 1920×1080 format that can run at 30 fps, if the device has one.
    private static func configure1080p30(_ device: AVCaptureDevice) {
        let format = device.formats.first { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return size.width == 1_920 && size.height == 1_080 && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 }
        }
        guard let format, (try? device.lockForConfiguration()) != nil else { return }
        device.activeFormat = format
        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
        device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
        device.unlockForConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = sampleBuffer.imageBuffer else { return }
        let pts = HostClock.micros(from: sampleBuffer.presentationTimeStamp) ?? HostClock.nowMicros()
        frames.store(SourceFrame(pixelBuffer: pixelBuffer, ptsMicros: pts))
    }
}
