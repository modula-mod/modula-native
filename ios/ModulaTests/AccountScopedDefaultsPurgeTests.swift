import CoreSpotlight
import XCTest
@testable import Modula

/// Pinning test for the account-isolation defaults purge (PR 3).
///
/// Seeds a throwaway UserDefaults suite with EVERY key in
/// `AccountScopedDefaultsPurge.accountKeys`, one sample key per prefix in
/// `accountKeyPrefixes`, every widget-suite key, and a representative set of
/// §2b DEVICE keys. After `purge`, all account keys must be gone and all
/// device keys must survive. Because the test iterates the purge's own
/// inspectable constants, any account key added to the list is automatically
/// seeded and asserted here — the list and the test cannot drift apart.
final class AccountScopedDefaultsPurgeTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var widgetSuiteName: String!
    private var widgetDefaults: UserDefaults!
    private var tempRoot: URL!

    /// §2b DEVICE keys (findings-persistence.md): preferences and device
    /// state that must NOT be purged. Includes the deliberate near-misses:
    /// the video playback *preferences* (only positions are account data),
    /// the keep-browsing-data toggle itself, and the Board migration flag.
    private let deviceKeys: [String] = [
        "settings.language",
        "settings.time.use24h",
        "settings.links.keepBrowsingData",
        "settings.creator.defaultAudience",
        "modula.native.onboarding.seen.v1",
        "modula.native.applock.failures.v1",
        "modula.native.applock.cooldown.v1",
        "modula.native.appearance.v2",
        "modula.perf.firstFrame",
        "modula.tabBarCustomization.v1",
        "modula.video.lastMuted",
        "modula.video.rate",
        "modula.video.captions",
        "browser.reader.font",
        "board.migratedWidgets.v1",
        "composer.mascot.show.nodus",
        "push.prePrompt.launches",
    ]

    override func setUp() {
        super.setUp()
        suiteName = "AccountScopedDefaultsPurgeTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        widgetSuiteName = "AccountScopedDefaultsPurgeTests.Widget.\(UUID().uuidString)"
        widgetDefaults = UserDefaults(suiteName: widgetSuiteName)
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AccountScopedDefaultsPurgeTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        widgetDefaults.removePersistentDomain(forName: widgetSuiteName)
        try? FileManager.default.removeItem(at: tempRoot)
        defaults = nil
        widgetDefaults = nil
        super.tearDown()
    }

    func testPurgeRemovesEveryAccountKeyAndKeepsDeviceKeys() throws {
        // Seed every exact account key from the real purge list.
        for key in AccountScopedDefaultsPurge.accountKeys {
            defaults.set("account-a", forKey: key)
        }
        // Seed one sample per prefix family (two samples for the
        // per-identity families, as two accounts would have left behind).
        // Include actual mini-game keys even if a future prefix edit omits them.
        var prefixSamples = MolibooMiniGame.allCases.map(\.bestKey)
        for prefix in AccountScopedDefaultsPurge.accountKeyPrefixes {
            prefixSamples.append(prefix + "sample-one")
            prefixSamples.append(prefix + "sample-two")
        }
        for key in prefixSamples {
            defaults.set("account-a", forKey: key)
        }
        // Seed every widget-suite key.
        for key in AccountScopedDefaultsPurge.widgetKeys {
            widgetDefaults.set("account-a", forKey: key)
        }
        // Seed the device keys that must survive.
        for key in deviceKeys {
            defaults.set("device", forKey: key)
        }
        // Seed loose-disk directories with files.
        let diskDirectories = (0..<3).map { index in
            tempRoot.appendingPathComponent("dir\(index)", isDirectory: true)
        }
        for directory in diskDirectories {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("account-a".utf8).write(to: directory.appendingPathComponent("file.txt"))
        }

        AccountScopedDefaultsPurge.purge(
            defaults: defaults,
            widgetDefaults: widgetDefaults,
            diskDirectories: diskDirectories,
            temporaryDirectory: tempRoot,
            spotlightPurge: {}
        )

        // Every account key is gone — iterated from the purge list itself.
        for key in AccountScopedDefaultsPurge.accountKeys {
            XCTAssertNil(defaults.object(forKey: key), "account key survived purge: \(key)")
        }
        for key in prefixSamples {
            XCTAssertNil(defaults.object(forKey: key), "prefix-family key survived purge: \(key)")
        }
        for key in AccountScopedDefaultsPurge.widgetKeys {
            XCTAssertNil(widgetDefaults.object(forKey: key), "widget key survived purge: \(key)")
        }
        // Every device key survives untouched.
        for key in deviceKeys {
            XCTAssertEqual(defaults.string(forKey: key), "device", "device key was purged: \(key)")
        }
        // Disk directory contents are deleted.
        for directory in diskDirectories {
            let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            XCTAssertTrue(remaining.isEmpty, "disk directory not emptied: \(directory.lastPathComponent)")
        }
    }

    /// The purge lists must stay non-empty and free of §2b settings
    /// preferences (other than the explicitly excepted Quiet Hours mirror).
    func testPurgeListsDoNotSwallowDevicePreferences() {
        XCTAssertFalse(AccountScopedDefaultsPurge.accountKeys.isEmpty)
        XCTAssertFalse(AccountScopedDefaultsPurge.accountKeyPrefixes.isEmpty)
        let quietHoursMirror: Set<String> = [
            "settings.quietHours.enabled", "settings.quietHours.start", "settings.quietHours.end",
            // Manual Quiet Hours / DND mirror (Settings audit S01): cached account
            // state like the scheduled window, not a device preference.
            "settings.quietHours.manualActive", "settings.quietHours.manualUntil", "settings.quietHours.timezone",
            "settings.digests.weekly", "settings.digests.morning",
        ]
        for key in AccountScopedDefaultsPurge.accountKeys where key.hasPrefix("settings.") {
            XCTAssertTrue(
                quietHoursMirror.contains(key) || key == "settings.search.recent" || key == "settings.recentRoutes",
                "settings.* preference leaked into the purge list: \(key)"
            )
        }
    }

    /// Find 262A: the sidebar's recent searches were the one recent-search
    /// key the purge missed, so the terms -- content -- survived an
    /// identity switch. The exact key is pinned against the owning store,
    /// the purge removes it beside the adjacent recent-search keys, and
    /// because the sidebar reads UserDefaults on every render with no
    /// cached copy, the next identity's first remembered search cannot
    /// resurrect the departing identity's terms.
    func testPurgeRemovesSidebarRecentSearchesAndLaterSearchCannotResurrectThem() {
        XCTAssertEqual(ShellSidebarRecentSearches.key, "shell.sidebar.recentSearches")
        XCTAssertEqual(
            AccountScopedDefaultsPurge.accountKeys.filter { $0 == ShellSidebarRecentSearches.key }.count, 1,
            "the sidebar recent-search key must be in the purge exactly once")
        ShellSidebarRecentSearches.record("departing term", defaults: defaults)
        ShellSidebarRecentSearches.record("older term", defaults: defaults)
        let adjacentRecentSearchKeys = [
            "settings.search.recent", "discover.search.recents.v1",
            "search.recentPeople.v1", "search.saved.v1",
        ]
        for key in adjacentRecentSearchKeys { defaults.set("account-a", forKey: key) }

        AccountScopedDefaultsPurge.purge(
            defaults: defaults,
            widgetDefaults: widgetDefaults,
            diskDirectories: [],
            temporaryDirectory: tempRoot,
            spotlightPurge: {}
        )

        XCTAssertNil(defaults.object(forKey: ShellSidebarRecentSearches.key))
        XCTAssertEqual(ShellSidebarRecentSearches.load(defaults: defaults), [])
        for key in adjacentRecentSearchKeys {
            XCTAssertNil(defaults.object(forKey: key), "adjacent recent-search key survived: \(key)")
        }
        // The next identity searches: only its own term is stored, with no
        // stale in-memory list written back alongside it.
        ShellSidebarRecentSearches.record("next term", defaults: defaults)
        XCTAssertEqual(ShellSidebarRecentSearches.load(defaults: defaults), ["next term"])
    }

    /// Find 262A keeps the sidebar recents exactly as they behaved before
    /// the store was extracted: two characters minimum, newest first, a
    /// repeat in any case moves to the front, six at most, and removing or
    /// clearing the last term leaves no key behind.
    func testSidebarRecentSearchesKeepTheirExistingBehaviour() {
        XCTAssertFalse(ShellSidebarRecentSearches.record(" x ", defaults: defaults))
        XCTAssertNil(defaults.object(forKey: ShellSidebarRecentSearches.key))
        for term in ["one", "two", "three", "four", "five", "six", "seven"] {
            XCTAssertTrue(ShellSidebarRecentSearches.record(term, defaults: defaults))
        }
        XCTAssertEqual(ShellSidebarRecentSearches.load(defaults: defaults),
                       ["seven", "six", "five", "four", "three", "two"])
        ShellSidebarRecentSearches.record("FOUR", defaults: defaults)
        XCTAssertEqual(ShellSidebarRecentSearches.load(defaults: defaults),
                       ["FOUR", "seven", "six", "five", "three", "two"])
        ShellSidebarRecentSearches.remove("FOUR", defaults: defaults)
        XCTAssertEqual(ShellSidebarRecentSearches.load(defaults: defaults).first, "seven")
        ShellSidebarRecentSearches.clear(defaults: defaults)
        XCTAssertNil(defaults.object(forKey: ShellSidebarRecentSearches.key))
    }

    /// Settings audit S09: a downloaded export is a complete copy of the
    /// departing identity, so the switch removes the pending record, the
    /// export temporary directory and the legacy minute-stamped files the old
    /// exporter never deleted — and nothing else in the temporary directory.
    func testPurgeRemovesDataExportRecordAndTemporaryFiles() throws {
        defaults.set(Data("pending".utf8), forKey: "account.dataExport.pending.v1")
        let downloaded = try AccountExportTemporaryFiles.write(Data("export".utf8), in: tempRoot)
        let legacy = tempRoot.appendingPathComponent("Modula-data-export-20261210-1200.json")
        try Data("old".utf8).write(to: legacy)
        let unrelated = tempRoot.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: unrelated)

        AccountScopedDefaultsPurge.purge(
            defaults: defaults,
            widgetDefaults: widgetDefaults,
            diskDirectories: [],
            temporaryDirectory: tempRoot,
            spotlightPurge: {}
        )

        XCTAssertNil(defaults.object(forKey: "account.dataExport.pending.v1"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: downloaded.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    /// Find 229: the central purge is what every account exit runs, so it
    /// must also clear the departing identity's installed-module names out
    /// of iOS Search — exactly once per purge. Injected here; the default
    /// is the real `SpotlightIndexPreparation.purgeAccountModules`.
    func testPurgeInvokesSpotlightPurgeExactlyOnce() {
        var spotlightPurges = 0
        AccountScopedDefaultsPurge.purge(
            defaults: defaults,
            widgetDefaults: widgetDefaults,
            diskDirectories: [],
            temporaryDirectory: tempRoot,
            spotlightPurge: { spotlightPurges += 1 }
        )
        XCTAssertEqual(spotlightPurges, 1)
    }
}

/// Find 229 generation decision, pure: no CoreSpotlight is touched, so
/// nothing here claims the system index itself behaves — sign out and
/// search iOS Search on the phone is that gate.
final class SpotlightIndexGenerationTests: XCTestCase {
    private let installed = [(id: "vault-notes", name: "Vault Notes"),
                             (id: "timer", name: "Timer")]

    func testCurrentRefreshKeepsModulesAndSettings() {
        let items = SpotlightIndexPreparation.itemsToIndex(
            installedModules: installed, capturedGeneration: 3, currentGeneration: 3)
        XCTAssertEqual(
            Set(items.filter { $0.domainIdentifier == SpotlightIndexPreparation.domainModules }
                .map(\.uniqueIdentifier)),
            ["module:vault-notes", "module:timer"])
        XCTAssertFalse(items.filter {
            $0.domainIdentifier == SpotlightIndexPreparation.domainSettings }.isEmpty)
    }

    func testStaleRefreshDropsModulesButKeepsGenericSettings() {
        // A purge (or a later refresh) advanced the generation while this
        // refresh's delete was in flight: its modules are a departing or
        // superseded identity's and must not be resurrected.
        let items = SpotlightIndexPreparation.itemsToIndex(
            installedModules: installed, capturedGeneration: 3, currentGeneration: 4)
        XCTAssertTrue(items.allSatisfy {
            $0.domainIdentifier == SpotlightIndexPreparation.domainSettings })
        XCTAssertFalse(items.isEmpty)
        XCTAssertFalse(items.contains { $0.attributeSet.title == "Vault Notes" })
    }

    func testModuleItemsCarryNameAndIDOnly() {
        let items = SpotlightIndexPreparation.moduleItems(installed: installed)
        XCTAssertEqual(items.count, 2)
        let vault = items[0]
        XCTAssertEqual(vault.uniqueIdentifier, "module:vault-notes")
        XCTAssertEqual(vault.domainIdentifier, SpotlightIndexPreparation.domainModules)
        XCTAssertEqual(vault.attributeSet.title, "Vault Notes")
        XCTAssertEqual(vault.attributeSet.contentDescription, "Installed Modula module")
        XCTAssertEqual(vault.attributeSet.keywords, ["modula", "module", "Vault Notes"])
        // No content rides along: no URL, no thumbnail, no text body.
        XCTAssertNil(vault.attributeSet.contentURL)
        XCTAssertNil(vault.attributeSet.thumbnailData)
        XCTAssertNil(vault.attributeSet.textContent)
    }
}
