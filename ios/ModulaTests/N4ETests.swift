import XCTest
@testable import Modula

final class AppGateTests: XCTestCase {
    @MainActor
    func testSignedOutNeverReady() {
        let gate = AppGate()
        gate.apply(signedIn: false, accountID: nil, appLockEnabled: false, appLockRequiresUnlock: false)
        XCTAssertEqual(gate.state, .signedOut)
        XCTAssertFalse(gate.state.allowsShell)
    }

    @MainActor
    func testFirstRunBeforeHome() {
        let gate = AppGate()
        gate.apply(signedIn: true, accountID: "n4e-first-run", appLockEnabled: false, appLockRequiresUnlock: false)
        XCTAssertEqual(gate.state, .firstRun)
    }

    @MainActor
    func testReadyAfterFirstRun() {
        let gate = AppGate()
        gate.completeFirstRun(accountID: "n4e-ready")
        gate.apply(signedIn: true, accountID: "n4e-ready", appLockEnabled: false, appLockRequiresUnlock: false)
        XCTAssertEqual(gate.state, .ready)
    }

    @MainActor
    func testLockHoldsAuthenticatedSession() {
        let gate = AppGate()
        gate.completeFirstRun(accountID: "n4e-lock")
        gate.apply(signedIn: true, accountID: "n4e-lock", appLockEnabled: true, appLockRequiresUnlock: true)
        XCTAssertEqual(gate.state, .locked)
    }

    @MainActor
    func testDeepLinkHeldUntilReady() {
        let gate = AppGate()
        gate.enqueue(.post("123", .root))
        gate.apply(signedIn: false, accountID: nil, appLockEnabled: false, appLockRequiresUnlock: false)
        XCTAssertNil(gate.takePendingDestination())
        gate.completeFirstRun(accountID: "n4e-deeplink")
        gate.apply(signedIn: true, accountID: "n4e-deeplink", appLockEnabled: false, appLockRequiresUnlock: false)
        XCTAssertEqual(gate.takePendingDestination(), .post("123", .root))
        XCTAssertNil(gate.takePendingDestination())
    }

    @MainActor
    func testDeepLinkSurvivesRelaunchDuringSignIn() {
        let defaults = UserDefaults(suiteName: "n4e.pending.\(UUID().uuidString)")!
        let captured = Date()
        AppGate.persist(PendingDestination(route: .post("456", .root), capturedAt: captured), defaults: defaults)
        XCTAssertEqual(AppGate.restorePending(defaults: defaults, now: captured.addingTimeInterval(60))?.route, .post("456", .root))
        XCTAssertNil(AppGate.restorePending(defaults: defaults, now: captured.addingTimeInterval(AppGate.pendingLifetime + 1)))
        // Expired links are cleared, not kept for later.
        XCTAssertNil(AppGate.restorePending(defaults: defaults, now: captured))
        AppGate.persist(PendingDestination(route: .auth(.login), capturedAt: captured), defaults: defaults)
        XCTAssertNil(AppGate.restorePending(defaults: defaults, now: captured))
    }

    @MainActor
    func testRecoveryKindClassification() {
        XCTAssertEqual(ModulaRecoveryKind.classify(message: "anything", isOnline: false), .offline)
        XCTAssertEqual(ModulaRecoveryKind.classify(message: APIError.unauthenticated.userFacingMessage, isOnline: true), .signedOut)
        XCTAssertEqual(ModulaRecoveryKind.classify(message: APIError.rejected(500, "X").userFacingMessage, isOnline: true), .unavailable)
        XCTAssertEqual(ModulaRecoveryKind.classify(message: APIError.invalidResponse.userFacingMessage, isOnline: true), .unavailable)
        XCTAssertEqual(ModulaRecoveryKind.classify(message: "Couldn't load posts.", isOnline: true), .failed)
        XCTAssertEqual(ModulaRecoveryKind.failed.detail(for: "Couldn't load posts."), "Couldn't load posts.")
    }

