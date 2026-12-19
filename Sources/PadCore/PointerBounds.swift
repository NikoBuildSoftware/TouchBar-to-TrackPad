import CoreGraphics

/// Desktop bounds used to keep synthetic pointer positions on screen.
/// Clamping every destination prevents off-screen overshoot from accumulating
/// while the finger keeps moving past an edge.
public struct PointerBounds: Equatable {
    public let rect: CGRect

    public init(rects: [CGRect]) {
        let valid = rects.filter { $0.width > 1 && $0.height > 1 }
        if let first = valid.first {
            rect = valid.dropFirst().reduce(first) { $0.union($1) }
        } else {
            let fallback = CGDisplayBounds(CGMainDisplayID())
            rect = fallback.width > 1 && fallback.height > 1
                ? fallback
                : CGRect(x: 0, y: 0, width: 1440, height: 900)
        }
    }

    public static func activeDisplays() -> PointerBounds {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            return PointerBounds(rects: [CGDisplayBounds(CGMainDisplayID())])
        }
        var identifiers = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &identifiers, &count) == .success else {
            return PointerBounds(rects: [CGDisplayBounds(CGMainDisplayID())])
        }
        let rects = identifiers.prefix(Int(count)).map { CGDisplayBounds($0) }
        return PointerBounds(rects: rects)
    }

    public func clamped(_ point: CGPoint) -> CGPoint {
        let inset: CGFloat = 0.5
        let minimumX = rect.minX + inset
        let maximumX = max(minimumX, rect.maxX - inset)
        let minimumY = rect.minY + inset
        let maximumY = max(minimumY, rect.maxY - inset)
        return CGPoint(
            x: min(max(point.x, minimumX), maximumX),
            y: min(max(point.y, minimumY), maximumY)
        )
    }
}
