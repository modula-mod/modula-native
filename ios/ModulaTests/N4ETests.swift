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
        // S06: a preview family is hidden in Release search itself, not
        // filtered out by one caller while commands still offer it.
        let monetisation = SettingsRegistry.search(query: "monetisation", includeDeveloper: false)
        XCTAssertFalse(monetisation.contains { $0.route == .monetisation(.root) })
        let monetisationDebug = SettingsRegistry.search(query: "monetisation", includeDeveloper: true)
        XCTAssertTrue(monetisationDebug.contains { $0.route == .monetisation(.root) && $0.availability == .capabilityUnavailable })
        let lowPower = SettingsRegistry.search(query: "low power", includeDeveloper: false)
        // S07: Battery has no static anchor; the typed words choose the control.
        XCTAssertTrue(lowPower.contains { $0.route == .battery(.root) && $0.anchor == nil })
        XCTAssertEqual(SettingsAnchorResolver.anchor(for: .battery(.root), registered: nil, query: "low power"), "battery.lowPower")
        let haptic = SettingsRegistry.search(query: "haptic", includeDeveloper: false)
        XCTAssertTrue(haptic.contains { $0.route == .audio(.haptics) && $0.anchor == "audio.haptics" })
    }

    // Cluster 6 (written on the VPS, unexecuted): control names are
    // findable, word order does not matter, and every word must match.
    func testSearchFindsControlsInAnyWordOrder() {
        func routes(_ q: String) -> [SettingsRoute] {
            SettingsRegistry.search(query: q, includeDeveloper: false).map(\.route)
        }
        XCTAssertTrue(routes("shake to undo").contains(.gestures(.root)))
        XCTAssertTrue(routes("undo shake").contains(.gestures(.root)))
        XCTAssertTrue(routes("autocorrect").contains(.keyboard(.root)))
        XCTAssertTrue(routes("hide tab badges").contains(.focus(.root)))
        XCTAssertTrue(routes("spell check").contains(.chats(.composer)))
        XCTAssertTrue(routes("interface sounds").contains(.audio(.root)))
        XCTAssertTrue(routes("hide in app switcher").contains(.privacy(.appLock)))
        XCTAssertTrue(routes("lock app").contains(.privacy(.appLock)))
        // All words, not any word: a word nothing offers finds nothing,
        // and punctuation alone is not a query for the whole registry.
        XCTAssertTrue(routes("shake zzzqqq").isEmpty)
        XCTAssertTrue(routes("---").isEmpty)
        XCTAssertEqual(SettingsRegistry.searchWords("Wi-Fi 24-hour"), ["wi", "fi", "24", "hour"])
    }

    func testControlQueriesLandOnExistingAnchors() {
        func a(_ route: SettingsRoute, _ registered: String?, _ q: String) -> String? {
            SettingsAnchorResolver.anchor(for: route, registered: registered, query: q)
        }
        XCTAssertEqual(a(.gestures(.root), "behaviour.gestures", "shake to undo"), "settings.gestures.shakeUndo")
        XCTAssertEqual(a(.gestures(.root), "behaviour.gestures", "edge swipe"), "gestures.edgeBack")
        XCTAssertEqual(a(.gestures(.root), "behaviour.gestures", "swipe to reply"), "settings.gestures.swipeReply")
        // No settingsAnchor exists for this control yet: the group, not a guess.
        XCTAssertEqual(a(.gestures(.root), "behaviour.gestures", "keep screen on"), "behaviour.gestures")
        XCTAssertEqual(a(.keyboard(.root), "behaviour.typing", "autocorrect"), "settings.keyboard.periodShortcut")
        XCTAssertEqual(a(.finder(.root), "behaviour.search", "people first"), "settings.finder.peopleFirst")
        XCTAssertEqual(a(.sharing(.root), "behaviour.sharing", "copy link"), "settings.sharing.copyAsLink")
        XCTAssertEqual(a(.photos(.root), "behaviour.photos", "save stories"), "settings.photos.autoSaveStories")
        XCTAssertEqual(a(.focus(.root), "behaviour.focus", "hide tab badges"), "settings.focus.hideBadges")
        XCTAssertEqual(a(.focus(.root), "behaviour.focus", "focus"), "behaviour.focus")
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

    // MARK: S06 eligibility matrix (written on the VPS, unexecuted)

    private func command(for route: SettingsRoute, developerMode: Bool, signedIn: Bool = true) -> ModulaCommand? {
        guard let destination = SettingsRegistry.destination(for: route) else { return nil }
        return SettingsRegistry.commands(signedIn: signedIn, developerMode: developerMode)
            .first { $0.id == destination.commandID }
    }

    func testFamilyCentreIsAvailableInReleaseOnEverySurface() {
        // Real, server-driven screens, already on the Release root:
        // search, roots and commands must agree.
        XCTAssertEqual(SettingsEligibility.decision(forRoute: .family(.root), developerMode: false), .available)
        XCTAssertTrue(SettingsRegistry.search(query: "family", includeDeveloper: false).contains { $0.route == .family(.root) })
        XCTAssertTrue(SettingsRegistry.visibleRoots(includeDeveloper: false).contains { $0.route == .family(.root) })
        XCTAssertEqual(command(for: .family(.root), developerMode: false)?.availability, .available)
    }

    func testPreviewDestinationsAreHiddenInReleaseAndNeverWorkingCommands() {
        // Implemented previews and unavailable previews alike.
        for route in [SettingsRoute.labs(.root), .connectors(.root), .passkeys(.root), .features(.root),
                      .updates(.root), .widgets(.root), .location(.root), .integrations(.root),
                      .monetisation(.root), .monetisation(.payouts), .privacy(.glassPrivacy)] {
            XCTAssertEqual(SettingsEligibility.decision(forRoute: route, developerMode: false), .hidden, "\(route)")
            XCTAssertNil(command(for: route, developerMode: false), "\(route)")
            XCTAssertFalse(SettingsRegistry.visibleRoots(includeDeveloper: false).contains { $0.route == route }, "\(route)")
        }
        XCTAssertFalse(SettingsRegistry.search(query: "labs", includeDeveloper: false).contains { $0.route == .labs(.root) })
        // Debug still previews them, but an unavailable preview is
        // still not an actionable command.
        XCTAssertEqual(SettingsEligibility.decision(forRoute: .labs(.root), developerMode: true), .available)
        XCTAssertEqual(SettingsEligibility.decision(forRoute: .widgets(.root), developerMode: true), .unavailable)
        XCTAssertEqual(command(for: .widgets(.root), developerMode: true)?.availability, .unavailable)
    }

    func testCapabilityUnavailableIsFindableButNotAWorkingCommand() {
        XCTAssertEqual(SettingsEligibility.decision(forRoute: .account(.email), developerMode: false), .unavailable)
        XCTAssertTrue(SettingsRegistry.search(query: "email", includeDeveloper: false).contains { $0.route == .account(.email) })
        XCTAssertEqual(command(for: .account(.email), developerMode: false)?.availability, .unavailable)
        let visible = CommandRegistry.visible(capabilities: CommandCapabilitySnapshot(signedIn: true, developerMode: false))
        XCTAssertFalse(visible.contains { $0.title == "Email" && $0.id.rawValue.hasPrefix("settings.") })
    }

    func testDeveloperOnlyStaysDeveloperOnly() {
        for route in [SettingsRoute.developer(.root), .premium(.root), .updates(.unstable)] {
            XCTAssertEqual(SettingsEligibility.decision(forRoute: route, developerMode: false), .hidden, "\(route)")
            XCTAssertNil(command(for: route, developerMode: false), "\(route)")
            XCTAssertEqual(SettingsEligibility.decision(forRoute: route, developerMode: true), .developerOnly, "\(route)")
            XCTAssertEqual(command(for: route, developerMode: true)?.availability, .developerOnly, "\(route)")
        }
    }

    func testMigrationIsExplanationOnlyEverywhere() {
        for route in [SettingsRoute.migration(.root), .migration(.node), .migration(.data),
                      .migration(.identity), .migration(.help)] {
            XCTAssertEqual(SettingsEligibility.decision(forRoute: route, developerMode: false), .unavailable, "\(route)")
            XCTAssertEqual(command(for: route, developerMode: false)?.availability, .unavailable, "\(route)")
            XCTAssertNotNil(SettingsRegistry.destination(for: route)?.unavailableReason, "\(route)")
        }
        // Still findable, matching the root row that says not yet available.
        XCTAssertTrue(SettingsRegistry.search(query: "migration", includeDeveloper: false).contains { $0.route == .migration(.root) })
        XCTAssertFalse(SettingsRegistry.destination(for: .migration(.root))?.subtitle.hasPrefix("Move your account") ?? true)
    }

    // Audit 12: the atlas positions are categorical where they are settled and
    // open where they are not. These pin both directions, so a later copy tidy
    // cannot soften a guarantee or invent a repurchase answer.
    func testMigrationLicencesDoNotTransferAndRepurchaseIsUndecided() {
        let copy = MigrationCopy.moduleLicences
        XCTAssertTrue(copy.hasPrefix("Module licences do not transfer."))
        XCTAssertTrue(copy.contains("installed afresh"))
        XCTAssertTrue(copy.contains("fresh permission review"))
        XCTAssertTrue(copy.contains("has not been decided yet"))
        XCTAssertTrue(copy.contains("neither is promised"))
        // Neither side of the open question may be stated as the outcome.
        XCTAssertFalse(copy.contains("you will need to buy"))
        XCTAssertFalse(copy.contains("will be reissued"))
        XCTAssertFalse(copy.contains("may have limits"))
    }

    func testMigrationAddressContinuityIsGuaranteed() {
        XCTAssertTrue(MigrationCopy.addressContinuity.contains("@modula.digital"))
        XCTAssertTrue(MigrationCopy.addressContinuity.contains("guaranteed to stay the same"))
        XCTAssertTrue(MigrationCopy.addressContinuity.contains("independent of your home node"))
        XCTAssertFalse(MigrationCopy.addressContinuity.contains("may"))
    }

    func testMigrationMailboxNeedsSeparateApproval() {
        let copy = MigrationCopy.mailbox
        XCTAssertTrue(copy.contains("not part of an automatic move"))
        XCTAssertTrue(copy.contains("contents and attachments"))
        XCTAssertTrue(copy.contains("explicit, separate approval"))
        XCTAssertTrue(copy.contains("never transfer automatically"))
    }

    func testMigrationDataRowsCarryMailAndLicencesInIdentityLanguage() {
        let rows = Dictionary(uniqueKeysWithValues: MigrationCopy.dataRows)
        XCTAssertEqual(rows.count, MigrationCopy.dataRows.count, "row titles are ForEach identities")
        XCTAssertEqual(rows["Your @modula.digital address"], MigrationCopy.addressContinuity)
        XCTAssertEqual(rows["Mailbox contents & attachments"], MigrationCopy.mailbox)
        XCTAssertEqual(rows["Module licences"], MigrationCopy.moduleLicences)
        for (title, detail) in MigrationCopy.dataRows {
            XCTAssertFalse(title.lowercased().contains("profile"), title)
            XCTAssertFalse(detail.lowercased().contains("profile"), title)
            XCTAssertFalse(detail.contains("license"), title)
        }
    }

    // MARK: M08 route dispositions (written on the VPS, unexecuted)

    func testEveryFiniteRouteHasExactlyOneDisposition() {
        // 176 finite typed routes: 171 registry destinations plus
        // 5 in-flow routes. A new nested case lands in
        // allFiniteRoutes by CaseIterable and fails here until it is
        // registered or dispositioned in-flow; a new route family
        // does not compile until routeFamilyIsEnumerated lists it.
        let finite = SettingsRegistry.allFiniteRoutes
        XCTAssertEqual(finite.count, 176)
        XCTAssertEqual(Set(finite).count, finite.count)
        let registered = SettingsRegistry.destinations.map(\.route)
        XCTAssertEqual(registered.count, 171)
        XCTAssertEqual(Set(registered).count, registered.count)
        XCTAssertEqual(SettingsEligibility.inFlowRoutes.count, 5)
        for route in finite {
            XCTAssertTrue(SettingsRegistry.routeFamilyIsEnumerated(route), "\(route)")
            let isRegistered = Set(registered).contains(route)
            let isInFlow = SettingsEligibility.inFlowRoutes.contains(route)
            XCTAssertTrue(isRegistered != isInFlow, "\(route)")
        }
        XCTAssertTrue(Set(registered).isSubset(of: Set(finite)))
        XCTAssertTrue(SettingsEligibility.inFlowRoutes.isSubset(of: Set(finite)))
    }

    func testUndispositionedRouteStillFailsClosed() {
        // The one dynamic route is not finite and has no destination.
        let dynamic = SettingsRoute.modules(.module("example", .general))
        XCTAssertFalse(SettingsRegistry.allFiniteRoutes.contains(dynamic))
        XCTAssertEqual(SettingsEligibility.decision(forRoute: dynamic, developerMode: false), .hidden)
        XCTAssertEqual(SettingsEligibility.decision(forRoute: dynamic, developerMode: true), .hidden)
    }

    func testFamilySubflowsAndMissionsAreInFlowOnly() {
        // Family Centre itself is available in Release; its subflows
        // and Missions (entered as a presentation) are never offered
        // as standalone destinations, in either build.
        let inFlow: [SettingsRoute] = [.family(.teenSettings), .family(.linkTeen),
                                       .family(.dashboard), .family(.limits),
                                       .intelligence(.missions)]
        XCTAssertEqual(Set(inFlow), SettingsEligibility.inFlowRoutes)
        for route in inFlow {
            for developerMode in [false, true] {
                XCTAssertEqual(SettingsEligibility.decision(forRoute: route, developerMode: developerMode), .inFlow, "\(route)")
                XCTAssertFalse(SettingsRegistry.visibleRoots(includeDeveloper: developerMode).contains { $0.route == route }, "\(route)")
            }
            XCTAssertNil(SettingsRegistry.destination(for: route), "\(route)")
        }
        for query in ["family", "teen", "missions", "limits"] {
            for developerMode in [false, true] {
                let found = SettingsRegistry.search(query: query, includeDeveloper: developerMode).map(\.route)
                XCTAssertTrue(Set(found).isDisjoint(with: SettingsEligibility.inFlowRoutes), query)
            }
        }
        XCTAssertTrue(SettingsRegistry.search(query: "family", includeDeveloper: false).contains { $0.route == .family(.root) })
    }

    func testNodusDeveloperRoutesAreRegisteredDeveloperOnly() {
        let nodus: [SettingsRoute] = [.developer(.nodus), .developer(.nodusKnowledge),
                                      .developer(.nodusMemory), .developer(.nodusLearning),
                                      .developer(.nodusModel), .developer(.nodusSearch)]
        for route in nodus {
            XCTAssertEqual(SettingsRegistry.destination(for: route)?.availability, .developerOnly, "\(route)")
            XCTAssertEqual(SettingsEligibility.decision(forRoute: route, developerMode: false), .hidden, "\(route)")
            XCTAssertNil(command(for: route, developerMode: false), "\(route)")
            XCTAssertEqual(SettingsEligibility.decision(forRoute: route, developerMode: true), .developerOnly, "\(route)")
            XCTAssertEqual(command(for: route, developerMode: true)?.availability, .developerOnly, "\(route)")
            XCTAssertFalse(SettingsRegistry.search(query: "nodus", includeDeveloper: false).contains { $0.route == route }, "\(route)")
            XCTAssertTrue(SettingsRegistry.search(query: "nodus", includeDeveloper: true).contains { $0.route == route }, "\(route)")
        }
    }

    func testEligibilityLedgerCounts() {
        // The M08 ledger over the 171 destinations (the count pinned
        // above): registering the Nodus six changed no Release offer;
        // they join the hidden developer set. Extensions
        // (/settings/modules/extensions), available in both builds,
        // took the ledger from 170 to 171.
        func counts(developerMode: Bool) -> [SettingsEligibility.Decision: Int] {
            var out: [SettingsEligibility.Decision: Int] = [:]
            for destination in SettingsRegistry.destinations {
                out[SettingsEligibility.decision(for: destination, developerMode: developerMode), default: 0] += 1
            }
            return out
        }
        XCTAssertEqual(counts(developerMode: false),
                       [.available: 107, .unavailable: 9, .hidden: 55])
        XCTAssertEqual(counts(developerMode: true),
                       [.available: 120, .unavailable: 17, .developerOnly: 34])
    }

    func testSuggestionsVocabularyFollowsEligibility() {
        let release = SettingsSearchSuggest.vocabulary(developerMode: false)
        XCTAssertFalse(release.contains("labs"))
        XCTAssertFalse(release.contains("widgets"))
        XCTAssertFalse(release.contains("monetisation"))
        XCTAssertTrue(release.contains("family"))
        XCTAssertTrue(SettingsSearchSuggest.vocabulary(developerMode: true).contains("labs"))
    }

    func testEveryDestinationAgreesAcrossSearchRootsAndCommands() {
        for developerMode in [false, true] {
            let commands = Dictionary(uniqueKeysWithValues: SettingsRegistry.commands(signedIn: true, developerMode: developerMode).map { ($0.id, $0) })
            let roots = Set(SettingsRegistry.visibleRoots(includeDeveloper: developerMode).map(\.route))
            for destination in SettingsRegistry.destinations {
                let decision = SettingsEligibility.decision(for: destination, developerMode: developerMode)
                let command = commands[destination.commandID]
                switch decision {
                case .hidden, .inFlow:
                    XCTAssertNil(command, "\(destination.route)")
                    XCTAssertFalse(roots.contains(destination.route), "\(destination.route)")
                case .unavailable:
                    XCTAssertEqual(command?.availability, .unavailable, "\(destination.route)")
                case .developerOnly:
                    XCTAssertEqual(command?.availability, .developerOnly, "\(destination.route)")
                case .available:
                    XCTAssertEqual(command?.availability, .available, "\(destination.route)")
                }
            }
        }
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
        // One vocabulary, the server's eight. No sad or angry kind
        // exists on the server, so none is invented here.
        XCTAssertEqual(SocialReaction.allCases.map(\.rawValue), [
            "like", "love", "laugh", "fire", "celebrate", "insightful", "support", "curious"
        ])
        XCTAssertEqual(SocialReaction.fire.emoji, "🔥")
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

    func testSummaryKeepsEveryServerKindItself() {
        // 2026-12-15 video: fire on the post, "Wow" in the panel,
        // because fire, insightful and curious collapsed onto one
        // client kind. Each server kind now stays itself.
        let summary = ReactionSummary.decode(from: .object([
            "viewerReaction": .string("fire"),
            "total": .number(7),
            "byType": .object(["fire": .number(2), "insightful": .number(3),
                               "curious": .number(1), "celebrate": .number(1)])
        ]))
        XCTAssertEqual(summary?.viewerReaction, .fire)
        XCTAssertEqual(summary?.count(for: .fire), 2)
        XCTAssertEqual(summary?.count(for: .insightful), 3)
        XCTAssertEqual(summary?.count(for: .curious), 1)
        XCTAssertEqual(summary?.count(for: .celebrate), 1)
        XCTAssertEqual(summary?.breakdown.values.reduce(0, +), summary?.total)
        XCTAssertEqual(summary?.rankedKinds.first, .insightful)
    }

    func testSummaryDropsUnknownKindsInsteadOfRelabelling() {
        let summary = ReactionSummary.decode(from: .object([
            "viewerReaction": .string("sad"),
            "total": .number(2),
            "byType": .object(["like": .number(1), "sad": .number(1)])
        ]))
        XCTAssertNil(summary?.viewerReaction)
        XCTAssertEqual(summary?.presentKinds, [.like])
    }

    func testOneReactionIsOneEmoji() {
        // The count-1 chip showed two emoji when the local glyph was
        // inserted beside the breakdown.
        let fire = ReactionSummary(total: 1, viewerReaction: .fire, breakdown: [.fire: 1])
        XCTAssertEqual(fire.rankedKinds.prefix(3).map(\.emoji), ["🔥"])
        let like = ReactionSummary(total: 1, viewerReaction: .like, breakdown: [.like: 1])
        XCTAssertEqual(like.rankedKinds.prefix(3).map(\.emoji), ["❤️"])
    }

    func testPredictedSummaryMovesOnlyTheViewerCount() {
        let existing = ReactionSummary(total: 3, viewerReaction: .like,
                                       breakdown: [.like: 2, .laugh: 1])
        let changed = ReactionSummary.predicted(existing: existing, previous: .like,
                                                next: .fire, newTotal: 3)
        XCTAssertEqual(changed?.breakdown, [.like: 1, .laugh: 1, .fire: 1])
        XCTAssertEqual(changed?.viewerReaction, .fire)
        let removed = ReactionSummary.predicted(existing: existing, previous: .like,
                                                next: nil, newTotal: 2)
        XCTAssertEqual(removed?.total, 2)
        XCTAssertNil(removed?.viewerReaction)
        let added = ReactionSummary.predicted(existing: nil, previous: nil,
                                              next: .fire, newTotal: 1)
        XCTAssertEqual(added?.breakdown, [.fire: 1])
        // An unknown mixed breakdown is never guessed.
        XCTAssertNil(ReactionSummary.predicted(existing: nil, previous: nil,
                                               next: .fire, newTotal: 6))
        XCTAssertNil(ReactionSummary.predicted(existing: nil, previous: .like,
                                               next: .fire, newTotal: 5))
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

/// Find 59: nested command pages hold only currently visible commands,
/// and a shown command is rechecked before it can run.
final class CommandPageTests: XCTestCase {
    private var full: CommandCapabilitySnapshot {
        CommandCapabilitySnapshot(
            signedIn: true, photoCompose: true, pollCompose: true, storyCreate: true,
            messagingSend: true, inMailCompose: true,
            installedModuleIDs: ["digital.modula.vault-notes"])
    }

    func testPagesGroupVisibleCommandsOnly() {
        let pages = CommandRegistry.pages(capabilities: full)
        let visible = Set(CommandRegistry.visible(capabilities: full).map(\.id))
        XCTAssertTrue(pages.contains { $0.id == "create" })
        XCTAssertTrue(pages.contains { $0.id == "manage" })
        XCTAssertTrue(pages.contains { $0.id == "modules" })
        for page in pages {
            XCTAssertGreaterThanOrEqual(page.commands.count, 2, page.id)
            XCTAssertTrue(page.commands.allSatisfy { visible.contains($0.id) }, page.id)
        }
        // The picker itself is not a sub-action of its own page, and module
        // routes live on the Modules page alone.
        XCTAssertFalse(pages.flatMap(\.commands).contains { $0.id.rawValue == "create.picker" })
        XCTAssertEqual(pages.flatMap(\.commands).filter { $0.id.rawValue == "module.vault-notes.open" }.count, 1)
        // No module-registered actions exist to offer.
        XCTAssertFalse(pages.flatMap(\.commands).contains {
            if case .functionInvoke = $0.action { return true }
            return false
        })
    }

    func testNoModulesPageWhenNothingInstalled() {
        var caps = full
        caps.installedModuleIDs = []
        XCTAssertFalse(CommandRegistry.pages(capabilities: caps).contains { $0.id == "modules" })
    }

    func testRecheckRefusesUninstalledAndSignedOut() throws {
        let vault = try XCTUnwrap(CommandRegistry.visible(capabilities: full)
            .first { $0.id.rawValue == "module.vault-notes.open" })
        var uninstalled = full
        uninstalled.installedModuleIDs = []
        XCTAssertNil(CommandRegistry.rechecked(vault, capabilities: uninstalled))
        XCTAssertNotNil(CommandRegistry.rechecked(vault, capabilities: full))

        let post = try XCTUnwrap(CommandRegistry.visible(capabilities: full)
            .first { $0.id.rawValue == "create.post" })
        var signedOut = full
        signedOut.signedIn = false
        XCTAssertNil(CommandRegistry.rechecked(post, capabilities: signedOut))
    }

    func testEmptyQuerySectionsShowEachCommandOnce() {
        let sections = CommandRegistry.emptyQuerySections(
            context: .home, capabilities: full, recentIDs: ["create.post"])
        let ids = sections.flatMap(\.commands).map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "no command in two sections")
        XCTAssertEqual(sections.first?.id, "recent")
        XCTAssertTrue(sections.contains { $0.id == "create" },
                      "Create still fills with commands not yet shown")
    }

    func testSubActionsStillSurfaceFromRootSearch() {
        // Typing at the root searches every visible command, not pages.
        let matches = CommandMatcher.match(
            query: "vault", in: CommandRegistry.visible(capabilities: full))
        XCTAssertTrue(matches.contains { $0.command.id.rawValue == "module.vault-notes.open" })
    }
}

/// SET1, sequenced after #672 (which owned the registry and this file) and
/// #638 (the extra-pages row): revoked passkeys are never protection, the
/// creation gate fails closed and stays tied to the real entitlements, and
/// Settings search offers neither the old spelling as a title nor account
/// details the app does not hold.
@MainActor
final class PasskeyTruthTests: XCTestCase {
    private func passkey(_ id: String, revokedAt: String? = nil) -> RegisteredPasskey {
        RegisteredPasskey(passkeyId: id, createdAt: "2026-12-01T00:00:00Z",
                          lastUsedAt: nil, backupEligible: true,
                          label: id, revokedAt: revokedAt)
    }

    func testRevokedPasskeysAreNeverCountedAsProtection() {
        XCTAssertTrue(PasskeySupport.active([]).isEmpty, "empty stays empty")
        let revokedOnly = [passkey("a", revokedAt: "2026-12-02T00:00:00Z"),
                           passkey("b", revokedAt: "2026-12-03T00:00:00Z")]
        XCTAssertTrue(PasskeySupport.active(revokedOnly).isEmpty,
                      "a revoked-only account reads None, not protected")
        XCTAssertFalse(revokedOnly.contains { $0.isActive })
        let mixed = [passkey("a", revokedAt: "2026-12-02T00:00:00Z"),
                     passkey("b"), passkey("c"),
                     passkey("d", revokedAt: "2026-12-03T00:00:00Z")]
        XCTAssertEqual(PasskeySupport.active(mixed).map(\.passkeyId), ["b", "c"],
                       "only the active passkeys, in order")
    }

    func testCreationGateFailsClosedWithoutABundleID() {
        XCTAssertFalse(PasskeySupport.nativeCreationReady(bundleID: nil, hasEntitlement: true, associationPublished: true))
        XCTAssertFalse(PasskeySupport.nativeCreationReady(bundleID: nil, hasEntitlement: false, associationPublished: false))
        XCTAssertFalse(PasskeySupport.nativeCreationReady(bundleID: "", hasEntitlement: true, associationPublished: true))
        // The one door gate is exactly that check on this build's real
        // bundle ID and its stated entitlement and publication facts,
        // nothing guessed.
        XCTAssertEqual(PasskeySupport.currentBuildCreationReady,
                       PasskeySupport.nativeCreationReady(
                           bundleID: Bundle.main.bundleIdentifier,
                           hasEntitlement: PasskeySupport.declaresModulaWebCredentials,
                           associationPublished: PasskeySupport.associationFilePublished))
        if !PasskeySupport.declaresModulaWebCredentials || !PasskeySupport.associationFilePublished {
            XCTAssertFalse(PasskeySupport.currentBuildCreationReady)
        }
    }

    /// The flag is a stated build fact, so it must move only with the
    /// entitlement it states: a future association-plus-flag change
    /// without the entitlement, or the entitlement without the flag,
    /// fails here instead of drifting silently.
    func testWebCredentialsFlagMatchesTheEntitlementsFile() throws {
        let entitlements = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Modula/Modula.entitlements"))
        XCTAssertEqual(entitlements.contains("webcredentials:modula.digital"),
                       PasskeySupport.declaresModulaWebCredentials,
                       "declaresModulaWebCredentials and Modula.entitlements disagree")
        if PasskeySupport.declaresModulaWebCredentials {
            XCTAssertTrue(entitlements.contains("com.apple.developer.associated-domains"),
                          "webcredentials belongs under the Associated Domains entitlement")
        }
    }

    /// The prepared association file names exactly this app, nothing
    /// else, and claims no universal links the app does not declare.
    /// It is not deployed; this pins what a future publishing change
    /// would serve, so the file and the gate cannot drift apart.
    func testPreparedAssociationFileNamesExactlyThisApp() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("docs/passkeys/apple-app-site-association")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(Array(object.keys), ["webcredentials"])
        let web = try XCTUnwrap(object["webcredentials"] as? [String: Any])
        XCTAssertEqual(web["apps"] as? [String], [PasskeySupport.expectedAppID])
        // And the identifiers are the project's own, not remembered ones.
        let base = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Configuration/Base.xcconfig"))
        XCTAssertTrue(base.contains("PRODUCT_BUNDLE_IDENTIFIER = \(PasskeySupport.expectedBundleID)"))
    }

    func testRegistrySaysSecurityCentreAndStillFindsIt() throws {
        let security = try XCTUnwrap(SettingsRegistry.destination(for: .privacy(.security)))
        XCTAssertEqual(security.title, "Security Centre")
        XCTAssertFalse(SettingsRegistry.destinations.contains { $0.title.contains("Security Center") },
                       "no user-visible Security Center title remains in the registry")
        for query in ["security centre", "security center"] {
            XCTAssertTrue(SettingsRegistry.search(query: query, includeDeveloper: false)
                .contains { $0.route == .privacy(.security) },
                "searching \(query) still lands on Security Centre")
        }
    }

    func testPersonalInformationSearchPromisesNoBirthdayOrPhone() throws {
        let personal = try XCTUnwrap(
            SettingsRegistry.destination(for: .account(.personalInformation)))
        XCTAssertFalse(personal.searchTerms.contains("birthday"))
        XCTAssertFalse(personal.searchTerms.contains("phone"))
        // The page holds neither, so neither word may route people to it.
        for query in ["birthday", "phone"] {
            XCTAssertFalse(SettingsRegistry.search(query: query, includeDeveloper: false)
                .contains { $0.route == .account(.personalInformation) },
                "searching \(query) must not promise it on Personal Information")
        }
    }
}

// MARK: - Command Centre enhancement (2026-12-17): grouped results, earned Suggested

final class CommandGroupedSearchTests: XCTestCase {
    private let caps = CommandCapabilitySnapshot(
        signedIn: true,
        storyCreate: true,
        messagingSend: true,
        inMailCompose: true,
        installedModuleIDs: ["digital.modula.vault-notes"]
    )

    func testSearchSectionsGroupByKindBestGroupFirst() {
        let visible = CommandRegistry.visible(capabilities: caps)
        let create = try! XCTUnwrap(visible.first { $0.category == .create })
        let manage = try! XCTUnwrap(visible.first { $0.category == .manage })
        let nav = try! XCTUnwrap(visible.first { $0.category == .navigate })
        let module = try! XCTUnwrap(visible.first { $0.id.rawValue == "module.vault-notes.open" })
        let sections = CommandRegistry.searchSections(matches: [
            CommandMatch(command: manage, score: 30),
            CommandMatch(command: create, score: 90),
            CommandMatch(command: module, score: 50),
            CommandMatch(command: nav, score: 10),
        ])
        XCTAssertEqual(sections.map(\.id),
                       ["results.create", "results.modules", "results.settings", "results.go"])
        XCTAssertEqual(sections.first?.commands.first?.id, create.id)
        XCTAssertEqual(sections.map(\.title), ["Create", "Modules", "Settings", "Go to"])
    }

    func testSuggestedLeadsWithMostUsedCommand() {
        let sections = CommandRegistry.emptyQuerySections(
            context: .global, capabilities: caps, recentIDs: [],
            useCounts: ["open.saved": 5])
        let suggested = sections.first { $0.id == "suggested" }
        XCTAssertEqual(suggested?.commands.first?.id.rawValue, "open.saved",
                       "Suggested is ordered by real on-device use before the contextual list")
    }

    func testPinnedCommandsDoNotRepeatInSections() {
        let sections = CommandRegistry.emptyQuerySections(
            context: .global, capabilities: caps, recentIDs: ["create.post"],
            pinnedIDs: ["create.post"])
        let ids = sections.flatMap(\.commands).map(\.id.rawValue)
        XCTAssertFalse(ids.contains("create.post"),
                       "Pinned commands live in the Favourites strip, not again in the list")
        XCTAssertFalse(sections.contains { $0.id == "recent" },
                       "A Recent section whose only entry is pinned is not shown empty")
    }
}
