import AppKit
import ApplicationServices
import CoreGraphics
import CTouchBarBridge
import Foundation
import PadCore

protocol TouchpadControllerDelegate: AnyObject {
    func touchpadControllerStateDidChange(_ controller: TouchpadController)
}

/// Coordinates permissions, raw Touch Bar input, the overlay and lifecycle.
/// Every public method is called on the main thread.
final class TouchpadController: NSObject {
    enum State: Equatable {
        case disabled
        case awaitingPermission
        case active
        case failed(String)
    }

    weak var delegate: TouchpadControllerDelegate?

    private(set) var state: State = .disabled {
        didSet {
            if oldValue != state {
                delegate?.touchpadControllerStateDidChange(self)
            }
        }
    }

    private let overlay = TouchBarOverlay()
    private let engine: GestureEngine
    private let rawCallback: TBTouchCallback
    private let settingsStore = SettingsStore.shared
    private var permissionTimer: Timer?
    private var resumeWorkItem: DispatchWorkItem?
    private var isSuspendedBySystem = false

    override init() {
        let sink = CGEventSink()
        self.engine = GestureEngine(
            sink: sink,
            settingsProvider: { SettingsStore.shared.snapshot() }
        )
        self.rawCallback = { context, touches, count, timestamp, _ in
            guard let context else { return }
            let engine = Unmanaged<GestureEngine>
                .fromOpaque(context)
                .takeUnretainedValue()

            var samples: [PadTouch] = []
            if let touches, count > 0 {
                samples.reserveCapacity(Int(count))
                for index in 0..<Int(count) {
                    let touch = touches[index]
                    samples.append(
                        PadTouch(
                            identifier: touch.identifier,
                            state: touch.state,
                            x: Double(touch.x),
                            y: Double(touch.y)
                        )
                    )
                }
            }
            engine.handle(touches: samples, timestamp: timestamp)
        }
        super.init()
        _ = settingsStore.snapshot()
        installObservers()
    }

    deinit {
        removeObservers()
        permissionTimer?.invalidate()
    }

    var isActive: Bool {
        if case .active = state { return true }
        return false
    }

    var isAwaitingPermission: Bool {
        state == .awaitingPermission
    }

    var statusTitle: String {
        switch state {
        case .disabled:
            return "已关闭"
        case .awaitingPermission:
            return "等待辅助功能授权"
        case .active:
            return isSuspendedBySystem ? "已启用（系统锁屏或睡眠期间暂时收起）" : "已启用"
        case .failed(let message):
            return "启动失败：\(message)"
        }
    }

    var toggleMenuTitle: String {
        switch state {
        case .active, .awaitingPermission:
            return "关闭触控板"
        case .disabled, .failed:
            return "开启触控板"
        }
    }

    var diagnosticsText: String {
        let d = engine.diagnosticsSnapshot()
        if d.frameCount == 0 {
            if isActive && !isSuspendedBySystem {
                return "已就绪，尚未收到触点帧。请轻触 Touch Bar 测试。"
            }
            return "尚未收到触点帧。"
        }
        let x = String(format: "%.3f", d.lastX)
        let y = String(format: "%.3f", d.lastY)
        return "帧 \(d.frameCount)  ·  触点 \(d.contactCount)  ·  x \(x)  y \(y)  ·  最近动作：\(d.lastAction)"
    }

    // MARK: - User actions

    func toggle() {
        switch state {
        case .active, .awaitingPermission:
            disable()
        case .disabled, .failed:
            enable()
        }
    }

    func enable() {
        guard state != .active else { return }
        guard hasPostEventPermission() else {
            state = .awaitingPermission
            requestSystemPermissionPrompt()
            startPermissionPolling()
            return
        }
        activateNow()
    }

    func disable() {
        stopPermissionPolling()
        resumeWorkItem?.cancel()
        resumeWorkItem = nil
        isSuspendedBySystem = false
        tearDownActiveResources()
        state = .disabled
    }

    func reassertTouchBar() {
        guard isActive else {
            enable()
            return
        }
        isSuspendedBySystem = false
        tearDownActiveResources()
        startActiveResources()
    }

    func retryPermissionOrEnable() {
        if hasPostEventPermission() {
            activateNow()
            return
        }
        if isActive {
            tearDownActiveResources()
        }
        state = .awaitingPermission
        requestSystemPermissionPrompt()
        startPermissionPolling()
    }

