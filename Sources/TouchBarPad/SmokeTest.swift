import AppKit
import ApplicationServices
import CTouchBarBridge
import Foundation

/// Temporary, self-restoring overlay smoke test used from the command line.
final class OverlaySmokeTest: NSObject {
    private let overlay = TouchBarOverlay()
    private let duration: TimeInterval
    private var timer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private var finished = false

    init(duration: TimeInterval) {
        self.duration = duration
        super.init()
    }

    func start() {
        guard tb_overlay_available() != 0 else {
            print("overlay-api-unavailable")
            fflush(stdout)
            exit(2)
        }
        guard overlay.present() else {
            print("overlay-present-failed")
            fflush(stdout)
            exit(3)
        }
        print("overlay-presented seconds=\(duration)")
        fflush(stdout)

        for signalNumber in [SIGINT, SIGTERM, SIGHUP] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { [weak self] in
                self?.finish(code: 0)
            }
            source.resume()
            signalSources.append(source)
        }

        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
            self?.finish(code: 0)
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func finish(code: Int32) {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
        overlay.dismiss()
        print("overlay-dismissed")
        fflush(stdout)
        NSApp.terminate(nil)
    }
}

/// Exercises the real controller (permission check, raw reader, overlay and
/// cleanup) for a fixed number of seconds, then restores the system bar.
final class IntegrationSmokeTest: NSObject, TouchpadControllerDelegate {
    private let controller = TouchpadController()
    private let duration: TimeInterval
    private let cycle: Bool
    private var timer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private var finished = false

    init(duration: TimeInterval, cycle: Bool = false) {
        self.duration = duration
        self.cycle = cycle
        super.init()
    }

    func start() {
        controller.delegate = self
        let hotkeyOK = GlobalHotKey.shared.install { [weak self] in
            self?.controller.toggle()
        }
        log("permission postEvent=\(CGPreflightPostEventAccess()) ax=\(AXIsProcessTrusted()) hotkey=\(hotkeyOK)")
        controller.enable()
        log("state=\(controller.statusTitle)")

        for signalNumber in [SIGINT, SIGTERM, SIGHUP] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { [weak self] in
                self?.finish()
            }
            source.resume()
            signalSources.append(source)
        }

        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
            self?.finish()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        if cycle {
            let disableTimer = Timer(timeInterval: duration * 0.30, repeats: false) { [weak self] _ in
                self?.log("cycle -> disable")
                self?.controller.toggle()
            }
            let enableTimer = Timer(timeInterval: duration * 0.58, repeats: false) { [weak self] _ in
                self?.log("cycle -> enable")
                self?.controller.toggle()
            }
            RunLoop.main.add(disableTimer, forMode: .common)
            RunLoop.main.add(enableTimer, forMode: .common)
        }
    }

    func touchpadControllerStateDidChange(_ controller: TouchpadController) {
        log("state -> \(controller.statusTitle)")
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
        log("diagnostics: \(controller.diagnosticsText)")
        controller.shutdown()
        log("shutdown-complete")
        NSApp.terminate(nil)
    }

    private func log(_ message: String) {
        print(message)
        fflush(stdout)
    }
}