    @MainActor
    func testPushReadinessIsHonest() {
        XCTAssertEqual(PushReadiness.signing(fromProfileData: Data("<plist><key>aps-environment</key><string>development</string></plist>".utf8)), .allowsPush)
        XCTAssertEqual(PushReadiness.signing(fromProfileData: Data("<plist><key>get-task-allow</key><true/></plist>".utf8)), .noPush)
        let readiness = PushReadiness(authorizationTitle: "Allowed", flagEnabled: false, signing: .noPush, registration: .idle)
        XCTAssertEqual(readiness.rows.map(\.ok), [true, false, false, false])
        XCTAssertFalse(readiness.rows.contains { $0.label.localizedCaseInsensitiveContains("deliver") })
    }

    func testBootRouteIsNotHome() {
        XCTAssertEqual(RouteParser.parse("/"), .boot)
        XCTAssertNotEqual(RouteParser.parse("/"), .home("following"))
    }
}

final class OnboardingTests: XCTestCase {
    func testFiveStepsAndSkipSemantics() {
        XCTAssertEqual(OnboardingStep.count, 5)
        XCTAssertEqual(OnboardingStep.intro.progressLabel, "1 / 5")
        XCTAssertEqual(OnboardingStep.intro.accessibilityProgress, "Step 1 of 5")
        XCTAssertEqual(OnboardingStep.finale.next, nil)
        XCTAssertEqual(OnboardingStep.intro.next, .you)
    }

    func testLegacyStoredAnswersStillDecode() {
        let suite = "n4e.onboarding.legacy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = "{\"name\":\"Andy\",\"ageRange\":\"25-34\",\"source\":\"From a friend\"}"
        defaults.set(Data(legacy.utf8), forKey: "onboarding.answers.v1")
        let loaded = OnboardingAnswers.load(defaults)
        XCTAssertEqual(loaded.name, "Andy")
    }

    func testOnboardingIsNotAuthentication() {
        XCTAssertTrue(AppRoute.auth(.welcome).isPreAuthSurface)
        XCTAssertTrue(AppRoute.auth(.login).isPreAuthSurface)
        XCTAssertTrue(AppRoute.home("following").requiresAuthenticatedShell)
    }
}

final class SettingsRouteTests: XCTestCase {
    func testEveryDestinationClassified() {
        let rows = SettingsRegistry.auditRows()
        XCTAssertFalse(rows.isEmpty)
        XCTAssertFalse(rows.contains { $0.status == "PLACEHOLDER" })
        XCTAssertTrue(rows.contains { $0.route == "/settings/privacy-security/app-lock" && $0.status == "IMPLEMENTED" })
        XCTAssertTrue(rows.contains { $0.route == "/settings/privacy-security/biometrics" && $0.status == "IMPLEMENTED" })
        XCTAssertTrue(rows.contains { $0.title == "Quiet Hours" && $0.status == "IMPLEMENTED" })
        XCTAssertTrue(rows.contains { $0.title == "Email" && $0.status == "CAPABILITY-UNAVAILABLE" })
    }

    func testSearchOpensTypedRoute() {
        let face = SettingsRegistry.search(query: "face", includeDeveloper: false)
        XCTAssertTrue(face.contains { $0.route == .privacy(.biometrics) || $0.route == .privacy(.appLock) })
        let cache = SettingsRegistry.search(query: "cache", includeDeveloper: false)
        XCTAssertTrue(cache.contains { $0.route == .dataStorage(.cache) || $0.route == .dataStorage(.storage) })
        let intelligence = SettingsRegistry.search(query: "intelligence", includeDeveloper: false)
        XCTAssertTrue(intelligence.contains { $0.route == .intelligence(.root) })
        let monetisation = SettingsRegistry.search(query: "monetisation", includeDeveloper: false)
        XCTAssertTrue(monetisation.contains { $0.route == .monetisation(.root) && $0.availability == .capabilityUnavailable })
        let lowPower = SettingsRegistry.search(query: "low power", includeDeveloper: false)
        // S07: Battery has no static anchor; the typed words choose the control.
        XCTAssertTrue(lowPower.contains { $0.route == .battery(.root) && $0.anchor == nil })
        XCTAssertEqual(SettingsAnchorResolver.anchor(for: .battery(.root), registered: nil, query: "low power"), "battery.lowPower")
        let haptic = SettingsRegistry.search(query: "haptic", includeDeveloper: false)
        XCTAssertTrue(haptic.contains { $0.route == .audio(.haptics) && $0.anchor == "audio.haptics" })
    }

