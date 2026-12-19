import CTouchBarBridge
import Foundation

/// Prints raw Touch Bar frames without taking over the bar. Useful for
/// checking whether macOS delivers contacts and which axis direction is used.
final class DiagnosticProbe {
    private let duration: TimeInterval
    private var frameCount = 0
    private var nonzeroFrames = 0
    private var printedFrames = 0
    private var sawZero = false

    init(duration: TimeInterval) {
        self.duration = duration
    }

    func run() -> Int32 {
        let callback: TBTouchCallback = { context, touches, count, timestamp, frame in
            guard let context else { return }
            let probe = Unmanaged<DiagnosticProbe>
                .fromOpaque(context)
                .takeUnretainedValue()
            probe.receive(
                touches: touches,
                count: count,
                timestamp: timestamp,
                frame: frame
            )
        }

        var errorBuffer = [CChar](repeating: 0, count: 256)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let result = errorBuffer.withUnsafeMutableBufferPointer { buffer in
            tb_touch_reader_start(callback, context, buffer.baseAddress, buffer.count)
        }
        guard result == 0 else {
            let message = String(cString: errorBuffer)
            fputs("probe start failed (\(result)): \(message)\n", stderr)
            return 1
        }

        print("probe started: \(duration)s. Touch the Touch Bar to print raw frames.")
        fflush(stdout)
        RunLoop.main.run(until: Date().addingTimeInterval(duration))
        tb_touch_reader_stop()
        print("probe stopped: frames=\(frameCount) nonzero=\(nonzeroFrames) zero=\(sawZero)")
        fflush(stdout)
        return 0
    }

    private func receive(
        touches: UnsafePointer<TBTouch>?,
        count: Int32,
        timestamp: Double,
        frame: Int32
    ) {
        frameCount += 1
        if count == 0 {
            sawZero = true
            return
        }
        nonzeroFrames += 1
        guard printedFrames < 240, let touches else { return }
        printedFrames += 1
        var parts: [String] = []
        for index in 0..<Int(count) {
            let touch = touches[index]
            parts.append(
                String(
                    format: "id=%d state=%d x=%.4f y=%.4f",
                    touch.identifier,
                    touch.state,
                    touch.x,
                    touch.y
                )
            )
        }
        print(String(format: "frame=%d t=%.4f n=%d ", frame, timestamp, count) + parts.joined(separator: " | "))
        fflush(stdout)
    }
}
