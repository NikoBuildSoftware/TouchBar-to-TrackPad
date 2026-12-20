import AppKit
import Foundation
import PadCore

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private enum SettingKey: String, CaseIterable {
        case horizontalSpeed
        case verticalSpeed
        case scrollSpeed
        case acceleration
        case tapSlopMM

        var title: String {
            switch self {
            case .horizontalSpeed: return "横向速度"
            case .verticalSpeed: return "纵向速度"
            case .scrollSpeed: return "滚轮速度"
            case .acceleration: return "指针加速"
            case .tapSlopMM: return "轻点容差"
            }
        }

        var range: ClosedRange<Double> {
            switch self {
            case .horizontalSpeed: return PadSettings.horizontalSpeedRange
            case .verticalSpeed: return PadSettings.verticalSpeedRange
            case .scrollSpeed: return PadSettings.scrollSpeedRange
            case .acceleration: return PadSettings.accelerationRange
            case .tapSlopMM: return PadSettings.tapSlopRange
            }
        }

        func formatted(_ value: Double) -> String {
            switch self {
            case .horizontalSpeed: return String(format: "%.0f 点/毫米", value)
            case .verticalSpeed: return String(format: "%.0f 点/毫米", value)
            case .scrollSpeed: return String(format: "%.0f 点/毫米", value)
            case .acceleration: return String(format: "%.2f", value)
            case .tapSlopMM: return String(format: "%.1f mm", value)
            }
        }
    }

    private let store = SettingsStore.shared
    private let window: NSWindow
    private weak var padController: TouchpadController?
    private var sliders: [SettingKey: NSSlider] = [:]
    private var valueLabels: [SettingKey: NSTextField] = [:]
    private var naturalVerticalCheckbox: NSButton!
    private var naturalScrollingCheckbox: NSButton!
    private var diagnosticsLabel: NSTextField!
    private var toggleButton: NSButton!
    private var refreshTimer: Timer?
    private var hasCentered = false

    override init() {
        let rect = NSRect(x: 0, y: 0, width: 520, height: 520)
        self.window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = "TouchBar 触控板 · 设置"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        buildContent()
    }

    func show(controller: TouchpadController) {
        padController = controller
        refreshFromSettings()
        refreshLiveState()
        if !hasCentered {
            window.center()
            hasCentered = true
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        startRefreshTimer()
    }

    /// Renders the settings content without ordering a window on screen.
    /// Used by the command-line UI smoke test and layout checks.
    @discardableResult
    func renderPreview(to url: URL, controller: TouchpadController) -> Bool {
        padController = controller
        refreshFromSettings()
        refreshLiveState()
        // cacheDisplay does not paint the window backdrop. Render test
        // snapshots in the light appearance so dark-mode label text does not
        // disappear against the transparent cache background.
        let previousAppearance = window.appearance
        window.appearance = NSAppearance(named: .aqua)
        window.displayIfNeeded()
        defer { window.appearance = previousAppearance }
        guard let view = window.contentView else { return false }
        view.layoutSubtreeIfNeeded()
        guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return false
        }
        view.cacheDisplay(in: view.bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            return false
        }
        do {
            try data.write(to: url)
            return true
        } catch {
            return false
        }
    }

    func closeForPreview() {
        window.close()
    }

    private func buildContent() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 520))
        window.contentView = root

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 18)
        ])

        let titleLabel = NSTextField(labelWithString: "手感调节")
        titleLabel.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
        stack.addArrangedSubview(titleLabel)

        let subtitle = NSTextField(
            wrappingLabelWithString: "拖动滑杆立即生效。所有变化只影响 Touch Bar 触控板，不改动系统触控板设置。"
        )
        subtitle.font = NSFont.systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.preferredMaxLayoutWidth = 472
        stack.addArrangedSubview(subtitle)

        for key in SettingKey.allCases {
            addSliderRow(for: key, to: stack)
        }

        naturalVerticalCheckbox = NSButton(
            checkboxWithTitle: "纵向自然方向：上滑 = 光标上移",
            target: self,
            action: #selector(naturalVerticalChanged(_:))
        )
        stack.addArrangedSubview(naturalVerticalCheckbox)

        naturalScrollingCheckbox = NSButton(
            checkboxWithTitle: "滚轮自然方向（上滑页面向下；右滑页面向右）",
            target: self,
            action: #selector(naturalScrollingChanged(_:))
        )
        stack.addArrangedSubview(naturalScrollingCheckbox)

        let touchHint = NSTextField(
            wrappingLabelWithString: "触摸屏式精度优化：横向默认 16、纵向默认 20 点/毫米，两轴统一加速 0.40。慢速移动（低于 35 mm/s）时指针增益从 60% 逐步升到 100%，小幅修正更稳；超过 35 mm/s 后才叠加高速加速。防误触门槛为连续两帧同向累计约 0.9 mm，0.15 mm 死区吸收手指抖动；快速滑动第二帧立即补齐，之后同向加速每帧直接输出。指针不做位置滤波，停手或松手立即停止。"
        )
        touchHint.font = NSFont.systemFont(ofSize: 11)
        touchHint.textColor = .secondaryLabelColor
        touchHint.preferredMaxLayoutWidth = 472
        stack.addArrangedSubview(touchHint)

        let gestureHint = NSTextField(
            wrappingLabelWithString: "手势：单指轻点 = 左键单击；两指在 70 ms 内同时落下并轻点 = 右键；双指上下 = 垂直滚轮，双指左右 = 水平滚轮；双指分开/捏合 = 放大/缩小；三指左右滑动 = 跟随手指拖动切换屏幕空间（左滑到右边，右滑到左边；滑得够远松手完成，否则回弹）。垂直滚轮快速拨动后松手有惯性；水平滚轮无惯性。"
        )
        gestureHint.font = NSFont.systemFont(ofSize: 11)
        gestureHint.textColor = .secondaryLabelColor
        gestureHint.preferredMaxLayoutWidth = 472
        stack.addArrangedSubview(gestureHint)

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(separator)
        separator.widthAnchor.constraint(equalToConstant: 472).isActive = true

        let diagnosticsTitle = NSTextField(labelWithString: "运行状态")
        diagnosticsTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        stack.addArrangedSubview(diagnosticsTitle)

        diagnosticsLabel = NSTextField(wrappingLabelWithString: "")
        diagnosticsLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        diagnosticsLabel.textColor = .secondaryLabelColor
        diagnosticsLabel.preferredMaxLayoutWidth = 472
        stack.addArrangedSubview(diagnosticsLabel)

        let permissionRow = NSStackView()
        permissionRow.orientation = .horizontal
        permissionRow.alignment = .centerY
        permissionRow.spacing = 8
        let permissionButton = makeButton(
            title: "打开辅助功能设置…",
            action: #selector(openAccessibilitySettings)
        )
        let retryButton = makeButton(
            title: "检查权限并接管",
            action: #selector(checkPermissionAndEnable)
        )
        permissionRow.addArrangedSubview(permissionButton)
        permissionRow.addArrangedSubview(retryButton)
        stack.addArrangedSubview(permissionRow)

        let buttonsRow = NSStackView()
        buttonsRow.orientation = .horizontal
        buttonsRow.alignment = .centerY
        buttonsRow.spacing = 8

        toggleButton = makeButton(title: "启用触控板模式", action: #selector(togglePad))
        let resetButton = makeButton(title: "恢复默认", action: #selector(resetDefaults))
        let doneButton = makeButton(title: "完成", action: #selector(closeWindow))
        doneButton.keyEquivalent = "\r"
        buttonsRow.addArrangedSubview(toggleButton)
        buttonsRow.addArrangedSubview(resetButton)
        buttonsRow.addArrangedSubview(doneButton)
        stack.addArrangedSubview(buttonsRow)

        root.layoutSubtreeIfNeeded()
        let fittingHeight = ceil(stack.fittingSize.height) + 36
        window.setContentSize(NSSize(width: 520, height: max(420, fittingHeight)))
    }

    private func addSliderRow(for key: SettingKey, to stack: NSStackView) {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10

        let label = NSTextField(labelWithString: key.title)
        label.font = NSFont.systemFont(ofSize: 13)
        label.widthAnchor.constraint(equalToConstant: 112).isActive = true

        let current = store.snapshot()
        let initialValue: Double
        switch key {
        case .horizontalSpeed: initialValue = current.horizontalSpeed
        case .verticalSpeed: initialValue = current.verticalSpeed
        case .scrollSpeed: initialValue = current.scrollSpeed
        case .acceleration: initialValue = current.acceleration
        case .tapSlopMM: initialValue = current.tapSlopMM
        }
        let slider = NSSlider(
            value: initialValue,
            minValue: key.range.lowerBound,
            maxValue: key.range.upperBound,
            target: self,
            action: #selector(sliderChanged(_:))
        )
        slider.isContinuous = true
        slider.controlSize = .regular
        slider.identifier = NSUserInterfaceItemIdentifier(key.rawValue)
        slider.widthAnchor.constraint(equalToConstant: 234).isActive = true
        sliders[key] = slider

        let valueLabel = NSTextField(labelWithString: "")
        valueLabel.alignment = .right
        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.widthAnchor.constraint(equalToConstant: 96).isActive = true
        valueLabels[key] = valueLabel

        row.addArrangedSubview(label)
        row.addArrangedSubview(slider)
        row.addArrangedSubview(valueLabel)
        stack.addArrangedSubview(row)
    }

    private func makeButton(title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .regular
        return button
    }

    // MARK: - Refresh

    private func refreshFromSettings() {
        let settings = store.snapshot()
        sliders[.horizontalSpeed]?.doubleValue = settings.horizontalSpeed
        sliders[.verticalSpeed]?.doubleValue = settings.verticalSpeed
        sliders[.scrollSpeed]?.doubleValue = settings.scrollSpeed
        sliders[.acceleration]?.doubleValue = settings.acceleration
        sliders[.tapSlopMM]?.doubleValue = settings.tapSlopMM
        naturalVerticalCheckbox.state = settings.naturalVertical ? .on : .off
        naturalScrollingCheckbox.state = settings.naturalScrolling ? .on : .off
        refreshValueLabels()
    }

    private func refreshValueLabels() {
        for key in SettingKey.allCases {
            guard let value = sliders[key]?.doubleValue else { continue }
            valueLabels[key]?.stringValue = key.formatted(value)
        }
    }

    private func refreshLiveState() {
        guard let padController else { return }
        diagnosticsLabel.stringValue = "状态：\(padController.statusTitle)\n\(padController.diagnosticsText)"
        if padController.isActive || padController.isAwaitingPermission {
            toggleButton.title = "关闭触控板"
        } else {
            toggleButton.title = "开启触控板"
        }
    }

    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.refreshLiveState()
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    // MARK: - Actions

    @objc private func sliderChanged(_ sender: NSSlider) {
        guard
            let identifier = sender.identifier?.rawValue,
            let key = SettingKey(rawValue: identifier)
        else { return }

        let value = sender.doubleValue
        store.update { settings in
            switch key {
            case .horizontalSpeed:
                settings.horizontalSpeed = value
            case .verticalSpeed:
                settings.verticalSpeed = value
            case .scrollSpeed:
                settings.scrollSpeed = value
            case .acceleration:
                settings.acceleration = value
            case .tapSlopMM:
                settings.tapSlopMM = value
            }
        }
        refreshValueLabels()
    }

    @objc private func naturalVerticalChanged(_ sender: NSButton) {
        let isOn = sender.state == .on
        store.update { settings in
            settings.naturalVertical = isOn
        }
    }

    @objc private func naturalScrollingChanged(_ sender: NSButton) {
        let isOn = sender.state == .on
        store.update { settings in
            settings.naturalScrolling = isOn
        }
    }

    @objc private func resetDefaults() {
        store.resetToDefaults()
        refreshFromSettings()
    }

    @objc private func togglePad() {
        padController?.toggle()
        refreshLiveState()
    }

    @objc private func openAccessibilitySettings() {
        padController?.openAccessibilitySettings()
    }

    @objc private func checkPermissionAndEnable() {
        padController?.retryPermissionOrEnable()
        refreshLiveState()
    }

    @objc private func closeWindow() {
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        NSApp.deactivate()
    }
}