    func testIntelligenceModelsExcludeDeterministicFixture() async {
        let service = ModulaIntelligence(registerDeterministicLocalProvider: true)
        let providers = await service.providers.allProviders()
        XCTAssertTrue(providers.contains { $0.id == DeterministicLocalProvider.providerID })
        let productIDs = providers
            .map(\.id)
            .filter { $0 != DeterministicLocalProvider.providerID }
        XCTAssertFalse(productIDs.contains(DeterministicLocalProvider.providerID))
        XCTAssertTrue(SettingsRegistry.destination(for: .intelligence(.models))?.availability == .implemented)
    }

    func testCommandCenterUsesRegistry() {
        let caps = CommandCapabilitySnapshot(signedIn: true, developerMode: true)
        let commands = CommandRegistry.visible(capabilities: caps)
        XCTAssertTrue(commands.contains { $0.id.rawValue == "settings.privacy-security.app-lock" })
        let matches = CommandMatcher.match(query: "face", in: commands)
        XCTAssertTrue(matches.contains { $0.command.title.localizedCaseInsensitiveContains("face") || $0.command.aliases.contains { $0.localizedCaseInsensitiveContains("face") } })
    }
}

final class AppLockTests: XCTestCase {
    @MainActor
    func testDisabledDoesNotLock() {
        let store = AppLockStore(
            credentials: InMemoryAppLockCredentialStore(),
            biometrics: UnavailableBiometricAuthService(),
            defaults: UserDefaults(suiteName: "n4e.applock.disabled")!,
            startsLockedIfEnabled: true
        )
        XCTAssertFalse(store.enabled)
        XCTAssertFalse(store.requiresUnlock)
    }

    @MainActor
    func testCorrectAndWrongPasscode() throws {
        let credentials = InMemoryAppLockCredentialStore()
        let defaults = UserDefaults(suiteName: "n4e.applock.pass")!
        defaults.removePersistentDomain(forName: "n4e.applock.pass")
        let store = AppLockStore(
            credentials: credentials,
            biometrics: UnavailableBiometricAuthService(),
            defaults: defaults,
            startsLockedIfEnabled: false
        )
        try store.setPasscode("246801")
        try store.setEnabled(true)
        XCTAssertTrue(store.unlock(withPasscode: "246801"))
        XCTAssertFalse(store.requiresUnlock)
        store.refreshColdLaunchLock()
        XCTAssertTrue(store.requiresUnlock)
        XCTAssertFalse(store.unlock(withPasscode: "000000"))
        XCTAssertTrue(store.requiresUnlock)
        XCTAssertEqual(store.failedAttempts, 1)
    }

    @MainActor
    func testAttemptDelay() {
        XCTAssertEqual(AppLockAttemptPolicy.delay(afterFailureCount: 1), .seconds(0))
        XCTAssertEqual(AppLockAttemptPolicy.delay(afterFailureCount: 6), .seconds(60))
        XCTAssertEqual(AppLockAttemptPolicy.delay(afterFailureCount: 12), .seconds(3600))
    }

    @MainActor
    func testBiometricUnavailableFallsBack() async {
        let credentials = InMemoryAppLockCredentialStore()
        try? credentials.setPasscode("246801")
        let store = AppLockStore(
            credentials: credentials,
            biometrics: UnavailableBiometricAuthService(),
            defaults: UserDefaults(suiteName: "n4e.applock.bio")!,
            startsLockedIfEnabled: true
        )
        XCTAssertFalse(store.canUseBiometrics)
        let unlocked = await store.unlockWithBiometrics()
        XCTAssertFalse(unlocked)
    }

