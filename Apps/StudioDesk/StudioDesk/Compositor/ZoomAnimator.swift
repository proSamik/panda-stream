//
//  ZoomAnimator.swift
//  StudioDesk
//
//  Owns the Mac layer's crop rect:
//  • click → zoom to `level`× centred on the click, clamped to the source edges,
//  • while zoomed, follow the cursor with a dead zone (middle 60 % of the view),
//  • 2.5 s without clicks → ease back to 1×,
//  • every event is applied when the displayed Mac frame reaches the event's
//    timestamp, so the zoom starts on the exact frame where the click happened.
//  Motion is a critically damped spring (~350 ms). Pure value type — unit tested.
//

import Foundation
import StudioProtocol

nonisolated struct ZoomSettings: Codable, Equatable, Sendable {
    var isEnabled = true
    var level = 1.8
    var followsCursor = true
    var idleSeconds = 2.5

    static let levelRange = 1.2 ... 3.0
}

nonisolated struct ClickPulse: Equatable, Sendable {
    let position: NormalizedPoint
    let startMicros: UInt64
}

nonisolated struct ZoomAnimator: Sendable {
    private enum Event: Sendable {
        case click(ClickEvent)
        case cursor(CursorUpdate)

        var pts: UInt64 {
            switch self {
            case let .click(e): e.ptsMicros
            case let .cursor(e): e.ptsMicros
            }
        }
    }

    static let deadZone = 0.6
    static let maxPendingEvents = 256
    static let pulseDuration: UInt64 = 400_000
    /// Critically damped: settles within ~350 ms.
    static let stiffness = 13.0

    var settings: ZoomSettings

    private var pending: [Event] = []
    private var center = (x: 0.5, y: 0.5), centerVelocity = (x: 0.0, y: 0.0)
    private var scale = 1.0, scaleVelocity = 0.0
    private var targetCenter = (x: 0.5, y: 0.5)
    private var targetScale = 1.0
    private var lastActivity: UInt64?

    private(set) var cursor: NormalizedPoint?
    private(set) var pulses: [ClickPulse] = []

    init(settings: ZoomSettings = ZoomSettings()) {
        self.settings = settings
    }

    /// Current crop of the Mac source.
    var crop: NormalizedRect { Self.crop(center: center, scale: scale) }
    var isZoomed: Bool { targetScale > 1.001 }

    mutating func enqueue(_ click: ClickEvent) { push(.click(click)) }
    mutating func enqueue(_ cursor: CursorUpdate) { push(.cursor(cursor)) }

    /// Applies due events and steps the spring. Call once per rendered frame.
    /// - Parameters:
    ///   - displayedPTS: Mac timestamp of the frame being drawn.
    ///   - dt: seconds since the previous call.
    mutating func advance(displayedPTS: UInt64, dt: Double) -> NormalizedRect {
        applyDueEvents(upTo: displayedPTS)
        if let last = lastActivity, displayedPTS > last,
           Double(displayedPTS - last) / 1_000_000 > settings.idleSeconds {
            targetScale = 1
            targetCenter = (0.5, 0.5)
        }
        if !settings.isEnabled {
            targetScale = 1
            targetCenter = (0.5, 0.5)
        }
        step(dt: min(max(dt, 0), 0.1))
        pulses.removeAll { displayedPTS > $0.startMicros && displayedPTS - $0.startMicros > Self.pulseDuration }
        return crop
    }

    mutating func reset() {
        self = ZoomAnimator(settings: settings)
    }

    // MARK: - Private

    private mutating func push(_ event: Event) {
        pending.append(event)
        if pending.count > Self.maxPendingEvents { pending.removeFirst(pending.count - Self.maxPendingEvents) }
    }

    private mutating func applyDueEvents(upTo pts: UInt64) {
        let due = pending.filter { $0.pts <= pts }
        guard !due.isEmpty else { return }
        pending.removeAll { $0.pts <= pts }
        for event in due.sorted(by: { $0.pts < $1.pts }) {
            switch event {
            case let .click(click): handleClick(click)
            case let .cursor(update): handleCursor(update)
            }
        }
    }

    private mutating func handleClick(_ click: ClickEvent) {
        pulses.append(ClickPulse(position: click.position, startMicros: click.ptsMicros))
        cursor = click.position
        lastActivity = click.ptsMicros
        guard settings.isEnabled else { return }
        targetScale = min(max(settings.level, ZoomSettings.levelRange.lowerBound), ZoomSettings.levelRange.upperBound)
        targetCenter = Self.clampedCenter((click.position.x, click.position.y), scale: targetScale)
    }

    private mutating func handleCursor(_ update: CursorUpdate) {
        cursor = update.visible ? update.position : nil
        guard update.visible, settings.followsCursor, isZoomed else { return }
        // Move only when the cursor leaves the middle 60 % of the zoomed view.
        let half = 0.5 / targetScale * Self.deadZone
        var next = targetCenter
        let p = update.position
        if p.x < next.x - half { next.x = p.x + half } else if p.x > next.x + half { next.x = p.x - half }
        if p.y < next.y - half { next.y = p.y + half } else if p.y > next.y + half { next.y = p.y - half }
        targetCenter = Self.clampedCenter(next, scale: targetScale)
    }

    private mutating func step(dt: Double) {
        let k = Self.stiffness
        let substeps = max(1, Int((dt / 0.004).rounded(.up)))
        let h = dt / Double(substeps)
        for _ in 0 ..< substeps {
            scaleVelocity += (k * k * (targetScale - scale) - 2 * k * scaleVelocity) * h
            scale += scaleVelocity * h
            centerVelocity.x += (k * k * (targetCenter.x - center.x) - 2 * k * centerVelocity.x) * h
            centerVelocity.y += (k * k * (targetCenter.y - center.y) - 2 * k * centerVelocity.y) * h
            center.x += centerVelocity.x * h
            center.y += centerVelocity.y * h
        }
        scale = max(1, scale)
        center = Self.clampedCenter(center, scale: scale)
    }

    static func clampedCenter(_ c: (x: Double, y: Double), scale: Double) -> (x: Double, y: Double) {
        let half = 0.5 / max(scale, 1)
        return (min(max(c.x, half), 1 - half), min(max(c.y, half), 1 - half))
    }

    static func crop(center: (x: Double, y: Double), scale: Double) -> NormalizedRect {
        let size = 1 / max(scale, 1)
        let c = clampedCenter(center, scale: scale)
        return NormalizedRect(x: c.x - size / 2, y: c.y - size / 2, width: size, height: size)
    }
}
