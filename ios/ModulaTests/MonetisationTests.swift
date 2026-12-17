import XCTest
@testable import Modula

// MARK: - Creator monetisation (P2) — pure-logic tests
//
// No network, no UI: contract decoding against the real server shapes
// (PR #367), the clientSecret confirmation rule, the tip minimum, the
// not-live 404 rule, and the dashboard route round-trip.

@MainActor
final class MonetisationTests: XCTestCase {
    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    // MARK: Contract decoding — server shapes (PR #367)

    func testMonetisationStatusDecodes() throws {
        let status = try GreenfieldValueDecoder.decode(
            MonetisationStatus.self,
            from: json("""
            {"monetisationEnabled":true,"provider":"stripe","providerConfigured":true,
             "payoutsEnabled":true,"payoutsReason":null,"creatorEnabled":true,
             "payoutAccountConnected":false,"currency":"USD","creatorShare":0.7,
             "tipPlatformFee":0,"payoutThresholdMinor":5000,
             "tiers":[{"id":"supporter","name":"Supporter","priceMinor":299,"currency":"USD","perks":["Badge"]},
                      {"id":"superfan","name":"Super Fan","priceMinor":999,"currency":"USD","perks":["Badge","Shout-out"]}],
             "balances":[{"currency":"USD","amountMinor":12345}]}
            """)
        )
        XCTAssertTrue(status.creatorEnabled)
        XCTAssertEqual(status.tiers.count, 2)
        XCTAssertEqual(status.tiers.first?.formattedPrice, SettingsMoney.format(minor: 299, currency: "USD"))
        XCTAssertEqual(SettingsMoney.format(minor: 299, currency: "USD", locale: Locale(identifier: "en_GB")), "US$2.99")
        XCTAssertEqual(status.balances.first?.formattedAmount, SettingsMoney.format(minor: 12345, currency: "USD"))
        XCTAssertNil(status.publishableKey, "The server does not send a publishable key yet")
    }

    func testCreatorSubscriptionDecodes() throws {
        let subscription = try GreenfieldValueDecoder.decode(
            CreatorSubscription.self,
            from: json("""
            {"subscriptionId":"sub-1","fanAccountId":"a-fan","creatorAccountId":"a-creator",
             "tierId":"supporter","status":"active","provider":"stripe","providerReference":"sub_1",
             "currentPeriodStart":null,"currentPeriodEnd":"2026-12-31T00:00:00.000Z",
             "cancelAtPeriodEnd":false,"createdAt":"2026-12-01T00:00:00.000Z",
             "updatedAt":"2026-12-01T00:00:00.000Z","creatorHandle":"ada","fanHandle":null}
            """)
        )
        XCTAssertTrue(subscription.isLive)
        XCTAssertEqual(subscription.creatorHandle, "ada")
        XCTAssertNotNil(subscription.renewsDate)
        let cancelled = try GreenfieldValueDecoder.decode(
            CreatorSubscription.self,
            from: json("""
            {"subscriptionId":"sub-2","fanAccountId":"a-fan","creatorAccountId":"a-creator",
             "tierId":"supporter","status":"cancelled","provider":"stripe","providerReference":null,
             "currentPeriodStart":null,"currentPeriodEnd":null,
             "cancelAtPeriodEnd":false,"createdAt":"2026-12-01T00:00:00.000Z",
             "updatedAt":"2026-12-01T00:00:00.000Z","creatorHandle":"ada","fanHandle":null}
            """)
        )
        XCTAssertFalse(cancelled.isLive, "A cancelled subscription is not live")
    }

