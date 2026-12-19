import AppKit

enum MenuBarIcon {
    static func image(active: Bool) -> NSImage {
        let name = active ? "MenuBarIconActive" : "MenuBarIconIdle"
        if let image = NSImage(named: NSImage.Name(name)) {
            image.isTemplate = true
            return image
        }
        if let fallback = NSImage(
            systemSymbolName: "computermouse",
            accessibilityDescription: "TouchBarPad"
        ) {
            fallback.isTemplate = true
            return fallback
        }
        return NSImage(size: NSSize(width: 18, height: 18))
    }
}
