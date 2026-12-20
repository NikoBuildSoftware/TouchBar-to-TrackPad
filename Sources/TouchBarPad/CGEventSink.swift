import CoreGraphics
import Foundation
import IOKit
import PadCore

/// Posts synthetic pointer events through the HID event tap.
final class CGEventSink: PointerEventSink {
    private let eventSource = CGEventSource(stateID: .hidSystemState)
    private var isPinching = false
    private var isSpaceSwipeActive = false
    private lazy var gestureSenderID: UInt64 = Self.findTrackpadSenderID() ?? 0
    private let clickQueue = DispatchQueue(
        label: "local.touchbarpad.clicks",
        qos: .userInteractive
    )

    func movePointer(dx: Double, dy: Double) {
        let bounds = PointerBounds.activeDisplays()
        guard let reported = CGEvent(source: nil)?.location else { return }
        // macOS may report a position beyond the display edge after a
        // synthetic move there. Clamp *before* adding the next delta and
        // clamp the destination as well; otherwise the invisible overshoot
        // has to be undone before reversing brings the cursor back.
        let current = bounds.clamped(reported)
        let destination = bounds.clamped(
            CGPoint(x: current.x + dx, y: current.y + dy)
        )
        guard let event = CGEvent(
            mouseEventSource: eventSource,
            mouseType: .mouseMoved,
            mouseCursorPosition: destination,
            mouseButton: .left
        ) else { return }
        event.post(tap: .cghidEventTap)
    }

    func leftClick(count: Int) {
        let clickCount = max(1, count)
        clickQueue.async { [weak self] in
            self?.postLeftClick(count: clickCount)
        }
    }

    func rightClick() {
        clickQueue.async { [weak self] in
            guard let self, let point = CGEvent(source: nil)?.location else { return }
            for type in [CGEventType.rightMouseDown, .rightMouseUp] {
                guard let event = CGEvent(
                    mouseEventSource: self.eventSource,
                    mouseType: type,
                    mouseCursorPosition: point,
                    mouseButton: .right
                ) else { continue }
                event.setIntegerValueField(.mouseEventClickState, value: 1)
                event.post(tap: .cghidEventTap)
            }
        }
    }

