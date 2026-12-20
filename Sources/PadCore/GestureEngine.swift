import Foundation

/// Turns raw Touch Bar contact frames into pointer movement and clicks.
///
/// Frame delivery is synchronous on the MultitouchSupport callback thread.
/// The engine therefore owns its own lock and keeps all state mutation local.
public final class GestureEngine {
    private struct ContactState {
        let startX: Double
        let startY: Double
        var maxDriftMM: Double = 0
    }

    private struct ActiveGesture {
        let startTime: Double
        var active: [Int32: ContactState] = [:]
        var seenIdentifiers: Set<Int32> = []
        var contactCount: Int = 0
        var maxConcurrent: Int = 0
        var secondDownTime: Double?
        var firstUpTime: Double?
        var lastUpTime: Double?
        var maxDriftMM: Double = 0
        var invalid: Bool = false

        var pointerActive: Bool = false
        var pointerSuppressed: Bool = false
        var lastPointerXMM: Double = 0
        var lastPointerYMM: Double = 0
        var lastMoveTime: Double
        var movedThisGesture: Bool = false
        var pendingMoveXMM: Double = 0
        var pendingMoveYMM: Double = 0
        var pointerGateXMM: Double = 0
        var pointerGateYMM: Double = 0
        var pointerGateDirX: Double = 0
        var pointerGateDirY: Double = 0
        var pointerGateFrames: Int = 0
        var pointerGateBacklogXMM: Double = 0
        var pointerGateBacklogYMM: Double = 0
        var pointerRecentMagnitudeMM: Double = 0
        var heldPointerDeltaXMM: Double = 0
        var heldPointerDeltaYMM: Double = 0
        var hasHeldPointerDelta: Bool = false
        var pointerWasQuiet: Bool = false
        var pointerLastDeltaXMM: Double = 0
        var pointerLastDeltaYMM: Double = 0

        var scrollFilterActive: Bool = false
        var lastScrollXMM: Double = 0
        var lastScrollYMM: Double = 0
        var lastScrollTime: Double = 0
        var pendingScrollXMM: Double = 0
        var pendingScrollYMM: Double = 0
        var scrollRemainder: Double = 0
        var scrolledThisGesture: Bool = false
        var scrollAxisHorizontal: Bool = false
        var scrollLastDeltaXMM: Double = 0
        var scrollLastDeltaYMM: Double = 0
        var scrollDirectionalFrames: Int = 0
        var scrollVelocity: Double = 0
        var scrollFingerVelocity: Double = 0
        var lastScrollMotionTime: Double = 0
        var pinchStartSepMM: Double = 0
        var pinchLastSepMM: Double = 0
        var pinchLastDeltaMM: Double = 0
        var pinchDirectionalFrames: Int = 0
        var pinchedThisGesture: Bool = false
        var spaceSwipeFilterActive: Bool = false
        var spaceSwipeLastXMM: Double = 0
        var spaceSwipeLastYMM: Double = 0
        var spaceSwipeTravelMM: Double = 0
        var spaceSwipeDirection: Double = 0
        var spaceSwipeFrames: Int = 0
        var spaceSwipeTracking: Bool = false
        var spaceSwipeClosed: Bool = false

        init(startTime: Double, landingXMM: Double, landingYMM: Double) {
            self.startTime = startTime
            self.lastPointerXMM = landingXMM
            self.lastPointerYMM = landingYMM
            self.lastMoveTime = startTime
        }
    }

    private let sink: PointerEventSink
    private let settingsProvider: () -> PadSettings
    private let scrollFilter = OneEuroFilter(minCutoff: 6.0, beta: 12.0)
    private let scrollFilterX = OneEuroFilter(minCutoff: 6.0, beta: 12.0)
    private let pinchFilter = OneEuroFilter(minCutoff: 8.0, beta: 16.0)
    private let lock = NSLock()
    private let startsMomentumTimer: Bool
    private let momentumQueue = DispatchQueue(
        label: "local.touchbarpad.scroll-momentum",
        qos: .userInteractive
    )

    private enum Momentum {
        static let gain = 0.65
        static let timeConstant = 0.24
        static let maximumStartVelocity = 3000.0
        static let minimumFlingFingerSpeed = 45.0
        static let minimumStartVelocity = 100.0
        static let stopVelocity = 12.0
        static let maximumInactivity = 0.08
    }

    private var isEnabled = false
    private var gesture: ActiveGesture?
    private var diagnostics = PadDiagnostics()
    private var momentumTimer: DispatchSourceTimer?
    private var momentumVelocity: Double = 0
    private var momentumRemainder: Double = 0
    private var momentumLastTick: Double = 0
    private var momentumHorizontal = false

    public init(
        sink: PointerEventSink,
        settingsProvider: @escaping () -> PadSettings,
        startsMomentumTimer: Bool = true
    ) {
        self.sink = sink
        self.settingsProvider = settingsProvider
        self.startsMomentumTimer = startsMomentumTimer
    }

    deinit {
        if gesture?.spaceSwipeTracking == true {
            sink.cancelSpaceSwipe()
        }
        momentumTimer?.cancel()
    }

