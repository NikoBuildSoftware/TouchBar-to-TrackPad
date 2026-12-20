import CoreGraphics
import Foundation

public struct PadSettings: Equatable {
    /// Optical-mouse-style horizontal speed in screen points per millimetre
    /// of finger travel, before acceleration.
    public var horizontalSpeed: Double

    /// Optical-mouse-style vertical speed in screen points per millimetre
    /// of finger travel, before acceleration.
    public var verticalSpeed: Double

    /// Two-finger wheel speed in scroll points per millimetre of centroid
    /// travel.
    public var scrollSpeed: Double

    /// Extra horizontal pointer gain at speed. Zero disables horizontal acceleration.
    public var horizontalAcceleration: Double

    /// Extra vertical pointer gain at speed. Zero disables vertical acceleration.
    public var verticalAcceleration: Double

    /// Compatibility alias that sets both axes together.
    public var acceleration: Double {
        get { horizontalAcceleration }
        set {
            horizontalAcceleration = newValue
            verticalAcceleration = newValue
        }
    }

    /// Maximum finger travel, in millimetres, for a touch to count as a tap.
    public var tapSlopMM: Double

    /// When true, sliding upward on the Touch Bar moves the pointer upward.
    public var naturalVertical: Bool

    /// When true, a two-finger upward swipe scrolls the page down (natural
    /// touch scrolling, matching macOS default trackpad direction).
    public var naturalScrolling: Bool

    public init(
        horizontalSpeed: Double = 16.0,
        verticalSpeed: Double = 20.0,
        scrollSpeed: Double = 26.0,
        horizontalAcceleration: Double = 0.40,
        verticalAcceleration: Double = 0.40,
        acceleration: Double? = nil,
        tapSlopMM: Double = 3.0,
        naturalVertical: Bool = true,
        naturalScrolling: Bool = true
    ) {
        self.horizontalSpeed = horizontalSpeed
        self.verticalSpeed = verticalSpeed
        self.scrollSpeed = scrollSpeed
        self.horizontalAcceleration = acceleration ?? horizontalAcceleration
        self.verticalAcceleration = acceleration ?? verticalAcceleration
        self.tapSlopMM = tapSlopMM
        self.naturalVertical = naturalVertical
        self.naturalScrolling = naturalScrolling
    }

    /// Restored pre-unification axis speeds, with one shared acceleration
    /// strength on both axes.
    public static let defaultHorizontalSpeed = 16.0
    public static let defaultVerticalSpeed = 20.0
    public static let defaultScrollSpeed = 26.0
    public static let defaultHorizontalAcceleration = 0.40
    public static let defaultVerticalAcceleration = 0.40
    public static let defaultTapSlopMM = 3.0

    public static let horizontalSpeedRange = 5.0...72.0
    public static let verticalSpeedRange = 5.0...90.0
    public static let scrollSpeedRange = 6.0...80.0
    public static let accelerationRange = 0.0...2.0
    public static let tapSlopRange = 1.0...6.0

    /// Physical Touch Bar sensor surface on the 13-inch M1 MacBook Pro.
    public static let surfaceWidthMM = 232.12
    public static let surfaceHeightMM = 8.10

    public mutating func clamp() {
        horizontalSpeed = min(max(horizontalSpeed, Self.horizontalSpeedRange.lowerBound), Self.horizontalSpeedRange.upperBound)
        verticalSpeed = min(max(verticalSpeed, Self.verticalSpeedRange.lowerBound), Self.verticalSpeedRange.upperBound)
        scrollSpeed = min(max(scrollSpeed, Self.scrollSpeedRange.lowerBound), Self.scrollSpeedRange.upperBound)
        horizontalAcceleration = min(max(horizontalAcceleration, Self.accelerationRange.lowerBound), Self.accelerationRange.upperBound)
        verticalAcceleration = min(max(verticalAcceleration, Self.accelerationRange.lowerBound), Self.accelerationRange.upperBound)
        tapSlopMM = min(max(tapSlopMM, Self.tapSlopRange.lowerBound), Self.tapSlopRange.upperBound)
    }

    public var clamped: PadSettings {
        var copy = self
        copy.clamp()
        return copy
    }
}

/// Shared acceleration curve evaluated from physical finger speed in
/// millimetres per second. Horizontal and vertical axes can choose different
/// acceleration strengths while using the same speed input.
public enum PointerAcceleration {
    /// Below this speed a precision factor reduces pointer gain so small
    /// corrective motions stay controllable.
    public static let precisionRampEndMMPerSecond = 35.0
    public static let minimumSlowFactor = 0.60
    /// Past the precision ramp, fast flicks receive extra gain.
    public static let fastRampRangeMMPerSecond = 100.0
    public static let maximumFastTerm = 1.25

    public static func boost(
        fingerSpeedMMPerSecond: Double,
        acceleration: Double
    ) -> Double {
        let speed = max(0.0, fingerSpeedMMPerSecond)
        let precisionProgress = min(speed / precisionRampEndMMPerSecond, 1.0)
        let slowFactor = minimumSlowFactor
            + (1.0 - minimumSlowFactor) * precisionProgress
        let fastTerm = min(
            max(speed - precisionRampEndMMPerSecond, 0.0) / fastRampRangeMMPerSecond,
            maximumFastTerm
        )
        return slowFactor * (1.0 + max(0.0, acceleration) * fastTerm)
    }
}

public enum GestureTiming {
    /// There is no fixed time gate before pointer movement. The first
    /// contact starts controlling the cursor as soon as it moves physically
    /// beyond this small distance, so touch-to-motion latency is one frame.
    public static let pointerStartThresholdMM: Double = 0.90
    public static let pointerConfirmFrames: Int = 2
    public static let pointerDeadzoneMM: Double = 0.15
    public static let scrollStartThresholdMM: Double = 0.75
    public static let scrollConfirmFrames: Int = 2
    public static let pinchStartThresholdMM: Double = 1.50
    public static let pinchConfirmFrames: Int = 2
    public static let spaceSwipeStartThresholdMM: Double = 3.0
    public static let spaceSwipeConfirmFrames: Int = 2
    public static let spaceSwipeFullTravelMM: Double = 100.0
    public static let spaceSwipeCommitThresholdMM: Double = 35.0

    /// Latest delay between the first and second finger landing for a
    /// simultaneous two-finger tap.
    public static let simultaneousDownWindow: Double = 0.070

    public static let singleTapMaxDuration: Double = 0.280
    public static let twoFingerTapMaxDuration: Double = 0.300
    public static let twoFingerTapMaxReleaseGap: Double = 0.120
}

public struct PadTouch: Equatable {
    public var identifier: Int32
    public var state: Int32
    public var x: Double
    public var y: Double

    public init(identifier: Int32, state: Int32 = 4, x: Double, y: Double) {
        self.identifier = identifier
        self.state = state
        self.x = x
        self.y = y
    }
}
