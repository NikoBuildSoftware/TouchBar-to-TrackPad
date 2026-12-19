import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, TouchpadControllerDelegate {
    private let controller = TouchpadController()
    private let settingsWindowController = SettingsWindowController()
    private var statusItem: NSStatusItem!
    private var toggleItem: NSMenuItem!
    private var signalSources: [DispatchSourceSignal] = []
    private var didShutdown = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.delegate = self
        setupStatusItem()
        updateStatusItem()

        _ = GlobalHotKey.shared.install { [weak self] in
            self?.controller.toggle()
        }
        installSignalHandlers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleanup()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Status menu

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.toolTip = "TouchBar 触控板"
        item.button?.imagePosition = .imageOnly

        let menu = NSMenu()
        menu.delegate = self

        toggleItem = NSMenuItem(
            title: "开启触控板",
            action: #selector(togglePad),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let settingsItem = NSMenuItem(
            title: "灵敏度设置…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出",
            action: #selector(quitApplication),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        toggleItem.title = controller.toggleMenuTitle
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        button.title = ""
        button.image = MenuBarIcon.image(active: controller.isActive)
        button.imagePosition = .imageOnly
        button.toolTip = "TouchBar 触控板：\(controller.statusTitle)（⌥⌘T）"
    }

    // MARK: - Controller delegate

    func touchpadControllerStateDidChange(_ controller: TouchpadController) {
        updateStatusItem()
    }

    // MARK: - Menu actions

    @objc private func togglePad() {
        controller.toggle()
    }

    @objc private func openSettings() {
        settingsWindowController.show(controller: controller)
    }

    @objc private func quitApplication() {
        NSApp.terminate(nil)
    }

    // MARK: - Cleanup

    private func installSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT, SIGHUP] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { [weak self] in
                self?.cleanup()
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func cleanup() {
        guard !didShutdown else { return }
        didShutdown = true
        controller.shutdown()
    }
}
