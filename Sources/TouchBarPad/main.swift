import AppKit
import CTouchBarBridge
import Foundation

func printDeviceInfo() {
    tb_print_multitouch_devices()

    var familyID: Int32 = -1
    var rows: Int32 = 0
    var columns: Int32 = 0
    var surfaceWidth: Int32 = 0
    var surfaceHeight: Int32 = 0
    let found = tb_touchbar_info(
        &familyID,
        &rows,
        &columns,
        &surfaceWidth,
        &surfaceHeight
    )
    if found == 0 {
        print("selected Touch Bar: family=\(familyID) rows=\(rows) cols=\(columns) surface=\(surfaceWidth)x\(surfaceHeight)")
    } else {
        print("selected Touch Bar: not found")
    }
    print("overlay API available: \(tb_overlay_available() != 0)")
    print("close-box API available: \(tb_close_box_available() != 0)")
}

let arguments = CommandLine.arguments

if arguments.contains("--device-info") {
    printDeviceInfo()
    exit(0)
}

if arguments.contains("--help") || arguments.contains("-h") {
    print(
        """
        TouchBarPad
          (无参数)                 启动菜单栏 App
          --device-info            打印多点触控设备和私有 API 探测结果
          --overlay-test [秒数]    展示空白 Touch Bar 覆盖层，到时自动恢复（默认 3 秒）
          --integration-test [秒数] 走完整控制器流程并在到时自动恢复（默认 4 秒）
          --cycle-test [秒数]      完整流程中自动停用再启用一次（默认 5 秒）
          --settings-preview PATH  短暂显示设置窗口，保存 PNG 后自动关闭
          --probe [秒数]           不接管 Touch Bar，仅打印原始触点帧（默认 5 秒）
          --cursor-edge-test       验证光标到屏幕边缘后反向移动会立即返回

        菜单栏 App 的全局快捷键：⌥⌘T 启用 / 停用。
        """
    )
    exit(0)
}

if arguments.contains("--overlay-test") {
    let seconds: Double
    if let index = arguments.firstIndex(of: "--overlay-test"),
       arguments.indices.contains(index + 1),
       let value = Double(arguments[index + 1]),
       value > 0 {
        seconds = min(value, 30)
    } else {
        seconds = 3
    }
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let smokeTest = OverlaySmokeTest(duration: seconds)
    smokeTest.start()
    application.run()
    exit(0)
}

if arguments.contains("--settings-preview") {
    let previewURL: URL
    if let index = arguments.firstIndex(of: "--settings-preview"),
       arguments.indices.contains(index + 1) {
        previewURL = URL(fileURLWithPath: arguments[index + 1])
    } else {
        previewURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("touchbarpad-settings.png")
    }
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let controller = TouchpadController()
    let settings = SettingsWindowController()
    settings.show(controller: controller)
    let timer = Timer(timeInterval: 0.8, repeats: false) { _ in
        let rendered = settings.renderPreview(to: previewURL, controller: controller)
        print(rendered ? "settings-preview: \(previewURL.path)" : "settings-preview-failed")
        fflush(stdout)
        settings.closeForPreview()
        NSApp.terminate(nil)
    }
    RunLoop.main.add(timer, forMode: .common)
    application.run()
    exit(0)
}

if arguments.contains("--integration-test") {
    let seconds: Double
    if let index = arguments.firstIndex(of: "--integration-test"),
       arguments.indices.contains(index + 1),
       let value = Double(arguments[index + 1]),
       value > 0 {
        seconds = min(value, 30)
    } else {
        seconds = 4
    }
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let smokeTest = IntegrationSmokeTest(duration: seconds)
    smokeTest.start()
    application.run()
    exit(0)
}

if arguments.contains("--cycle-test") {
    let seconds: Double
    if let index = arguments.firstIndex(of: "--cycle-test"),
       arguments.indices.contains(index + 1),
       let value = Double(arguments[index + 1]),
       value > 0 {
        seconds = min(value, 30)
    } else {
        seconds = 5
    }
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let smokeTest = IntegrationSmokeTest(duration: seconds, cycle: true)
    smokeTest.start()
    application.run()
    exit(0)
}

if arguments.contains("--probe") {
    let seconds: Double
    if let index = arguments.firstIndex(of: "--probe"),
       arguments.indices.contains(index + 1),
       let value = Double(arguments[index + 1]),
       value > 0 {
        seconds = min(value, 60)
    } else {
        seconds = 5
    }
    let probe = DiagnosticProbe(duration: seconds)
    exit(probe.run())
}

if arguments.contains("--cursor-edge-test") {
    exit(CursorEdgeSmokeTest.run())
}

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.accessory)
application.run()