    func testGiftCatalogueDecodes() throws {
        let response = try GreenfieldValueDecoder.decode(
            GiftCatalogueResponse.self,
            from: json(#"{"currency":"USD","gifts":[{"giftId":"g-rose","code":"rose","name":"Rose","priceMinor":100,"currency":"USD"},{"giftId":"g-star","code":"star","name":"Star","priceMinor":500,"currency":"USD"}]}"#)
        )
        XCTAssertEqual(response.gifts.count, 2)
        XCTAssertEqual(response.gifts[0].id, "g-rose", "The gift id is the server giftId")
        XCTAssertEqual(response.gifts[0].formattedPrice, SettingsMoney.format(minor: 100, currency: "USD"))
    }

    // MARK: ClientSecret confirmation rule

    func testPaymentNeedsConfirmationOnlyWhenTheServerSaysSo() throws {
        let needsConfirmation = try GreenfieldValueDecoder.decode(
            SubscriptionPayment.self,
            from: json(#"{"subscription":{"subscriptionId":"sub-1","fanAccountId":"a-fan","creatorAccountId":"a-creator","tierId":"supporter","status":"pending_payment","provider":"stripe","providerReference":"sub_1","currentPeriodStart":null,"currentPeriodEnd":null,"cancelAtPeriodEnd":false,"createdAt":"2026-12-01T00:00:00.000Z","updatedAt":"2026-12-01T00:00:00.000Z","creatorHandle":"ada","fanHandle":null},"clientSecret":"pi_secret","provider":"stripe"}"#)
        )
        XCTAssertTrue(needsConfirmation.needsConfirmation)
        let noPaymentNeeded = try GreenfieldValueDecoder.decode(
            TipPayment.self,
            from: json(#"{"tip":{"tipId":"tip-1","creatorAccountId":"a-creator","senderAccountId":"a-fan","amountMinor":500,"currency":"USD","message":null,"status":"settled","provider":"stripe","providerReference":"pi_1","createdAt":"2026-12-01T00:00:00.000Z","updatedAt":"2026-12-01T00:00:00.000Z"},"clientSecret":null,"provider":"stripe"}"#)
        )
        XCTAssertFalse(noPaymentNeeded.needsConfirmation, "No secret to present — but that alone is never success; the row must be refetched")
    }

    // MARK: Tip minimum (server single-payment floor, 50 minor)

    func testTipMinimumMinor() {
        XCTAssertFalse(MonetisationTipRules.isValidAmount(49), "Below the server floor")
        XCTAssertTrue(MonetisationTipRules.isValidAmount(50), "At the floor")
        XCTAssertTrue(MonetisationTipRules.isValidAmount(500))
    }

    // MARK: Availability rules

    func testNotLiveMeansRoute404Only() {
        XCTAssertTrue(MonetisationAvailability.isNotLive(APIError.rejected(404, "ROUTE_NOT_FOUND")))
        XCTAssertFalse(MonetisationAvailability.isNotLive(APIError.rejected(401, "UNAUTHENTICATED")))
        XCTAssertFalse(MonetisationAvailability.isNotLive(APIError.rejected(500, "SERVER_ERROR")))
        XCTAssertFalse(MonetisationAvailability.isNotLive(APIError.invalidResponse))
    }

    // MARK: Dashboard route

    func testCreatorDashboardRouteRoundTrips() {
        let route = AppRoute.settings(.monetisation(.dashboard))
        XCTAssertEqual(RouteParser.parse(RouteSerializer.serialize(route)), route)
        XCTAssertEqual(RouteSerializer.serialize(route), "/settings/monetisation/dashboard")
    }

    // MARK: Audit 17 — CTA gate

    private func status(enabled: Bool, configured: Bool, key: String?) throws -> MonetisationStatus {
        let keyField = key.map { ",\"publishableKey\":\"\($0)\"" } ?? ""
        return try GreenfieldValueDecoder.decode(
            MonetisationStatus.self,
            from: json("""
            {"monetisationEnabled":\(enabled),"provider":"stripe","providerConfigured":\(configured),
             "payoutsEnabled":false,"payoutsReason":null,"creatorEnabled":false,
             "payoutAccountConnected":false,"currency":"USD","creatorShare":0.7,
             "tipPlatformFee":0,"payoutThresholdMinor":5000,
             "tiers":[{"id":"supporter","name":"Supporter","priceMinor":299,"currency":"USD","perks":[]}],
             "balances":[]\(keyField)}
            """)
        )
    }

    func testPaymentCTAsNeedEnabledProviderAndKey() throws {
        XCTAssertTrue(try status(enabled: true, configured: true, key: "pk_test_1").canAcceptPayments)
        XCTAssertFalse(try status(enabled: false, configured: true, key: "pk_test_1").canAcceptPayments, "Off server-side")
        XCTAssertFalse(try status(enabled: true, configured: false, key: "pk_test_1").canAcceptPayments, "No provider")
        XCTAssertFalse(try status(enabled: true, configured: true, key: nil).canAcceptPayments, "Today's server: no publishable key, so no CTA")
        XCTAssertFalse(try status(enabled: true, configured: true, key: "  ").canAcceptPayments, "Blank key")
        XCTAssertFalse(try status(enabled: false, configured: false, key: nil).canAcceptPayments)
    }

    // MARK: Audit 17 — settlement is the only success

    func testSubscriptionConfirmationOnlyActiveIsSuccess() {
        XCTAssertEqual(MonetisationPaymentConfirmation.subscription(status: "active"), .confirmed)
        XCTAssertEqual(MonetisationPaymentConfirmation.subscription(status: "pending_payment"), .pending)
        XCTAssertEqual(MonetisationPaymentConfirmation.subscription(status: "past_due"), .pending)
        XCTAssertEqual(MonetisationPaymentConfirmation.subscription(status: "cancelling"), .failed, "A pending row can be cancelled; cancelling never proves payment")
        XCTAssertEqual(MonetisationPaymentConfirmation.subscription(status: "cancelled"), .failed)
        XCTAssertEqual(MonetisationPaymentConfirmation.subscription(status: nil), .pending, "Row not visible yet")
        XCTAssertEqual(MonetisationPaymentConfirmation.subscription(status: "something_new"), .pending)
    }

    func testSinglePaymentConfirmationOnlySettledIsSuccess() {
        XCTAssertEqual(MonetisationPaymentConfirmation.singlePayment(status: "settled"), .confirmed)
        XCTAssertEqual(MonetisationPaymentConfirmation.singlePayment(status: "pending_payment"), .pending)
        XCTAssertEqual(MonetisationPaymentConfirmation.singlePayment(status: "failed"), .failed)
        XCTAssertEqual(MonetisationPaymentConfirmation.singlePayment(status: "refunded"), .failed)
        XCTAssertEqual(MonetisationPaymentConfirmation.singlePayment(status: nil), .pending)
        XCTAssertEqual(MonetisationPaymentConfirmation.postGift(isListedAsSettled: true), .confirmed)
        XCTAssertEqual(MonetisationPaymentConfirmation.postGift(isListedAsSettled: false), .pending, "Absence from the settled list proves nothing")
    }

    func testNilSecretPendingRowIsNotSuccess() throws {
        let payment = try GreenfieldValueDecoder.decode(
            TipPayment.self,
            from: json(#"{"tip":{"tipId":"tip-1","creatorAccountId":"a-creator","senderAccountId":"a-fan","amountMinor":500,"currency":"USD","message":null,"status":"pending_payment","provider":"stripe","providerReference":"pi_1","createdAt":"2026-12-01T00:00:00.000Z","updatedAt":"2026-12-01T00:00:00.000Z"},"clientSecret":null,"provider":"stripe"}"#)
        )
        XCTAssertFalse(payment.needsConfirmation)
        XCTAssertEqual(MonetisationPaymentConfirmation.singlePayment(status: payment.tip.status), .pending)
        let empty = try GreenfieldValueDecoder.decode(
            GiftPayment.self,
            from: json(#"{"gift":{"giftId":"gift-1","creatorAccountId":"a-creator","senderAccountId":"a-fan","catalogueGiftId":"g-rose","targetKind":"post","targetId":"p-1","quantity":1,"amountMinor":100,"currency":"USD","status":"pending_payment","provider":"stripe","providerReference":null,"createdAt":"2026-12-01T00:00:00.000Z","updatedAt":"2026-12-01T00:00:00.000Z"},"clientSecret":"","provider":"stripe"}"#)
        )
        XCTAssertFalse(empty.needsConfirmation, "An empty secret is no secret")
    }

    func testSettlementRefetchShapesDecode() throws {
        let tips = try GreenfieldValueDecoder.decode(
            TipsResponse.self,
            from: json(#"{"role":"sent","items":[{"tipId":"tip-1","creatorAccountId":"a-creator","senderAccountId":"a-fan","amountMinor":500,"currency":"USD","message":null,"status":"settled","provider":"stripe","providerReference":"pi_1","createdAt":"2026-12-01T00:00:00.000Z","updatedAt":"2026-12-01T00:00:00.000Z"}]}"#)
        )
        XCTAssertEqual(tips.items.first?.tipId, "tip-1")
        let gifts = try GreenfieldValueDecoder.decode(
            PostGiftsResponse.self,
            from: json(#"{"items":[{"giftId":"gift-1","senderHandle":"ada","catalogueGiftId":"g-rose","quantity":2,"amountMinor":200,"currency":"USD","createdAt":"2026-12-01T00:00:00.000Z"}]}"#)
        )
        XCTAssertTrue(gifts.items.contains { $0.giftId == "gift-1" })
    }

    func testPollerWaitsForSettlementAndNeverInventsIt() async {
        let settles = ConfirmationScript([.pending, nil, .confirmed])
        let confirmed = await MonetisationSettlementPoller.poll(attempts: 6, delay: .zero) { try await settles.next() }
        XCTAssertEqual(confirmed, .confirmed, "A throwing refetch is pending, then the settled row wins")
        let never = ConfirmationScript([.pending, nil, .pending])
        let pending = await MonetisationSettlementPoller.poll(attempts: 3, delay: .zero) { try await never.next() }
        XCTAssertEqual(pending, .pending, "Exhausted polling is unconfirmed, not success or failure")
        let fails = ConfirmationScript([.pending, .failed, .confirmed])
        let failed = await MonetisationSettlementPoller.poll(attempts: 6, delay: .zero) { try await fails.next() }
        XCTAssertEqual(failed, .failed, "A definite server answer stops the poll")
    }

    func testPendingSubscriptionIsNotLabelledSubscribed() throws {
        func subscription(_ status: String) throws -> CreatorSubscription {
            try GreenfieldValueDecoder.decode(
                CreatorSubscription.self,
                from: json("""
                {"subscriptionId":"sub-1","fanAccountId":"a-fan","creatorAccountId":"a-creator",
                 "tierId":"supporter","status":"\(status)","provider":"stripe","providerReference":null,
                 "currentPeriodStart":null,"currentPeriodEnd":null,"cancelAtPeriodEnd":false,
                 "createdAt":"2026-12-01T00:00:00.000Z","updatedAt":"2026-12-01T00:00:00.000Z",
                 "creatorHandle":"ada","fanHandle":null}
                """)
            )
        }
        XCTAssertEqual(try subscription("active").viewerStatusLabel, "Subscribed")
        XCTAssertEqual(try subscription("pending_payment").viewerStatusLabel, "Payment pending")
        XCTAssertEqual(try subscription("cancelling").viewerStatusLabel, "Cancelling")
        XCTAssertEqual(try subscription("past_due").viewerStatusLabel, "Past due")
        // The disabled button for the current tier must not contradict
        // the row above it: only a settled, active row is subscribed.
        XCTAssertEqual(try subscription("active").currentSubscriptionButtonLabel, "You're subscribed")
        XCTAssertEqual(try subscription("pending_payment").currentSubscriptionButtonLabel, "Payment pending")
        XCTAssertEqual(try subscription("cancelling").currentSubscriptionButtonLabel, "Cancelling")
        XCTAssertEqual(try subscription("past_due").currentSubscriptionButtonLabel, "Past due")
    }
}

/// Scripted settlement refetches; nil means the refetch threw.
private actor ConfirmationScript {
    private var results: [MonetisationPaymentConfirmation?]
    init(_ results: [MonetisationPaymentConfirmation?]) { self.results = results }
    func next() throws -> MonetisationPaymentConfirmation {
        guard !results.isEmpty, let result = results.removeFirst() else {
            throw APIError.invalidResponse
        }
        return result
    }
}

// MARK: - Creator Studio Performance window (screen customisation slice 4)
//
// Pure logic only, in this existing file because project.pbxproj is owned
// by other open PRs and there is no Creator test file. The window choice
// may only ever be the two `days` values the screen already requested.

@MainActor
final class CreatorPerformanceWindowTests: XCTestCase {
    func testOnlyTheTwoAlreadyRequestedWindowsExist() {
        XCTAssertEqual(CreatorPerformanceWindow.allCases.map(\.days), [7, 28])
        XCTAssertEqual(CreatorPerformanceWindow.standard, .twentyEightDays, "The default is the window Performance always showed")
        XCTAssertNil(CreatorPerformanceWindow(rawValue: 90), "90 days is not verified for this surface")
    }

    func testStoredValueFallsBackToStandard() {
        XCTAssertEqual(CreatorPerformanceWindow.stored(7), .sevenDays)
        XCTAssertEqual(CreatorPerformanceWindow.stored(28), .twentyEightDays)
        for unknown in [0, 1, 30, 90, -7] {
            XCTAssertEqual(CreatorPerformanceWindow.stored(unknown), .standard, "\(unknown) must not reach the server")
        }
    }

    func testPathsAndLabelsMoveTogether() {
        XCTAssertEqual(CreatorPerformanceWindow.sevenDays.insightsPath, "/v1/creator/insights?days=7")
        XCTAssertEqual(CreatorPerformanceWindow.twentyEightDays.insightsPath, "/v1/creator/insights?days=28")
        XCTAssertEqual(CreatorPerformanceWindow.sevenDays.periodLabel, "Last 7 days")
        XCTAssertEqual(CreatorPerformanceWindow.twentyEightDays.menuLabel, "28 days")
    }

    func testResponseMustBeTheWindowAskedFor() {
        XCTAssertTrue(CreatorPerformanceWindow.sevenDays.accepts(responseDays: 7))
        XCTAssertFalse(CreatorPerformanceWindow.sevenDays.accepts(responseDays: 28))
        XCTAssertFalse(CreatorPerformanceWindow.twentyEightDays.accepts(responseDays: 90))
    }

    func testFailureNeverRelabelsTheLastTrueCopy() {
        XCTAssertEqual(
            CreatorPerformanceWindow.failureMessage(requested: .sevenDays, showing: .twentyEightDays),
            "Couldn’t load the last 7 days. Showing the last 28 days."
        )
        XCTAssertEqual(
            CreatorPerformanceWindow.failureMessage(requested: .twentyEightDays, showing: .sevenDays),
            "Couldn’t load the last 28 days. Showing the last 7 days."
        )
        XCTAssertEqual(
            CreatorPerformanceWindow.failureMessage(requested: .sevenDays, showing: .sevenDays),
            "Couldn’t refresh the last 7 days. Showing the last copy loaded."
        )
        XCTAssertEqual(
            CreatorPerformanceWindow.failureMessage(requested: .sevenDays, showing: nil),
            "Couldn’t load insights for the last 7 days. Pull to try again."
        )
    }
}

// MARK: - Creator dashboard overhaul (2026-12-17)
//
// Pure logic only. The three windows are the production insights route's
// own INSIGHT_WINDOWS (settings-v2, production dc372af9: 7, 28, 90) —
// Creator Studio keeps its two, the dashboard may ask for all three
// because the server bound is now verified. The money gates are the
// honesty rules: no balance, subscriber or tier section, enable
// button or can-subscribe claim is invented around payments the
// full canAcceptPayments gate would refuse.

@MainActor
final class CreatorDashboardTests: XCTestCase {
    func testWindowsAreExactlyTheProductionOnes() {
        XCTAssertEqual(CreatorDashboardWindow.allCases.map(\.days), [7, 28, 90])
        XCTAssertEqual(CreatorDashboardWindow.standard, .twentyEightDays)
        XCTAssertEqual(CreatorDashboardWindow.ninetyDays.insightsPath, "/v1/creator/insights?days=90")
        for unknown in [0, 1, 30, 365, -7] {
            XCTAssertEqual(CreatorDashboardWindow.stored(unknown), .standard, "\(unknown) must not reach the server")
        }
        XCTAssertTrue(CreatorDashboardWindow.ninetyDays.accepts(responseDays: 90))
        XCTAssertFalse(CreatorDashboardWindow.ninetyDays.accepts(responseDays: 28))
    }

    func testFailureNeverRelabelsTheLastTrueCopy() {
        XCTAssertEqual(
            CreatorDashboardWindow.failureMessage(requested: .ninetyDays, showing: .twentyEightDays),
            "Couldn’t load the last 90 days. Showing the last 28 days.")
        XCTAssertEqual(
            CreatorDashboardWindow.failureMessage(requested: .sevenDays, showing: nil),
            "Couldn’t load insights for the last 7 days. Pull to try again.")
    }

    /// A status in the real server shape, so the gates below run through
    /// canAcceptPayments itself rather than a hand-fed boolean.
    private func status(
        monetisationEnabled: Bool = true,
        providerConfigured: Bool = true,
        publishableKey: String? = "pk_test_1",
        creatorEnabled: Bool = false,
        balances: String = "[]"
    ) throws -> MonetisationStatus {
        let keyField = publishableKey.map { ",\"publishableKey\":\"\($0)\"" } ?? ""
        return try GreenfieldValueDecoder.decode(
            MonetisationStatus.self,
            from: JSONDecoder().decode(JSONValue.self, from: Data("""
            {"monetisationEnabled":\(monetisationEnabled),"provider":"stripe",
             "providerConfigured":\(providerConfigured),
             "payoutsEnabled":false,"payoutsReason":null,"creatorEnabled":\(creatorEnabled),
             "payoutAccountConnected":false,"currency":"USD","creatorShare":0.7,
             "tipPlatformFee":0,"payoutThresholdMinor":5000,
             "tiers":[{"id":"supporter","name":"Supporter","priceMinor":299,"currency":"USD","perks":[]}],
             "balances":\(balances)\(keyField)}
            """.utf8)))
    }

    func testServerDisabledMonetisationHasNoEnableButton() throws {
        // Production today: the server switch is off, so the enable route
        // would only answer CAPABILITY_DISABLED. No button, and no claim
        // that a choice was saved, whatever else the status carries.
        for disabled in [
            try status(monetisationEnabled: false, providerConfigured: false, publishableKey: nil),
            try status(monetisationEnabled: false),
            try status(monetisationEnabled: false, creatorEnabled: true),
        ] {
            let state = CreatorDashboardPresentation.monetisationState(disabled)
            XCTAssertEqual(state, .notEnabledOnServer)
            XCTAssertFalse(state.showsEnableButton, "A disabled server gets no dead button")
        }
        // An enabled server may be asked, payments ready or not: enabling
        // then really does save the choice.
        let offReady = CreatorDashboardPresentation.monetisationState(try status())
        XCTAssertEqual(offReady, .offPaymentsAvailable)
        XCTAssertTrue(offReady.showsEnableButton)
        let offKeyless = CreatorDashboardPresentation.monetisationState(
            try status(publishableKey: nil))
        XCTAssertEqual(offKeyless, .offPaymentsUnavailable)
        XCTAssertTrue(offKeyless.showsEnableButton)
        XCTAssertEqual(
            CreatorDashboardPresentation.monetisationState(try status(creatorEnabled: true)),
            .onPaymentsAvailable)
        XCTAssertEqual(
            CreatorDashboardPresentation.monetisationState(
                try status(publishableKey: nil, creatorEnabled: true)),
            .onPaymentsUnavailable,
            "Configured but keyless is never people can subscribe")
    }

    func testMoneySectionsNeedTheFullPaymentGate() throws {
        // Every way payments can be unavailable, including the two a
        // providerConfigured-only gate would have waved through.
        let unavailable = [
            try status(monetisationEnabled: false),
            try status(publishableKey: nil),
            try status(publishableKey: "  "),
            try status(providerConfigured: false),
        ]
        for status in unavailable {
            XCTAssertFalse(CreatorDashboardPresentation.showsBalance(status, visibility: .hidden),
                           "An empty ledger with no way to pay is not a Balance card")
            XCTAssertFalse(CreatorDashboardPresentation.showsSubscribers(status, liveCount: 0))
            XCTAssertFalse(CreatorDashboardPresentation.showsTiers(status),
                           "Priced tiers never show without the full gate")
            XCTAssertFalse(CreatorDashboardPresentation.showsSubscribers(status, liveCount: 2),
                           "Subscriptions are not modula Money v1, whatever rows return")
        }
        let withLedger = try status(
            monetisationEnabled: false,
            balances: "[{\"currency\":\"USD\",\"amountMinor\":12345}]")
        XCTAssertFalse(CreatorDashboardPresentation.showsBalance(withLedger, visibility: .hidden),
                       "A non-empty internal ledger never leaks Money to a normal user")
        XCTAssertFalse(CreatorDashboardPresentation.showsBalance(withLedger, visibility: .developerPreview),
                       "No amount in a developer preview")
        XCTAssertTrue(CreatorDashboardPresentation.showsBalance(withLedger, visibility: .live),
                      "Only live, with real rows")
        let ready = try status()
        XCTAssertFalse(CreatorDashboardPresentation.showsBalance(ready, visibility: .live),
                       "A configured provider alone gets no empty earnings card")
        XCTAssertFalse(CreatorDashboardPresentation.showsSubscribers(ready, liveCount: 0),
                       "Subscriptions stay invisible even when payments can be accepted")
        XCTAssertFalse(CreatorDashboardPresentation.showsTiers(ready),
                       "Tiers are not tips-only v1")
    }

    func testDailyBarsAreTheRealSeriesOrNothing() {
        XCTAssertEqual(CreatorDashboardPresentation.barFractions([0, 5, 10]), [0, 0.5, 1])
        XCTAssertEqual(CreatorDashboardPresentation.barFractions([0, 0, 0]), [0, 0, 0],
                       "An all-zero window must not draw a chart")
        XCTAssertEqual(CreatorDashboardPresentation.barFractions([]), [])
    }

    func testTrackingNoteNamesWhatIsAndIsNotMeasured() {
        let untracked = CreatorDashboardPresentation.trackingNote(
            viewTrackingSince: nil, notTracked: ["impressions"])
        XCTAssertTrue(untracked.contains("start counting"))
        XCTAssertTrue(untracked.contains("Raw impressions aren’t measured."))
        let tracked = CreatorDashboardPresentation.trackingNote(
            viewTrackingSince: "2026-12-01", notTracked: ["impressions"])
        XCTAssertTrue(tracked.contains("one viewer a day"))
        XCTAssertFalse(CreatorDashboardPresentation.trackingNote(
            viewTrackingSince: nil, notTracked: []).contains("impressions"),
            "The note follows the server list, not a hardcoded claim")
    }

    func testTopPostMetaOnlyNamesWhatHappened() throws {
        let post = try GreenfieldValueDecoder.decode(
            CreatorInsightsResponse.TopPost.self,
            from: JSONDecoder().decode(JSONValue.self, from: Data(
                #"{"postId":"p1","kind":"post","excerpt":"Hello","createdAt":"2026-12-16T00:00:00.000Z","likes":2,"reactions":1,"replies":0,"reposts":0,"shares":1,"saves":0,"views":9}"#.utf8)))
        XCTAssertEqual(CreatorDashboardPresentation.topPostMeta(post), "2 likes · 1 reaction · 1 share · 9 views",
                       "Reactions are never folded into the likes count")
    }

    func testTrendComparesEqualDaysAndNamesThem() {
        // 7 days: first 3 against last 3, the middle day in neither side.
        // The old shared helper compared 3 days with 4, so a flat week
        // read as up a third.
        XCTAssertEqual(CreatorDashboardPresentation.trendLabel([1, 1, 1, 1, 1, 1, 1]),
                       "Flat in last 3 days vs first 3 days")
        XCTAssertEqual(CreatorDashboardPresentation.trendLabel([1, 1, 1, 100, 2, 2, 2]),
                       "Up 100% in last 3 days vs first 3 days",
                       "The middle day belongs to neither side")
        XCTAssertEqual(CreatorDashboardPresentation.trendLabel([2, 2, 1, 1]),
                       "Down 50% in last 2 days vs first 2 days")
        XCTAssertNil(CreatorDashboardPresentation.trendLabel([0, 0, 5, 5]),
                     "No baseline, no percentage")
        XCTAssertNil(CreatorDashboardPresentation.trendLabel([5]))
        XCTAssertNil(CreatorDashboardPresentation.trendLabel([]))
    }

    func testCountsAreNeverPagesDressedAsTotals() {
        XCTAssertEqual(CreatorDashboardPresentation.channelsSubtitle(count: 20, hasMore: true, followers: 999),
                       "20+ channels you own", "One page never sums followers as a total")
        XCTAssertEqual(CreatorDashboardPresentation.channelsSubtitle(count: 1, hasMore: false, followers: 0),
                       "1 channel you own")
        XCTAssertEqual(CreatorDashboardPresentation.channelsSubtitle(count: 0, hasMore: false, followers: 0),
                       "Start a broadcast channel")
        XCTAssertEqual(CreatorDashboardPresentation.repliesSubtitle(waiting: 5, hasMore: true), "5+ replies waiting")
        XCTAssertEqual(CreatorDashboardPresentation.repliesSubtitle(waiting: 1, hasMore: false), "1 reply waiting")
        XCTAssertEqual(CreatorDashboardPresentation.repliesSubtitle(waiting: 0, hasMore: false),
                       "No comments or mentions waiting")
        XCTAssertEqual(CreatorDashboardPresentation.repliesSubtitle(waiting: 0, hasMore: true),
                       "None unread in the latest replies; older ones may be waiting",
                       "Zero on the first pages with a cursor left is not none waiting")
        XCTAssertEqual(CreatorDashboardPresentation.draftsSubtitle(posts: 0, stories: 0), "Nothing saved yet")
        XCTAssertEqual(CreatorDashboardPresentation.draftsSubtitle(posts: 2, stories: 1), "2 posts · 1 story waiting")
    }
}
