import CoreGraphics
import XCTest
@testable import PadCore

final class PointerMotionTests: XCTestCase {
    func testPointerBoundsClampAtEdgeAndReverseImmediately() {
        let bounds = PointerBounds(
            rects: [CGRect(x: 0, y: 0, width: 1440, height: 900)]
        )

        let rightEdge = bounds.clamped(CGPoint(x: 1439.5, y: 450))
        let pushedPastEdge = bounds.clamped(
            CGPoint(x: rightEdge.x + 500, y: rightEdge.y)
        )
        XCTAssertEqual(pushedPastEdge.x, rightEdge.x, accuracy: 0.001)

        // A 20-point reversal after overshooting must move back immediately,
        // not after undoing a hidden 500-point overshoot.
        let reversed = bounds.clamped(
            CGPoint(x: pushedPastEdge.x - 20, y: pushedPastEdge.y)
        )
        XCTAssertEqual(reversed.x, 1419.5, accuracy: 0.001)

        // Even if Core Graphics reports an off-screen "virtual" position,
        // clamping before adding the next delta avoids accumulated overshoot.
        let reportedOffscreen = CGPoint(x: 3000, y: 450)
        let clampedReported = bounds.clamped(reportedOffscreen)
        let afterReverse = bounds.clamped(
            CGPoint(x: clampedReported.x - 20, y: clampedReported.y)
        )
        XCTAssertEqual(afterReverse.x, 1419.5, accuracy: 0.001)
    }

    func testAccelerationCurveDependsOnlyOnPhysicalSpeed() {
        XCTAssertEqual(
            PointerAcceleration.boost(fingerSpeedMMPerSecond: 0, acceleration: 0.45),
            0.60,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PointerAcceleration.boost(fingerSpeedMMPerSecond: 35, acceleration: 0.45),
            1.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PointerAcceleration.boost(fingerSpeedMMPerSecond: 80, acceleration: 0.40),
            1.18,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PointerAcceleration.boost(fingerSpeedMMPerSecond: 160, acceleration: 0.40),
            1.50,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PointerAcceleration.boost(fingerSpeedMMPerSecond: 160, acceleration: 0.40),
            PointerAcceleration.boost(fingerSpeedMMPerSecond: 400, acceleration: 0.40),
            accuracy: 0.0001
        )
    }
}
