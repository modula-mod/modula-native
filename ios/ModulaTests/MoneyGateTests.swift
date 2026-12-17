import XCTest
@testable import Modula

// MARK: - modula Money v1 gating (tips only, invisible until real)
//
// The truth table behind Andrei's 2026-12-17 order: a normal user sees
// no Money surface until a fresh server status positively says payments
// are real, a developer build may look at the not-working UI, a minor or
// an unknown age is absent rather than argued with, and subscriptions,
// gifts and tiers stay invisible even if tips switch on. Statuses are
// decoded from the real server shape, so the gates run through decoding
// itself rather than a hand-fed boolean. Compiled, not simulator-run,
// per Andrei's native rule.

@MainActor
final class MoneyGateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// The live contract, with each field removable or changeable so a
    /// test can break exactly one thing at a time.
    private func status(
        monetisationEnabled: Bool = true,
        providerConfigured: Bool = true,
        publishableKey: String? = "pk_test_fixture",
        tipPlatformFee: String = "0",
        viewerIsDeveloper: String? = nil,
        money: String? = """
        {"tipsEnabled":true,"subscriptionsEnabled":true,"giftsEnabled":true,
         "quoteEnabled":true,"viewerEligibility":"eligible_adult",
         "countrySupported":true,"onboardingState":"ready",
         "tipCurrency":"GBP","tipPresetsMinor":[100,200,500],
         "tipMinimumMinor":100,"tipMaximumMinor":5000}
        """
    ) throws -> MonetisationStatus {
        var extra = ""
        if let publishableKey { extra += ",\"publishableKey\":\"\(publishableKey)\"" }
        if let money { extra += ",\"money\":\(money)" }
        if let viewerIsDeveloper { extra += ",\"viewerIsDeveloper\":\(viewerIsDeveloper)" }
        let text = """
        {"monetisationEnabled":\(monetisationEnabled),"provider":"stripe",
         "providerConfigured":\(providerConfigured),
         "payoutsEnabled":false,"payoutsReason":null,"creatorEnabled":false,
         "payoutAccountConnected":false,"currency":"GBP","creatorShare":0.7,
         "tipPlatformFee":\(tipPlatformFee),"payoutThresholdMinor":5000,
         "tiers":[],"balances":[]\(extra)}
        """
        return try GreenfieldValueDecoder.decode(
            MonetisationStatus.self,
            from: JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))
    }

    /// Today's real server shape: no key, no money object, switch off.
    private func todaysStatus(viewerIsDeveloper: String? = nil) throws -> MonetisationStatus {
        try status(
            monetisationEnabled: false, providerConfigured: false,
            publishableKey: nil, viewerIsDeveloper: viewerIsDeveloper, money: nil)
    }

    private func own(
        _ status: MonetisationStatus?, developer: Bool = false,
        fetchedAt: Date? = nil
    ) -> MoneyVisibility {
        MoneyGate.ownPanel(
            status: status, fetchedAt: fetchedAt ?? now,
            developerMode: developer, now: now)
    }

    private func entry(
        _ status: MonetisationStatus?,
        recipient: MoneyRecipientEligibility = .unknown,
        developer: Bool = false
    ) -> MoneyVisibility {
        MoneyGate.tipEntry(
            status: status, fetchedAt: now, recipient: recipient,
            developerMode: developer, now: now)
    }

    // MARK: Today

    func testTodaysServerIsInvisibleToANormalUser() throws {
        let today = try todaysStatus()
        XCTAssertNil(today.money, "The server sends no money capability yet")
        XCTAssertNil(today.publishableKey)
        XCTAssertEqual(own(today), .hidden)
        XCTAssertEqual(entry(today), .hidden)
        XCTAssertEqual(entry(today, recipient: .eligible), .hidden,
                       "Even an eligible creator cannot be tipped with no provider")
    }

    func testTodaysServerIsANotWorkingPreviewForADeveloper() throws {
        let today = try todaysStatus()
        XCTAssertEqual(own(today, developer: true), .developerPreview)
        XCTAssertEqual(entry(today, developer: true), .developerPreview)
        // No status at all -- not read yet, or the read failed -- is
        // hidden in every build: that account could be a minor.
        XCTAssertEqual(own(nil), .hidden)
        XCTAssertEqual(own(nil, developer: true), .hidden)
        XCTAssertEqual(entry(nil, developer: true), .hidden)
        XCTAssertEqual(
            MoneyGate.ownPanel(status: today, fetchedAt: nil,
                               developerMode: true, now: now),
            .hidden, "A status with no successful-read time is no preview")
    }

    func testADeveloperGetsThePanelAndTheTipEntriesAndANormalUserGetsNothing() throws {
        // 5410bd30, Andrei on a DEBUG phone: "don't see any options
        // for Money". The gate was never the fault -- every door and
        // Tip entry began hidden, so its body was empty, and SwiftUI
        // does not run `.task` for a view that is not there, so the
        // status read never happened. MoneyGateTaskAnchor keeps each
        // surface alive at zero size so the question is asked; this
        // pins the answers it gets, unchanged. Today's real server
        // shape, read successfully: a developer (DEBUG, or the fresh
        // server signal) gets the marked not-working panel and Tip
        // entries, a normal user gets nothing at all, and no read --
        // failed, stale or not yet -- is still nothing in any build,
        // because that account could be a minor.
        XCTAssertEqual(MoneyGateTaskAnchor.size, 0,
                       "The anchor asks the gate; it draws no space, row or hint")
        let today = try todaysStatus()
        XCTAssertEqual(own(today, developer: true), .developerPreview, "Panel door")
        XCTAssertEqual(entry(today, developer: true), .developerPreview, "Tip entries")
        let signalled = try todaysStatus(viewerIsDeveloper: "true")
        XCTAssertEqual(own(signalled), .developerPreview, "Release developer, panel")
        XCTAssertEqual(entry(signalled), .developerPreview, "Release developer, Tip")
        XCTAssertEqual(own(today), .hidden)
        XCTAssertEqual(entry(today), .hidden)
        XCTAssertEqual(own(nil, developer: true), .hidden, "A failed read is no preview")
        XCTAssertEqual(entry(nil, developer: true), .hidden)
        XCTAssertEqual(own(today, developer: true,
                           fetchedAt: now.addingTimeInterval(-301)), .hidden,
                       "A stale read is no preview either")
        // And the preview still carries no amount and pays nothing.
        XCTAssertNil(today.money?.usablePresetsMinor)
        XCTAssertFalse(MoneyGate.canConfirm(visibility: .developerPreview, quote: nil, now: now))
    }

    // MARK: The live contract, one broken field at a time

    func testTheWholeContractIsLive() throws {
        let live = try status()
        XCTAssertEqual(own(live), .live)
        XCTAssertEqual(entry(live, recipient: .eligible), .live)
    }

    func testEveryFieldOfTheContractIsRequired() throws {
        let broken: [(String, MonetisationStatus)] = [
            ("server switch off", try status(monetisationEnabled: false)),
            ("no provider", try status(providerConfigured: false)),
            ("no publishable key", try status(publishableKey: nil)),
            ("blank publishable key", try status(publishableKey: "  ")),
            ("a platform fee", try status(tipPlatformFee: "0.05")),
            ("no money object", try status(money: nil)),
            ("tips off", try status(money: #"{"tipsEnabled":false,"quoteEnabled":true,"viewerEligibility":"eligible_adult","countrySupported":true}"#)),
            ("tips absent", try status(money: #"{"quoteEnabled":true,"viewerEligibility":"eligible_adult","countrySupported":true}"#)),
            ("no quote", try status(money: #"{"tipsEnabled":true,"viewerEligibility":"eligible_adult","countrySupported":true}"#)),
            ("age unknown", try status(money: #"{"tipsEnabled":true,"quoteEnabled":true,"countrySupported":true}"#)),
            ("age unrecognised", try status(money: #"{"tipsEnabled":true,"quoteEnabled":true,"viewerEligibility":"probably_adult","countrySupported":true}"#)),
            ("country unsupported", try status(money: #"{"tipsEnabled":true,"quoteEnabled":true,"viewerEligibility":"eligible_adult","countrySupported":false}"#)),
            ("country absent", try status(money: #"{"tipsEnabled":true,"quoteEnabled":true,"viewerEligibility":"eligible_adult"}"#)),
        ]
        for (name, status) in broken {
            XCTAssertEqual(own(status), .hidden, name)
            XCTAssertEqual(entry(status, recipient: .eligible), .hidden, name)
            XCTAssertEqual(own(status, developer: true), .developerPreview,
                           "\(name): a developer may still look, marked not working")
        }
    }

    func testAMalformedFieldFailsClosedWithoutFailingTheStatus() throws {
        // One field of the wrong type must not take the Creator Dashboard
        // read down with it, and must never read as permission.
        let malformed = try status(money: #"{"tipsEnabled":"yes","quoteEnabled":true,"viewerEligibility":"eligible_adult","countrySupported":true}"#)
        XCTAssertNil(malformed.money?.tipsEnabled)
        XCTAssertEqual(own(malformed), .hidden)
        let notAnObject = try status(money: #""live""#)
        XCTAssertNil(notAnObject.money)
        XCTAssertEqual(own(notAnObject), .hidden)
    }

    func testAStaleOrUndatedStatusDecidesNothing() throws {
        let live = try status()
        XCTAssertEqual(
            MoneyGate.ownPanel(status: live, fetchedAt: nil,
                               developerMode: false, now: now),
            .hidden, "No fetch time, no permission")
        XCTAssertEqual(
            own(live, fetchedAt: now.addingTimeInterval(-MoneyGate.freshInterval - 1)),
            .hidden, "A kill switch must not be outlived by a cached copy")
        XCTAssertEqual(
            own(live, fetchedAt: now.addingTimeInterval(-MoneyGate.freshInterval)),
            .live)
        XCTAssertEqual(own(live, fetchedAt: now.addingTimeInterval(3600)), .hidden,
                       "A status from the future is not fresh")
    }

    // MARK: People

    func testAMinorSeesNothingInAnyBuild() throws {
        let minor = try status(money: #"{"tipsEnabled":true,"quoteEnabled":true,"viewerEligibility":"minor","countrySupported":true}"#)
        XCTAssertEqual(own(minor), .hidden)
        XCTAssertEqual(own(minor, developer: true), .hidden,
                       "An explicit minor answer outranks a developer build")
        XCTAssertEqual(entry(minor, recipient: .eligible, developer: true), .hidden)
    }

    func testTheViewersStatusNeverMakesACreatorTippable() throws {
        // The old identity row's bug, pinned: a fully live viewer status
        // says nothing about this creator. Without a per-creator probe
        // the answer is unknown, and unknown is absent.
        let live = try status()
        XCTAssertEqual(entry(live, recipient: .unknown), .hidden)
        XCTAssertEqual(entry(live, recipient: .ineligible), .hidden)
        XCTAssertEqual(entry(live, recipient: .eligible), .live)
    }

    // MARK: Tips only

    func testSubscriptionsAndGiftsStayInvisibleWhenTipsAreLive() throws {
        // The live fixture sends subscriptionsEnabled and giftsEnabled
        // true on purpose: v1 still shows neither, in either build.
        let live = try status()
        XCTAssertEqual(live.money?.subscriptionsEnabled, true)
        XCTAssertEqual(live.money?.giftsEnabled, true)
        for developer in [false, true] {
            XCTAssertEqual(
                MoneyGate.subscriptions(status: live, fetchedAt: now,
                                        developerMode: developer, now: now),
                .hidden)
            XCTAssertEqual(
                MoneyGate.gifts(status: live, fetchedAt: now,
                                developerMode: developer, now: now),
                .hidden)
        }
        XCTAssertFalse(CreatorDashboardPresentation.showsTiers(live))
        XCTAssertFalse(CreatorDashboardPresentation.showsSubscribers(live, liveCount: 3))
        XCTAssertFalse(MoneyGate.legacyPaymentSheetsMayPay,
                       "The quote-less sheets and the Stripe presenter behind them stay unreachable")
    }

    // MARK: Confirm needs a server quote

    func testConfirmNeedsALiveUnexpiredZeroFeeQuote() {
        let quote = MoneyTipQuote(
            currency: "GBP", tipMinor: 200, providerFeeMinor: 23,
            modulaFeeMinor: 0, totalPaidMinor: 223, amountReceivedMinor: 200,
            expiresAt: now.addingTimeInterval(120))
        XCTAssertTrue(MoneyGate.canConfirm(visibility: .live, quote: quote, now: now))
        XCTAssertFalse(MoneyGate.canConfirm(visibility: .live, quote: nil, now: now),
                       "No quote endpoint today, so no confirm")
        XCTAssertFalse(MoneyGate.canConfirm(visibility: .developerPreview, quote: quote, now: now),
                       "A preview never pays, quote or not")
        XCTAssertFalse(MoneyGate.canConfirm(visibility: .hidden, quote: quote, now: now))
        var expired = quote
        expired = MoneyTipQuote(
            currency: expired.currency, tipMinor: expired.tipMinor,
            providerFeeMinor: expired.providerFeeMinor,
            modulaFeeMinor: expired.modulaFeeMinor,
            totalPaidMinor: expired.totalPaidMinor,
            amountReceivedMinor: expired.amountReceivedMinor,
            expiresAt: now.addingTimeInterval(-1))
        XCTAssertFalse(MoneyGate.canConfirm(visibility: .live, quote: expired, now: now))
        let takingACut = MoneyTipQuote(
            currency: "GBP", tipMinor: 200, providerFeeMinor: 23,
            modulaFeeMinor: 10, totalPaidMinor: 233, amountReceivedMinor: 200,
            expiresAt: now.addingTimeInterval(120))
        XCTAssertFalse(MoneyGate.canConfirm(visibility: .live, quote: takingACut, now: now),
                       "modula takes exactly nothing from a tip")
    }

    // MARK: Server-sent amounts and states only

    func testPresetsAreTheServersOrNothing() throws {
        XCTAssertEqual(try todaysStatus().money?.usablePresetsMinor, nil)
        let live = try status()
        XCTAssertEqual(live.money?.usablePresetsMinor, [100, 200, 500])
        let unruly = try status(money: #"{"tipPresetsMinor":[0,-5,50,200,200,9000],"tipMinimumMinor":100,"tipMaximumMinor":5000}"#)
        XCTAssertEqual(unruly.money?.usablePresetsMinor, [200],
                       "Outside the server limits, duplicated or not positive: not offered")
        let absent = try status(money: #"{"tipsEnabled":true}"#)
        XCTAssertEqual(absent.money?.usablePresetsMinor, [],
                       "No presets sent, none invented")
    }

    func testOnboardingStatesAreTheServers() {
        XCTAssertEqual(MoneyOnboardingState(serverValue: "not_started"), .notStarted)
        XCTAssertEqual(MoneyOnboardingState(serverValue: "needs_information"), .needsInformation)
        XCTAssertEqual(MoneyOnboardingState(serverValue: "in_review"), .inReview)
        XCTAssertEqual(MoneyOnboardingState(serverValue: "ready"), .ready)
        XCTAssertEqual(MoneyOnboardingState(serverValue: "restricted"), .restricted)
        XCTAssertEqual(MoneyOnboardingState(serverValue: nil), .unknown)
        XCTAssertEqual(MoneyOnboardingState(serverValue: "enabled"), .unknown,
                       "The old creator flag is not provider onboarding")
    }

    func testActivityStatesAreHonestWords() {
        XCTAssertEqual(MoneyGate.activityLabel(serverStatus: "disputed"), "Disputed")
        XCTAssertEqual(MoneyGate.activityLabel(serverStatus: "failed"), "Failed — nothing charged")
        XCTAssertEqual(MoneyGate.activityLabel(serverStatus: "pending_payout"), "Pending payout")
        XCTAssertEqual(MoneyGate.activityLabel(serverStatus: "something_new"),
                       "Status not recognised", "Never dressed as success")
        XCTAssertTrue(MoneyGate.activityDetail(serverStatus: "disputed").contains("provider"))
    }

    func testDashboardAndStudioMoneyFollowTheSameGate() throws {
        // The dashboard/studio decision itself: today, loading, failed,
        // minor and stale are absent for a normal user; a successful
        // non-minor read is the DEBUG preview; only the whole fresh
        // contract is live, and only live may show a ledger amount.
        let today = try todaysStatus()
        func dash(_ st: MonetisationStatus?, _ at: Date?, _ dev: Bool) -> MoneyVisibility {
            CreatorDashboardPresentation.moneyVisibility(
                status: st, fetchedAt: at, developerMode: dev, now: now)
        }
        XCTAssertEqual(dash(today, now, false), .hidden)
        XCTAssertEqual(dash(nil, nil, false), .hidden, "Loading")
        XCTAssertEqual(dash(nil, nil, true), .hidden, "Failed read, even DEBUG")
        XCTAssertEqual(dash(today, now, true), .developerPreview)
        let minor = try status(money: #"{"viewerEligibility":"minor"}"#)
        XCTAssertEqual(dash(minor, now, true), .hidden)
        let live = try status()
        XCTAssertEqual(dash(live, now.addingTimeInterval(-301), false), .hidden, "Stale")
        XCTAssertEqual(dash(live, now, false), .live)
        for visibility in [MoneyVisibility.hidden, .developerPreview] {
            XCTAssertFalse(CreatorDashboardPresentation.showsBalance(live, visibility: visibility))
        }
    }

    func testAHiddenOrStalePanelDecisionRendersNothing() throws {
        // MoneyPanelHost re-fetches on open and MoneyPanelView guards on
        // this decision: hidden is the only input that draws nothing, and
        // a stale live snapshot re-gates to it for a normal user.
        let live = try status()
        XCTAssertEqual(own(live, fetchedAt: now.addingTimeInterval(-301)), .hidden)
        XCTAssertFalse(MoneyVisibility.hidden.isVisible)
        XCTAssertEqual(MoneyGate.activityLabel(serverStatus: "settled"), "Sent")
        XCTAssertEqual(MoneyGate.activityLabel(serverStatus: "settled", received: true), "Received")
    }

    func testTipReceiptDecodesWithAndWithoutAFeeBreakdown() throws {
        func tip(_ extra: String) throws -> Tip {
            try GreenfieldValueDecoder.decode(
                Tip.self,
                from: JSONDecoder().decode(JSONValue.self, from: Data("""
                {"tipId":"tip-1","creatorAccountId":"a","senderAccountId":"b",
                 "amountMinor":200,"currency":"GBP","message":null,
                 "status":"settled","provider":"stripe","providerReference":null,
                 "createdAt":"2026-12-17T10:00:00.000Z",
                 "updatedAt":"2026-12-17T10:00:00.000Z"\(extra)}
                """.utf8)))
        }
        let today = try tip("")
        XCTAssertNil(today.providerFeeMinor, "Today's server sends no breakdown")
        XCTAssertNil(today.counterpartyHandle, "An account id is never shown as a person")
        let quoted = try tip(#","providerFeeMinor":23,"modulaFeeMinor":0,"totalPaidMinor":223,"amountReceivedMinor":200"#)
        XCTAssertEqual(quoted.totalPaidMinor, 223)
        XCTAssertEqual(quoted.modulaFeeMinor, 0)
    }

    // MARK: Direct routes, the settings host, and recents (review 6390693949)

    func testADeepLinkParsesButGrantsNothing() throws {
        // The route shapes a posted or messaged link can produce. Parsing
        // is not permission: every one lands in MonetisationSettingsHost,
        // whose decision is pinned below.
        XCTAssertEqual(RouteRegistry.parse("/settings/monetisation"),
                       .settings(.monetisation(.root)))
        for (tail, route) in [("plans", MonetisationSettingsRoute.plans),
                              ("payouts", .payouts), ("invoices", .invoices),
                              ("dashboard", .dashboard)] {
            XCTAssertEqual(RouteRegistry.parse("/settings/monetisation/\(tail)"),
                           .settings(.monetisation(route)), tail)
        }
        XCTAssertEqual(
            ModulaIncomingLink.classify(
                try XCTUnwrap(URL(string: "https://modula.digital/settings/monetisation/payouts"))),
            .route(.settings(.monetisation(.payouts))))
        XCTAssertEqual(
            ModulaIncomingLink.classify(
                try XCTUnwrap(URL(string: "modula://settings/monetisation/payouts"))),
            .route(.settings(.monetisation(.payouts))))
    }

    func testTheSettingsHostDecisionHidesMoneyFromANormalUser() throws {
        func decide(_ route: MonetisationSettingsRoute, _ st: MonetisationStatus?,
                    _ at: Date?, _ dev: Bool) -> MoneySettingsRouteDecision {
            MoneyGate.settingsRoute(route, status: st, fetchedAt: at,
                                    developerMode: dev, now: now)
        }
        let today = try todaysStatus()
        let minor = try status(money: #"{"viewerEligibility":"minor"}"#)
        let live = try status()
        for route in [MonetisationSettingsRoute.root, .plans, .payouts] {
            XCTAssertEqual(decide(route, today, now, false), .hidden,
                           "\(route): normal user today, no money page")
            XCTAssertEqual(decide(route, minor, now, false), .hidden, "\(route): minor")
            XCTAssertEqual(decide(route, minor, now, true), .hidden,
                           "\(route): minor outranks DEBUG")
            XCTAssertEqual(decide(route, nil, nil, true), .hidden,
                           "\(route): loading or failed read, even DEBUG")
            XCTAssertEqual(decide(route, today, nil, true), .hidden,
                           "\(route): undated read")
            XCTAssertEqual(decide(route, today, now.addingTimeInterval(-301), true), .hidden,
                           "\(route): stale read is no preview either")
            XCTAssertEqual(decide(route, live, now.addingTimeInterval(-301), false), .hidden,
                           "\(route): stale live contract")
            XCTAssertEqual(decide(route, today, now, true), .developerPreview,
                           "\(route): DEBUG marked preview only, no amounts or ledger")
        }
        // Only the whole fresh contract is live, and plans has no live v1
        // page: tips on must not drag a subscription teaser in.
        XCTAssertEqual(decide(.root, live, now, false), .live)
        XCTAssertEqual(decide(.payouts, live, now, false), .live,
                       "The only host decision that may show the payouts ledger")
        XCTAssertEqual(decide(.plans, live, now, false), .hidden)
        // The explicit exceptions, in every state: insights gate their own
        // money sections, invoices are commerce / Premium billing.
        for st in [today, minor, live] {
            XCTAssertEqual(decide(.dashboard, st, now, false), .dashboardInsights)
            XCTAssertEqual(decide(.invoices, st, now, false), .commerceInvoices)
        }
        XCTAssertEqual(decide(.dashboard, nil, nil, false), .dashboardInsights)
        XCTAssertEqual(decide(.invoices, nil, nil, false), .commerceInvoices)
        // Stale decides nothing in any build, panel and tip entry included.
        XCTAssertEqual(own(today, developer: true, fetchedAt: now.addingTimeInterval(-301)),
                       .hidden)
    }

    func testRecentsNeverRecordOrOfferGatedMoneyRoutes() {
        let defaults = UserDefaults.standard
        let key = SettingsRecents.key
        let savedList = defaults.stringArray(forKey: key)
        let savedTimes = defaults.dictionary(forKey: key + ".times")
        defer {
            if let savedList { defaults.set(savedList, forKey: key) }
            else { defaults.removeObject(forKey: key) }
            if let savedTimes { defaults.set(savedTimes, forKey: key + ".times") }
            else { defaults.removeObject(forKey: key + ".times") }
        }
        SettingsRecents.clear()
        for route in [MonetisationSettingsRoute.root, .plans, .payouts] {
            XCTAssertTrue(MoneyGate.isGatedSettingsRoute(.monetisation(route)))
            SettingsRecents.record(.monetisation(route))
        }
        XCTAssertEqual(SettingsRecents.load().map(\.route), [],
                       "A deep link records no Monetisation or Payouts title")
        // An earlier build's stored list: gated routes are filtered on
        // load and pruned from storage, the exceptions and ordinary
        // pages stay.
        let seeded = [SettingsRoute.monetisation(.payouts), .monetisation(.root),
                      .monetisation(.plans), .monetisation(.invoices),
                      .monetisation(.dashboard), .appearance(.root)]
        defaults.set(seeded.map { RouteSerializer.serialize(.settings($0)) }, forKey: key)
        XCTAssertEqual(SettingsRecents.load().map(\.route),
                       [.monetisation(.invoices), .monetisation(.dashboard),
                        .appearance(.root)])
        XCTAssertEqual(defaults.stringArray(forKey: key)?.count, 3,
                       "Pruned, not kept around to resurface")
        XCTAssertFalse(MoneyGate.isGatedSettingsRoute(.monetisation(.dashboard)))
        XCTAssertFalse(MoneyGate.isGatedSettingsRoute(.monetisation(.invoices)))
    }

    func testSearchAndCommandsOfferNoMoneyRouteInRelease() {
        for query in ["monetisation", "payouts", "plans", "tips", "earnings"] {
            let routes = SettingsRegistry.search(query: query, includeDeveloper: false).map(\.route)
            XCTAssertFalse(routes.contains(where: MoneyGate.isGatedSettingsRoute), query)
        }
        let commandRoutes: [SettingsRoute] = SettingsRegistry
            .commands(signedIn: true, developerMode: false).compactMap {
                if case .settingsOpen(let route) = $0.action { return route }
                return nil
            }
        XCTAssertFalse(commandRoutes.contains(where: MoneyGate.isGatedSettingsRoute),
                       "Stored command recents resolve only against visible commands")
    }

    func testRegistryMoneyCopyIsTipsOnlyPreview() {
        // DEBUG-only rows still tell the truth: tips-only v1, no
        // subscriptions, tiers or gifts advertised in any subtitle,
        // reason or search term (PR #912 review 6391136363).
        XCTAssertEqual(SettingsRegistry.destination(for: .monetisation(.dashboard))?.subtitle,
                       "Insights and creator tools")
        for route in MonetisationSettingsRoute.allCases {
            guard let destination = SettingsRegistry.destination(for: .monetisation(route))
            else { return XCTFail("missing \(route)") }
            let copy = ([destination.subtitle, destination.unavailableReason ?? ""]
                + destination.searchTerms).joined(separator: " ").lowercased()
            for word in ["subscription", "tier", "gift", "wallet"] {
                XCTAssertFalse(copy.contains(word), "\(route) \(word): \(copy)")
            }
        }
    }
    // MARK: Server developer signal (viewerIsDeveloper)

    func testServerDeveloperTrueIsTheMarkedPreviewInRelease() throws {
        // Release is developerMode false throughout. Today's production
        // shape plus the one new field: no money object and so no age
        // assurance, which per #912 is exactly the non-minor read a
        // developer may look at, marked not working.
        let developer = try todaysStatus(viewerIsDeveloper: "true")
        XCTAssertEqual(developer.viewerIsDeveloper, true)
        XCTAssertEqual(own(developer), .developerPreview)
        XCTAssertEqual(entry(developer), .developerPreview)
        XCTAssertEqual(entry(developer, recipient: .eligible), .developerPreview,
                       "A developer signal is never live and never makes a creator tippable")
        XCTAssertEqual(
            CreatorDashboardPresentation.moneyVisibility(
                status: developer, fetchedAt: now, developerMode: false, now: now),
            .developerPreview)
        for route in [MonetisationSettingsRoute.root, .plans, .payouts] {
            XCTAssertEqual(
                MoneyGate.settingsRoute(route, status: developer, fetchedAt: now,
                                        developerMode: false, now: now),
                .developerPreview, "\(route): deep link gets the banner, no ledger")
        }
        // The preview pays nothing and drags nothing else in.
        XCTAssertFalse(MoneyGate.canConfirm(
            visibility: own(developer),
            quote: MoneyTipQuote(currency: "GBP", tipMinor: 200, providerFeeMinor: 23,
                                 modulaFeeMinor: 0, totalPaidMinor: 223,
                                 amountReceivedMinor: 200,
                                 expiresAt: now.addingTimeInterval(120)),
            now: now))
        XCTAssertEqual(MoneyGate.subscriptions(status: developer, fetchedAt: now,
                                               developerMode: false, now: now), .hidden)
        XCTAssertEqual(MoneyGate.gifts(status: developer, fetchedAt: now,
                                       developerMode: false, now: now), .hidden)
        // An explicit eligible adult with payments still off: same preview.
        let adult = try status(
            monetisationEnabled: false, providerConfigured: false,
            publishableKey: nil, viewerIsDeveloper: "true",
            money: #"{"viewerEligibility":"eligible_adult"}"#)
        XCTAssertEqual(own(adult), .developerPreview)
    }

    func testServerDeveloperFalseAbsentNullOrMalformedIsANormalUser() throws {
        // Absent is current production: it must decode, and hide.
        let absent = try todaysStatus()
        XCTAssertNil(absent.viewerIsDeveloper)
        XCTAssertEqual(own(absent), .hidden)
        for raw in ["false", "null", "\"true\"", "1", "{}"] {
            let st = try todaysStatus(viewerIsDeveloper: raw)
            XCTAssertNotEqual(st.viewerIsDeveloper, true, raw)
            XCTAssertEqual(own(st), .hidden, raw)
            XCTAssertEqual(entry(st, recipient: .eligible), .hidden, raw)
            XCTAssertEqual(
                MoneyGate.settingsRoute(.payouts, status: st, fetchedAt: now,
                                        developerMode: false, now: now),
                .hidden, raw)
        }
    }

    func testServerDeveloperStaleMinorOrFailedSeesNothing() throws {
        let developer = try todaysStatus(viewerIsDeveloper: "true")
        XCTAssertEqual(own(developer, fetchedAt: now.addingTimeInterval(-301)), .hidden,
                       "No cached developer status beyond the 300s freshness window")
        XCTAssertEqual(
            MoneyGate.ownPanel(status: developer, fetchedAt: nil,
                               developerMode: false, now: now),
            .hidden, "Undated is no preview")
        XCTAssertEqual(own(developer, fetchedAt: now.addingTimeInterval(-300)),
                       .developerPreview, "The window itself, no more")
        // Failed or not-yet read is nil, whatever the last identity was:
        // surfaces clear on a switch and a landed-after-switch read is
        // dropped in loadMoneyStatus, so nil is the only carry-over.
        XCTAssertEqual(own(nil), .hidden)
        XCTAssertEqual(entry(nil), .hidden)
        let minor = try status(
            viewerIsDeveloper: "true",
            money: #"{"tipsEnabled":true,"quoteEnabled":true,"viewerEligibility":"minor","countrySupported":true}"#)
        XCTAssertEqual(own(minor), .hidden, "An explicit minor outranks the server signal")
        XCTAssertEqual(own(minor, developer: true), .hidden)
        XCTAssertEqual(entry(minor, recipient: .eligible), .hidden)
        XCTAssertEqual(
            MoneyGate.settingsRoute(.root, status: minor, fetchedAt: now,
                                    developerMode: false, now: now),
            .hidden)
    }

    func testServerDeveloperNeverChangesLiveOrDebug() throws {
        // The whole fresh contract is live with or without the signal;
        // the signal alone never completes a broken contract.
        XCTAssertEqual(own(try status(viewerIsDeveloper: "true")), .live)
        XCTAssertEqual(own(try status(viewerIsDeveloper: "false")), .live)
        let broken = try status(providerConfigured: false, viewerIsDeveloper: "true")
        XCTAssertEqual(own(broken), .developerPreview, "Preview, not live")
        // DEBUG behaviour preserved when the field is absent or false.
        XCTAssertEqual(own(try todaysStatus(), developer: true), .developerPreview)
        XCTAssertEqual(own(try todaysStatus(viewerIsDeveloper: "false"), developer: true),
                       .developerPreview)
    }
}
