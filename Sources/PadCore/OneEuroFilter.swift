import Foundation

/// A small scalar implementation of the One Euro filter.
///
/// Slow motions get stronger smoothing, while fast motions lower the cutoff
/// and stay responsive. Each axis owns its own instance.
public final class OneEuroFilter {
    private let minCutoff: Double
    private let beta: Double
    private let derivativeCutoff: Double

    private var previousFiltered: Double?
    private var previousRaw: Double?
    private var filteredDerivative: Double = 0

    public init(minCutoff: Double, beta: Double, derivativeCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.derivativeCutoff = derivativeCutoff
    }

    public func reset() {
        previousFiltered = nil
        previousRaw = nil
        filteredDerivative = 0
    }

    public func seed(_ value: Double) {
        previousFiltered = value
        previousRaw = value
        filteredDerivative = 0
    }

    public func filter(_ value: Double, deltaTime rawDeltaTime: Double) -> Double {
        let deltaTime = min(max(rawDeltaTime, 1.0 / 240.0), 0.1)
        guard let previousFiltered, let previousRaw else {
            seed(value)
            return value
        }

        let derivative = (value - previousRaw) / deltaTime
        let derivativeAlpha = Self.alpha(cutoff: derivativeCutoff, deltaTime: deltaTime)
        filteredDerivative += derivativeAlpha * (derivative - filteredDerivative)

        let cutoff = min(max(minCutoff + beta * abs(filteredDerivative), 0.01), 160.0)
        let alpha = Self.alpha(cutoff: cutoff, deltaTime: deltaTime)
        let filtered = previousFiltered + alpha * (value - previousFiltered)

        self.previousFiltered = filtered
        self.previousRaw = value
        return filtered
    }

    private static func alpha(cutoff: Double, deltaTime: Double) -> Double {
        let tau = 1.0 / (2.0 * Double.pi * cutoff)
        return 1.0 / (1.0 + tau / deltaTime)
    }
}
