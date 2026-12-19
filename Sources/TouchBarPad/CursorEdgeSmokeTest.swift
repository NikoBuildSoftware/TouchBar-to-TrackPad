import CoreGraphics
import ApplicationServices
import Foundation
import PadCore

/// Briefly pushes the real cursor against the right edge, reverses by 40
/// points, and restores the original position. Used by `--cursor-edge-test`.
enum CursorEdgeSmokeTest {
    static func run() -> Int32 {
        guard CGPreflightPostEventAccess() || AXIsProcessTrusted() else {
            print("cursor-edge-test: missing event-posting permission")
            return 2
        }
        guard let original = CGEvent(source: nil)?.location else {
            print("cursor-edge-test: could not read cursor")
            return 3
        }

        let bounds = PointerBounds.activeDisplays()
        let sink = CGEventSink()

        sink.movePointer(dx: bounds.rect.width * 2 + 500, dy: 0)
        usleep(100_000)
        let rawAtEdge = CGEvent(source: nil)?.location ?? .zero
        let edge = bounds.clamped(rawAtEdge)

        sink.movePointer(dx: -40, dy: 0)
        usleep(100_000)
        let rawAfterReverse = CGEvent(source: nil)?.location ?? .zero
        let reversed = bounds.clamped(rawAfterReverse)

        let expectedRight = bounds.rect.maxX - 0.5
        let expectedAfterReverse = expectedRight - 40
        let reachedEdge = abs(edge.x - expectedRight) < 1.0
        let reversedImmediately = abs(reversed.x - expectedAfterReverse) < 1.5

        CGWarpMouseCursorPosition(original)
        usleep(50_000)
        let restored = bounds.clamped(CGEvent(source: nil)?.location ?? .zero)
        let restoredOK = hypot(restored.x - original.x, restored.y - original.y) < 2.0

        print(String(
            format: "cursor-edge-test: rawEdgeX=%.1f edgeX=%.1f reversedX=%.1f expectedX=%.1f restored=%@",
            rawAtEdge.x,
            edge.x,
            reversed.x,
            expectedAfterReverse,
            restoredOK ? "yes" : "no"
        ))
        return reachedEdge && reversedImmediately && restoredOK ? 0 : 1
    }
}
