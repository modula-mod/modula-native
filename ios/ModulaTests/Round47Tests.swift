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

    // MARK: S08 changed-settings scope + reset never widens privacy (written on the VPS, unexecuted)

    private func entry(_ key: String) -> SettingsChangedDefaults.Entry {
        SettingsChangedDefaults.entries.first { $0.key == key }!
    }

    /// Every stored audience that is not an explicit Everyone survives an
    /// individual reset and Reset All, and the composer reader never makes
    /// it Everyone either.
    func testResetNeverWidensTheDefaultAudience() {
        let key = ModulaPreferences.Key.creatorDefaultAudience
        let matrix: [(String, AudienceSelection)] = [
            ("followers", .followers), ("private", .onlyMe),
            ("close", .onlyMe), ("onlyMe", .onlyMe), ("only-me", .onlyMe),
            ("", .onlyMe), ("unrecognised", .onlyMe), ("PUBLIC", .onlyMe),
        ]
        for (raw, expected) in matrix {
            let d = scratch()
            let previous = ModulaPreferences.store
            ModulaPreferences.store = d
            defer { ModulaPreferences.store = previous }
            d.set(raw, forKey: key)
            d.set(true, forKey: ModulaPreferences.Key.batteryDataSaver)
            XCTAssertTrue(SettingsChangedDefaults.isKeptFromReset(entry(key), in: d), raw)
            XCTAssertFalse(SettingsChangedDefaults.reset(entry(key), in: d), raw)
            XCTAssertEqual(SettingsChangedDefaults.resetAll(in: d).map(\.key), [key], raw)
            XCTAssertEqual(d.string(forKey: key), raw, "reset rewrote the audience: \(raw)")
            XCTAssertNil(d.object(forKey: ModulaPreferences.Key.batteryDataSaver), raw)
            XCTAssertEqual(ModulaPreferences.creatorDefaultAudience, expected, raw)
            XCTAssertNotEqual(ModulaPreferences.creatorDefaultAudience, .everyone, raw)
        }
    }

    func testWronglyTypedAudienceIsListedKeptAndOnlyMe() {
        let key = ModulaPreferences.Key.creatorDefaultAudience
        let d = scratch()
        let previous = ModulaPreferences.store
        ModulaPreferences.store = d
        defer { ModulaPreferences.store = previous }
        d.set(42, forKey: key)
        XCTAssertEqual(SettingsChangedDefaults.changed(in: d).map(\.key), [key])
        XCTAssertEqual(SettingsChangedDefaults.resetAll(in: d).map(\.key), [key])
        XCTAssertNotNil(d.object(forKey: key))
        XCTAssertEqual(ModulaPreferences.creatorDefaultAudience, .onlyMe)
    }

    func testAbsentAndExplicitEveryoneAreTheShippedDefault() {
        let key = ModulaPreferences.Key.creatorDefaultAudience
        let d = scratch()
        let previous = ModulaPreferences.store
        ModulaPreferences.store = d
        defer { ModulaPreferences.store = previous }
        XCTAssertEqual(ModulaPreferences.creatorDefaultAudience, .everyone)
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty)
        d.set("public", forKey: key)
        XCTAssertEqual(ModulaPreferences.creatorDefaultAudience, .everyone)
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty, "the default is not a change")
        XCTAssertFalse(SettingsChangedDefaults.isKeptFromReset(entry(key), in: d))
        XCTAssertEqual(SettingsChangedDefaults.describe(.string("public")), "Everyone")
        XCTAssertEqual(SettingsChangedDefaults.describe(.string("private")), "Only Me")
    }

    /// Direction-aware: narrower than the default is kept, wider is reset
    /// back to the safer default, ordinary preferences reset as before.
    func testResetAllKeepsNarrowerChoicesAndResetsTheRest() {
        let d = scratch()
        let keptKeys = [ModulaPreferences.Key.creatorDefaultAudience, ModulaPreferences.Key.chatsLinkPreviews,
                        ModulaPreferences.Key.chatsReadReceiptsDisplay, ModulaPreferences.Key.sharingIncludeHandle]
        d.set("private", forKey: ModulaPreferences.Key.creatorDefaultAudience)
        d.set(false, forKey: ModulaPreferences.Key.chatsLinkPreviews)
        d.set(false, forKey: ModulaPreferences.Key.chatsReadReceiptsDisplay)
        d.set(false, forKey: ModulaPreferences.Key.sharingIncludeHandle)
        // Wider than shipped: resetting stops photo metadata leaving the device.
        d.set(true, forKey: ModulaPreferences.Key.mediaSaveOriginals)
        d.set(true, forKey: ModulaPreferences.Key.batteryDataSaver)
        d.set("for-you", forKey: ModulaPreferences.Key.feedDefaultMode)
        XCTAssertEqual(Set(SettingsChangedDefaults.kept(in: d).map(\.key)), Set(keptKeys))
        XCTAssertEqual(SettingsChangedDefaults.resettable(in: d).count, 3)
        XCTAssertEqual(Set(SettingsChangedDefaults.resetAll(in: d).map(\.key)), Set(keptKeys))
        XCTAssertEqual(Set(SettingsChangedDefaults.changed(in: d).map(\.key)), Set(keptKeys))
        XCTAssertEqual(d.string(forKey: ModulaPreferences.Key.creatorDefaultAudience), "private")
        for key in keptKeys.dropFirst() { XCTAssertEqual(d.object(forKey: key) as? Bool, false, key) }
        XCTAssertNil(d.object(forKey: ModulaPreferences.Key.mediaSaveOriginals))
        // A second Reset All has nothing to do and still keeps them.
        XCTAssertTrue(SettingsChangedDefaults.resettable(in: d).isEmpty)
        XCTAssertEqual(Set(SettingsChangedDefaults.resetAll(in: d).map(\.key)), Set(keptKeys))
    }

    func testCoverageCopyNamesWhatIsMissingAndCountsTheList() {
        let note = SettingsChangedDefaults.coverageNote
        XCTAssertTrue(note.contains("\(SettingsChangedDefaults.entries.count) device preferences"), note)
        XCTAssertTrue(note.contains("does not cover everything in Settings"), note)
        for missing in ["appearance", "browser data", "digests", "Nodus backup", "chat effects", "server settings"] {
            XCTAssertTrue(note.contains(missing), missing)
        }
        XCTAssertFalse(note.contains("Everything is on its default"))
        XCTAssertTrue(SettingsChangedDefaults.keptNote.contains("never widens your default audience"))
    }

    /// The boundary the device export already drew (#545) is the one reset
    /// respects: none of these may travel in an export file either.
    func testKeptKeysStayOutOfTheExportAllowlist() {
        let exported = Set(DeviceSettingsBackup.fields.map(\.key))
        for key in [ModulaPreferences.Key.creatorDefaultAudience, ModulaPreferences.Key.chatsLinkPreviews,
                    ModulaPreferences.Key.sharingIncludeHandle, ModulaPreferences.Key.mediaSaveOriginals] {
            XCTAssertFalse(exported.contains(key), key)
        }
    }

    func testWronglyTypedOrdinaryPreferenceIsListedAndResettable() {
        let d = scratch()
        d.set("yes", forKey: ModulaPreferences.Key.batteryDataSaver)
        XCTAssertEqual(SettingsChangedDefaults.changed(in: d).map(\.key),
                       [ModulaPreferences.Key.batteryDataSaver])
        XCTAssertTrue(SettingsChangedDefaults.resetAll(in: d).isEmpty)
        XCTAssertTrue(SettingsChangedDefaults.changed(in: d).isEmpty)
    }
}
