//
//  CameraCapture.swift
//  StudioSender
//
//  The Mac's camera and microphone as two extra encrypted streams for the iPad:
//  camera → hardware HEVC (1080p30, 6 Mbps) → `.cameraVideo`; mic → AAC → `.micAudio`.
//  Only runs while the iPad has selected a device and wants the stream; macOS shows its
//  camera/microphone indicators whenever it does.
//

@preconcurrency import AVFoundation
import Foundation
import os
import StudioClock
import StudioCodec
import StudioProtocol

nonisolated final class CameraCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
    AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Output: Sendable {
        var video: @Sendable (EncodedVideoFrame) -> Void
        var audio: @Sendable (_ aac: Data, _ ptsMicros: UInt64) -> Void
    }

    static let bitrate = 6_000_000
    static let fps = 30

    private let queue = DispatchQueue(label: "studiosender.camera", qos: .userInteractive)
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "StudioSender", category: "camera")
    private let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let output: Output

    // Confined to `queue`.
    private var cameraID: String?
    private var microphoneID: String?
    private var encoder: VideoEncoder?
    private let audioEncoder = AudioPacketEncoder()

    init(output: Output) {
        self.output = output
        super.init()
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        videoOutput.setSampleBufferDelegate(self, queue: queue)
        audioOutput.setSampleBufferDelegate(self, queue: queue)
    }

    /// Applies the iPad's choice. `nil` IDs switch that device off; both nil stops capture.
    func configure(cameraID: String?, microphoneID: String?) {
        queue.async { [self] in
            guard cameraID != self.cameraID || microphoneID != self.microphoneID || !session.isRunning else { return }
            self.cameraID = cameraID
            self.microphoneID = microphoneID
            rebuildSession()
        }
    }

    func stop() { configure(cameraID: nil, microphoneID: nil) }

    func forceKeyframe() { queue.async { self.encoder?.forceKeyframe() } }

    // MARK: - Private (on `queue`)

    private func rebuildSession() {
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        encoder = nil

        if let camera = DeviceCatalog.device(cameraID, in: DeviceCatalog.cameras()),
           let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) {
            session.addInput(input)
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            Self.limitFrameRate(camera)
        }
        if let microphone = DeviceCatalog.device(microphoneID, in: DeviceCatalog.microphones()),
           let input = try? AVCaptureDeviceInput(device: microphone), session.canAddInput(input) {
            session.addInput(input)
            if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }
        }
        session.commitConfiguration()

        if session.inputs.isEmpty {
            if session.isRunning { session.stopRunning() }
        } else if !session.isRunning {
            session.startRunning()
        }
        logger.info("camera: \(self.cameraID != nil, privacy: .public) mic: \(self.microphoneID != nil, privacy: .public)")
    }

    /// Caps the camera at `fps` only when its active format supports that rate. AVFoundation throws an
    /// Objective-C exception (which Swift cannot catch) for any other duration — virtual cameras such as
    /// OBS's often offer only fixed rates — so otherwise the camera keeps its own default.
    private static func limitFrameRate(_ device: AVCaptureDevice) {
        let ranges = device.activeFormat.videoSupportedFrameRateRanges.map { (min: $0.minFrameRate, max: $0.maxFrameRate) }
        guard let frame = supportedFrameDuration(fps: fps, ranges: ranges),
              (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        device.activeVideoMinFrameDuration = frame
    }

    /// 1/`fps` if some range contains `fps`, else `nil`.
    nonisolated static func supportedFrameDuration(fps: Int, ranges: [(min: Double, max: Double)]) -> CMTime? {
        let rate = Double(fps)
        guard ranges.contains(where: { $0.min <= rate && rate <= $0.max }) else { return nil }
        return CMTime(value: 1, timescale: CMTimeScale(fps))
    }

    func captureOutput(_ captureOutput: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pts = HostClock.micros(from: sample.presentationTimeStamp) else { return }
        if captureOutput === audioOutput {
            for packet in audioEncoder.encode(sample) { output.audio(packet, pts) }
            return
        }
        guard let pixelBuffer = sample.imageBuffer else { return }
        do {
            try encoder(for: pixelBuffer).encode(pixelBuffer, ptsMicros: pts)
        } catch {
            logger.error("camera encode failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Created from the first frame, so its size always matches what the camera delivers.
    private func encoder(for pixelBuffer: CVPixelBuffer) throws -> VideoEncoder {
        let width = CVPixelBufferGetWidth(pixelBuffer), height = CVPixelBufferGetHeight(pixelBuffer)
        if let encoder, encoder.config.width == width & ~1, encoder.config.height == height & ~1 { return encoder }
        let output = output
        let created = try VideoEncoder(config: VideoConfig(width: width, height: height, fps: Self.fps,
                                                           bitrate: Self.bitrate, codec: .hevc)) { output.video($0) }
        created.forceKeyframe()
        encoder = created
        return created
    }
}
