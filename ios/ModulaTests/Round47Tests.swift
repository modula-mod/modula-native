import XCTest
@testable import Modula

@MainActor
final class Round47Tests: XCTestCase {
    private func scratch() -> UserDefaults {
        let name = "round47.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testUnwrittenAndDefaultValuedKeysAreNotChanged() {
        let d = scratch()
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty)
        d.set(false, forKey: ModulaPreferences.Key.batteryDataSaver) // same as default
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty)
    }

    func testChangedAndReset() {
        let d = scratch()
        d.set(true, forKey: ModulaPreferences.Key.batteryDataSaver)
        d.set("for-you", forKey: ModulaPreferences.Key.feedDefaultMode)
        XCTAssertEqual(Set(SettingsChangedDefaults.changed(in: d).map(\.key)),
                       [ModulaPreferences.Key.batteryDataSaver, ModulaPreferences.Key.feedDefaultMode])
        SettingsChangedDefaults.resetAll(in: d)
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty)
        XCTAssertNil(d.object(forKey: ModulaPreferences.Key.batteryDataSaver))
    }

    func testKeysAreUniqueAndDescribed() {
        let keys = SettingsChangedDefaults.entries.map(\.key)
        XCTAssertEqual(keys.count, Set(keys).count)
        XCTAssertEqual(SettingsChangedDefaults.describe(.string("for-you")), "For You")
        XCTAssertEqual(SettingsChangedDefaults.describe(.bool(true)), "On")
    }

    func testRecentRemove() {
        let saved = SettingsRecentSearches.all
        defer { UserDefaults.standard.set(saved, forKey: SettingsRecentSearches.key) }
        SettingsRecentSearches.add("privacy")
        SettingsRecentSearches.remove("PRIVACY")
        XCTAssertFalse(SettingsRecentSearches.all.contains("privacy"))
    }
}
