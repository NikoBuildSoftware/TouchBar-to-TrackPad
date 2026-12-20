import Foundation

public protocol PointerEventSink: AnyObject {
    /// Posts a relative pointer movement in screen points. Positive y moves
    /// downward, matching Core Graphics global display coordinates.
    func movePointer(dx: Double, dy: Double)

    /// Requests a left click. A count of two is a real double click.
    func leftClick(count: Int)

    /// Requests a secondary (right) click at the current pointer position.
    func rightClick()

    /// Posts a vertical scroll in pixel units. Positive values scroll up,
    /// negative values scroll down.
    func scroll(deltaY: Int32)

    /// Posts a horizontal scroll in pixel units. Positive values scroll
    /// right, negative values scroll left.
    func scrollHorizontal(deltaX: Int32)

    /// Sends one magnification delta. Positive zooms in (fingers apart),
    /// negative zooms out (fingers together). The sink opens a gesture on
    /// the first call and keeps it open until `endPinch()`.
    func pinch(delta: Double)

    /// Closes an open pinch gesture. Safe to call when none is open.
    func endPinch()

    /// Starts an interactive native Dock-swipe gesture.
    func beginSpaceSwipe(rightward: Bool)

    /// Updates the live slide progress (signed, positive means moving to the
    /// Space on the right) and signed Dock velocity.
    func updateSpaceSwipe(progress: Double, velocity: Double)

    /// Commits the interactive swipe with the final signed progress.
    func endSpaceSwipe(progress: Double, velocity: Double)

    /// Cancels the interactive swipe so the current Space snaps back.
    func cancelSpaceSwipe()
}

public struct PadDiagnostics: Equatable {
    public var frameCount: Int
    public var contactCount: Int
    public var lastX: Double
    public var lastY: Double
    public var lastAction: String
    public var movedFrames: Int

    public init(
        frameCount: Int = 0,
        contactCount: Int = 0,
        lastX: Double = 0,
        lastY: Double = 0,
        lastAction: String = "等待触摸",
        movedFrames: Int = 0
    ) {
        self.frameCount = frameCount
        self.contactCount = contactCount
        self.lastX = lastX
        self.lastY = lastY
        self.lastAction = lastAction
        self.movedFrames = movedFrames
    }
}
