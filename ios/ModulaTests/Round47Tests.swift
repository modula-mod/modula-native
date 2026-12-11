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

    // MARK: S07 anchors + M05 landing (written on the VPS, unexecuted)

    func testBatteryWordsChooseTheControlNotLowPower() {
        func a(_ q: String) -> String? { SettingsAnchorResolver.anchor(for: .battery(.root), registered: nil, query: q) }
        XCTAssertEqual(a("data saver"), "battery.dataSaver")
        XCTAssertEqual(a("low power"), "battery.lowPower")
        XCTAssertEqual(a("autoplay on cellular"), "network.autoplayCellular")
        XCTAssertEqual(a("extra motion"), "settings.battery.reduceMotionExtra")
        XCTAssertNil(a("battery"), "a plain search lands at the top, never a guessed control")
    }

    func testNetworkWordsAndRegisteredFallback() {
        func a(_ q: String) -> String? { SettingsAnchorResolver.anchor(for: .network(.root), registered: "battery.network", query: q) }
        XCTAssertEqual(a("preload"), "settings.network.preloadMedia")
        XCTAssertEqual(a("wifi uploads"), "settings.network.preferWiFiUploads")
        XCTAssertEqual(a("network"), "battery.network")
        XCTAssertEqual(SettingsAnchorResolver.anchor(for: .privacy(.appLock), registered: "privacy.appLock", query: "anything"), "privacy.appLock")
        XCTAssertNil(SettingsAnchorResolver.anchor(for: .account(.username), registered: nil, query: "username"))
    }

    func testEverySharedPageRouteCarriesAnAnchor() {
        let shared: [SettingsRoute] = [
            .appearance(.theme), .appearance(.darkStyle), .appearance(.accent), .appearance(.typography),
            .appearance(.fontFamily), .appearance(.textSize), .appearance(.density), .appearance(.motion),
            .appearance(.haptics), .appearance(.contrastTransparency), .appearance(.iconStyle),
            .appearance(.interfaceShape), .appearance(.moduleBranding),
            .gestures(.root), .finder(.root), .sharing(.root), .keyboard(.root), .photos(.root), .focus(.root),
            .privacy(.privacy), .privacy(.appLock), .privacy(.biometrics), .network(.root),
        ]
        for route in shared {
            XCTAssertNotNil(SettingsRegistry.destination(for: route)?.anchor, "shared page without an anchor: \(route)")
        }
        // Dedicated pages and page tops stay anchor-free.
        XCTAssertNil(SettingsRegistry.destination(for: .account(.username))?.anchor)
        XCTAssertNil(SettingsRegistry.destination(for: .privacy(.root))?.anchor)
        XCTAssertNil(SettingsRegistry.destination(for: .battery(.root))?.anchor)
        // Appearance sub-routes land on distinct controls, except Dark Style,
        // whose choices only render in dark and so lands on Theme.
        let appearance = shared.prefix(13).compactMap { SettingsRegistry.destination(for: $0)?.anchor }
        XCTAssertEqual(Set(appearance).count, 12)
    }

    func testChangedEntriesNameTheControlAndItsRealPage() {
        let byKey = Dictionary(uniqueKeysWithValues: SettingsChangedDefaults.entries.map { ($0.key, $0) })
        XCTAssertEqual(SettingsChangedDefaults.entries.count, 56)
        for entry in SettingsChangedDefaults.entries {
            XCTAssertFalse(entry.anchor.isEmpty, entry.key)
        }
        XCTAssertEqual(byKey[ModulaPreferences.Key.batteryDataSaver]?.anchor, "battery.dataSaver")
        XCTAssertEqual(byKey[ModulaPreferences.Key.mediaVideoQuality]?.route, .media(.video))
        XCTAssertEqual(byKey[ModulaPreferences.Key.chatsLinkPreviews]?.route, .chats(.previews))
        XCTAssertEqual(byKey[ModulaPreferences.Key.chatsReadReceiptsDisplay]?.route, .chats(.privacy))
        XCTAssertEqual(byKey[ModulaPreferences.Key.cameraGrid]?.route, .camera(.capture))
        XCTAssertEqual(byKey[ModulaPreferences.Key.creatorDefaultAudience]?.route, .creator(.studio))
        XCTAssertEqual(byKey[ModulaPreferences.Key.audioVoicePlaybackSpeed]?.anchor, ModulaPreferences.Key.audioVoicePlaybackSpeed)
        // Anchors are unique, so no two changed controls fight over one id.
        let anchors = SettingsChangedDefaults.entries.map(\.anchor)
        XCTAssertEqual(anchors.count, Set(anchors).count)
    }
}
