import XCTest
@testable import Modula

/// Round 5: Settings, App Lock, Browser, Product Hub, Moliboo 2D, onboarding and app-wide speed.
final class Round5Tests: XCTestCase {
    // MARK: Browser — Resume reading

    func testReadingPositionPageKeyIgnoresFragmentWwwAndTrailingSlash() {
        let a = ModulaBrowserReadingPosition.pageKey(URL(string: "https://www.Example.com/news/story/#comments")!)
        let b = ModulaBrowserReadingPosition.pageKey(URL(string: "https://example.com/news/story")!)
        XCTAssertEqual(a, b)
        XCTAssertEqual(b, "example.com/news/story")
        XCTAssertNotEqual(
            ModulaBrowserReadingPosition.pageKey(URL(string: "https://example.com/a?page=2")!),
            ModulaBrowserReadingPosition.pageKey(URL(string: "https://example.com/a?page=3")!)
        )
        XCTAssertNil(ModulaBrowserReadingPosition.pageKey(URL(string: "mailto:hi@example.com")!))
    }

    func testReadingPositionKeepsDeepOffsetsMostRecentFirstAndForgetsTheTop() {
        typealias R = ModulaBrowserReadingPosition
        var list = R.updated([], page: "a", offset: 1_200, contentHeight: 4_000)
        list = R.updated(list, page: "b", offset: 3_000, contentHeight: 6_000)
        XCTAssertEqual(list.map(\.page), ["b", "a"])
        XCTAssertEqual(list[0].fraction, 0.5, accuracy: 0.001)
        // Back near the top: forgotten.
        list = R.updated(list, page: "b", offset: 120, contentHeight: 6_000)
        XCTAssertEqual(list.map(\.page), ["a"])
    }

    func testReadingPositionIsCapped() {
        typealias R = ModulaBrowserReadingPosition
        var list: [R.Entry] = []
        for i in 0..<(R.capacity + 10) { list = R.updated(list, page: "p\(i)", offset: 900, contentHeight: 2_000) }
        XCTAssertEqual(list.count, R.capacity)
        XCTAssertEqual(list.first?.page, "p\(R.capacity + 9)")
    }

    func testReadingPositionRoundTripsThroughDefaults() {
        let defaults = UserDefaults(suiteName: "round5.reading.\(UUID().uuidString)")!
        // Reading positions are saved only while Keep browsing data is on.
        defaults.set(true, forKey: ModulaBrowserRetention.defaultsKey)
        let url = URL(string: "https://example.com/long-read")!
        ModulaBrowserReadingPosition.save(url, offset: 2_400, contentHeight: 8_000, defaults)
        XCTAssertEqual(ModulaBrowserReadingPosition.entry(for: url, defaults)?.offset, 2_400)
        ModulaBrowserReadingPosition.clearAll(defaults)
        XCTAssertNil(ModulaBrowserReadingPosition.entry(for: url, defaults))
    }

    // MARK: Command Center

    @MainActor
    func testCommandCenterIndexMapUsesFirstOccurrenceAcrossSections() {
        func command(_ id: String) -> ModulaCommand {
            ModulaCommand(id: CommandID(rawValue: id), title: id, icon: .init("circle"), category: .search,
                          action: .searchStart(query: id), accessibilityHint: "")
        }
        let sections = [
            CommandSectionModel(id: "recent", title: "Recent", commands: [command("a"), command("b")]),
            CommandSectionModel(id: "all", title: "All", commands: [command("c"), command("a")])
        ]
        let map = CommandCenterView.indexByID(sections)
        XCTAssertEqual(map[CommandID(rawValue: "a")], 0)
        XCTAssertEqual(map[CommandID(rawValue: "b")], 1)
        XCTAssertEqual(map[CommandID(rawValue: "c")], 2)
    }

    // MARK: App Lock — cached Keychain presence

    private final class CountingCredentials: AppLockCredentialStoring, @unchecked Sendable {
        let inner = InMemoryAppLockCredentialStore()
        var presenceReads = 0
        func hasPasscode() throws -> Bool { presenceReads += 1; return try inner.hasPasscode() }
        func setPasscode(_ passcode: String) throws { try inner.setPasscode(passcode) }
        func verifyPasscode(_ passcode: String) throws -> Bool { try inner.verifyPasscode(passcode) }
        func clear() throws { try inner.clear() }
        func hasSecret(_ kind: AppLockSecretKind) throws -> Bool { presenceReads += 1; return try inner.hasSecret(kind) }
        func setSecret(_ value: String, kind: AppLockSecretKind) throws { try inner.setSecret(value, kind: kind) }
        func verifySecret(_ value: String, kind: AppLockSecretKind) throws -> Bool { try inner.verifySecret(value, kind: kind) }
        func clearSecret(_ kind: AppLockSecretKind) throws { try inner.clearSecret(kind) }
    }

