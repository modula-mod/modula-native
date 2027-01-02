import XCTest
import WebKit
@testable import Modula

/// Browser speed (cache switch): Settings → Links → "Keep browsing data"
/// (Andrei, 2026-12-01 12:32) puts both cache modes behind a switch.
/// OFF is the default and today's behaviour — a private, non-persistent
/// store, nothing written to disk. ON uses the persistent store, so repeat
/// visits reuse cookies and cached pages. The switch takes effect for the
/// next browser open (the store is resolved per `makeConfiguration()` call),
/// the shared process pool is unaffected (pool ≠ store), and the speculative
/// preload follows the switch automatically because it builds its view
/// through the same `makeConfiguration()`.
/// S02 made the setting truthful: it covers all retained browsing data,
/// not only the WebKit store. While OFF, history, reading positions,
/// per-site text size, auto-Reader sites and extension site permissions
/// are not saved; turning OFF (and the launch check while already off)
/// erases what was saved before, persistent store included. Clear erases
/// the lot, Reader settings and installed extensions too, in either mode.
@MainActor
final class BrowserCacheSwitchTests: XCTestCase {
    private let urlA = URL(string: "https://example.com/a")!

    override func setUp() async throws {
        try await super.setUp()
        UserDefaults.standard.removeObject(forKey: ModulaBrowserWarmup.keepBrowsingDataDefaultsKey)
        // Also waits out the launch retention wipe, which is serialised
        // with this one, so no earlier erase can land mid-test.
        await ModulaBrowserWarmup.clearBrowsingData()
        ModulaBrowserPreload.testStartDelay = 0
        ModulaBrowserPreload.testGatesAllow = true
    }

    override func tearDown() async throws {
        ModulaBrowserPreload.resetForTests()
        // Never leak the switch ON into other suites: the shared-pool suite
        // asserts the default store is private.
        UserDefaults.standard.removeObject(forKey: ModulaBrowserWarmup.keepBrowsingDataDefaultsKey)
        UserDefaults.standard.removeObject(forKey: "settings.links.openInApp")
        await ModulaBrowserWarmup.clearBrowsingData()
        try await super.tearDown()
    }

