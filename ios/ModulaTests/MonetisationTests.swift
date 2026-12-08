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
        XCTAssertEqual(status.tiers.first?.formattedPrice, SettingsMoney.format(minor: 299, currency: "USD", locale: Locale(identifier: "en_GB")))
        XCTAssertEqual(status.balances.first?.formattedAmount, SettingsMoney.format(minor: 12345, currency: "USD", locale: Locale(identifier: "en_GB")))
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
        XCTAssertEqual(response.gifts[0].formattedPrice, SettingsMoney.format(minor: 100, currency: "USD", locale: Locale(identifier: "en_GB")))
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
        XCTAssertFalse(noPaymentNeeded.needsConfirmation, "A null clientSecret means no payment was needed")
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
}
