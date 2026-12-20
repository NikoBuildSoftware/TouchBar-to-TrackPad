import XCTest
@testable import PadCore

final class GestureEngineTests: XCTestCase {
    private final class SpySink: PointerEventSink {
        var moves: [(dx: Double, dy: Double)] = []
        var clicks: [Int] = []
        var rightClicks: Int = 0
        var scrolls: [Int32] = []
        var horizontalScrolls: [Int32] = []
        var pinches: [Double] = []
        var pinchEnds: Int = 0
        var spaceSwipeBegins: [Bool] = []
        var spaceSwipeProgress: [Double] = []
        var spaceSwipeEnds: [Double] = []
        var spaceSwipeCancels: Int = 0

        func movePointer(dx: Double, dy: Double) {
            moves.append((dx, dy))
        }

        func leftClick(count: Int) {
            clicks.append(count)
        }

        func rightClick() {
            rightClicks += 1
        }

        func scroll(deltaY: Int32) {
            scrolls.append(deltaY)
        }

        func scrollHorizontal(deltaX: Int32) {
            horizontalScrolls.append(deltaX)
        }

        func pinch(delta: Double) {
            pinches.append(delta)
        }

        func endPinch() {
            pinchEnds += 1
        }

        func beginSpaceSwipe(rightward: Bool) {
            spaceSwipeBegins.append(rightward)
        }

        func updateSpaceSwipe(progress: Double, velocity: Double) {
            spaceSwipeProgress.append(progress)
        }

        func endSpaceSwipe(progress: Double, velocity: Double) {
            spaceSwipeEnds.append(progress)
        }

        func cancelSpaceSwipe() {
            spaceSwipeCancels += 1
        }
    }

    private func makeEngine(
        settings: PadSettings = PadSettings()
    ) -> (GestureEngine, SpySink, () -> PadSettings) {
        let sink = SpySink()
        let mutableSettings = settings
        let engine = GestureEngine(
            sink: sink,
            settingsProvider: { mutableSettings },
            startsMomentumTimer: false
        )
        engine.setEnabled(true)
        return (engine, sink, { mutableSettings })
    }

    private func frame(
        _ engine: GestureEngine,
        at time: Double,
        _ contacts: [(Int32, Double, Double)]
    ) {
        engine.handle(
            touches: contacts.map { PadTouch(identifier: $0.0, x: $0.1, y: $0.2) },
            timestamp: time
        )
    }