    /// Let the preload's start task run (safety check + zero delay + gates).
    private func settle(milliseconds: UInt64 = 300) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    /// This SDK's `getAllCookies` takes a completion handler (no zero-arg
    /// async overload), so bridge it to async/await.
    private func cookies(in store: WKWebsiteDataStore) async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            store.httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }

    func testDefaultIsOffAndStoreIsPrivate() {
        XCTAssertEqual(ModulaBrowserWarmup.keepBrowsingDataDefaultsKey, "settings.links.keepBrowsingData")
        XCTAssertFalse(ModulaBrowserWarmup.persistentCacheEnabled)
        XCTAssertTrue(ModulaBrowserWarmup.sharedStore === ModulaBrowserWarmup.privateStore)
        XCTAssertFalse(ModulaBrowserWarmup.sharedStore.isPersistent)
        let configuration = ModulaBrowserWarmup.makeConfiguration()
        XCTAssertTrue(configuration.websiteDataStore === ModulaBrowserWarmup.privateStore)
        XCTAssertFalse(configuration.websiteDataStore.isPersistent)
    }

    func testTogglingOnYieldsPersistentStore() {
        ModulaBrowserWarmup.persistentCacheEnabled = true
        XCTAssertTrue(ModulaBrowserWarmup.persistentCacheEnabled)
        XCTAssertTrue(ModulaBrowserWarmup.sharedStore === ModulaBrowserWarmup.persistentStore)
        XCTAssertTrue(ModulaBrowserWarmup.sharedStore.isPersistent)
        let configuration = ModulaBrowserWarmup.makeConfiguration()
        XCTAssertTrue(configuration.websiteDataStore === ModulaBrowserWarmup.persistentStore)
        XCTAssertTrue(configuration.websiteDataStore.isPersistent)
    }

    func testTogglingOffReturnsToPrivateStore() {
        ModulaBrowserWarmup.persistentCacheEnabled = true
        XCTAssertTrue(ModulaBrowserWarmup.sharedStore.isPersistent)
        ModulaBrowserWarmup.persistentCacheEnabled = false
        XCTAssertFalse(ModulaBrowserWarmup.persistentCacheEnabled)
        XCTAssertTrue(ModulaBrowserWarmup.sharedStore === ModulaBrowserWarmup.privateStore)
        XCTAssertFalse(ModulaBrowserWarmup.sharedStore.isPersistent)
    }

    func testChoicePersistsAcrossLaunches() {
        // The Settings toggle writes this key via @AppStorage; the accessor
        // reads the same key live from UserDefaults, so what the toggle
        // writes is what a fresh launch reads — no in-memory copy to drift.
        UserDefaults.standard.set(true, forKey: ModulaBrowserWarmup.keepBrowsingDataDefaultsKey)
        XCTAssertTrue(ModulaBrowserWarmup.persistentCacheEnabled)
        XCTAssertTrue(ModulaBrowserWarmup.sharedStore === ModulaBrowserWarmup.persistentStore)
        UserDefaults.standard.set(false, forKey: ModulaBrowserWarmup.keepBrowsingDataDefaultsKey)
        XCTAssertFalse(ModulaBrowserWarmup.persistentCacheEnabled)
        XCTAssertTrue(ModulaBrowserWarmup.sharedStore === ModulaBrowserWarmup.privateStore)
    }

    func testPoolUnaffectedBySwitch() {
        let offConfiguration = ModulaBrowserWarmup.makeConfiguration()
        XCTAssertTrue(offConfiguration.processPool === ModulaBrowserWarmup.sharedProcessPool)
        ModulaBrowserWarmup.persistentCacheEnabled = true
        let onConfiguration = ModulaBrowserWarmup.makeConfiguration()
        XCTAssertTrue(onConfiguration.processPool === ModulaBrowserWarmup.sharedProcessPool)
        XCTAssertTrue(offConfiguration.processPool === onConfiguration.processPool)
    }

    func testClearBrowsingDataRemovesCookiesFromBothStores() async throws {
        let cookie = HTTPCookie(properties: [
            .domain: "example.com",
            .path: "/",
            .name: "modula-cache-switch-test",
            .value: "1",
            .expires: Date().addingTimeInterval(3600),
        ])!
        await ModulaBrowserWarmup.persistentStore.httpCookieStore.setCookie(cookie)
        await ModulaBrowserWarmup.privateStore.httpCookieStore.setCookie(cookie)
        let persistentBefore = await cookies(in: ModulaBrowserWarmup.persistentStore)
        XCTAssertTrue(persistentBefore.contains { $0.name == cookie.name })
        let privateBefore = await cookies(in: ModulaBrowserWarmup.privateStore)
        XCTAssertTrue(privateBefore.contains { $0.name == cookie.name })

        await ModulaBrowserWarmup.clearBrowsingData()

        let persistentAfter = await cookies(in: ModulaBrowserWarmup.persistentStore)
        XCTAssertFalse(persistentAfter.contains { $0.name == cookie.name })
        let privateAfter = await cookies(in: ModulaBrowserWarmup.privateStore)
        XCTAssertFalse(privateAfter.contains { $0.name == cookie.name })
    }

    /// Account isolation (finding 10): emptying the shared in-memory store is
    /// not enough — a direct switch in the same process must not keep sharing
    /// the previous account's store instance at all. `clearBrowsingData()`
    /// (now called from the shared account-change path) drops the instance,
    /// so the next configuration gets a fresh, empty store.
    func testClearBrowsingDataDropsPrivateStoreInstance() async throws {
        let oldStore = ModulaBrowserWarmup.privateStore
        let cookie = HTTPCookie(properties: [
            .domain: "example.com",
            .path: "/",
            .name: "modula-account-switch-test",
            .value: "1",
            .expires: Date().addingTimeInterval(3600),
        ])!
        await oldStore.httpCookieStore.setCookie(cookie)
        let before = await cookies(in: oldStore)
        XCTAssertTrue(before.contains { $0.name == cookie.name })

        await ModulaBrowserWarmup.clearBrowsingData()

        XCTAssertFalse(ModulaBrowserWarmup.privateStore === oldStore)
        XCTAssertTrue(ModulaBrowserWarmup.sharedStore === ModulaBrowserWarmup.privateStore)
        XCTAssertFalse(ModulaBrowserWarmup.sharedStore.isPersistent)
        let newAfter = await cookies(in: ModulaBrowserWarmup.privateStore)
        XCTAssertFalse(newAfter.contains { $0.name == cookie.name })
        let oldAfter = await cookies(in: oldStore)
        XCTAssertFalse(oldAfter.contains { $0.name == cookie.name })
        let configuration = ModulaBrowserWarmup.makeConfiguration()
        XCTAssertTrue(configuration.websiteDataStore === ModulaBrowserWarmup.privateStore)
    }

    func testPreloadFollowsSwitchWhenOn() async {
        ModulaBrowserWarmup.persistentCacheEnabled = true
        ModulaBrowserPreload.request(urlA) { true }
        await settle()
        let view = ModulaBrowserPreload.take(for: urlA)
        XCTAssertNotNil(view)
        XCTAssertTrue(view?.configuration.websiteDataStore === ModulaBrowserWarmup.persistentStore)
        XCTAssertTrue(view?.configuration.websiteDataStore === ModulaBrowserWarmup.sharedStore)
        XCTAssertTrue(view?.configuration.processPool === ModulaBrowserWarmup.sharedProcessPool)
    }

    func testPreloadFollowsSwitchWhenOff() async {
        ModulaBrowserPreload.request(urlA) { true }
        await settle()
        let view = ModulaBrowserPreload.take(for: urlA)
        XCTAssertNotNil(view)
        XCTAssertTrue(view?.configuration.websiteDataStore === ModulaBrowserWarmup.privateStore)
        XCTAssertTrue(view?.configuration.websiteDataStore === ModulaBrowserWarmup.sharedStore)
        XCTAssertTrue(view?.configuration.processPool === ModulaBrowserWarmup.sharedProcessPool)
    }

    // MARK: - S02 retention

    private static let retainedKeys = [
        "browser.history.v1", "browser.readingPositions.v1", "browser.siteZoom.v1",
        "browser.reader.autoDomains", "browser.extensions.sites",
    ]

    /// Save one of everything retained, through the real stores.
    private func saveRetainedBrowsingData() {
        ModulaBrowserHistory.record(urlA, title: "A")
        ModulaBrowserReadingPosition.save(urlA, offset: 2_400, contentHeight: 8_000)
        ModulaBrowserSiteZoom.set(1.4, for: "example.com")
        ModulaReaderAutoDomains.set(true, for: "example.com")
        ModulaBrowserExtensions.shared.setDecision("ext-1", host: "example.com", .allowed)
    }

    private func assertNothingRetainedSaved(_ message: String) {
        for key in Self.retainedKeys {
            XCTAssertNil(UserDefaults.standard.object(forKey: key), "\(key): \(message)")
        }
        XCTAssertTrue(ModulaBrowserHistory.load().isEmpty, message)
        XCTAssertNil(ModulaBrowserReadingPosition.entry(for: urlA), message)
        XCTAssertEqual(ModulaBrowserSiteZoom.zoom(for: "example.com"), 1, message)
        XCTAssertFalse(ModulaReaderAutoDomains.contains("example.com"), message)
    }

    private func cookie(_ name: String) -> HTTPCookie {
        HTTPCookie(properties: [
            .domain: "example.com", .path: "/", .name: name, .value: "1",
            .expires: Date().addingTimeInterval(3600),
        ])!
    }

    func testOffSavesNoHistoryReadingZoomAutoReaderOrSitePermissions() {
        XCTAssertFalse(ModulaBrowserRetention.isEnabled())
        saveRetainedBrowsingData()
        assertNothingRetainedSaved("off must save nothing")
        // The extension permission still works for this session, in
        // memory only; the defaults assertion above is the privacy half.
        XCTAssertEqual(ModulaBrowserExtensions.shared.decision("ext-1", host: "example.com"), .allowed)
    }

    func testOnSavesHistoryReadingZoomAutoReaderAndSitePermissions() {
        ModulaBrowserWarmup.persistentCacheEnabled = true
        saveRetainedBrowsingData()
        for key in Self.retainedKeys {
            XCTAssertNotNil(UserDefaults.standard.object(forKey: key), key)
        }
        XCTAssertEqual(ModulaBrowserHistory.load().map(\.url), [urlA])
        XCTAssertEqual(ModulaBrowserReadingPosition.entry(for: urlA)?.offset, 2_400)
        XCTAssertEqual(ModulaBrowserSiteZoom.zoom(for: "example.com"), 1.4, accuracy: 0.001)
        XCTAssertTrue(ModulaReaderAutoDomains.contains("example.com"))
        XCTAssertEqual(ModulaBrowserExtensions.shared.decision("ext-1", host: "example.com"), .allowed)
    }

    func testStaleDataIsIgnoredWhileOffAndErasedByLaunchCheck() async throws {
        // What an older build left behind for someone who never turned
        // the setting on, seeded behind the stores' backs.
        let defaults = UserDefaults.standard
        defaults.set(try JSONEncoder().encode([ModulaBrowserHistory.Entry(url: urlA, title: "A", visitedAt: .now)]),
                     forKey: "browser.history.v1")
        defaults.set(try JSONEncoder().encode([ModulaBrowserReadingPosition.Entry(page: "example.com/a", offset: 2_400, fraction: 0.3)]),
                     forKey: "browser.readingPositions.v1")
        defaults.set(["example.com": 1.4], forKey: "browser.siteZoom.v1")
        defaults.set(["example.com"], forKey: "browser.reader.autoDomains")
        defaults.set(Data("{}".utf8), forKey: "browser.extensions.sites")
        await ModulaBrowserWarmup.persistentStore.httpCookieStore.setCookie(cookie("modula-s02-stale"))

        XCTAssertTrue(ModulaBrowserHistory.load().isEmpty)
        XCTAssertNil(ModulaBrowserReadingPosition.entry(for: urlA))
        XCTAssertEqual(ModulaBrowserSiteZoom.zoom(for: "example.com"), 1)
        XCTAssertFalse(ModulaReaderAutoDomains.contains("example.com"))

        await ModulaBrowserWarmup.enforceRetentionPolicy()

        assertNothingRetainedSaved("launch check while off")
        let persistent = await cookies(in: ModulaBrowserWarmup.persistentStore)
        XCTAssertFalse(persistent.contains { $0.name == "modula-s02-stale" })
    }

    func testTurningOffWipesSavedDataAndBothStoresButKeepsSeparateChoices() async {
        ModulaBrowserWarmup.persistentCacheEnabled = true
        saveRetainedBrowsingData()
        UserDefaults.standard.set("night", forKey: "browser.reader.theme")
        ModulaBrowserExtensions.shared.setInstalled("ext-1", true)
        await ModulaBrowserWarmup.persistentStore.httpCookieStore.setCookie(cookie("modula-s02-off"))
        await ModulaBrowserWarmup.privateStore.httpCookieStore.setCookie(cookie("modula-s02-off"))
        ModulaBrowserPreload.request(urlA) { true }
        await settle()
        XCTAssertNotNil(ModulaBrowserPreload.currentURL)

        // The Settings order: the new value is saved, then applied.
        ModulaBrowserWarmup.persistentCacheEnabled = false
        await ModulaBrowserWarmup.applyKeepBrowsingDataChange(enabled: false)

        assertNothingRetainedSaved("turning off")
        XCTAssertNil(ModulaBrowserExtensions.shared.decision("ext-1", host: "example.com"))
        XCTAssertNil(ModulaBrowserPreload.currentURL, "a preload built with the persistent store must not survive")
        let persistent = await cookies(in: ModulaBrowserWarmup.persistentStore)
        XCTAssertFalse(persistent.contains { $0.name == "modula-s02-off" })
        let priv = await cookies(in: ModulaBrowserWarmup.privateStore)
        XCTAssertFalse(priv.contains { $0.name == "modula-s02-off" })
        XCTAssertTrue(ModulaBrowserWarmup.sharedStore === ModulaBrowserWarmup.privateStore)
        // Separate choices, as the Settings copy says.
        XCTAssertEqual(UserDefaults.standard.string(forKey: "browser.reader.theme"), "night")
        XCTAssertTrue(ModulaBrowserExtensions.shared.isInstalled("ext-1"))
    }

    func testSessionSitePermissionIsNeverSavedByTurningOn() async {
        ModulaBrowserExtensions.shared.setDecision("ext-1", host: "private.example.com", .allowed)
        ModulaBrowserWarmup.persistentCacheEnabled = true
        await ModulaBrowserWarmup.applyKeepBrowsingDataChange(enabled: true)
        XCTAssertNil(ModulaBrowserExtensions.shared.decision("ext-1", host: "private.example.com"))

        // Nor carried into the first save made while on.
        ModulaBrowserExtensions.shared.setDecision("ext-1", host: "example.com", .denied)
        XCTAssertNil(ModulaBrowserExtensions.shared.decision("ext-1", host: "private.example.com"))
        let saved = UserDefaults.standard.data(forKey: "browser.extensions.sites")
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        XCTAssertFalse(saved.contains("private.example.com"))
        XCTAssertTrue(saved.contains("example.com"))
    }

    func testClearErasesEverythingIncludingReaderAndExtensionsWithSafariChosen() async {
        ModulaBrowserWarmup.persistentCacheEnabled = true
        saveRetainedBrowsingData()
        for key in ModulaBrowserRetention.readerSettingsKeys {
            UserDefaults.standard.set("seeded", forKey: key)
        }
        ModulaBrowserExtensions.shared.setInstalled("ext-1", true)
        await ModulaBrowserWarmup.persistentStore.httpCookieStore.setCookie(cookie("modula-s02-clear"))
        await ModulaBrowserWarmup.privateStore.httpCookieStore.setCookie(cookie("modula-s02-clear"))
        // Safari is the chosen browser. The Settings group is outside the
        // in-app branch now (device check); the erase itself must not
        // depend on the choice either.
        UserDefaults.standard.set(false, forKey: "settings.links.openInApp")

        await ModulaBrowserWarmup.clearBrowsingData()

        // Retention is still on, so these reads would see anything left.
        assertNothingRetainedSaved("clear")
        for key in ModulaBrowserRetention.readerSettingsKeys {
            XCTAssertNil(UserDefaults.standard.object(forKey: key), key)
        }
        XCTAssertNil(UserDefaults.standard.object(forKey: "browser.extensions.installed"))
        XCTAssertFalse(ModulaBrowserExtensions.shared.isInstalled("ext-1"))
        XCTAssertNil(ModulaBrowserExtensions.shared.decision("ext-1", host: "example.com"))
        let persistent = await cookies(in: ModulaBrowserWarmup.persistentStore)
        XCTAssertFalse(persistent.contains { $0.name == "modula-s02-clear" })
        let priv = await cookies(in: ModulaBrowserWarmup.privateStore)
        XCTAssertFalse(priv.contains { $0.name == "modula-s02-clear" })
        // Clearing is not a settings change.
        XCTAssertTrue(ModulaBrowserWarmup.persistentCacheEnabled)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "settings.links.openInApp"))
    }

    func testAccountChangeImmediatelyIsolatesOverlappingBrowserWipes() async {
        ModulaBrowserWarmup.persistentCacheEnabled = true
        let persistent = ModulaBrowserWarmup.persistentStore
        let old = ModulaBrowserWarmup.privateStore
        let first = ModulaBrowserWarmup.beginAccountChange()
        let temporary = ModulaBrowserWarmup.sharedStore
        XCTAssertFalse(temporary.isPersistent)
        XCTAssertFalse(temporary === old)
        let second = ModulaBrowserWarmup.beginAccountChange()
        XCTAssertFalse(ModulaBrowserWarmup.sharedStore === temporary)
        XCTAssertFalse(ModulaBrowserWarmup.sharedStore === persistent)
        await first.value
        await second.value
        XCTAssertTrue(ModulaBrowserWarmup.sharedStore === persistent)
        XCTAssertFalse(ModulaBrowserWarmup.privateStore === old)
    }

    func testAccountChangeClearKeepsReaderAppearanceOnly() async {
        ModulaBrowserWarmup.persistentCacheEnabled = true
        saveRetainedBrowsingData()
        UserDefaults.standard.set("serif", forKey: "browser.reader.font")
        ModulaBrowserExtensions.shared.setInstalled("ext-1", true)

        await ModulaBrowserWarmup.clearBrowsingDataForAccountChange()

        assertNothingRetainedSaved("account change")
        XCTAssertFalse(ModulaBrowserExtensions.shared.isInstalled("ext-1"))
        XCTAssertEqual(UserDefaults.standard.string(forKey: "browser.reader.font"), "serif")
    }
}