    @MainActor
    func testAppLockCachesSecretPresenceAndInvalidatesOnWrites() throws {
        let credentials = CountingCredentials()
        let suite = "round5.applock.cache"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = AppLockStore(credentials: credentials, biometrics: UnavailableBiometricAuthService(),
                                 defaults: defaults, startsLockedIfEnabled: false)
        XCTAssertFalse(store.hasPasscode)
        XCTAssertTrue(store.isSlideOnly)
        let reads = credentials.presenceReads
        for _ in 0..<20 { _ = store.isSlideOnly; _ = store.hasPasscode }
        XCTAssertEqual(credentials.presenceReads, reads, "Repeated reads must come from the cache")

        try store.setPasscode("135790")
        XCTAssertTrue(store.hasPasscode)
        XCTAssertFalse(store.isSlideOnly)

        try store.disableAndClearPasscode()
        XCTAssertFalse(store.hasPasscode)
    }

    // MARK: App Lock — Lock Now

    @MainActor
    func testLockNowOnlyLocksWhenAppLockCanBeUnlocked() throws {
        let suite = "round5.applock.locknow"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = AppLockStore(credentials: InMemoryAppLockCredentialStore(), biometrics: UnavailableBiometricAuthService(),
                                 defaults: defaults, startsLockedIfEnabled: false)
        // Off: nothing happens.
        XCTAssertFalse(store.lockNow())
        XCTAssertFalse(store.requiresUnlock)

        try store.setPasscode("135790")
        try store.setEnabled(true)
        XCTAssertTrue(store.unlock(withPasscode: "135790"))
        XCTAssertFalse(store.requiresUnlock)

        XCTAssertTrue(store.lockNow())
        XCTAssertTrue(store.requiresUnlock)
        // Already locked: no-op.
        XCTAssertFalse(store.lockNow())
        XCTAssertTrue(store.unlock(withPasscode: "135790"))
        XCTAssertFalse(store.requiresUnlock)
    }

    // MARK: Moliboo inventory search & sort

    private func entry(_ name: String, rarity: String, status: String, slot: MolibooWearableSlot = .headwear, family: String? = nil) -> MolibooInventoryEntry {
        MolibooInventoryEntry(
            item: MolibooGameItem(itemId: name, name: name, slot: slot, rarity: rarity, access: "free", family: family, setId: nil, iconKey: name),
            status: status, source: nil, acquiredAt: nil, unlockQuestId: nil)
    }

    @MainActor
    func testMolibooInventoryArrangeFiltersSearchesAndSorts() {
        let all = [
            entry("Zest Cap", rarity: "common", status: "earnable_locked"),
            entry("Aurora Halo", rarity: "legendary", status: "premium_locked", slot: .aura, family: "Sky"),
            entry("Berry Beanie", rarity: "rare", status: "owned"),
            entry("Moss Boots", rarity: "epic", status: "free", slot: .footwear)
        ]
        typealias S = MolibooInventorySort
        XCTAssertEqual(S.arrange(all, slot: nil, ownedOnly: false, query: "", sort: .wearableFirst).map(\.id),
                       ["Berry Beanie", "Moss Boots", "Zest Cap", "Aurora Halo"])
        XCTAssertEqual(S.arrange(all, slot: nil, ownedOnly: false, query: "", sort: .rarity).map(\.id),
                       ["Aurora Halo", "Moss Boots", "Berry Beanie", "Zest Cap"])
        XCTAssertEqual(S.arrange(all, slot: nil, ownedOnly: false, query: "", sort: .name).first?.id, "Aurora Halo")
        XCTAssertEqual(S.arrange(all, slot: .headwear, ownedOnly: true, query: "", sort: .name).map(\.id), ["Berry Beanie"])
        XCTAssertEqual(S.arrange(all, slot: nil, ownedOnly: false, query: "sky", sort: .name).map(\.id), ["Aurora Halo"])
        XCTAssertEqual(S.arrange(all, slot: nil, ownedOnly: false, query: "  boots ", sort: .name).map(\.id), ["Moss Boots"])
    }

    // MARK: Auth — email typo suggestion

    func testEmailTypoSuggesterFixesCommonDomainsOnly() {
        XCTAssertEqual(EmailTypoSuggester.suggestion(for: "andy@gmial.com"), "andy@gmail.com")
        XCTAssertEqual(EmailTypoSuggester.suggestion(for: " Andy.Smith@HOTMIAL.COM "), "Andy.Smith@hotmail.com")
        XCTAssertEqual(EmailTypoSuggester.suggestion(for: "a@icloud.co"), "a@icloud.com")
        XCTAssertNil(EmailTypoSuggester.suggestion(for: "andy@gmail.com"))
        XCTAssertNil(EmailTypoSuggester.suggestion(for: "andy@modula.digital"))
        XCTAssertNil(EmailTypoSuggester.suggestion(for: "@gmial.com"))
        XCTAssertNil(EmailTypoSuggester.suggestion(for: "gmial.com"))
    }

    // MARK: Browser — tracker rule cache key

    func testTrackerRuleIdentifierIsStableAndContentAddressed() {
        let a = ModulaBrowserWarmup.trackerRuleIdentifier(for: "[{\"a\":1}]")
        XCTAssertEqual(a, ModulaBrowserWarmup.trackerRuleIdentifier(for: "[{\"a\":1}]"))
        XCTAssertNotEqual(a, ModulaBrowserWarmup.trackerRuleIdentifier(for: "[{\"a\":2}]"))
        XCTAssertTrue(a.hasPrefix("modula.trackers.v2."))
    }
}
