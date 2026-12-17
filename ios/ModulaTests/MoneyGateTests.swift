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
    private func todaysStatus() throws -> MonetisationStatus {
        try status(
            monetisationEnabled: false, providerConfigured: false,
            publishableKey: nil, money: nil)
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
        // No status at all (offline, 404, signed-out read) is the same:
        // hidden for a normal user, preview only in a developer build.
        XCTAssertEqual(own(nil), .hidden)
        XCTAssertEqual(own(nil, developer: true), .developerPreview)
        XCTAssertEqual(entry(nil), .hidden)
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
}