    func openAccessibilitySettings() {
        if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Called by AppDelegate on termination and by signal handlers.
    func shutdown() {
        stopPermissionPolling()
        resumeWorkItem?.cancel()
        resumeWorkItem = nil
        isSuspendedBySystem = false
        tearDownActiveResources()
        removeObservers()
    }

    // MARK: - Activation

    private func activateNow() {
        stopPermissionPolling()
        guard hasPostEventPermission() else {
            state = .awaitingPermission
            return
        }
        guard tb_overlay_available() != 0 else {
            state = .failed("当前系统缺少系统模态 Touch Bar 接口")
            return
        }

        tearDownActiveResources()
        if let error = startActiveResources() {
            state = .failed(error)
        } else {
            state = .active
        }
    }

    /// Returns nil on success or a user-facing error message.
    @discardableResult
    private func startActiveResources() -> String? {
        engine.setEnabled(true)
        if let error = startRawReader() {
            engine.setEnabled(false)
            return error
        }
        guard overlay.present() else {
            tb_touch_reader_stop()
            engine.setEnabled(false)
            return "全宽 Touch Bar 覆盖层启动失败"
        }
        NSApp.deactivate()
        return nil
    }

    private func tearDownActiveResources() {
        overlay.dismiss()
        if tb_touch_reader_is_running() != 0 {
            tb_touch_reader_stop()
        }
        engine.setEnabled(false)
        engine.cancelGesture()
    }

    private func startRawReader() -> String? {
        var errorBuffer = [CChar](repeating: 0, count: 256)
        let context = Unmanaged.passUnretained(engine).toOpaque()
        let result = errorBuffer.withUnsafeMutableBufferPointer { buffer in
            tb_touch_reader_start(
                rawCallback,
                context,
                buffer.baseAddress,
                buffer.count
            )
        }
        guard result != 0 else { return nil }
        let rawMessage = String(cString: errorBuffer)
        switch result {
        case -1:
            return "触摸回调无效"
        case -2, -3:
            return "系统多点触控驱动接口不可用"
        case -4:
            return "系统未返回多点触控设备"
        case -5:
            return "未找到 Touch Bar 触摸设备"
        case -6:
            return "Touch Bar 触摸读取启动失败"
        default:
            return rawMessage.isEmpty ? "Touch Bar 触摸读取启动失败（\(result)）" : rawMessage
        }
    }

    // MARK: - Permission

    private func hasPostEventPermission() -> Bool {
        CGPreflightPostEventAccess() || AXIsProcessTrusted()
    }

    private func requestSystemPermissionPrompt() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    private func startPermissionPolling() {
        stopPermissionPolling()
        let timer = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in
            guard let self, self.state == .awaitingPermission else { return }
            if self.hasPostEventPermission() {
                self.activateNow()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    private func stopPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = nil
    }

    // MARK: - Sleep, lock and wake

    private func installObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(
            self,
            selector: #selector(handleWillSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(handleDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(handleDidWake),
            name: NSWorkspace.screensDidWakeNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(handleSessionResigned),
            name: NSWorkspace.sessionDidResignActiveNotification,
            object: nil
        )
        workspaceCenter.addObserver(
            self,
            selector: #selector(handleSessionBecameActive),
            name: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil
        )

        let distributedCenter = DistributedNotificationCenter.default()
        distributedCenter.addObserver(
            self,
            selector: #selector(handleScreenLocked),
            name: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil
        )
        distributedCenter.addObserver(
            self,
            selector: #selector(handleScreenUnlocked),
            name: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil
        )

    }

    private func removeObservers() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleWillSleep() {
        DispatchQueue.main.async { [weak self] in
            self?.suspendForSystem()
        }
    }

    @objc private func handleDidWake() {
        DispatchQueue.main.async { [weak self] in
            self?.handleWake()
        }
    }

    @objc private func handleSessionResigned() {
        DispatchQueue.main.async { [weak self] in
            self?.suspendForSystem()
        }
    }

    @objc private func handleSessionBecameActive() {
        DispatchQueue.main.async { [weak self] in
            self?.scheduleResume(after: 0.45)
        }
    }

    @objc private func handleScreenLocked() {
        DispatchQueue.main.async { [weak self] in
            self?.suspendForSystem()
        }
    }

    @objc private func handleScreenUnlocked() {
        DispatchQueue.main.async { [weak self] in
            self?.scheduleResume(after: 0.45)
        }
    }

    private func suspendForSystem() {
        guard isActive else { return }
        guard !isSuspendedBySystem else { return }
        isSuspendedBySystem = true
        tearDownActiveResources()
        delegate?.touchpadControllerStateDidChange(self)
    }

    private func handleWake() {
        guard isActive else { return }
        // Wake can happen while the lock screen is still up. Restore the
        // system bar first, then re-present only after an unlocked session.
        if !isSuspendedBySystem {
            tearDownActiveResources()
            isSuspendedBySystem = true
            delegate?.touchpadControllerStateDidChange(self)
        }
        scheduleResume(after: 0.85)
    }

    private func scheduleResume(after delay: TimeInterval) {
        guard isActive, isSuspendedBySystem else { return }
        resumeWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.resumeAfterSystemIfPossible()
        }
        resumeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func resumeAfterSystemIfPossible() {
        guard isActive, isSuspendedBySystem else { return }
        if isScreenLocked {
            return
        }
        isSuspendedBySystem = false
        tearDownActiveResources()
        if let error = startActiveResources() {
            state = .failed("唤醒后重新接管失败：\(error)")
            return
        }
        delegate?.touchpadControllerStateDidChange(self)
    }

    private var isScreenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        if let locked = session["CGSSessionScreenIsLocked"] as? Bool, locked {
            return true
        }
        return false
    }
}
