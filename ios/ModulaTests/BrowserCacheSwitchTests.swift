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
/// Toggling OFF never wipes the persistent store by itself — its data stays
/// on disk until "Clear browsing data" runs, which clears BOTH stores.
@MainActor
final class BrowserCacheSwitchTests: XCTestCase {
    private let urlA = URL(string: "https://example.com/a")!

    override func setUp() async throws {
        try await super.setUp()
        UserDefaults.standard.removeObject(forKey: ModulaBrowserWarmup.keepBrowsingDataDefaultsKey)
        ModulaBrowserPreload.testStartDelay = 0
        ModulaBrowserPreload.testGatesAllow = true
    }

    override func tearDown() async throws {
        ModulaBrowserPreload.resetForTests()
        // Never leak the switch ON into other suites: the shared-pool suite
        // asserts the default store is private.
        UserDefaults.standard.removeObject(forKey: ModulaBrowserWarmup.keepBrowsingDataDefaultsKey)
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
}
