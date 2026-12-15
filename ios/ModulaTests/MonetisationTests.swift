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
