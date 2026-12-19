import Foundation

public extension Notification.Name {
    static let padSettingsDidChange = Notification.Name("TouchBarPad.settingsDidChange")
}

/// Thread-safe settings cache. The touch callback reads a snapshot on every
/// frame, while the settings window mutates values on the main thread.
public final class SettingsStore {
    public static let shared = SettingsStore()

    private enum Key {
        static let horizontalSpeed = "horizontalSpeed"
        static let verticalSpeed = "verticalSpeed"
        static let scrollSpeed = "scrollSpeed"
        static let horizontalAcceleration = "horizontalAcceleration"
        static let verticalAcceleration = "verticalAcceleration"
        static let tapSlopMM = "tapSlopMM"
        static let naturalVertical = "naturalVertical"
        static let naturalScrolling = "naturalScrolling"
        static let schemaVersion = "settingsSchemaVersion"
    }

    private static let currentSchemaVersion = 9

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var stored: PadSettings

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        func double(_ key: String, fallback: Double) -> Double {
            guard defaults.object(forKey: key) != nil else { return fallback }
            return defaults.double(forKey: key)
        }

        var loaded = PadSettings(
            horizontalSpeed: double(Key.horizontalSpeed, fallback: PadSettings.defaultHorizontalSpeed),
            verticalSpeed: double(Key.verticalSpeed, fallback: PadSettings.defaultVerticalSpeed),
            scrollSpeed: double(Key.scrollSpeed, fallback: PadSettings.defaultScrollSpeed),
            horizontalAcceleration: double(
                Key.horizontalAcceleration,
                fallback: PadSettings.defaultHorizontalAcceleration
            ),
            verticalAcceleration: double(
                Key.verticalAcceleration,
                fallback: PadSettings.defaultVerticalAcceleration
            ),
            tapSlopMM: double(Key.tapSlopMM, fallback: PadSettings.defaultTapSlopMM),
            naturalVertical: defaults.object(forKey: Key.naturalVertical) == nil
                ? true
                : defaults.bool(forKey: Key.naturalVertical),
            naturalScrolling: defaults.object(forKey: Key.naturalScrolling) == nil
                ? true
                : defaults.bool(forKey: Key.naturalScrolling)
        )
        // Version 2 lowered the default speeds and made acceleration depend
        // on physical speed. Reset only those tuning values once so existing
        // installations do not keep the older, faster defaults.
        if defaults.integer(forKey: Key.schemaVersion) < Self.currentSchemaVersion {
            loaded.horizontalSpeed = PadSettings.defaultHorizontalSpeed
            loaded.verticalSpeed = PadSettings.defaultVerticalSpeed
            loaded.scrollSpeed = PadSettings.defaultScrollSpeed
            loaded.horizontalAcceleration = PadSettings.defaultHorizontalAcceleration
            loaded.verticalAcceleration = PadSettings.defaultVerticalAcceleration
            defaults.set(loaded.horizontalSpeed, forKey: Key.horizontalSpeed)
            defaults.set(loaded.verticalSpeed, forKey: Key.verticalSpeed)
            defaults.set(loaded.scrollSpeed, forKey: Key.scrollSpeed)
            defaults.set(loaded.horizontalAcceleration, forKey: Key.horizontalAcceleration)
            defaults.set(loaded.verticalAcceleration, forKey: Key.verticalAcceleration)
            defaults.set(Self.currentSchemaVersion, forKey: Key.schemaVersion)
        }
        loaded.clamp()
        self.stored = loaded
    }

    public func snapshot() -> PadSettings {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    public func update(_ mutation: (inout PadSettings) -> Void) {
        lock.lock()
        var updated = stored
        mutation(&updated)
        updated.clamp()
        stored = updated
        let value = updated
        lock.unlock()

        defaults.set(value.horizontalSpeed, forKey: Key.horizontalSpeed)
        defaults.set(value.verticalSpeed, forKey: Key.verticalSpeed)
        defaults.set(value.scrollSpeed, forKey: Key.scrollSpeed)
        defaults.set(value.horizontalAcceleration, forKey: Key.horizontalAcceleration)
        defaults.set(value.verticalAcceleration, forKey: Key.verticalAcceleration)
        defaults.set(value.tapSlopMM, forKey: Key.tapSlopMM)
        defaults.set(value.naturalVertical, forKey: Key.naturalVertical)
        defaults.set(value.naturalScrolling, forKey: Key.naturalScrolling)
        defaults.set(Self.currentSchemaVersion, forKey: Key.schemaVersion)

        if Thread.isMainThread {
            NotificationCenter.default.post(name: .padSettingsDidChange, object: self)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .padSettingsDidChange, object: self)
            }
        }
    }

    public func resetToDefaults() {
        update { value in
            value.horizontalSpeed = PadSettings.defaultHorizontalSpeed
            value.verticalSpeed = PadSettings.defaultVerticalSpeed
            value.scrollSpeed = PadSettings.defaultScrollSpeed
            value.horizontalAcceleration = PadSettings.defaultHorizontalAcceleration
            value.verticalAcceleration = PadSettings.defaultVerticalAcceleration
            value.tapSlopMM = PadSettings.defaultTapSlopMM
            value.naturalVertical = true
            value.naturalScrolling = true
        }
    }
}
