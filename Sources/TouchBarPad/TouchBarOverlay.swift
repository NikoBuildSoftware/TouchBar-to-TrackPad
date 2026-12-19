import AppKit
import CTouchBarBridge

/// A deliberately inert full-width surface. It has no controls, no gesture
/// recognizers and swallows mouse events so touches cannot press anything
/// underneath. Raw contacts arrive separately through MultitouchSupport.
final class TouchSurfaceView: NSView {
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        // Pure black across the entire bar. The Touch Bar is OLED, so black
        // pixels are off and the bar appears completely unlit while it
        // continues to receive raw touches.
        NSColor.black.setFill()
        bounds.fill()
    }

    override func mouseDown(with event: NSEvent) {
        // Intentionally inert: the raw touch callback handles this contact.
    }

    override func mouseUp(with event: NSEvent) {
        // Intentionally inert.
    }

    override func mouseDragged(with event: NSEvent) {
        // Intentionally inert.
    }
}

/// Owns the system-modal NSTouchBar that temporarily replaces the normal bar.
final class TouchBarOverlay: NSObject, NSTouchBarDelegate {
    static let surfaceIdentifier = NSTouchBarItem.Identifier("local.touchbarpad.surface")

    private let touchBar = NSTouchBar()
    private let surfaceView = TouchSurfaceView(
        frame: NSRect(x: 0, y: 0, width: 1004, height: 30)
    )
    private(set) var isPresented = false

    override init() {
        super.init()
        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = [Self.surfaceIdentifier]
    }

    @discardableResult
    func present() -> Bool {
        guard tb_overlay_available() != 0 else { return false }
        tb_set_close_box_visible(0)
        tb_present_modal_bar(
            Unmanaged.passUnretained(touchBar).toOpaque(),
            1
        )
        isPresented = true
        return true
    }

    func dismiss() {
        guard isPresented else { return }
        tb_dismiss_modal_bar(Unmanaged.passUnretained(touchBar).toOpaque())
        // Put the shared DFR close-box preference back after the modal bar
        // goes away so normal system/app Touch Bar layouts are unchanged.
        tb_set_close_box_visible(1)
        isPresented = false
    }

    func touchBar(
        _ touchBar: NSTouchBar,
        makeItemForIdentifier identifier: NSTouchBarItem.Identifier
    ) -> NSTouchBarItem? {
        guard identifier == Self.surfaceIdentifier else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = surfaceView
        return item
    }
}