    func testSingleFingerTapProducesSingleClick() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 100.000, [(1, 0.5, 0.5)])
        frame(engine, at: 100.060, [(1, 0.5, 0.5)])
        frame(engine, at: 100.120, [])

        XCTAssertEqual(sink.clicks, [1])
        XCTAssertTrue(sink.moves.isEmpty)
    }

    func testTwoFingerTapProducesOneRightClick() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 200.000, [(1, 0.4, 0.5)])
        frame(engine, at: 200.030, [(1, 0.4, 0.5), (2, 0.65, 0.5)])
        frame(engine, at: 200.120, [(1, 0.4, 0.5), (2, 0.65, 0.5)])
        frame(engine, at: 200.220, [])

        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertEqual(sink.rightClicks, 1)
        XCTAssertTrue(sink.scrolls.isEmpty)
        XCTAssertTrue(sink.moves.isEmpty)
    }

    func testTwoFingersLandingTogetherProduceRightClick() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 300.000, [(1, 0.35, 0.5), (2, 0.65, 0.5)])
        frame(engine, at: 300.070, [(1, 0.35, 0.5), (2, 0.65, 0.5)])
        frame(engine, at: 300.150, [])

        XCTAssertEqual(sink.rightClicks, 1)
        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertTrue(sink.moves.isEmpty)
    }

    func testSecondFingerTooLateDoesNotDoubleClick() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 400.000, [(1, 0.4, 0.5)])
        frame(engine, at: 400.080, [(1, 0.4, 0.5)])
        frame(engine, at: 400.100, [(1, 0.4, 0.5), (2, 0.6, 0.5)])
        frame(engine, at: 400.180, [(1, 0.4, 0.5), (2, 0.6, 0.5)])
        frame(engine, at: 400.220, [])

        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertEqual(sink.rightClicks, 0)
        XCTAssertTrue(sink.moves.isEmpty)
    }

    func testTwoFingerTapDoesNotNudgePointer() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 500.000, [(1, 0.4, 0.5)])
        frame(engine, at: 500.020, [(1, 0.4005, 0.5)])
        frame(engine, at: 500.040, [(1, 0.4005, 0.5), (2, 0.65, 0.5)])
        frame(engine, at: 500.100, [(1, 0.4005, 0.5), (2, 0.65, 0.5)])
        frame(engine, at: 500.180, [])

        XCTAssertEqual(sink.rightClicks, 1)
        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertTrue(sink.moves.isEmpty)
    }

    func testSingleFingerSwipeMovesWithoutClicking() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 600.00, [(1, 0.20, 0.5)])
        frame(engine, at: 600.07, [(1, 0.20, 0.5)])
        frame(engine, at: 600.09, [(1, 0.28, 0.5)])
        frame(engine, at: 600.11, [(1, 0.36, 0.5)])
        frame(engine, at: 600.13, [(1, 0.44, 0.5)])
        frame(engine, at: 600.15, [])

        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertEqual(sink.rightClicks, 0)
        XCTAssertFalse(sink.moves.isEmpty)
        XCTAssertGreaterThan(sink.moves.reduce(0) { $0 + $1.dx }, 100)
    }

    func testStationaryFingerStillCountsAsTap() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 700.000, [(1, 0.5, 0.5)])
        frame(engine, at: 700.085, [(1, 0.5, 0.5)])
        frame(engine, at: 700.150, [(1, 0.5, 0.5)])
        frame(engine, at: 700.200, [])

        XCTAssertEqual(sink.clicks, [1])
        XCTAssertTrue(sink.moves.isEmpty)
    }

    func testThirdFingerCancelsClick() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 800.000, [(1, 0.3, 0.5)])
        frame(engine, at: 800.020, [(1, 0.3, 0.5), (2, 0.5, 0.5)])
        frame(engine, at: 800.040, [(1, 0.3, 0.5), (2, 0.5, 0.5), (3, 0.7, 0.5)])
        frame(engine, at: 800.100, [])

        XCTAssertTrue(sink.clicks.isEmpty)
    }

    func testLongPressIsNotAClick() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 900.000, [(1, 0.5, 0.5)])
        frame(engine, at: 900.100, [(1, 0.5, 0.5)])
        frame(engine, at: 900.350, [])

        XCTAssertTrue(sink.clicks.isEmpty)
    }

    func testSingleFingerMovementBeyondSlopCancelsClick() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 1000.000, [(1, 0.20, 0.5)])
        frame(engine, at: 1000.030, [(1, 0.24, 0.5)])
        frame(engine, at: 1000.060, [])

        XCTAssertTrue(sink.clicks.isEmpty)
    }

    func testTwoFingerTapWithOneFingerDriftingCancelsRightClick() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 1100.000, [(1, 0.20, 0.5)])
        frame(engine, at: 1100.020, [(1, 0.20, 0.5), (2, 0.70, 0.5)])
        frame(engine, at: 1100.050, [(1, 0.25, 0.5), (2, 0.70, 0.5)])
        frame(engine, at: 1100.100, [])

        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertEqual(sink.rightClicks, 0)
    }

    func testTwoFingerReleaseGapBeyondLimitCancelsRightClick() {
        let (engine, sink, _) = makeEngine()
        frame(engine, at: 1200.000, [(1, 0.35, 0.5)])
        frame(engine, at: 1200.020, [(1, 0.35, 0.5), (2, 0.65, 0.5)])
        frame(engine, at: 1200.050, [(2, 0.65, 0.5)])
        frame(engine, at: 1200.200, [])

        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertEqual(sink.rightClicks, 0)
    }

    func testVerticalDirectionFollowsNaturalSetting() {
        let natural = PadSettings(naturalVertical: true)
        let (naturalEngine, naturalSink, _) = makeEngine(settings: natural)
        frame(naturalEngine, at: 1300.00, [(1, 0.5, 0.30)])
        frame(naturalEngine, at: 1300.08, [(1, 0.5, 0.30)])
        frame(naturalEngine, at: 1300.10, [(1, 0.5, 0.55)])
        frame(naturalEngine, at: 1300.12, [(1, 0.5, 0.80)])
        frame(naturalEngine, at: 1300.14, [(1, 0.5, 0.95)])
        frame(naturalEngine, at: 1300.16, [])

        let naturalDY = naturalSink.moves.reduce(0) { $0 + $1.dy }
        XCTAssertLessThan(naturalDY, -20)

        var reversed = natural
        reversed.naturalVertical = false
        let (reversedEngine, reversedSink, _) = makeEngine(settings: reversed)
        frame(reversedEngine, at: 1400.00, [(1, 0.5, 0.30)])
        frame(reversedEngine, at: 1400.08, [(1, 0.5, 0.30)])
        frame(reversedEngine, at: 1400.10, [(1, 0.5, 0.55)])
        frame(reversedEngine, at: 1400.12, [(1, 0.5, 0.80)])
        frame(reversedEngine, at: 1400.14, [(1, 0.5, 0.95)])
        frame(reversedEngine, at: 1400.16, [])

        let reversedDY = reversedSink.moves.reduce(0) { $0 + $1.dy }
        XCTAssertGreaterThan(reversedDY, 20)
    }

    func testDisabledEngineIgnoresFrames() {
        let (engine, sink, _) = makeEngine()
        engine.setEnabled(false)
        frame(engine, at: 1500.000, [(1, 0.5, 0.5)])
        frame(engine, at: 1500.060, [])

        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertTrue(sink.moves.isEmpty)
        XCTAssertEqual(engine.diagnosticsSnapshot().lastAction, "已暂停")
    }

    func testRelativeOpticalMotionIsIndependentOfLandingPosition() {
        let settings = PadSettings(
            horizontalSpeed: 28,
            verticalSpeed: 32,
            acceleration: 0,
            tapSlopMM: 3.0,
            naturalVertical: true
        )

        func run(from startX: Double) -> (dx: Double, dy: Double) {
            let (engine, sink, _) = makeEngine(settings: settings)
            let baseTime = 2000.0
            frame(engine, at: baseTime, [(1, startX, 0.40)])
            frame(engine, at: baseTime + 0.075, [(1, startX, 0.40)])
            for step in 1...60 {
                let progress = min(Double(step) / 8.0, 1.0)
                let normalizedY = 1.0 / 8.10
                frame(
                    engine,
                    at: baseTime + 0.075 + Double(step) * 0.02,
                    [(1, startX + 0.02 * progress, 0.40 + normalizedY * progress)]
                )
            }
            frame(engine, at: baseTime + 0.075 + 61 * 0.02, [])
            return (
                sink.moves.reduce(0) { $0 + $1.dx },
                sink.moves.reduce(0) { $0 + $1.dy }
            )
        }

        let left = run(from: 0.20)
        let right = run(from: 0.70)

        // Pure relative motion: identical small strokes produce identical
        // displacement regardless of where they start on the bar.
        XCTAssertEqual(left.dx, right.dx, accuracy: 0.01)
        XCTAssertEqual(left.dy, right.dy, accuracy: 0.01)

        // Slow-motion precision factor (<1 below 35 mm/s) reduces these
        // amplitudes relative to the raw pt/mm constants.
        XCTAssertGreaterThan(left.dx, 100.0)
        XCTAssertLessThan(left.dx, 135.0)
        XCTAssertLessThan(left.dy, -20.0)
        XCTAssertGreaterThan(left.dy, -34.0)
    }

    func testFastSwipeStartsOnSecondFrameAndContinuesEveryFrame() {
        let settings = PadSettings(
            horizontalSpeed: 16,
            verticalSpeed: 20,
            acceleration: 0
        )
        let (engine, sink, _) = makeEngine(settings: settings)
        frame(engine, at: 2500.000, [(1, 0.20, 0.40)])
        // First frame arms the tap-safe gate; it must not move yet.
        frame(engine, at: 2500.016, [(1, 0.21, 0.40)])
        XCTAssertTrue(sink.moves.isEmpty)

        // Second same-direction frame confirms. A fast flick (>= 0.8 mm per
        // frame average) immediately catches up both gate frames.
        frame(engine, at: 2500.032, [(1, 0.22, 0.40)])
        XCTAssertFalse(sink.moves.isEmpty)
        let firstMove = sink.moves.first?.dx ?? 0
        XCTAssertGreaterThan(firstMove, 50)

        // Accelerating further must emit on every subsequent frame, not get
        // trapped behind an outlier hold.
        for step in 3...6 {
            frame(
                engine,
                at: 2500.0 + Double(step) * 0.016,
                [(1, 0.20 + 0.01 * Double(step), 0.40)]
            )
            XCTAssertEqual(sink.moves.count, step - 1)
        }
        frame(engine, at: 2500.0 + 7 * 0.016, [])
        XCTAssertTrue(sink.clicks.isEmpty)
    }

    func testAccelerationIsIdenticalForHorizontalAndVerticalPhysicalSpeed() {
        let settings = PadSettings(
            horizontalSpeed: 20,
            verticalSpeed: 20,
            acceleration: 0.5,
            naturalVertical: true
        )

        func run(horizontal: Bool) -> Double {
            let (engine, sink, _) = makeEngine(settings: settings)
            let baseTime = 3000.0
            let startX = 0.30
            let startY = 0.40
            frame(engine, at: baseTime, [(1, startX, startY)])
            frame(engine, at: baseTime + 0.040, [(1, startX, startY)])

            for step in 1...44 {
                let progress = min(Double(step) / 16.0, 1.0)
                if horizontal {
                    let distance = progress * 4.0 / PadSettings.surfaceWidthMM
                    frame(
                        engine,
                        at: baseTime + 0.040 + Double(step) * 0.01,
                        [(1, startX + distance, startY)]
                    )
                } else {
                    let distance = progress * 4.0 / PadSettings.surfaceHeightMM
                    frame(
                        engine,
                        at: baseTime + 0.040 + Double(step) * 0.01,
                        [(1, startX, startY + distance)]
                    )
                }
            }
            frame(engine, at: baseTime + 0.040 + 45 * 0.01, [])

            if horizontal {
                return abs(sink.moves.reduce(0) { $0 + $1.dx })
            }
            return abs(sink.moves.reduce(0) { $0 + $1.dy })
        }

        let horizontal = run(horizontal: true)
        let vertical = run(horizontal: false)

        // Equal physical speed and equal base sensitivity produce identical
        // movement and identical acceleration, regardless of axis.
        XCTAssertEqual(horizontal, vertical, accuracy: 0.5)
        XCTAssertGreaterThan(horizontal, 60.0)
    }

    func testHorizontalAndVerticalAccelerationCanDiffer() {
        let settings = PadSettings(
            horizontalSpeed: 20,
            verticalSpeed: 20,
            scrollSpeed: 38,
            horizontalAcceleration: 0.0,
            verticalAcceleration: 2.0,
            tapSlopMM: 3.0,
            naturalVertical: true
        )

        func run(horizontal: Bool) -> Double {
            let (engine, sink, _) = makeEngine(settings: settings)
            let baseTime = 3500.0
            frame(engine, at: baseTime, [(1, 0.30, 0.40)])
            frame(engine, at: baseTime + 0.020, [(1, 0.30, 0.40)])
            for step in 1...30 {
                let progress = min(Double(step) / 20.0, 1.0)
                if horizontal {
                    let distance = progress * 4.0 / PadSettings.surfaceWidthMM
                    frame(
                        engine,
                        at: baseTime + 0.020 + Double(step) * 0.004,
                        [(1, 0.30 + distance, 0.40)]
                    )
                } else {
                    let distance = progress * 4.0 / PadSettings.surfaceHeightMM
                    frame(
                        engine,
                        at: baseTime + 0.020 + Double(step) * 0.004,
                        [(1, 0.30, 0.40 + distance)]
                    )
                }
            }
            frame(engine, at: baseTime + 0.020 + 31 * 0.004, [])
            if horizontal {
                return abs(sink.moves.reduce(0) { $0 + $1.dx })
            }
            return abs(sink.moves.reduce(0) { $0 + $1.dy })
        }

        let horizontal = run(horizontal: true)
        let vertical = run(horizontal: false)
        XCTAssertEqual(horizontal, 4.0 * 20.0, accuracy: 8.0)
        XCTAssertGreaterThan(vertical, horizontal * 1.15)
        XCTAssertGreaterThan(vertical, horizontal + 10.0)
    }

    func testTwoFingerTapWithSmallDriftStillProducesRightClick() {
        let (engine, sink, _) = makeEngine()
        let baseTime = 3800.0
        frame(engine, at: baseTime, [(1, 0.40, 0.40)])
        frame(engine, at: baseTime + 0.020, [(1, 0.40, 0.40), (2, 0.60, 0.40)])

        // Both fingers drift together by only 0.3 mm: below the 0.75 mm
        // scroll start threshold, so this must remain a right-click.
        let drift = 0.30 / PadSettings.surfaceHeightMM
        for step in 1...3 {
            let y = 0.40 + drift * Double(step) / 3.0
            frame(
                engine,
                at: baseTime + 0.020 + Double(step) * 0.016,
                [(1, 0.40, y), (2, 0.60, y)]
            )
        }
        frame(engine, at: baseTime + 0.020 + 4 * 0.016, [])

        XCTAssertEqual(sink.rightClicks, 1)
        XCTAssertTrue(sink.scrolls.isEmpty)
        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertTrue(sink.moves.isEmpty)
    }

    func testScrollStartDoesNotFlushAccumulatedGateAsOneJolt() {
        let settings = PadSettings(
            horizontalSpeed: 16,
            verticalSpeed: 20,
            scrollSpeed: 30,
            acceleration: 0,
            naturalScrolling: true
        )
        let (engine, sink, _) = makeEngine(settings: settings)
        let baseTime = 3900.0
        frame(engine, at: baseTime, [(1, 0.40, 0.40)])
        frame(engine, at: baseTime + 0.016, [(1, 0.40, 0.40), (2, 0.60, 0.40)])

        let halfMillimetre = 0.5 / PadSettings.surfaceHeightMM
        let oneMillimetre = 1.0 / PadSettings.surfaceHeightMM
        frame(
            engine,
            at: baseTime + 0.032,
            [(1, 0.40, 0.40 + halfMillimetre), (2, 0.60, 0.40 + halfMillimetre)]
        )
        frame(
            engine,
            at: baseTime + 0.048,
            [(1, 0.40, 0.40 + oneMillimetre), (2, 0.60, 0.40 + oneMillimetre)]
        )
        frame(engine, at: baseTime + 0.064, [])

        XCTAssertFalse(sink.scrolls.isEmpty)
        // Only the second frame's increment (~0.5 mm * 30 pt/mm) is sent.
        // Flushing the entire 1 mm gate would produce about 30 points at once.
        let firstEvent = abs(Int(sink.scrolls[0]))
        XCTAssertGreaterThan(firstEvent, 0)
        XCTAssertLessThan(firstEvent, 21)
        XCTAssertEqual(sink.rightClicks, 0)
    }

    func testSlowTwoFingerScrollHasNoInertiaAndNoRightClick() {
        let settings = PadSettings(
            horizontalSpeed: 12,
            verticalSpeed: 15,
            scrollSpeed: 24,
            acceleration: 0,
            naturalScrolling: true
        )
        let (engine, sink, _) = makeEngine(settings: settings)
        let baseTime = 4000.0
        frame(engine, at: baseTime, [(1, 0.40, 0.30)])
        frame(engine, at: baseTime + 0.020, [(1, 0.40, 0.30), (2, 0.60, 0.30)])

        let travelNormalized = 4.0 / PadSettings.surfaceHeightMM
        for step in 1...24 {
            let progress = min(Double(step) / 20.0, 1.0)
            let y = 0.30 + travelNormalized * progress
            frame(
                engine,
                at: baseTime + 0.020 + Double(step) * 0.016,
                [(1, 0.40, y), (2, 0.60, y)]
            )
        }
        frame(engine, at: baseTime + 0.020 + 25 * 0.016, [])

        XCTAssertFalse(sink.scrolls.isEmpty)
        let totalScroll = sink.scrolls.reduce(0) { $0 + Int($1) }
        // Natural touch scrolling: fingers moving up scroll the page down.
        XCTAssertLessThan(totalScroll, -40)
        XCTAssertEqual(sink.rightClicks, 0)
        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertTrue(sink.moves.isEmpty)

        // A slow deliberate scroll stops immediately on release.
        let eventsBeforeCoast = sink.scrolls.count
        engine.advanceMomentum(by: 0.016)
        XCTAssertEqual(sink.scrolls.count, eventsBeforeCoast)
    }

    func testFastTwoFingerFlickCoastsAndNewTouchCancelsInertia() {
        let settings = PadSettings(
            horizontalSpeed: 16,
            verticalSpeed: 20,
            scrollSpeed: 48,
            acceleration: 0.40,
            naturalScrolling: true
        )
        let (engine, sink, _) = makeEngine(settings: settings)
        let baseTime = 4500.0
        frame(engine, at: baseTime, [(1, 0.40, 0.15)])
        frame(engine, at: baseTime + 0.016, [(1, 0.40, 0.15), (2, 0.60, 0.15)])

        let travelNormalized = 5.0 / PadSettings.surfaceHeightMM
        for step in 1...8 {
            let progress = Double(step) / 8.0
            let y = 0.15 + travelNormalized * progress
            frame(
                engine,
                at: baseTime + 0.016 + Double(step) * 0.010,
                [(1, 0.40, y), (2, 0.60, y)]
            )
        }
        frame(engine, at: baseTime + 0.016 + 9 * 0.010, [])

        XCTAssertFalse(sink.scrolls.isEmpty)
        XCTAssertEqual(sink.rightClicks, 0)
        let eventsAtRelease = sink.scrolls.count
        engine.advanceMomentum(by: 0.016)
        XCTAssertGreaterThan(sink.scrolls.count, eventsAtRelease)
        XCTAssertLessThan(sink.scrolls.last ?? 0, 0)

        // A fresh touch takes over immediately and cancels the coast.
        let eventsAfterCoastStarted = sink.scrolls.count
        engine.handle(
            touches: [PadTouch(identifier: 9, state: 4, x: 0.30, y: 0.40)],
            timestamp: baseTime + 10.0
        )
        engine.advanceMomentum(by: 0.1)
        XCTAssertEqual(sink.scrolls.count, eventsAfterCoastStarted)
    }

    func testRecurringJitterBelowDeadzoneDoesNotMovePointer() {
        let settings = PadSettings(
            horizontalSpeed: 12,
            verticalSpeed: 15,
            acceleration: 0
        )
        let (engine, sink, _) = makeEngine(settings: settings)
        frame(engine, at: 5000.000, [(1, 0.20, 0.40)])
        frame(engine, at: 5000.016, [(1, 0.21, 0.40)])
        var time = 5000.016
        for _ in 0..<24 {
            time += 0.016
            frame(engine, at: time, [(1, 0.21, 0.40)])
        }
        let settledMoveEvents = sink.moves.count

        for index in 0..<12 {
            time += 0.016
            let jitter = index.isMultiple(of: 2) ? 0.0003 : -0.0003
            frame(engine, at: time, [(1, 0.21 + jitter, 0.40)])
        }
        XCTAssertEqual(sink.moves.count, settledMoveEvents)
    }

    func testPointerDoesNotDriftAfterFingerStopsBeforeLift() {
        let settings = PadSettings(
            horizontalSpeed: 16,
            verticalSpeed: 20,
            acceleration: 0
        )
        let (engine, sink, _) = makeEngine(settings: settings)
        frame(engine, at: 5500.000, [(1, 0.20, 0.40)])
        frame(engine, at: 5500.016, [(1, 0.21, 0.40)])
        frame(engine, at: 5500.032, [(1, 0.22, 0.40)])
        let movesAfterStop = sink.moves.count
        XCTAssertGreaterThan(movesAfterStop, 0)

        var time = 5500.032
        for _ in 0..<12 {
            time += 0.016
            frame(engine, at: time, [(1, 0.22, 0.40)])
        }
        XCTAssertEqual(sink.moves.count, movesAfterStop)

        frame(engine, at: time + 0.016, [])
        XCTAssertEqual(sink.moves.count, movesAfterStop)
    }

    func testBreakStateLiftFrameDoesNotNudgePointer() {
        let settings = PadSettings(
            horizontalSpeed: 12,
            verticalSpeed: 15,
            acceleration: 0
        )
        let (engine, sink, _) = makeEngine(settings: settings)
        engine.handle(
            touches: [PadTouch(identifier: 1, state: 4, x: 0.20, y: 0.40)],
            timestamp: 6000.000
        )
        engine.handle(
            touches: [PadTouch(identifier: 1, state: 4, x: 0.22, y: 0.40)],
            timestamp: 6000.016
        )
        engine.handle(
            touches: [PadTouch(identifier: 1, state: 4, x: 0.24, y: 0.40)],
            timestamp: 6000.032
        )
        let movesBeforeLift = sink.moves.count
        XCTAssertGreaterThan(movesBeforeLift, 0)

        // A break-state contact can report a rolled-off finger position far
        // away from the true release point. It is a lift, not motion.
        engine.handle(
            touches: [PadTouch(identifier: 1, state: 5, x: 0.90, y: 0.40)],
            timestamp: 6000.048
        )
        XCTAssertEqual(sink.moves.count, movesBeforeLift)
        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertEqual(sink.rightClicks, 0)
    }

    func testSingleFingerTapWithShortJitterStillClicks() {
        let settings = PadSettings(
            horizontalSpeed: 16,
            verticalSpeed: 20,
            acceleration: 0
        )
        let (engine, sink, _) = makeEngine(settings: settings)
        let baseTime = 6800.0
        frame(engine, at: baseTime, [(1, 0.20, 0.40)])

        // One jitter frame moves 0.51 mm (past the old 0.4 mm start gate),
        // then reverses. It must remain a click, not cursor movement.
        frame(engine, at: baseTime + 0.016, [(1, 0.2022, 0.40)])
        frame(engine, at: baseTime + 0.032, [(1, 0.2010, 0.40)])
        frame(engine, at: baseTime + 0.048, [])

        XCTAssertEqual(sink.clicks, [1])
        XCTAssertTrue(sink.moves.isEmpty)
        XCTAssertEqual(sink.rightClicks, 0)
    }

    func testSlowSteadyDragStartsAfterTwoFrameGateThenMovesEveryFrame() {
        let settings = PadSettings(
            horizontalSpeed: 15,
            verticalSpeed: 15,
            acceleration: 0
        )
        let (engine, sink, _) = makeEngine(settings: settings)
        let baseTime = 7000.0
        frame(engine, at: baseTime, [(1, 0.20, 0.40)])

        // 0.002 of the bar is 0.464 mm per 16 ms: a deliberately slow,
        // steady drag. The first frame only arms the tap-safe gate; the
        // second confirms and starts, then every frame emits its increment.
        for step in 1...8 {
            frame(
                engine,
                at: baseTime + Double(step) * 0.016,
                [(1, 0.20 + 0.002 * Double(step), 0.40)]
            )
            if step == 1 {
                XCTAssertEqual(sink.moves.count, 0)
            } else {
                XCTAssertEqual(sink.moves.count, step - 1)
            }
        }
        // Only the second frame's increment (~0.464 mm minus dead-zone) is
        // sent at start; the full 0.928 mm gate is never flushed at once.
        XCTAssertLessThan(sink.moves.first?.dx ?? 999, 11.0)
        XCTAssertGreaterThan(sink.moves.reduce(0) { $0 + $1.dx }, 10)
    }

    func testSingleFingerRollOffJumpBeforeLiftIsDiscarded() {
        let settings = PadSettings(
            horizontalSpeed: 16,
            verticalSpeed: 20,
            acceleration: 0
        )
        let (engine, sink, _) = makeEngine(settings: settings)
        let baseTime = 7500.0
        frame(engine, at: baseTime, [(1, 0.20, 0.40)])
        frame(engine, at: baseTime + 0.016, [(1, 0.21, 0.40)])
        frame(engine, at: baseTime + 0.032, [(1, 0.22, 0.40)])
        frame(engine, at: baseTime + 0.048, [(1, 0.2205, 0.40)])
        var time = baseTime + 0.048
        for _ in 0..<3 {
            time += 0.016
            frame(engine, at: time, [(1, 0.2205, 0.40)])
        }
        let movesBeforeLiftJump = sink.moves.count

        // A sudden 1.04 mm jump in the last contact frame is held; the very
        // next frame is a lift, so that held movement is discarded.
        frame(engine, at: time + 0.016, [(1, 0.2250, 0.40)])
        XCTAssertEqual(sink.moves.count, movesBeforeLiftJump)
        frame(engine, at: time + 0.032, [])
        XCTAssertEqual(sink.moves.count, movesBeforeLiftJump)
        XCTAssertTrue(sink.clicks.isEmpty)
    }

    func testTwoFingerHorizontalFlickUsesCorrectDirectionAndHasNoInertia() {
        let settings = PadSettings(
            horizontalSpeed: 16,
            verticalSpeed: 20,
            scrollSpeed: 30,
            acceleration: 0,
            naturalScrolling: true
        )
        let (engine, sink, _) = makeEngine(settings: settings)
        let baseTime = 9000.0
        frame(engine, at: baseTime, [(1, 0.25, 0.40)])
        frame(engine, at: baseTime + 0.016, [(1, 0.25, 0.40), (2, 0.45, 0.40)])

        let travelNormalized = 6.0 / PadSettings.surfaceWidthMM
        for step in 1...10 {
            let progress = Double(step) / 10.0
            let x = 0.25 + travelNormalized * progress
            frame(
                engine,
                at: baseTime + 0.016 + Double(step) * 0.008,
                [(1, x, 0.40), (2, x + 0.20, 0.40)]
            )
        }
        frame(engine, at: baseTime + 0.016 + 11 * 0.008, [])

        XCTAssertFalse(sink.horizontalScrolls.isEmpty)
        XCTAssertTrue(sink.scrolls.isEmpty)
        let total = sink.horizontalScrolls.reduce(0) { $0 + Int($1) }
        // Horizontal natural scrolling uses the opposite wheel sign from
        // vertical: fingers moving right produce positive horizontal wheel.
        XCTAssertGreaterThan(total, 40)
        XCTAssertEqual(sink.rightClicks, 0)
        XCTAssertTrue(sink.moves.isEmpty)

        let eventsAtRelease = sink.horizontalScrolls.count
        engine.advanceMomentum(by: 0.016)
        // Horizontal scrolling intentionally has no release inertia.
        XCTAssertEqual(sink.horizontalScrolls.count, eventsAtRelease)
        XCTAssertTrue(sink.scrolls.isEmpty)
    }

    func testTwoFingerSpreadAndPinchProduceZoomDeltas() {
        let (engine, sink, _) = makeEngine()
        let baseTime = 10_000.0
        // Spread: baseline separation 0.20 of the bar, then move symmetrically apart.
        frame(engine, at: baseTime, [(1, 0.35, 0.40)])
        frame(engine, at: baseTime + 0.016, [(1, 0.35, 0.40), (2, 0.55, 0.40)])
        for step in 1...6 {
            let progress = Double(step) / 6.0
            let spread = 0.008 * progress
            frame(
                engine,
                at: baseTime + 0.016 + Double(step) * 0.016,
                [(1, 0.35 - spread, 0.40), (2, 0.55 + spread, 0.40)]
            )
        }
        frame(engine, at: baseTime + 0.016 + 7 * 0.016, [])
        XCTAssertFalse(sink.pinches.isEmpty)
        XCTAssertGreaterThan(sink.pinches.reduce(0, +), 0.05)
        XCTAssertTrue(sink.scrolls.isEmpty)
        XCTAssertTrue(sink.horizontalScrolls.isEmpty)
        XCTAssertEqual(sink.rightClicks, 0)
        XCTAssertTrue(sink.moves.isEmpty)
        XCTAssertGreaterThan(sink.pinchEnds, 0)

        let (zoomOutEngine, zoomOutSink, _) = makeEngine()
        let secondTime = 11_000.0
        frame(zoomOutEngine, at: secondTime, [(1, 0.30, 0.40)])
        frame(zoomOutEngine, at: secondTime + 0.016, [(1, 0.30, 0.40), (2, 0.60, 0.40)])
        for step in 1...6 {
            let progress = Double(step) / 6.0
            let squeeze = 0.008 * progress
            frame(
                zoomOutEngine,
                at: secondTime + 0.016 + Double(step) * 0.016,
                [(1, 0.30 + squeeze, 0.40), (2, 0.60 - squeeze, 0.40)]
            )
        }
        frame(zoomOutEngine, at: secondTime + 0.016 + 7 * 0.016, [])
        XCTAssertFalse(zoomOutSink.pinches.isEmpty)
        XCTAssertLessThan(zoomOutSink.pinches.reduce(0, +), -0.02)
        XCTAssertTrue(zoomOutSink.scrolls.isEmpty)
        XCTAssertTrue(zoomOutSink.horizontalScrolls.isEmpty)
        XCTAssertEqual(zoomOutSink.rightClicks, 0)
    }

    func testThreeFingerSwipeLeftSwitchesToRightSpaceOnce() {
        let (engine, sink, _) = makeEngine()
        let baseTime = 12_000.0
        let starts: [(Int32, Double, Double)] = [
            (1, 0.30, 0.40), (2, 0.45, 0.40), (3, 0.60, 0.40)
        ]
        frame(engine, at: baseTime, starts)
        frame(engine, at: baseTime + 0.016, starts)
        let stepMM = 5.0 / PadSettings.surfaceWidthMM
        for step in 1...8 {
            let shift = -stepMM * Double(step)
            frame(
                engine,
                at: baseTime + 0.016 + Double(step) * 0.016,
                [
                    (1, 0.30 + shift, 0.40),
                    (2, 0.45 + shift, 0.40),
                    (3, 0.60 + shift, 0.40)
                ]
            )
        }

        // Moving the fingers left reveals the Space on the right. Progress is
        // emitted live while the fingers are still down and commits on lift.
        XCTAssertEqual(sink.spaceSwipeBegins, [true])
        XCTAssertFalse(sink.spaceSwipeProgress.isEmpty)
        XCTAssertGreaterThan(sink.spaceSwipeProgress.last ?? 0, 0.35)
        XCTAssertTrue(sink.spaceSwipeEnds.isEmpty)
        XCTAssertTrue(sink.moves.isEmpty)
        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertEqual(sink.rightClicks, 0)
        XCTAssertTrue(sink.scrolls.isEmpty)
        XCTAssertTrue(sink.horizontalScrolls.isEmpty)
        XCTAssertTrue(sink.pinches.isEmpty)
        let progressFramesBeforePause = sink.spaceSwipeProgress.count
        let progressBeforePause = sink.spaceSwipeProgress.last ?? 0
        let heldShift = -stepMM * 8.0
        frame(
            engine,
            at: baseTime + 0.016 + 9 * 0.016,
            [
                (1, 0.30 + heldShift, 0.40),
                (2, 0.45 + heldShift, 0.40),
                (3, 0.60 + heldShift, 0.40)
            ]
        )
        // A stationary finger hold must keep the transition parked: no
        // cancel, no snap-back, and progress remains at the same value.
        XCTAssertGreaterThan(sink.spaceSwipeProgress.count, progressFramesBeforePause)
        XCTAssertEqual(sink.spaceSwipeProgress.last ?? 0, progressBeforePause, accuracy: 0.0001)
        XCTAssertEqual(sink.spaceSwipeCancels, 0)
        XCTAssertTrue(sink.spaceSwipeEnds.isEmpty)
        frame(engine, at: baseTime + 0.016 + 10 * 0.016, [])
        XCTAssertEqual(sink.spaceSwipeEnds.count, 1)
        XCTAssertEqual(sink.spaceSwipeEnds.last ?? 0, 0.40, accuracy: 0.01)
        XCTAssertEqual(sink.spaceSwipeCancels, 0)
        XCTAssertEqual(sink.spaceSwipeBegins.count, 1)
        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertEqual(sink.rightClicks, 0)
        XCTAssertTrue(sink.scrolls.isEmpty)
    }

    func testThreeFingerSwipeRightSwitchesToLeftSpace() {
        let (engine, sink, _) = makeEngine()
        let baseTime = 12_250.0
        let starts: [(Int32, Double, Double)] = [
            (1, 0.25, 0.40), (2, 0.40, 0.40), (3, 0.55, 0.40)
        ]
        frame(engine, at: baseTime, starts)
        frame(engine, at: baseTime + 0.016, starts)
        let stepMM = 5.0 / PadSettings.surfaceWidthMM
        for step in 1...8 {
            let shift = stepMM * Double(step)
            frame(
                engine,
                at: baseTime + 0.016 + Double(step) * 0.016,
                [
                    (1, 0.25 + shift, 0.40),
                    (2, 0.40 + shift, 0.40),
                    (3, 0.55 + shift, 0.40)
                ]
            )
        }
        XCTAssertEqual(sink.spaceSwipeBegins, [false])
        XCTAssertLessThan(sink.spaceSwipeProgress.last ?? 0, -0.35)
        frame(engine, at: baseTime + 0.016 + 9 * 0.016, [])
        XCTAssertEqual(sink.spaceSwipeEnds.count, 1)
        XCTAssertEqual(sink.spaceSwipeEnds.last ?? 0, -0.40, accuracy: 0.01)
        XCTAssertEqual(sink.spaceSwipeCancels, 0)
        XCTAssertTrue(sink.moves.isEmpty)
        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertTrue(sink.scrolls.isEmpty)
    }

    func testThreeFingerRestDoesNotSwitchSpaces() {
        let (engine, sink, _) = makeEngine()
        let baseTime = 12_500.0
        let points: [(Int32, Double, Double)] = [
            (1, 0.25, 0.40),
            (2, 0.40, 0.40),
            (3, 0.55, 0.40)
        ]
        frame(engine, at: baseTime, points)
        frame(engine, at: baseTime + 0.016, points)
        frame(engine, at: baseTime + 0.032, points)
        frame(engine, at: baseTime + 0.048, [])

        XCTAssertTrue(sink.spaceSwipeBegins.isEmpty)
        XCTAssertTrue(sink.spaceSwipeProgress.isEmpty)
        XCTAssertTrue(sink.spaceSwipeEnds.isEmpty)
        XCTAssertEqual(sink.spaceSwipeCancels, 0)
        XCTAssertTrue(sink.moves.isEmpty)
        XCTAssertTrue(sink.clicks.isEmpty)
        XCTAssertEqual(sink.rightClicks, 0)
        XCTAssertTrue(sink.scrolls.isEmpty)
        XCTAssertTrue(sink.pinches.isEmpty)
    }

    func testShortThreeFingerSwipeCancelsAndSnapsBack() {
        let (engine, sink, _) = makeEngine()
        let baseTime = 12_750.0
        let starts: [(Int32, Double, Double)] = [
            (1, 0.30, 0.40), (2, 0.45, 0.40), (3, 0.60, 0.40)
        ]
        frame(engine, at: baseTime, starts)
        frame(engine, at: baseTime + 0.016, starts)
        let stepMM = 5.0 / PadSettings.surfaceWidthMM
        for step in 1...3 {
            let shift = -stepMM * Double(step)
            frame(
                engine,
                at: baseTime + 0.016 + Double(step) * 0.016,
                [
                    (1, 0.30 + shift, 0.40),
                    (2, 0.45 + shift, 0.40),
                    (3, 0.60 + shift, 0.40)
                ]
            )
        }
        frame(engine, at: baseTime + 0.016 + 4 * 0.016, [])
        XCTAssertEqual(sink.spaceSwipeBegins, [true])
        XCTAssertEqual(sink.spaceSwipeCancels, 1)
        XCTAssertTrue(sink.spaceSwipeEnds.isEmpty)
    }

}