    private func cancelSpaceSwipeLocked() {
        guard gesture?.spaceSwipeTracking == true else { return }
        sink.cancelSpaceSwipe()
        gesture?.spaceSwipeTracking = false
        gesture?.spaceSwipeClosed = true
    }

    /// Enables or disables frame handling. Disabling also discards any
    /// in-progress gesture so a finger lift during shutdown never clicks.
    public func setEnabled(_ enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        isEnabled = enabled
        cancelSpaceSwipeLocked()
        gesture = nil
        scrollFilter.reset()
        scrollFilterX.reset()
        pinchFilter.reset()
        sink.endPinch()
        stopMomentumLocked()
        if enabled {
            diagnostics = PadDiagnostics()
        } else {
            diagnostics.lastAction = "已暂停"
        }
    }

    public func cancelGesture() {
        lock.lock()
        defer { lock.unlock() }
        cancelSpaceSwipeLocked()
        gesture = nil
        scrollFilter.reset()
        scrollFilterX.reset()
        pinchFilter.reset()
        sink.endPinch()
        stopMomentumLocked()
    }

    public func diagnosticsSnapshot() -> PadDiagnostics {
        lock.lock()
        defer { lock.unlock() }
        return diagnostics
    }

    /// Process one callback frame. `timestamp` is the framework timestamp in
    /// seconds; it is monotonic within a reader session.
    public func handle(touches: [PadTouch], timestamp: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard isEnabled else { return }

        diagnostics.frameCount += 1
        diagnostics.contactCount = touches.count
        if let first = touches.first {
            diagnostics.lastX = first.x
            diagnostics.lastY = first.y
        }

        let settings = settingsProvider()
        // Break/linger/out-of-range contacts often carry a rolled-off finger
        // position that jumps several millimetres. Treat only make/touch
        // states (and legacy low states) as active so lifting never nudges
        // the cursor or wheel.
        let activeTouches = touches.filter { $0.state < 5 || $0.state > 7 }
        let byIdentifier = Dictionary(
            activeTouches.map { ($0.identifier, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        if byIdentifier.isEmpty {
            guard var activeGesture = gesture else { return }
            if !activeGesture.active.isEmpty {
                if activeGesture.firstUpTime == nil {
                    activeGesture.firstUpTime = timestamp
                }
                activeGesture.lastUpTime = timestamp
                activeGesture.active.removeAll(keepingCapacity: false)
            }
            gesture = activeGesture
            finishGesture(timestamp: timestamp, settings: settings)
            return
        }

        if gesture == nil {
            // A fresh contact always takes control immediately; any wheel
            // momentum from the previous gesture is cancelled.
            stopMomentumLocked()
            let sorted = byIdentifier.values.sorted { $0.identifier < $1.identifier }
            let landingX = sorted.reduce(0.0) { $0 + $1.x } / Double(sorted.count)
            let landingY = sorted.reduce(0.0) { $0 + $1.y } / Double(sorted.count)
            let landingXMM = landingX * PadSettings.surfaceWidthMM
            let landingYMM = landingY * PadSettings.surfaceHeightMM
            gesture = ActiveGesture(
                startTime: timestamp,
                landingXMM: landingXMM,
                landingYMM: landingYMM
            )
        }
        guard var current = gesture else { return }

        let currentIdentifiers = Set(byIdentifier.keys)
        let liftedIdentifiers = current.active.keys.filter { !currentIdentifiers.contains($0) }
        for identifier in liftedIdentifiers {
            if current.firstUpTime == nil {
                current.firstUpTime = timestamp
            }
            current.lastUpTime = timestamp
            current.active.removeValue(forKey: identifier)
        }

        for touch in byIdentifier.values.sorted(by: { $0.identifier < $1.identifier }) {
            if current.active[touch.identifier] == nil {
                if current.seenIdentifiers.contains(touch.identifier) {
                    current.invalid = true
                }
                current.seenIdentifiers.insert(touch.identifier)
                current.contactCount += 1
                if current.contactCount == 2 {
                    current.secondDownTime = timestamp
                }
                if current.contactCount > 3 {
                    current.invalid = true
                }
                current.active[touch.identifier] = ContactState(
                    startX: touch.x,
                    startY: touch.y
                )
            }

            guard var contact = current.active[touch.identifier] else { continue }
            let dxMM = (touch.x - contact.startX) * PadSettings.surfaceWidthMM
            let dyMM = (touch.y - contact.startY) * PadSettings.surfaceHeightMM
            let driftMM = hypot(dxMM, dyMM)
            contact.maxDriftMM = max(contact.maxDriftMM, driftMM)
            current.active[touch.identifier] = contact
            current.maxDriftMM = max(current.maxDriftMM, contact.maxDriftMM)
        }

        current.maxConcurrent = max(current.maxConcurrent, currentIdentifiers.count)
        if currentIdentifiers.count > 3 {
            current.invalid = true
        }

        guard current.active.count == currentIdentifiers.count, !current.active.isEmpty else {
            gesture = current
            return
        }

        if current.spaceSwipeTracking, currentIdentifiers.count != 3 {
            finishSpaceSwipe(
                gesture: &current,
                commit: current.spaceSwipeTravelMM >= GestureTiming.spaceSwipeCommitThresholdMM
            )
        }
        let centroid = centroidFor(activeIdentifiers: currentIdentifiers, touches: byIdentifier)
        let onlyOneContact = currentIdentifiers.count == 1 &&
            current.contactCount == 1 &&
            current.seenIdentifiers.count == 1 &&
            !current.pointerSuppressed

        // Three fingers moving horizontally switch Spaces with the same
        // native Dock-swipe gesture a trackpad produces.
        if currentIdentifiers.count == 3,
           current.active.count == 3,
           current.contactCount == 3,
           current.maxConcurrent == 3,
           !current.invalid,
           !current.scrolledThisGesture,
           !current.pinchedThisGesture,
           !current.movedThisGesture {
            processSpaceSwipe(
                centroidXNormalized: centroid.x,
                centroidYNormalized: centroid.y,
                timestamp: timestamp,
                settings: settings,
                gesture: &current
            )
        }

        // Two fingers that have not already moved the pointer form a scroll
        // gesture. Their centroid drives a vertical wheel; small movements
        // below the scroll start threshold remain a two-finger tap.
        if currentIdentifiers.count == 2,
           current.active.count == 2,
           current.contactCount == 2,
           current.maxConcurrent == 2,
           !current.invalid,
           !current.movedThisGesture,
           !current.pointerActive {
            let pair = currentIdentifiers.compactMap { byIdentifier[$0] }
            let separationXMM = ((pair.map(\.x).max() ?? 0) - (pair.map(\.x).min() ?? 0))
                * PadSettings.surfaceWidthMM
            processScroll(
                centroidXNormalized: centroid.x,
                centroidYNormalized: centroid.y,
                separationXMM: separationXMM,
                timestamp: timestamp,
                settings: settings,
                gesture: &current
            )
        }

        if onlyOneContact {
            let deltaTime = timestamp - current.lastMoveTime
            let centroidXMM = centroid.x * PadSettings.surfaceWidthMM
            let centroidYMM = centroid.y * PadSettings.surfaceHeightMM
            // Pointer movement uses raw centroid displacement directly.
            // Position smoothing used to keep catching up after the finger
            // stopped, which read as a small release drift.
            let deltaXMM = centroidXMM - current.lastPointerXMM
            let deltaYMM = centroidYMM - current.lastPointerYMM
            current.lastPointerXMM = centroidXMM
            current.lastPointerYMM = centroidYMM
            current.lastMoveTime = timestamp

            if current.pointerActive {
                processActivePointerDelta(
                    deltaXMM: deltaXMM,
                    deltaYMM: deltaYMM,
                    deltaTime: deltaTime,
                    settings: settings,
                    gesture: &current
                )
            } else {
                // A tap can produce one short jitter frame. Require either two
                // direction-consistent frames crossing the gate, or one large
                // immediate frame. The gate buffer is intentionally discarded
                // when control begins; only the current increment is sent.
                updatePointerGate(
                    deltaXMM: deltaXMM,
                    deltaYMM: deltaYMM,
                    gesture: &current
                )
                let gateMagnitude = hypot(current.pointerGateXMM, current.pointerGateYMM)
                let confirmedByFrames = current.pointerGateFrames >= GestureTiming.pointerConfirmFrames
                    && gateMagnitude >= GestureTiming.pointerStartThresholdMM
                if confirmedByFrames {
                    current.pointerActive = true
                    let earlierX = current.pointerGateXMM - deltaXMM
                    let earlierY = current.pointerGateYMM - deltaYMM
                    let averageMagnitude = gateMagnitude
                        / Double(max(current.pointerGateFrames, 1))
                    let isFastFlickStart = averageMagnitude >= 0.80
                    current.pointerGateBacklogXMM = 0
                    current.pointerGateBacklogYMM = 0
                    current.pointerRecentMagnitudeMM = averageMagnitude
                    current.pointerWasQuiet = false
                    current.pointerLastDeltaXMM = deltaXMM
                    current.pointerLastDeltaYMM = deltaYMM
                    current.pointerGateXMM = 0
                    current.pointerGateYMM = 0
                    current.pointerGateFrames = 0

                    // A fast flick (>= 0.8 mm per frame on average) pays the
                    // confirmation frames immediately so it never feels
                    // stuck. Slow drags keep them as a smoothly paid backlog.
                    let startXMM = isFastFlickStart ? deltaXMM + earlierX : deltaXMM
                    let startYMM = isFastFlickStart ? deltaYMM + earlierY : deltaYMM
                    emitMovement(
                        deltaXMM: startXMM,
                        deltaYMM: startYMM,
                        deltaTime: deltaTime,
                        settings: settings,
                        gesture: &current
                    )
                    if !isFastFlickStart {
                        current.pointerGateBacklogXMM = earlierX
                        current.pointerGateBacklogYMM = earlierY
                    }
                }
            }
        } else {
            if current.pointerActive {
                current.pointerActive = false
                current.pointerSuppressed = true
            }
        }

        gesture = current
    }

    private func processScroll(
        centroidXNormalized: Double,
        centroidYNormalized: Double,
        separationXMM: Double,
        timestamp: Double,
        settings: PadSettings,
        gesture: inout ActiveGesture
    ) {
        let centroidXMM = centroidXNormalized * PadSettings.surfaceWidthMM
        let centroidYMM = centroidYNormalized * PadSettings.surfaceHeightMM
        if !gesture.scrollFilterActive {
            scrollFilterX.seed(centroidXMM)
            scrollFilter.seed(centroidYMM)
            pinchFilter.seed(separationXMM)
            gesture.scrollFilterActive = true
            gesture.lastScrollXMM = centroidXMM
            gesture.lastScrollYMM = centroidYMM
            gesture.pinchStartSepMM = separationXMM
            gesture.pinchLastSepMM = separationXMM
            gesture.lastScrollTime = timestamp
            return
        }

        let deltaTime = timestamp - gesture.lastScrollTime
        guard deltaTime > 0.0001 else { return }
        let filteredXMM = scrollFilterX.filter(centroidXMM, deltaTime: deltaTime)
        let filteredYMM = scrollFilter.filter(centroidYMM, deltaTime: deltaTime)
        let previousSepMM = gesture.pinchLastSepMM
        let filteredSepMM = pinchFilter.filter(separationXMM, deltaTime: deltaTime)
        let deltaSepMM = filteredSepMM - previousSepMM
        gesture.pinchLastSepMM = filteredSepMM
        let deltaXMM = filteredXMM - gesture.lastScrollXMM
        let deltaYMM = filteredYMM - gesture.lastScrollYMM
        gesture.lastScrollXMM = filteredXMM
        gesture.lastScrollYMM = filteredYMM
        gesture.lastScrollTime = timestamp
        gesture.pendingScrollXMM += deltaXMM
        gesture.pendingScrollYMM += deltaYMM

        let frameMagnitude = hypot(deltaXMM, deltaYMM)
        if frameMagnitude >= 0.03 {
            let alignment = deltaXMM * gesture.scrollLastDeltaXMM
                + deltaYMM * gesture.scrollLastDeltaYMM
            if gesture.scrollDirectionalFrames > 0, alignment > 0 {
                gesture.scrollDirectionalFrames += 1
            } else {
                gesture.scrollDirectionalFrames = 1
            }
        } else if frameMagnitude < 0.01 {
            gesture.scrollDirectionalFrames = 0
        }
        gesture.scrollLastDeltaXMM = deltaXMM
        gesture.scrollLastDeltaYMM = deltaYMM

        if abs(deltaSepMM) >= 0.015 {
            if gesture.pinchDirectionalFrames > 0,
               deltaSepMM * gesture.pinchLastDeltaMM > 0 {
                gesture.pinchDirectionalFrames += 1
            } else {
                gesture.pinchDirectionalFrames = 1
            }
        } else if abs(deltaSepMM) < 0.005 {
            gesture.pinchDirectionalFrames = 0
        }
        gesture.pinchLastDeltaMM = deltaSepMM

        if gesture.pinchedThisGesture {
            emitPinch(deltaSepMM: deltaSepMM, previousSepMM: previousSepMM)
            return
        }

        if !gesture.scrolledThisGesture {
            let translationMagnitude = hypot(
                gesture.pendingScrollXMM,
                gesture.pendingScrollYMM
            )
            let pinchChangeMM = filteredSepMM - gesture.pinchStartSepMM
            let pinchReady = abs(pinchChangeMM) >= GestureTiming.pinchStartThresholdMM
                && gesture.pinchDirectionalFrames >= GestureTiming.pinchConfirmFrames
            let scrollReady = translationMagnitude >= GestureTiming.scrollStartThresholdMM
                && gesture.scrollDirectionalFrames >= GestureTiming.scrollConfirmFrames

            if pinchReady,
               !scrollReady
                || abs(pinchChangeMM) / GestureTiming.pinchStartThresholdMM
                >= translationMagnitude / GestureTiming.scrollStartThresholdMM {
                gesture.pinchedThisGesture = true
                diagnostics.lastAction = "缩放"
                emitPinch(deltaSepMM: deltaSepMM, previousSepMM: previousSepMM)
                return
            }
        }

        if !gesture.scrolledThisGesture {
            guard hypot(
                gesture.pendingScrollXMM,
                gesture.pendingScrollYMM
            ) >= GestureTiming.scrollStartThresholdMM,
                  gesture.scrollDirectionalFrames >= GestureTiming.scrollConfirmFrames else {
                return
            }
            gesture.scrolledThisGesture = true
            gesture.scrollAxisHorizontal = abs(gesture.pendingScrollXMM)
                >= abs(gesture.pendingScrollYMM)
            diagnostics.lastAction = "滚轮"
        }

        // The accumulated distance only gates entry into scrolling. Never
        // flush that buffer as one large wheel event (that caused a visible
        // jolt); emit only this frame's incremental centroid movement.
        gesture.pendingScrollXMM = 0
        gesture.pendingScrollYMM = 0
        let travelMM = gesture.scrollAxisHorizontal ? deltaXMM : deltaYMM
        // Horizontal and vertical wheel signs are opposite for the same
        // natural-scrolling preference on macOS.
        let direction: Double
        if gesture.scrollAxisHorizontal {
            direction = settings.naturalScrolling ? 1.0 : -1.0
        } else {
            direction = settings.naturalScrolling ? -1.0 : 1.0
        }
        // Wheel speed is deliberately linear: no acceleration curve, so slow
        // scrolling stays predictable and fast flicks are handled by the
        // separate release-momentum threshold.
        gesture.scrollRemainder += direction * travelMM * settings.scrollSpeed

        // Track signed wheel velocity for release momentum. Frames while the
        // fingers are resting (only filter tail or noise) do not erode the
        // remembered fling velocity; the release-time inactivity check below
        // decides whether the gesture ended in motion or after a pause.
        if abs(travelMM) >= 0.03 {
            let rawVelocity = direction * travelMM * settings.scrollSpeed
                / max(deltaTime, 1.0 / 240.0)
            let rawFingerVelocity = travelMM / max(deltaTime, 1.0 / 240.0)
            if timestamp - gesture.lastScrollMotionTime > Momentum.maximumInactivity {
                gesture.scrollVelocity = rawVelocity
                gesture.scrollFingerVelocity = rawFingerVelocity
            } else {
                gesture.scrollVelocity = 0.6 * gesture.scrollVelocity + 0.4 * rawVelocity
                gesture.scrollFingerVelocity = 0.6 * gesture.scrollFingerVelocity
                    + 0.4 * rawFingerVelocity
            }
            gesture.lastScrollMotionTime = timestamp
        }

        let wholePoints = Int32(gesture.scrollRemainder.rounded(.towardZero))
        guard wholePoints != 0 else { return }
        gesture.scrollRemainder -= Double(wholePoints)
        if gesture.scrollAxisHorizontal {
            sink.scrollHorizontal(deltaX: wholePoints)
        } else {
            sink.scroll(deltaY: wholePoints)
        }
    }

    private func processSpaceSwipe(
        centroidXNormalized: Double,
        centroidYNormalized: Double,
        timestamp: Double,
        settings: PadSettings,
        gesture: inout ActiveGesture
    ) {
        let centroidXMM = centroidXNormalized * PadSettings.surfaceWidthMM
        let centroidYMM = centroidYNormalized * PadSettings.surfaceHeightMM
        if !gesture.spaceSwipeFilterActive {
            gesture.spaceSwipeFilterActive = true
            gesture.spaceSwipeLastXMM = centroidXMM
            gesture.spaceSwipeLastYMM = centroidYMM
            return
        }
        guard !gesture.spaceSwipeClosed else { return }
        let deltaXMM = centroidXMM - gesture.spaceSwipeLastXMM
        let deltaYMM = centroidYMM - gesture.spaceSwipeLastYMM
        gesture.spaceSwipeLastXMM = centroidXMM
        gesture.spaceSwipeLastYMM = centroidYMM
        let horizontalMain = abs(deltaXMM) > abs(deltaYMM) * 1.2 && abs(deltaXMM) >= 0.02
        let direction = deltaXMM > 0 ? 1.0 : -1.0

        if gesture.spaceSwipeTracking {
            if horizontalMain, direction != gesture.spaceSwipeDirection {
                finishSpaceSwipe(gesture: &gesture, commit: false)
                return
            }
            if horizontalMain {
                gesture.spaceSwipeTravelMM += abs(deltaXMM)
                let progress = currentSpaceSwipeProgress(gesture.spaceSwipeTravelMM,
                                                         direction: gesture.spaceSwipeDirection)
                let velocity = gesture.spaceSwipeDirection < 0 ? 1.0 : -1.0
                sink.updateSpaceSwipe(progress: progress, velocity: velocity)
            } else {
                // Fingers still down but stationary (or drifting vertically):
                // keep the live transition parked where it is. Sending a
                // zero-velocity changed frame prevents the Dock from treating
                // the pause as a cancelled swipe and snapping back.
                let progress = currentSpaceSwipeProgress(
                    gesture.spaceSwipeTravelMM,
                    direction: gesture.spaceSwipeDirection
                )
                sink.updateSpaceSwipe(progress: progress, velocity: 0)
            }
            return
        }

        if horizontalMain {
            if gesture.spaceSwipeDirection == direction {
                gesture.spaceSwipeTravelMM += abs(deltaXMM)
                gesture.spaceSwipeFrames += 1
            } else {
                gesture.spaceSwipeDirection = direction
                gesture.spaceSwipeTravelMM = abs(deltaXMM)
                gesture.spaceSwipeFrames = 1
            }
        } else if abs(deltaYMM) > abs(deltaXMM) * 1.2,
                  abs(deltaYMM) >= 0.02 {
            gesture.spaceSwipeDirection = 0
            gesture.spaceSwipeTravelMM = 0
            gesture.spaceSwipeFrames = 0
        } else if abs(deltaXMM) < 0.01, abs(deltaYMM) < 0.01 {
            gesture.spaceSwipeDirection = 0
            gesture.spaceSwipeTravelMM = 0
            gesture.spaceSwipeFrames = 0
        }

        guard gesture.spaceSwipeFrames >= GestureTiming.spaceSwipeConfirmFrames,
              gesture.spaceSwipeTravelMM >= GestureTiming.spaceSwipeStartThresholdMM else {
            return
        }
        gesture.spaceSwipeTracking = true
        let rightward = gesture.spaceSwipeDirection < 0
        let sign = rightward ? 1.0 : -1.0
        sink.beginSpaceSwipe(rightward: rightward)
        sink.updateSpaceSwipe(
            progress: currentSpaceSwipeProgress(
                gesture.spaceSwipeTravelMM,
                direction: gesture.spaceSwipeDirection
            ),
            velocity: sign
        )
        diagnostics.lastAction = "切换空间"
    }

    private func currentSpaceSwipeProgress(_ travelMM: Double, direction: Double) -> Double {
        let magnitude = min(
            max(travelMM / GestureTiming.spaceSwipeFullTravelMM, 0.0),
            0.98
        )
        // Fingers moving left reveal the Space on the right: positive Dock
        // progress. Fingers moving right give negative progress.
        return (direction < 0 ? 1.0 : -1.0) * magnitude
    }

    private func finishSpaceSwipe(gesture: inout ActiveGesture, commit: Bool) {
        guard gesture.spaceSwipeTracking else { return }
        if commit {
            let progress = currentSpaceSwipeProgress(
                gesture.spaceSwipeTravelMM,
                direction: gesture.spaceSwipeDirection
            )
            let velocity = gesture.spaceSwipeDirection < 0 ? 1.0 : -1.0
            sink.endSpaceSwipe(progress: progress, velocity: velocity)
            diagnostics.lastAction = "切换空间"
        } else {
            sink.cancelSpaceSwipe()
        }
        gesture.spaceSwipeTracking = false
        gesture.spaceSwipeClosed = true
    }

    private func emitPinch(deltaSepMM: Double, previousSepMM: Double) {
        guard previousSepMM > 1.0, deltaSepMM.isFinite else { return }
        let ratio = deltaSepMM / previousSepMM
        guard abs(ratio) > 0.0005 else { return }
        sink.pinch(delta: min(max(ratio, -0.5), 0.5))
    }

    private func centroidFor(
        activeIdentifiers: Set<Int32>,
        touches: [Int32: PadTouch]
    ) -> (x: Double, y: Double) {
        var sumX = 0.0
        var sumY = 0.0
        for identifier in activeIdentifiers {
            guard let touch = touches[identifier] else { continue }
            sumX += touch.x
            sumY += touch.y
        }
        let divisor = Double(max(activeIdentifiers.count, 1))
        return (sumX / divisor, sumY / divisor)
    }

    private func updatePointerGate(
        deltaXMM: Double,
        deltaYMM: Double,
        gesture: inout ActiveGesture
    ) {
        let magnitude = hypot(deltaXMM, deltaYMM)
        if magnitude < 0.01 {
            gesture.pointerGateXMM = 0
            gesture.pointerGateYMM = 0
            gesture.pointerGateDirX = 0
            gesture.pointerGateDirY = 0
            gesture.pointerGateFrames = 0
            return
        }
        guard magnitude >= 0.03 else { return }

        let dot = deltaXMM * gesture.pointerGateDirX + deltaYMM * gesture.pointerGateDirY
        if gesture.pointerGateFrames > 0, dot > 0 {
            gesture.pointerGateXMM += deltaXMM
            gesture.pointerGateYMM += deltaYMM
            gesture.pointerGateFrames += 1
        } else {
            gesture.pointerGateXMM = deltaXMM
            gesture.pointerGateYMM = deltaYMM
            gesture.pointerGateFrames = 1
        }
        gesture.pointerGateDirX = deltaXMM
        gesture.pointerGateDirY = deltaYMM
    }

    /// Normal active motion, including sustained same-direction acceleration,
    /// is emitted immediately. Only an abrupt reversal or a jump immediately
    /// after a quiet interval is held for one frame as a lift-roll-off guard.
    private func processActivePointerDelta(
        deltaXMM: Double,
        deltaYMM: Double,
        deltaTime: Double,
        settings: PadSettings,
        gesture: inout ActiveGesture
    ) {
        let magnitude = hypot(deltaXMM, deltaYMM)
        if magnitude < 0.015 {
            gesture.pointerRecentMagnitudeMM *= 0.6
            gesture.pointerWasQuiet = true
            gesture.hasHeldPointerDelta = false
            gesture.heldPointerDeltaXMM = 0
            gesture.heldPointerDeltaYMM = 0
            return
        }

        let typical = max(gesture.pointerRecentMagnitudeMM, 0.08)
        let isLargeJump = magnitude > max(0.40, typical * 1.6)
        let lastMagnitude = hypot(
            gesture.pointerLastDeltaXMM,
            gesture.pointerLastDeltaYMM
        )
        let alignmentWithLast = deltaXMM * gesture.pointerLastDeltaXMM
            + deltaYMM * gesture.pointerLastDeltaYMM
        // Same-direction acceleration is normal fast swiping and is never
        // held. Only an abrupt reversal or a jump immediately after a quiet
        // interval needs one frame of confirmation against lift roll-off.
        let isAbruptReversal = lastMagnitude > 0.001
            && alignmentWithLast < 0
            && magnitude > max(0.25, typical * 0.9)
        let isAfterQuietJump = gesture.pointerWasQuiet && isLargeJump

        if gesture.hasHeldPointerDelta {
            let alignment = deltaXMM * gesture.heldPointerDeltaXMM
                + deltaYMM * gesture.heldPointerDeltaYMM
            if alignment > 0 {
                gesture.pointerGateBacklogXMM += gesture.heldPointerDeltaXMM
                gesture.pointerGateBacklogYMM += gesture.heldPointerDeltaYMM
                gesture.hasHeldPointerDelta = false
                gesture.heldPointerDeltaXMM = 0
                gesture.heldPointerDeltaYMM = 0
            } else {
                gesture.hasHeldPointerDelta = false
                gesture.heldPointerDeltaXMM = 0
                gesture.heldPointerDeltaYMM = 0
                if isAbruptReversal || isAfterQuietJump {
                    gesture.heldPointerDeltaXMM = deltaXMM
                    gesture.heldPointerDeltaYMM = deltaYMM
                    gesture.hasHeldPointerDelta = true
                    return
                }
            }
        } else if isAbruptReversal || isAfterQuietJump {
            gesture.heldPointerDeltaXMM = deltaXMM
            gesture.heldPointerDeltaYMM = deltaYMM
            gesture.hasHeldPointerDelta = true
            return
        }

        gesture.pointerWasQuiet = false
        gesture.pointerLastDeltaXMM = deltaXMM
        gesture.pointerLastDeltaYMM = deltaYMM
        gesture.pointerRecentMagnitudeMM = gesture.pointerRecentMagnitudeMM == 0
            ? magnitude
            : 0.7 * gesture.pointerRecentMagnitudeMM + 0.3 * magnitude
        emitMovement(
            deltaXMM: deltaXMM,
            deltaYMM: deltaYMM,
            deltaTime: deltaTime,
            settings: settings,
            gesture: &gesture
        )
    }

    private func emitMovement(
        deltaXMM: Double,
        deltaYMM: Double,
        deltaTime: Double,
        settings: PadSettings,
        gesture: inout ActiveGesture
    ) {
        // Optical-mouse-style mapping in physical millimetres. Both axes use
        // the same physical finger speed input, but can have different
        // acceleration strengths; diagonal components use their own axis's
        // boost.
        let safeDeltaTime = max(deltaTime, 1.0 / 240.0)
        let fingerSpeedMMPerSecond = hypot(deltaXMM, deltaYMM) / safeDeltaTime
        let horizontalBoost = PointerAcceleration.boost(
            fingerSpeedMMPerSecond: fingerSpeedMMPerSecond,
            acceleration: settings.horizontalAcceleration
        )
        let verticalBoost = PointerAcceleration.boost(
            fingerSpeedMMPerSecond: fingerSpeedMMPerSecond,
            acceleration: settings.verticalAcceleration
        )

        // Once the gate is confirmed, pay the earlier confirmation frames
        // back gradually while the finger is still moving. If it stops or
        // reverses, the backlog is not paid, so no post-stop drift appears.
        var effectiveDeltaXMM = deltaXMM
        var effectiveDeltaYMM = deltaYMM
        let motionMagnitude = hypot(deltaXMM, deltaYMM)
        let backlogMagnitude = hypot(
            gesture.pointerGateBacklogXMM,
            gesture.pointerGateBacklogYMM
        )
        if backlogMagnitude > 0.0005 {
            let alignment = deltaXMM * gesture.pointerGateBacklogXMM
                + deltaYMM * gesture.pointerGateBacklogYMM
            if motionMagnitude >= 0.03, alignment > 0 {
                let payX = gesture.pointerGateBacklogXMM * 0.5
                let payY = gesture.pointerGateBacklogYMM * 0.5
                effectiveDeltaXMM += payX
                effectiveDeltaYMM += payY
                gesture.pointerGateBacklogXMM -= payX
                gesture.pointerGateBacklogYMM -= payY
            } else if motionMagnitude >= 0.03, alignment <= 0 {
                gesture.pointerGateBacklogXMM = 0
                gesture.pointerGateBacklogYMM = 0
            }
        }

        // Accumulate only sub-dead-zone motion. The residual is bounded by
        // 0.08 mm (about one screen point) and cleared when emitted, so it
        // cannot build into a multi-frame release jump.
        gesture.pendingMoveXMM += effectiveDeltaXMM
        gesture.pendingMoveYMM += effectiveDeltaYMM
        let pendingMagnitude = hypot(gesture.pendingMoveXMM, gesture.pendingMoveYMM)
        guard pendingMagnitude >= GestureTiming.pointerDeadzoneMM else { return }
        let moveXMM = gesture.pendingMoveXMM
        let moveYMM = gesture.pendingMoveYMM
        gesture.pendingMoveXMM = 0
        gesture.pendingMoveYMM = 0

        let outputDX = moveXMM * settings.horizontalSpeed * horizontalBoost
        let signedVertical = settings.naturalVertical ? -1.0 : 1.0
        let outputDY = signedVertical * moveYMM * settings.verticalSpeed * verticalBoost

        guard max(abs(outputDX), abs(outputDY)) >= 0.02 else { return }
        sink.movePointer(dx: outputDX, dy: outputDY)
        if !gesture.movedThisGesture {
            gesture.movedThisGesture = true
            diagnostics.lastAction = "滑动"
        }
        diagnostics.movedFrames += 1
    }

    // MARK: - Wheel momentum

    /// Manual clock entry point used by deterministic unit tests. Production
    /// code drives the same integration from a 60 Hz dispatch timer.
    func advanceMomentum(by deltaTime: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        advanceMomentumLocked(deltaTime: deltaTime)
    }

    private func startMomentumLocked(velocity: Double, horizontal: Bool) {
        stopMomentumLocked()
        let boosted = velocity * Momentum.gain
        let clamped = min(
            max(boosted, -Momentum.maximumStartVelocity),
            Momentum.maximumStartVelocity
        )
        guard abs(clamped) >= Momentum.minimumStartVelocity else { return }
        momentumVelocity = clamped
        momentumRemainder = 0
        momentumHorizontal = horizontal
        guard startsMomentumTimer else { return }

        momentumLastTick = ProcessInfo.processInfo.systemUptime
        let timer = DispatchSource.makeTimerSource(queue: momentumQueue)
        timer.schedule(
            deadline: .now() + .milliseconds(16),
            repeating: .milliseconds(16),
            leeway: .milliseconds(2)
        )
        timer.setEventHandler { [weak self] in
            self?.momentumTick()
        }
        momentumTimer = timer
        timer.resume()
    }

    private func momentumTick() {
        lock.lock()
        defer { lock.unlock() }
        guard isEnabled, momentumVelocity != 0 else {
            stopMomentumLocked()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let deltaTime = min(max(now - momentumLastTick, 0.001), 0.05)
        momentumLastTick = now
        advanceMomentumLocked(deltaTime: deltaTime)
    }

    private func advanceMomentumLocked(deltaTime rawDeltaTime: Double) {
        guard momentumVelocity != 0 else { return }
        let deltaTime = min(max(rawDeltaTime, 1.0 / 240.0), 0.05)
        let decay = exp(-deltaTime / Momentum.timeConstant)
        // Exact integral of v * exp(-t / tau) over this tick.
        let distance = momentumVelocity * Momentum.timeConstant * (1.0 - decay)
        momentumVelocity *= decay
        momentumRemainder += distance

        let wholePoints = Int32(momentumRemainder.rounded(.towardZero))
        if wholePoints != 0 {
            momentumRemainder -= Double(wholePoints)
            if momentumHorizontal {
                sink.scrollHorizontal(deltaX: wholePoints)
            } else {
                sink.scroll(deltaY: wholePoints)
            }
        }
        if abs(momentumVelocity) < Momentum.stopVelocity {
            stopMomentumLocked()
        }
    }

    private func stopMomentumLocked() {
        momentumTimer?.cancel()
        momentumTimer = nil
        momentumVelocity = 0
        momentumRemainder = 0
        momentumHorizontal = false
    }

    private func finishGesture(timestamp: Double, settings: PadSettings) {
        defer {
            gesture = nil
            scrollFilter.reset()
            scrollFilterX.reset()
            pinchFilter.reset()
            sink.endPinch()
        }
        guard var finished = gesture else { return }
        if finished.spaceSwipeTracking {
            finishSpaceSwipe(
                gesture: &finished,
                commit: finished.spaceSwipeTravelMM >= GestureTiming.spaceSwipeCommitThresholdMM
            )
            gesture = finished
        }

        let duration = timestamp - finished.startTime
        let releaseGap: Double
        if let firstUp = finished.firstUpTime, let lastUp = finished.lastUpTime {
            releaseGap = max(0, lastUp - firstUp)
        } else {
            releaseGap = 0
        }
        let movedWithinSlop = finished.maxDriftMM <= settings.tapSlopMM

        if finished.scrolledThisGesture,
           !finished.scrollAxisHorizontal,
           timestamp - finished.lastScrollMotionTime <= Momentum.maximumInactivity,
           abs(finished.scrollFingerVelocity) >= Momentum.minimumFlingFingerSpeed,
           abs(finished.scrollVelocity) >= Momentum.minimumStartVelocity {
            startMomentumLocked(
                velocity: finished.scrollVelocity,
                horizontal: finished.scrollAxisHorizontal
            )
        }

        if !finished.invalid,
           finished.contactCount == 1,
           finished.seenIdentifiers.count == 1,
           finished.maxConcurrent == 1,
           duration >= 0,
           duration <= GestureTiming.singleTapMaxDuration,
           !finished.movedThisGesture,
           !finished.pinchedThisGesture,
           !finished.spaceSwipeClosed,
           movedWithinSlop {
            diagnostics.lastAction = "单击"
            sink.leftClick(count: 1)
            return
        }

        if !finished.invalid,
           finished.contactCount == 2,
           finished.seenIdentifiers.count == 2,
           finished.maxConcurrent == 2,
           let secondDownTime = finished.secondDownTime,
           secondDownTime - finished.startTime <= GestureTiming.simultaneousDownWindow,
           duration >= 0,
           duration <= GestureTiming.twoFingerTapMaxDuration,
           releaseGap <= GestureTiming.twoFingerTapMaxReleaseGap,
           !finished.movedThisGesture,
           !finished.scrolledThisGesture,
           !finished.pinchedThisGesture,
           !finished.spaceSwipeClosed,
           movedWithinSlop {
            diagnostics.lastAction = "右键"
            sink.rightClick()
        }
    }
}