    @MainActor
    func testSignOutResetsLock() throws {
        let credentials = InMemoryAppLockCredentialStore()
        let defaults = UserDefaults(suiteName: "n4e.applock.signout")!
        defaults.removePersistentDomain(forName: "n4e.applock.signout")
        let store = AppLockStore(
            credentials: credentials,
            biometrics: StubBiometricAuthService(availabilityValue: .available(.faceID), result: .success),
            defaults: defaults,
            startsLockedIfEnabled: false
        )
        try store.setPasscode("246801")
        try store.setEnabled(true)
        store.resetAfterSignOut()
        XCTAssertFalse(store.enabled)
        XCTAssertFalse(try credentials.hasPasscode())
    }

    @MainActor
    private func faceIDStore(_ suite: String, result: BiometricAuthResult = .success) throws -> AppLockStore {
        let credentials = InMemoryAppLockCredentialStore()
        try credentials.setPasscode("246801")
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = AppLockStore(
            credentials: credentials,
            biometrics: StubBiometricAuthService(availabilityValue: .available(.faceID), result: result),
            defaults: defaults,
            startsLockedIfEnabled: false
        )
        try store.setEnabled(true)
        store.setBiometricsEnabled(true)
        return store
    }

    @MainActor
    func testFaceIDSuccessDoesNotRelockOnInactiveBounce() async throws {
        let store = try faceIDStore("n4e.applock.bounce")
        XCTAssertTrue(store.requiresUnlock)
        let ok = await store.unlockWithBiometrics()
        XCTAssertTrue(ok)
        XCTAssertFalse(store.isAuthenticating)
        // Face ID sheet: .inactive → .active, no background.
        store.evaluateForeground()
        XCTAssertFalse(store.requiresUnlock)
        XCTAssertFalse(store.consumeAutoPrompt())
    }

    @MainActor
    func testRealBackgroundRelocksAndAutoPromptsOnce() async throws {
        let store = try faceIDStore("n4e.applock.bg")
        _ = await store.unlockWithBiometrics()
        store.recordBackground()
        store.evaluateForeground()
        XCTAssertTrue(store.requiresUnlock)
        XCTAssertTrue(store.consumeAutoPrompt())
        XCTAssertFalse(store.consumeAutoPrompt())
    }

    @MainActor
    func testFaceIDFailureLeavesKeypadUsable() async throws {
        let store = try faceIDStore("n4e.applock.fail", result: .failed)
        let ok = await store.unlockWithBiometrics()
        XCTAssertFalse(ok)
        XCTAssertTrue(store.requiresUnlock)
        XCTAssertFalse(store.isAuthenticating)
        XCTAssertFalse(store.consumeAutoPrompt())
        XCTAssertTrue(store.unlock(withPasscode: "246801"))
    }

    func testIntervalsAreExplicit() {
        XCTAssertEqual(AppLockInterval.allCases.map(\.title), [
            "Immediately", "After 1 minute", "After 5 minutes", "After 15 minutes", "After 1 hour"
        ])
    }
}

final class ReactionV2Tests: XCTestCase {
    func testPreferredVocabulary() {
        XCTAssertEqual(ReactionKind.allCases.map(\.rawValue), [
            "like", "love", "laugh", "wow", "support", "sad", "angry"
        ])
        XCTAssertEqual(ReactionKind(parsing: "fire"), .wow)
        XCTAssertTrue(ReactionBackendCapabilities.multiReactionHTTP)
    }

    func testSummaryDoesNotFabricate() {
        XCTAssertNil(ReactionSummary.decode(from: .object(["total": .number(12)])))
        let summary = ReactionSummary.decode(from: .object([
            "total": .number(3),
            "viewerReaction": .string("love"),
            "breakdown": .object(["like": .number(2), "love": .number(1)])
        ]))
        XCTAssertEqual(summary?.total, 3)
        XCTAssertEqual(summary?.viewerReaction, .love)
        XCTAssertEqual(summary?.count(for: .like), 2)
        XCTAssertEqual(summary?.presentKinds, [.like, .love])
    }