    func scroll(deltaY: Int32) {
        guard deltaY != 0 else { return }
        guard let event = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 1,
            wheel1: deltaY,
            wheel2: 0,
            wheel3: 0
        ) else { return }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.post(tap: .cghidEventTap)
    }

    func scrollHorizontal(deltaX: Int32) {
        guard deltaX != 0 else { return }
        guard let event = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 2,
            wheel1: 0,
            wheel2: deltaX,
            wheel3: 0
        ) else { return }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.post(tap: .cghidEventTap)
    }

    func pinch(delta: Double) {
        guard delta.isFinite, abs(delta) > 0.0001 else { return }
        let sender = gestureSenderID
        if !isPinching {
            postGestureEvent(phase: 1, delta: 0, senderID: sender)
            isPinching = true
        }
        let clamped = min(max(delta, -0.5), 0.5)
        postGestureEvent(phase: 2, delta: clamped, senderID: sender)
    }

    func endPinch() {
        guard isPinching else { return }
        postGestureEvent(phase: 4, delta: 0, senderID: gestureSenderID)
        isPinching = false
    }

    func beginSpaceSwipe(rightward: Bool) {
        guard !isSpaceSwipeActive else { return }
        isSpaceSwipeActive = true
        let tiny = Double(Float.leastNonzeroMagnitude)
        postDockSwipe(
            phase: 1,
            progress: rightward ? tiny : -tiny,
            velocity: rightward ? 1.0 : -1.0
        )
    }

    func updateSpaceSwipe(progress: Double, velocity: Double) {
        guard isSpaceSwipeActive else { return }
        postDockSwipe(
            phase: 2,
            progress: min(max(progress, -0.98), 0.98),
            velocity: velocity
        )
    }

    func endSpaceSwipe(progress: Double, velocity: Double) {
        guard isSpaceSwipeActive else { return }
        postDockSwipe(
            phase: 4,
            progress: min(max(progress, -1.0), 1.0),
            velocity: velocity
        )
        isSpaceSwipeActive = false
    }

    func cancelSpaceSwipe() {
        guard isSpaceSwipeActive else { return }
        postDockSwipe(phase: 8, progress: 0, velocity: 0)
        isSpaceSwipeActive = false
    }

    private func postDockSwipe(phase: Int64, progress: Double, velocity: Double) {
        guard let event = CGEvent(source: nil) else { return }
        event.setIntegerValueField(Self.rawField(55), value: 30)  // Dock control
        event.setIntegerValueField(Self.rawField(110), value: 23) // Dock swipe
        event.setIntegerValueField(Self.rawField(132), value: phase)
        event.setDoubleValueField(Self.rawField(124), value: progress)
        event.setIntegerValueField(Self.rawField(123), value: 1) // horizontal
        event.setDoubleValueField(Self.rawField(129), value: velocity)
        event.setDoubleValueField(Self.rawField(130), value: velocity)
        event.post(tap: .cgSessionEventTap)
    }

    private static func rawField(_ raw: UInt32) -> CGEventField {
        unsafeBitCast(raw, to: CGEventField.self)
    }

    /// Posts the undocumented trackpad zoom stream: a bare type-29 container
    /// event followed by a zoom sub-gesture carrying phase and magnification.
    private func postGestureEvent(phase: Int64, delta: Double, senderID: UInt64) {
        guard let centre = CGEvent(source: nil)?.location,
              let container = Self.makeGestureBase(at: centre, senderID: senderID) else {
            return
        }
        container.post(tap: .cghidEventTap)

        guard let event = Self.makeGestureBase(at: centre, senderID: senderID) else { return }
        guard let subtype = CGEventField(rawValue: 110),
              let phaseField = CGEventField(rawValue: 132) else { return }
        event.setIntegerValueField(subtype, value: 8) // zoom
        event.setIntegerValueField(phaseField, value: phase)

        let doubleFields: [UInt32] = [113, 114, 116, 118]
        for rawField in doubleFields {
            guard let field = CGEventField(rawValue: rawField) else { continue }
            event.setDoubleValueField(field, value: delta)
        }
        let floatBits = Int64(Float(delta).bitPattern)
        let floatBitsFields: [UInt32] = [115, 117, 164]
        for rawField in floatBitsFields {
            guard let field = CGEventField(rawValue: rawField) else { continue }
            event.setIntegerValueField(field, value: floatBits)
        }
        event.post(tap: .cghidEventTap)
    }

    private static func makeGestureBase(at point: CGPoint, senderID: UInt64) -> CGEvent? {
        guard let event = CGEvent(source: nil),
              let gestureType = CGEventType(rawValue: 29),
              let trackpadMarker = CGEventField(rawValue: 45),
              let senderField = CGEventField(rawValue: 87) else { return nil }
        event.type = gestureType
        event.location = point
        event.setIntegerValueField(trackpadMarker, value: 1)
        event.setIntegerValueField(senderField, value: Int64(bitPattern: senderID))
        return event
    }

    /// Registry entry ID of the built-in trackpad (family 107), which is the
    /// sender identity real trackpad gesture events carry.
    private static func findTrackpadSenderID() -> UInt64? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("AppleMultitouchDevice"),
            &iterator
        ) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var fallback: UInt64?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var registryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &registryID) == KERN_SUCCESS else {
                continue
            }
            let family = (IORegistryEntryCreateCFProperty(
                service,
                "Family ID" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? NSNumber)?.intValue
            if family == 107 { return registryID }
            if family != 176, fallback == nil { fallback = registryID }
        }
        return fallback
    }

    private func postLeftClick(count: Int) {
        guard let point = CGEvent(source: nil)?.location else { return }
        for clickNumber in 1...count {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                guard let event = CGEvent(
                    mouseEventSource: eventSource,
                    mouseType: type,
                    mouseCursorPosition: point,
                    mouseButton: .left
                ) else { continue }
                event.setIntegerValueField(
                    .mouseEventClickState,
                    value: Int64(clickNumber)
                )
                event.post(tap: .cghidEventTap)
            }
            if clickNumber < count {
                Thread.sleep(forTimeInterval: 0.045)
            }
        }
    }
}
