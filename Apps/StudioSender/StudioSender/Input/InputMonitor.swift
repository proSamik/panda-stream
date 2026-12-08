//
//  InputMonitor.swift
//  StudioSender
//
//  Clicks and cursor position/shape for auto-zoom and the redrawn cursor on the iPad.
//  Mouse monitoring does not need Accessibility permission; keystrokes are never read.
//  Events outside the captured source are ignored, and nothing is reported while
//  capture is paused or in privacy mode.
//

import AppKit
import StudioClock
import StudioProtocol

@MainActor
final class InputMonitor {
    struct Output {
        var cursor: (CursorUpdate) -> Void
        var cursorImage: (CursorImage) -> Void
        var click: (ClickEvent) -> Void
    }

    static let sampleRate: Double = 60

    /// Captured source frame in CG global coordinates; `nil` disables reporting.
    var sourceFrame: CGRect?

    private let output: Output
    private var monitors: [Any] = []
    private var timer: Timer?
    private var lastPosition: NormalizedPoint?
    /// The last cursor picture sent — compared by content, because macOS hands out a new
    /// NSCursor object on every query (comparing objects re-sent the PNG 60×/s).
    private var lastCursorImage: CursorImage?
    private var ticksSinceShapeCheck = InputMonitor.shapeCheckEvery   // first check happens at once
    /// Cursor shape is checked 4×/s; position is still sampled 60×/s.
    static let shapeCheckEvery = 15

    init(output: Output) {
        self.output = output
    }

    func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleClick(event) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handleClick(event)
            return event
        }) { monitors.append(local) }

        let timer = Timer(timeInterval: 1 / Self.sampleRate, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleCursor() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        timer?.invalidate()
        timer = nil
        lastPosition = nil
        lastCursorImage = nil
        ticksSinceShapeCheck = Self.shapeCheckEvery
    }

    // MARK: - Private

    private func normalizedMouse() -> NormalizedPoint? {
        guard let sourceFrame, let primary = NSScreen.screens.first else { return nil }
        let point = ScreenGeometry.cgPoint(fromAppKit: NSEvent.mouseLocation, primaryScreenHeight: primary.frame.height)
        return ScreenGeometry.normalized(point, in: sourceFrame)
    }

    private func handleClick(_ event: NSEvent) {
        guard let position = normalizedMouse() else { return }
        let button: MouseButton = event.type == .rightMouseDown ? .right : .left
        // NSEvent timestamps share the host uptime clock with captured frames.
        output.click(ClickEvent(position: position, button: button, ptsMicros: UInt64(event.timestamp * 1_000_000)))
    }

    private func sampleCursor() {
        let position = normalizedMouse()
        if position != lastPosition {
            output.cursor(CursorUpdate(position: position ?? lastPosition ?? NormalizedPoint(x: 0.5, y: 0.5),
                                       ptsMicros: HostClock.nowMicros(), visible: position != nil))
            lastPosition = position
        }
        ticksSinceShapeCheck += 1
        if ticksSinceShapeCheck >= Self.shapeCheckEvery {
            ticksSinceShapeCheck = 0
            sendCursorImageIfChanged()
        }
    }

    private func sendCursorImageIfChanged() {
        guard let cursor = NSCursor.currentSystem else { return }
        let size = cursor.image.size
        guard size.width > 0, size.height > 0,
              let tiff = cursor.image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        let image = CursorImage(png: png,
                                hotspot: NormalizedPoint(x: cursor.hotSpot.x / size.width, y: cursor.hotSpot.y / size.height),
                                pointWidth: size.width, pointHeight: size.height)
        guard image.isValid, image != lastCursorImage else { return }
        lastCursorImage = image
        output.cursorImage(image)
    }
}