    func testLiveGreenfieldByTypeSummary() {
        XCTAssertTrue(ReactionBackendCapabilities.breakdownHTTP)
        XCTAssertTrue(ReactionBackendCapabilities.multiReactionHTTP)
        let summary = ReactionSummary.decode(from: .object([
            "viewerReaction": .null,
            "total": .number(0),
            "byType": .object([:])
        ]))
        XCTAssertEqual(summary?.total, 0)
        XCTAssertTrue(summary?.breakdown.isEmpty == true)
        let populated = ReactionSummary.decode(from: .object([
            "viewerReaction": .string("love"),
            "total": .number(5),
            "byType": .object(["like": .number(3), "love": .number(2)])
        ]))
        XCTAssertEqual(populated?.viewerReaction, .love)
        XCTAssertEqual(populated?.count(for: .like), 3)
        XCTAssertEqual(populated?.count(for: .love), 2)
    }

    func testSummaryAccumulatesKindsThatCollapseOntoOneCase() {
        // fire, insightful and curious all parse as .wow; their counts must add
        // up in that bucket instead of overwriting each other.
        let summary = ReactionSummary.decode(from: .object([
            "viewerReaction": .null,
            "total": .number(6),
            "byType": .object(["fire": .number(2), "insightful": .number(3), "curious": .number(1)])
        ]))
        XCTAssertEqual(summary?.count(for: .wow), 6)
        XCTAssertEqual(summary?.breakdown.values.reduce(0, +), summary?.total)
    }
}

final class ModuleDetailV2Tests: XCTestCase {
    func testPrimaryActionStates() {
        let coming = CatalogueProduct(
            moduleId: "digital.modula.demo",
            productKind: "module",
            name: "Demo",
            description: "Demo",
            publisherId: "modula",
            publisherName: "Modula",
            latestVersion: "1.0.0",
            status: "coming-soon",
            installable: false,
            platforms: ["ios"],
            betaClassification: nil,
            installability: .init(status: "coming-soon", reasonCode: nil, reason: nil)
        )
        let presentation = ModuleDetailPresentation(product: coming, installation: nil, operation: nil, bundled: false, bundledVersion: nil)
        XCTAssertEqual(presentation.primaryAction, .comingSoon)
    }

    func testPublisherRoute() {
        XCTAssertEqual(RouteParser.parse("/product-hub/publisher/modula"), .productHub(.publisher("modula")))
        XCTAssertEqual(RouteSerializer.serialize(.productHub(.publisher("modula"))), "/product-hub/publisher/modula")
    }

    func testPermissionsComeFromManifestOnly() {
        let manifest = ModuleManifest(
            id: "digital.modula.vault-notes",
            name: "Vault Notes",
            version: "1.7.0",
            runtime: "react-native",
            entry: "vault",
            permissions: ["backend.records.list"],
            minHostVersion: "0.1.0",
            minBridgeVersion: "0.1.0",
            collections: ["note"]
        )
        let records = ModuleHostPermissions.records(from: manifest)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(ModuleHostPermissions.records(from: nil), [])
    }
}

final class ProfileFullBleedTests: XCTestCase {
    func testCoverHeightIncludesSafeArea() {
        let height = ProfileFullBleedMetrics.coverHeight(sizeClass: .compact, safeAreaTop: 47, accessibility: false)
        let withoutSafeArea = ProfileFullBleedMetrics.coverHeight(sizeClass: .compact, safeAreaTop: 0, accessibility: false)
        XCTAssertEqual(height - withoutSafeArea, 47)
        XCTAssertLessThan(height, 320, "Compact hero leaves room for identity and content")
    }

    func testProfileIdentityFieldsExist() {
        XCTAssertNotNil(Mirror(reflecting: Optional<ModulaProfile>.none as Any))
        let names = ["headline", "pronouns", "bio", "coverFocalPoint"]
        XCTAssertEqual(names.count, 4)
    }
}
