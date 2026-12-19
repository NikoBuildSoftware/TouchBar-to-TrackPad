import XCTest
@testable import PadCore

final class SettingsStoreTests: XCTestCase {
    func testSettingsClampAndPersist() {
        let suiteName = "TouchBarPadTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create isolated defaults")
            return
        }
        defer { Self.cleanup(defaults, suiteName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        store.update { settings in
            settings.horizontalSpeed = 999
            settings.verticalSpeed = -5
            settings.scrollSpeed = 999
            settings.horizontalAcceleration = 99
            settings.verticalAcceleration = -5
            settings.tapSlopMM = 0.1
            settings.naturalVertical = false
            settings.naturalScrolling = false
        }

        let clamped = store.snapshot()
        XCTAssertEqual(clamped.horizontalSpeed, PadSettings.horizontalSpeedRange.upperBound)
        XCTAssertEqual(clamped.verticalSpeed, PadSettings.verticalSpeedRange.lowerBound)
        XCTAssertEqual(clamped.scrollSpeed, PadSettings.scrollSpeedRange.upperBound)
        XCTAssertEqual(clamped.horizontalAcceleration, PadSettings.accelerationRange.upperBound)
        XCTAssertEqual(clamped.verticalAcceleration, PadSettings.accelerationRange.lowerBound)
        XCTAssertEqual(clamped.tapSlopMM, PadSettings.tapSlopRange.lowerBound)
        XCTAssertFalse(clamped.naturalVertical)
        XCTAssertFalse(clamped.naturalScrolling)

        let reloaded = SettingsStore(defaults: defaults).snapshot()
        XCTAssertEqual(reloaded.horizontalSpeed, PadSettings.horizontalSpeedRange.upperBound)
        XCTAssertEqual(reloaded.verticalSpeed, PadSettings.verticalSpeedRange.lowerBound)
        XCTAssertEqual(reloaded.scrollSpeed, PadSettings.scrollSpeedRange.upperBound)
        XCTAssertEqual(reloaded.horizontalAcceleration, PadSettings.accelerationRange.upperBound)
        XCTAssertEqual(reloaded.verticalAcceleration, PadSettings.accelerationRange.lowerBound)
        XCTAssertEqual(reloaded.tapSlopMM, PadSettings.tapSlopRange.lowerBound)
        XCTAssertFalse(reloaded.naturalVertical)
        XCTAssertFalse(reloaded.naturalScrolling)
    }

    func testResetRestoresDefaults() {
        let suiteName = "TouchBarPadTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create isolated defaults")
            return
        }
        defer { Self.cleanup(defaults, suiteName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        store.update { settings in
            settings.horizontalSpeed = 55
            settings.scrollSpeed = 70
            settings.horizontalAcceleration = 0.9
            settings.verticalAcceleration = 0.8
            settings.naturalVertical = false
            settings.naturalScrolling = false
        }
        store.resetToDefaults()
        let value = store.snapshot()
        XCTAssertEqual(value.horizontalSpeed, PadSettings.defaultHorizontalSpeed)
        XCTAssertEqual(value.verticalSpeed, PadSettings.defaultVerticalSpeed)
        XCTAssertEqual(value.scrollSpeed, PadSettings.defaultScrollSpeed)
        XCTAssertEqual(value.horizontalAcceleration, PadSettings.defaultHorizontalAcceleration)
        XCTAssertEqual(value.verticalAcceleration, PadSettings.defaultVerticalAcceleration)
        XCTAssertEqual(value.tapSlopMM, PadSettings.defaultTapSlopMM)
        XCTAssertTrue(value.naturalVertical)
        XCTAssertTrue(value.naturalScrolling)
    }

    func testSchemaVersionTwoMigratesPreviousFasterTuning() {
        let suiteName = "TouchBarPadTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create isolated defaults")
            return
        }
        defer { Self.cleanup(defaults, suiteName: suiteName) }

        // Values written by schema version 6 (the previous build).
        defaults.set(6, forKey: "settingsSchemaVersion")
        defaults.set(15.0, forKey: "horizontalSpeed")
        defaults.set(15.0, forKey: "verticalSpeed")
        defaults.set(48.0, forKey: "scrollSpeed")
        defaults.set(0.40, forKey: "acceleration")
        defaults.set(4.0, forKey: "tapSlopMM")
        defaults.set(false, forKey: "naturalVertical")

        let migrated = SettingsStore(defaults: defaults).snapshot()
        XCTAssertEqual(migrated.horizontalSpeed, PadSettings.defaultHorizontalSpeed)
        XCTAssertEqual(migrated.verticalSpeed, PadSettings.defaultVerticalSpeed)
        XCTAssertEqual(migrated.scrollSpeed, PadSettings.defaultScrollSpeed)
        XCTAssertEqual(migrated.horizontalAcceleration, PadSettings.defaultHorizontalAcceleration)
        XCTAssertEqual(migrated.verticalAcceleration, PadSettings.defaultVerticalAcceleration)
        XCTAssertEqual(migrated.tapSlopMM, 4.0)
        XCTAssertFalse(migrated.naturalVertical)

        // The migrated values are written immediately, so a second launch
        // without any user adjustment keeps the new defaults.
        let immediateReload = SettingsStore(defaults: defaults).snapshot()
        XCTAssertEqual(immediateReload.horizontalSpeed, PadSettings.defaultHorizontalSpeed)
        XCTAssertEqual(immediateReload.verticalSpeed, PadSettings.defaultVerticalSpeed)
        XCTAssertEqual(immediateReload.scrollSpeed, PadSettings.defaultScrollSpeed)
        XCTAssertEqual(immediateReload.horizontalAcceleration, PadSettings.defaultHorizontalAcceleration)
        XCTAssertEqual(immediateReload.verticalAcceleration, PadSettings.defaultVerticalAcceleration)

        // A later user adjustment survives the next launch.
        let store = SettingsStore(defaults: defaults)
        store.update { settings in
            settings.horizontalSpeed = 22
        }
        let reloaded = SettingsStore(defaults: defaults).snapshot()
        XCTAssertEqual(reloaded.horizontalSpeed, 22.0)
    }

    private static func cleanup(_ defaults: UserDefaults, suiteName: String) {
        defaults.removePersistentDomain(forName: suiteName)
        defaults.synchronize()
        let plist = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(suiteName).plist")
        try? FileManager.default.removeItem(at: plist)
    }
}
