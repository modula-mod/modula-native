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
        // No secret and no slide-only choice is not slide-only.
        XCTAssertFalse(store.isSlideOnly)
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

    // MARK: App Lock — storage errors fail closed

    /// Keychain that throws for the named kinds, over a real in-memory store.
    private final class FailingCredentials: AppLockCredentialStoring, @unchecked Sendable {
        let inner = InMemoryAppLockCredentialStore()
        var failingKinds = Set(AppLockSecretKind.allCases)
        var failingClearKinds = Set<AppLockSecretKind>()
        var clearAttempts: [AppLockSecretKind] = []
        private func gate(_ kind: AppLockSecretKind) throws {
            if failingKinds.contains(kind) { throw APIError.secureStorage }
        }
        func hasPasscode() throws -> Bool { try gate(.passcode); return try inner.hasPasscode() }
        func setPasscode(_ passcode: String) throws { try gate(.passcode); try inner.setPasscode(passcode) }
        func verifyPasscode(_ passcode: String) throws -> Bool { try gate(.passcode); return try inner.verifyPasscode(passcode) }
        func clear() throws {
            var firstError: Error?
            for kind in AppLockSecretKind.allCases {
                do { try clearSecret(kind) } catch { if firstError == nil { firstError = error } }
            }
            if let firstError { throw firstError }
        }
        func hasSecret(_ kind: AppLockSecretKind) throws -> Bool { try gate(kind); return try inner.hasSecret(kind) }
        func setSecret(_ value: String, kind: AppLockSecretKind) throws { try gate(kind); try inner.setSecret(value, kind: kind) }
        func verifySecret(_ value: String, kind: AppLockSecretKind) throws -> Bool { try gate(kind); return try inner.verifySecret(value, kind: kind) }
        func clearSecret(_ kind: AppLockSecretKind) throws {
            clearAttempts.append(kind)
            if failingClearKinds.contains(kind) { throw APIError.secureStorage }
            try inner.clearSecret(kind)
        }
    }

    /// Face ID that runs a hook while the prompt is up, so tests can fail
    /// storage, switch account or relock behind an in-flight success.
    private final class HookBiometrics: BiometricAuthenticating, @unchecked Sendable {
        var onAuthenticate: (@MainActor () -> Void)?
        func availability() -> BiometricAvailability { .available(.faceID) }
        func authenticate(reason: String) async -> BiometricAuthResult {
            if let onAuthenticate { await onAuthenticate() }
            return .success
        }
    }

    private func appLockDefaults(_ suite: String, slideOnly: Bool = false,
                                 method: AppLockMethod = .passcode) throws -> UserDefaults {
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        var settings = AppLockSettings(enabled: true, interval: .immediately,
                                       biometricsEnabled: true, hideInAppSwitcher: true)
        settings.slideOnlyAllowed = slideOnly
        settings.method = method
        defaults.set(try JSONEncoder().encode(settings), forKey: "modula.native.applock.settings.v1")
        return defaults
    }

    @MainActor
    func testAppLockStorageErrorNeverDisablesUnlocksOrSlides() throws {
        let credentials = FailingCredentials()
        try credentials.inner.setPasscode("135790")
        let store = AppLockStore(credentials: credentials, biometrics: UnavailableBiometricAuthService(),
                                 defaults: try appLockDefaults("round5.applock.unavailable"),
                                 startsLockedIfEnabled: true)
        // Init: unreadable is not absent, so the lock stays on and locked.
        XCTAssertTrue(store.enabled)
        XCTAssertTrue(store.requiresUnlock)
        XCTAssertTrue(store.isStorageUnavailable)
        XCTAssertFalse(store.isSlideOnly)
        XCTAssertFalse(store.unlockBySlide(), "Slide must never bypass an unreadable passcode")
        XCTAssertFalse(store.unlock(withPasscode: "135790"))
        XCTAssertEqual(store.failedAttempts, 0, "A storage error is not a wrong attempt")

        store.refreshColdLaunchLock()
        XCTAssertTrue(store.requiresUnlock)
        store.recordBackground()
        store.evaluateForeground()
        XCTAssertTrue(store.requiresUnlock)
        XCTAssertTrue(store.isStorageUnavailable)

        // Storage comes back: retry re-reads and the real passcode works.
        credentials.failingKinds = []
        store.retryStorage()
        XCTAssertFalse(store.isStorageUnavailable)
        XCTAssertTrue(store.requiresUnlock)
        XCTAssertTrue(store.unlock(withPasscode: "135790"))
        XCTAssertFalse(store.requiresUnlock)
    }

    @MainActor
    func testAppLockBiometricsNeverUnlockOverUnreadableStorage() async throws {
        let credentials = FailingCredentials()
        try credentials.inner.setPasscode("135790")
        let store = AppLockStore(
            credentials: credentials,
            biometrics: StubBiometricAuthService(availabilityValue: .available(.faceID), result: .success),
            defaults: try appLockDefaults("round5.applock.unavailable.bio"),
            startsLockedIfEnabled: true)
        XCTAssertFalse(store.canUseBiometrics)
        XCTAssertFalse(store.consumeAutoPrompt())
        let unlocked = await store.unlockWithBiometrics()
        XCTAssertFalse(unlocked)
        XCTAssertTrue(store.requiresUnlock)
    }

    @MainActor
    func testSlideOnlyNeedsTheChoiceAndProvenAbsence() throws {
        let credentials = FailingCredentials()
        let store = AppLockStore(credentials: credentials, biometrics: UnavailableBiometricAuthService(),
                                 defaults: try appLockDefaults("round5.applock.slide", slideOnly: true),
                                 startsLockedIfEnabled: true)
        // Chosen, but absence is not proven while reads throw.
        XCTAssertTrue(store.isStorageUnavailable)
        XCTAssertFalse(store.unlockBySlide())
        credentials.failingKinds = []
        store.retryStorage()
        XCTAssertTrue(store.isSlideOnly)
        XCTAssertTrue(store.unlockBySlide())
        XCTAssertFalse(store.requiresUnlock)

        // Proven absence without the choice turns the lock off; it is not slide-only.
        let unchosen = AppLockStore(credentials: InMemoryAppLockCredentialStore(),
                                    biometrics: UnavailableBiometricAuthService(),
                                    defaults: try appLockDefaults("round5.applock.absent"),
                                    startsLockedIfEnabled: true)
        XCTAssertFalse(unchosen.enabled)
        XCTAssertFalse(unchosen.isSlideOnly)
        XCTAssertFalse(unchosen.isStorageUnavailable)
    }

    @MainActor
    func testOneCorruptRecordDoesNotLockOutAWorkingPasscode() throws {
        let credentials = FailingCredentials()
        try credentials.inner.setPasscode("135790")
        try credentials.inner.setSecret("pattern.v1:0-1-2-5", kind: .pattern)
        credentials.failingKinds = [.pattern]
        let store = AppLockStore(credentials: credentials, biometrics: UnavailableBiometricAuthService(),
                                 defaults: try appLockDefaults("round5.applock.corrupt-pattern", method: .pattern),
                                 startsLockedIfEnabled: true)
        XCTAssertFalse(store.isStorageUnavailable)
        XCTAssertEqual(store.settings.method, .passcode)
        XCTAssertFalse(store.unlockBySlide())
        XCTAssertTrue(store.unlock(withPasscode: "135790"))
    }

    @MainActor
    func testAppLockPatternOrbitAndCooldownStillWorkAndPersist() throws {
        let suite = "round5.applock.methods"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let credentials = InMemoryAppLockCredentialStore()
        let store = AppLockStore(credentials: credentials, biometrics: UnavailableBiometricAuthService(),
                                 defaults: defaults, startsLockedIfEnabled: false)
        try store.setPasscode("135790")
        try store.setAlternativeSecret("pattern.v1:0-1-2-5", for: .pattern)
        try store.setEnabled(true)
        XCTAssertTrue(store.unlock(withSecret: "pattern.v1:0-1-2-5", method: .pattern))

        try store.setAlternativeSecret("orbit.v1:3-7-11", for: .orbit)
        XCTAssertTrue(store.lockNow())
        XCTAssertTrue(store.unlock(withSecret: "orbit.v1:3-7-11", method: .orbit))

        XCTAssertTrue(store.lockNow())
        for _ in 0..<5 { XCTAssertFalse(store.unlock(withPasscode: "000000")) }
        XCTAssertGreaterThan(store.remainingCooldown(), .seconds(0))

        // Relaunch: attempts and cooldown survive, and the right passcode waits too.
        let relaunched = AppLockStore(credentials: credentials, biometrics: UnavailableBiometricAuthService(),
                                      defaults: defaults, startsLockedIfEnabled: true)
        XCTAssertTrue(relaunched.requiresUnlock)
        XCTAssertEqual(relaunched.failedAttempts, 5)
        XCTAssertGreaterThan(relaunched.remainingCooldown(), .seconds(0))
        XCTAssertFalse(relaunched.unlock(withPasscode: "135790"))
    }

    @MainActor
    func testLegacyPatternOrOrbitOnlyIsStillALock() throws {
        let cases: [(String, AppLockMethod, AppLockSecretKind, String)] = [
            ("pattern", .pattern, .pattern, "pattern.v1:0-1-2-5"),
            ("orbit", .orbit, .orbit, "orbit.v1:3-7-11"),
        ]
        for (name, method, kind, secret) in cases {
            let credentials = FailingCredentials()
            credentials.failingKinds = []
            try credentials.inner.setSecret(secret, kind: kind)
            // Enabled, passcode proven absent, no slide choice, method left on passcode.
            let store = AppLockStore(credentials: credentials, biometrics: UnavailableBiometricAuthService(),
                                     defaults: try appLockDefaults("round5.applock.legacy.\(name)"),
                                     startsLockedIfEnabled: true)
            XCTAssertTrue(store.enabled, name)
            XCTAssertTrue(store.requiresUnlock, name)
            XCTAssertEqual(store.settings.method, method, name)
            XCTAssertFalse(store.unlockBySlide(), name)
            store.refreshColdLaunchLock()
            XCTAssertTrue(store.requiresUnlock, name)
            store.recordBackground()
            store.evaluateForeground()
            XCTAssertTrue(store.requiresUnlock, name)
            XCTAssertTrue(store.unlock(withSecret: secret, method: method), name)
            XCTAssertTrue(store.lockNow(), name)
            XCTAssertTrue(store.requiresUnlock, name)
            XCTAssertTrue(store.unlock(withSecret: secret, method: method), name)
        }
    }

    @MainActor
    func testUnreadablePatternOrOrbitOnlyNeverDisablesOrUnlocks() async throws {
        let cases: [(String, AppLockSecretKind, String)] = [
            ("pattern", .pattern, "pattern.v1:0-1-2-5"),
            ("orbit", .orbit, "orbit.v1:3-7-11"),
        ]
        for (name, kind, secret) in cases {
            let credentials = FailingCredentials()
            try credentials.inner.setSecret(secret, kind: kind)
            credentials.failingKinds = [kind]
            let faceID = StubBiometricAuthService(availabilityValue: .available(.faceID), result: .success)
            let store = AppLockStore(credentials: credentials, biometrics: faceID,
                                     defaults: try appLockDefaults("round5.applock.unreadable-only.\(name)"),
                                     startsLockedIfEnabled: true)
            XCTAssertTrue(store.enabled, name)
            XCTAssertTrue(store.requiresUnlock, name)
            XCTAssertTrue(store.isStorageUnavailable, name)
            XCTAssertFalse(store.unlockBySlide(), name)
            store.refreshColdLaunchLock()
            store.recordBackground()
            store.evaluateForeground()
            XCTAssertTrue(store.enabled, name)
            XCTAssertTrue(store.requiresUnlock, name)
            let bio = await store.unlockWithBiometrics()
            XCTAssertFalse(bio, name)

            // Lock Now from unlocked locks into the unavailable state, not open.
            let unlocked = AppLockStore(credentials: credentials, biometrics: faceID,
                                        defaults: try appLockDefaults("round5.applock.unreadable-locknow.\(name)"),
                                        startsLockedIfEnabled: false)
            XCTAssertTrue(unlocked.lockNow(), name)
            XCTAssertTrue(unlocked.requiresUnlock, name)
            XCTAssertTrue(unlocked.isStorageUnavailable, name)
            XCTAssertFalse(unlocked.canUseBiometrics, name)
        }
    }

    @MainActor
    func testCorruptSecondaryAndUnreadablePasscodeKeepTheProvenSecret() throws {
        // Corrupt Orbit, working passcode.
        let orbit = FailingCredentials()
        try orbit.inner.setPasscode("135790")
        try orbit.inner.setSecret("orbit.v1:3-7-11", kind: .orbit)
        orbit.failingKinds = [.orbit]
        let orbitStore = AppLockStore(credentials: orbit, biometrics: UnavailableBiometricAuthService(),
                                      defaults: try appLockDefaults("round5.applock.corrupt-orbit", method: .orbit),
                                      startsLockedIfEnabled: true)
        XCTAssertFalse(orbitStore.isStorageUnavailable)
        XCTAssertEqual(orbitStore.settings.method, .passcode)
        XCTAssertFalse(orbitStore.unlockBySlide())
        XCTAssertTrue(orbitStore.unlock(withPasscode: "135790"))

        // Unreadable passcode, working pattern: the proven secret unlocks,
        // slide still never does, and the unreadable attempt costs no cooldown.
        let pattern = FailingCredentials()
        try pattern.inner.setPasscode("135790")
        try pattern.inner.setSecret("pattern.v1:0-1-2-5", kind: .pattern)
        pattern.failingKinds = [.passcode]
        let patternStore = AppLockStore(credentials: pattern, biometrics: UnavailableBiometricAuthService(),
                                        defaults: try appLockDefaults("round5.applock.unreadable-passcode"),
                                        startsLockedIfEnabled: true)
        XCTAssertEqual(patternStore.settings.method, .pattern)
        XCTAssertFalse(patternStore.unlockBySlide())
        XCTAssertFalse(patternStore.unlock(withPasscode: "135790"))
        XCTAssertEqual(patternStore.failedAttempts, 0)
        XCTAssertTrue(patternStore.unlock(withSecret: "pattern.v1:0-1-2-5", method: .pattern))
    }

    @MainActor
    func testStorageFailingMidSessionStrandsLockNowSlideAndFaceID() async throws {
        let credentials = FailingCredentials()
        credentials.failingKinds = []
        try credentials.inner.setPasscode("135790")
        let store = AppLockStore(
            credentials: credentials,
            biometrics: StubBiometricAuthService(availabilityValue: .available(.faceID), result: .success),
            defaults: try appLockDefaults("round5.applock.mid-session"),
            startsLockedIfEnabled: false)
        XCTAssertTrue(store.canUseBiometrics)
        credentials.failingKinds = Set(AppLockSecretKind.allCases)
        // The cache still says present; Lock Now must not believe it.
        XCTAssertTrue(store.lockNow())
        XCTAssertTrue(store.isStorageUnavailable)
        XCTAssertFalse(store.canUseBiometrics)
        XCTAssertFalse(store.consumeAutoPrompt())
        let bio = await store.unlockWithBiometrics()
        XCTAssertFalse(bio)
        XCTAssertTrue(store.requiresUnlock)

        // A slide chosen over proven absence goes stale the same way.
        let slideCredentials = FailingCredentials()
        slideCredentials.failingKinds = []
        let slide = AppLockStore(credentials: slideCredentials, biometrics: UnavailableBiometricAuthService(),
                                 defaults: try appLockDefaults("round5.applock.stale-slide", slideOnly: true),
                                 startsLockedIfEnabled: true)
        XCTAssertTrue(slide.isSlideOnly)
        slideCredentials.failingKinds = [.pattern]
        XCTAssertFalse(slide.unlockBySlide(), "A cached all-absent must not slide over failed storage")
        XCTAssertTrue(slide.requiresUnlock)
    }

    @MainActor
    func testBiometricSuccessIsRevalidatedAfterThePrompt() async throws {
        func lockedStore(_ suite: String, _ credentials: FailingCredentials,
                         _ biometrics: HookBiometrics) throws -> AppLockStore {
            credentials.failingKinds = []
            try credentials.inner.setPasscode("135790")
            return AppLockStore(credentials: credentials, biometrics: biometrics,
                                defaults: try appLockDefaults(suite), startsLockedIfEnabled: true)
        }

        // Storage fails while the sheet is up.
        let failing = FailingCredentials(), failingBio = HookBiometrics()
        let failingStore = try lockedStore("round5.applock.bio-await-failure", failing, failingBio)
        failingBio.onAuthenticate = { failing.failingKinds = Set(AppLockSecretKind.allCases) }
        var unlocked = await failingStore.unlockWithBiometrics()
        XCTAssertFalse(unlocked)
        XCTAssertTrue(failingStore.requiresUnlock)
        XCTAssertTrue(failingStore.isStorageUnavailable)

        // Account switch behind the sheet: the reset hook runs and the next
        // account locks with its own passcode. The old success opens neither.
        let switched = FailingCredentials(), switchedBio = HookBiometrics()
        let switchedStore = try lockedStore("round5.applock.bio-await-switch", switched, switchedBio)
        switchedBio.onAuthenticate = {
            switchedStore.resetAfterSignOut()
            _ = try? switchedStore.setPasscode("246801")
            _ = try? switchedStore.setEnabled(true)
        }
        unlocked = await switchedStore.unlockWithBiometrics()
        XCTAssertFalse(unlocked)
        XCTAssertTrue(switchedStore.requiresUnlock)
        XCTAssertFalse(switchedStore.unlock(withPasscode: "135790"))
        XCTAssertTrue(switchedStore.unlock(withPasscode: "246801"))

        // Biometrics turned off behind the sheet.
        let disabled = FailingCredentials(), disabledBio = HookBiometrics()
        let disabledStore = try lockedStore("round5.applock.bio-await-off", disabled, disabledBio)
        disabledBio.onAuthenticate = { disabledStore.setBiometricsEnabled(false) }
        unlocked = await disabledStore.unlockWithBiometrics()
        XCTAssertFalse(unlocked)
        XCTAssertTrue(disabledStore.requiresUnlock)

        // Unlocked and relocked behind the sheet: a new lock session.
        let relocked = FailingCredentials(), relockedBio = HookBiometrics()
        let relockedStore = try lockedStore("round5.applock.bio-await-relock", relocked, relockedBio)
        relockedBio.onAuthenticate = {
            _ = relockedStore.unlock(withPasscode: "135790")
            _ = relockedStore.lockNow()
        }
        unlocked = await relockedStore.unlockWithBiometrics()
        XCTAssertFalse(unlocked)
        XCTAssertTrue(relockedStore.requiresUnlock)
        XCTAssertTrue(relockedStore.unlock(withPasscode: "135790"))
    }

    @MainActor
    func testPendingResetQuarantinesOldSecretsUntilDeletionIsProven() throws {
        let credentials = FailingCredentials()
        credentials.failingKinds = []
        try credentials.inner.setPasscode("135790")
        try credentials.inner.setSecret("pattern.v1:0-1-2-5", kind: .pattern)
        try credentials.inner.setSecret("orbit.v1:3-7-11", kind: .orbit)
        let defaults = try appLockDefaults("round5.applock.pending-reset", method: .pattern)
        let store = AppLockStore(credentials: credentials, biometrics: UnavailableBiometricAuthService(),
                                 defaults: defaults, startsLockedIfEnabled: true)
        credentials.failingClearKinds = [.pattern]
        store.resetAfterSignOut()
        // Every kind attempted, failure tracked and surfaced, nothing trusted.
        XCTAssertEqual(credentials.clearAttempts, AppLockSecretKind.allCases)
        XCTAssertTrue(store.hasPendingReset)
        XCTAssertNotNil(store.lastError)
        XCTAssertFalse(store.enabled)
        XCTAssertFalse(store.hasPasscode)
        XCTAssertFalse(store.hasSecret(for: .pattern))
        XCTAssertFalse(store.unlock(withSecret: "pattern.v1:0-1-2-5", method: .pattern))
        XCTAssertFalse(store.lockNow())
        // The next account can neither re-enable on, nor build over, the old pattern.
        XCTAssertThrowsError(try store.setEnabled(true))
        XCTAssertThrowsError(try store.setEnabled(true, allowSlideOnly: true))
        XCTAssertThrowsError(try store.setPasscode("246801"))
        XCTAssertThrowsError(try store.setAlternativeSecret("orbit.v1:1-2-3", for: .orbit))
        XCTAssertTrue(store.hasPendingReset)

        // Relaunch, still failing: the quarantine persisted in the existing record.
        let relaunched = AppLockStore(credentials: credentials, biometrics: UnavailableBiometricAuthService(),
                                      defaults: defaults, startsLockedIfEnabled: true)
        XCTAssertTrue(relaunched.hasPendingReset)
        XCTAssertFalse(relaunched.enabled)
        XCTAssertThrowsError(try relaunched.setPasscode("246801"))

        // Storage recovers: setup retries the clear first, so the old pattern
        // and Orbit are gone before the new passcode exists.
        credentials.failingClearKinds = []
        try relaunched.setPasscode("246801")
        XCTAssertFalse(relaunched.hasPendingReset)
        XCTAssertFalse(try credentials.inner.hasSecret(.pattern))
        XCTAssertFalse(try credentials.inner.hasSecret(.orbit))
        try relaunched.setEnabled(true)
        XCTAssertFalse(relaunched.unlock(withSecret: "pattern.v1:0-1-2-5", method: .pattern))
        XCTAssertEqual(relaunched.failedAttempts, 0, "A vanished secret is not a wrong attempt")
        XCTAssertFalse(relaunched.unlock(withPasscode: "135790"))
        XCTAssertTrue(relaunched.unlock(withPasscode: "246801"))
    }

    @MainActor
    func testResetOverUnreadableStorageIsNotProvenAndPartialDisableStaysOn() throws {
        // Deletes succeed but reads throw: absence is not proven, so pending.
        let unreadable = FailingCredentials()
        try unreadable.inner.setPasscode("135790")
        let store = AppLockStore(credentials: unreadable, biometrics: UnavailableBiometricAuthService(),
                                 defaults: try appLockDefaults("round5.applock.reset-unreadable"),
                                 startsLockedIfEnabled: true)
        store.resetAfterSignOut()
        XCTAssertEqual(unreadable.clearAttempts, AppLockSecretKind.allCases)
        XCTAssertTrue(store.hasPendingReset)
        XCTAssertThrowsError(try store.setPasscode("246801"))
        unreadable.failingKinds = []
        try store.setPasscode("246801")
        XCTAssertFalse(store.hasPendingReset)

        // A partial disable-and-clear leaves the lock on the secret that remains.
        let partial = FailingCredentials()
        partial.failingKinds = []
        try partial.inner.setPasscode("135790")
        try partial.inner.setSecret("pattern.v1:0-1-2-5", kind: .pattern)
        let partialStore = AppLockStore(credentials: partial, biometrics: UnavailableBiometricAuthService(),
                                        defaults: try appLockDefaults("round5.applock.partial-disable"),
                                        startsLockedIfEnabled: false)
        partial.failingClearKinds = [.pattern]
        XCTAssertThrowsError(try partialStore.disableAndClearPasscode())
        XCTAssertTrue(partialStore.enabled)
        XCTAssertTrue(partialStore.lockNow())
        XCTAssertTrue(partialStore.unlock(withSecret: "pattern.v1:0-1-2-5", method: .pattern))
    }

    @MainActor
    func testRetryRecoveringToAllAbsentTurnsTheLockOffHonestly() throws {
        let credentials = FailingCredentials()
        let defaults = try appLockDefaults("round5.applock.retry-absent")
        let store = AppLockStore(credentials: credentials, biometrics: UnavailableBiometricAuthService(),
                                 defaults: defaults, startsLockedIfEnabled: true)
        XCTAssertTrue(store.isStorageUnavailable)
        credentials.failingKinds = []
        store.retryStorage()
        // No pad that can only fail: proven absence without a slide choice is off.
        XCTAssertFalse(store.enabled)
        XCTAssertFalse(store.requiresUnlock)
        XCTAssertFalse(store.isStorageUnavailable)
        XCTAssertEqual(store.failedAttempts, 0)
        let relaunched = AppLockStore(credentials: credentials, biometrics: UnavailableBiometricAuthService(),
                                      defaults: defaults, startsLockedIfEnabled: true)
        XCTAssertFalse(relaunched.enabled)

        // Settings records written before the pending-reset flag still decode.
        let legacy = try JSONDecoder().decode(AppLockSettings.self,
                                              from: Data(#"{"enabled":true,"slideOnlyAllowed":true}"#.utf8))
        XCTAssertTrue(legacy.enabled)
        XCTAssertFalse(legacy.resetPending)
    }

    func testAppLockRecordBoundsAndSecretShapes() {
        let salt = Data(count: 16), verifier = Data(count: 32)
        XCTAssertTrue(AppLockCredentialStore.isValidRecord(salt: salt, iterations: 100_000, verifier: verifier))
        for iterations in [Int.min, -1, 0, 1, 9_999, 2_000_001, Int.max] {
            XCTAssertFalse(AppLockCredentialStore.isValidRecord(salt: salt, iterations: iterations, verifier: verifier),
                           "iterations \(iterations) must be refused")
        }
        XCTAssertFalse(AppLockCredentialStore.isValidRecord(salt: Data(), iterations: 100_000, verifier: verifier))
        XCTAssertFalse(AppLockCredentialStore.isValidRecord(salt: salt, iterations: 100_000, verifier: Data(count: 31)))

        XCTAssertTrue(AppLockCredentialStore.isValidSecret("135790", kind: .passcode))
        XCTAssertFalse(AppLockCredentialStore.isValidSecret("13579", kind: .passcode))
        XCTAssertTrue(AppLockCredentialStore.isValidSecret("pattern.v1:0-1-2-5-8", kind: .pattern))
        for pattern in ["pattern.v1:0-1-1-2", "pattern.v1:0-1-2-9", "pattern.v1:0-1-2",
                        "pattern.v1:0--1-2-3", "pattern.v1:00-1-2-3", "pattern.v1:0-1-2--3"] {
            XCTAssertFalse(AppLockCredentialStore.isValidSecret(pattern, kind: .pattern), pattern)
        }
        XCTAssertTrue(AppLockCredentialStore.isValidSecret("orbit.v1:15-0-7", kind: .orbit))
        for orbit in ["orbit.v1:16-0-0", "orbit.v1:0-0", "orbit.v1:0-0-0-0", "orbit.v1:0-0-x"] {
            XCTAssertFalse(AppLockCredentialStore.isValidSecret(orbit, kind: .orbit), orbit)
        }
        XCTAssertThrowsError(try InMemoryAppLockCredentialStore().setSecret("pattern.v1:0-0-0-0", kind: .pattern))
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
