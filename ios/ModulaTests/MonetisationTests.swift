import XCTest
@testable import Modula

// MARK: - Creator monetisation (P2) — pure-logic tests
//
// No network, no UI: tier price validation, contract decoding, checkout
// handling, the not-live 404 rule, and the dashboard route round-trip.

@MainActor
final class MonetisationTests: XCTestCase {
    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private func draft(name: String = "Supporter", priceMajor: String = "4.99") -> TierDraft {
        var draft = TierDraft(currency: "GBP")
        draft.name = name
        draft.priceMajor = priceMajor
        return draft
    }

    // MARK: Tier price validation ($0.99-$99.99 band)

    func testTierPriceBandEdges() {
        XCTAssertEqual(draft(priceMajor: "0.99").priceMinor, 99)
        XCTAssertEqual(draft(priceMajor: "99.99").priceMinor, 9999)
        XCTAssertEqual(draft(priceMajor: "2.50").priceMinor, 250)
        XCTAssertEqual(draft(priceMajor: "2,50").priceMinor, 250, "Comma decimals are accepted")
        XCTAssertNil(draft(priceMajor: "0.98").priceMinor, "Below the band")
        XCTAssertNil(draft(priceMajor: "100").priceMinor, "Above the band")
        XCTAssertNil(draft(priceMajor: "").priceMinor, "Empty is not a price")
        XCTAssertNil(draft(priceMajor: "free").priceMinor, "Words are not a price")
    }

    func testTierDraftValidityAndPerks() {
        XCTAssertTrue(draft().isValid)
        XCTAssertFalse(draft(name: "").isValid, "A tier needs a name")
        XCTAssertFalse(draft(name: String(repeating: "x", count: 41)).isValid, "Names cap at 40 characters")
        XCTAssertFalse(draft(priceMajor: "0.50").isValid, "Price outside the band is invalid")
        var perks = draft()
        perks.perksText = "Badge, Early access,,  Q&A "
        XCTAssertEqual(perks.perks, ["Badge", "Early access", "Q&A"])
    }

    func testTierDraftRoundTripsAnExistingTier() throws {
        let tier = try GreenfieldValueDecoder.decode(
            CreatorSubscriptionTier.self,
            from: json(#"{"id":"t1","name":"Supporter","priceMinor":499,"currency":"GBP","description":"Early access","perks":["Badge"],"subscriberCount":3,"active":true}"#)
        )
        XCTAssertEqual(tier.formattedPrice, SettingsMoney.format(minor: 499, currency: "GBP", locale: Locale(identifier: "en_GB")))
        let editing = TierDraft(editing: tier, currency: "GBP")
        XCTAssertEqual(editing.name, "Supporter")
        XCTAssertEqual(editing.priceMajor, "4.99")
        XCTAssertEqual(editing.priceMinor, 499)
        XCTAssertTrue(editing.isValid)
        XCTAssertTrue(editing.active)
    }

    // MARK: Contract decoding

    func testCreatorStateDecodes() throws {
        let state = try GreenfieldValueDecoder.decode(
            CreatorMonetisationState.self,
            from: json("""
            {"subscriptionsEnabled":true,"tipsEnabled":true,"giftsEnabled":false,"currency":"GBP",
             "tiers":[{"id":"t1","name":"Supporter","priceMinor":499,"currency":"GBP","description":null,"perks":[],"subscriberCount":null,"active":true},
                      {"id":"t2","name":"Paused","priceMinor":999,"currency":"GBP","description":null,"perks":[],"subscriberCount":null,"active":false}],
             "viewerSubscription":{"tierId":"t1","tierName":"Supporter","priceMinor":499,"currency":"GBP","renewsAt":null,"status":"active"}}
            """)
        )
        XCTAssertTrue(state.subscriptionsEnabled)
        XCTAssertFalse(state.giftsEnabled)
        XCTAssertEqual(state.activeTiers.count, 1, "Paused tiers are not offered")
        XCTAssertEqual(state.activeTiers.first?.id, "t1")
        XCTAssertEqual(state.viewerSubscription?.tierName, "Supporter")
    }

    func testGiftCatalogueDecodesWithSymbolFallback() throws {
        let response = try GreenfieldValueDecoder.decode(
            GiftCatalogueResponse.self,
            from: json(#"{"items":[{"id":"rose","name":"Rose","priceMinor":100,"currency":"GBP","symbol":"rose","description":null},{"id":"mystery","name":"Mystery","priceMinor":500,"currency":"GBP","symbol":null,"description":null}]}"#)
        )
        XCTAssertEqual(response.items.count, 2)
        XCTAssertEqual(response.items[0].displaySymbol, "rose")
        XCTAssertEqual(response.items[1].displaySymbol, "gift", "No symbol still renders")
        XCTAssertEqual(response.items[0].formattedPrice, SettingsMoney.format(minor: 100, currency: "GBP", locale: Locale(identifier: "en_GB")))
    }

    func testDashboardSummaryDecodes() throws {
        let summary = try GreenfieldValueDecoder.decode(
            MonetisationSummary.self,
            from: json("""
            {"currency":"GBP","subscriptionEarningsMinor":4990,"tipEarningsMinor":1500,"giftEarningsMinor":250,
             "grossMinor":6740,"netMinor":6000,"payoutBalanceMinor":6000,"subscriberCount":12,"activeSubscriptionCount":10,
             "recent":[{"id":"e1","kind":"tip","amountMinor":500,"currency":"GBP","description":"Tip from ada","occurredAt":"2026-12-04T10:00:00.000Z","actorHandle":"ada"}],
             "tiers":[]}
            """)
        )
        XCTAssertEqual(summary.subscriberCount, 12)
        XCTAssertEqual(summary.recent.first?.kind, "tip")
        XCTAssertEqual(summary.recent.first?.formattedAmount, SettingsMoney.format(minor: 500, currency: "GBP", locale: Locale(identifier: "en_GB")))
    }

    // MARK: Checkout + availability rules

    func testCheckoutNeedsBrowserOnlyWhenTheServerSaysSo() throws {
        let needsCheckout = try GreenfieldValueDecoder.decode(
            MonetisationCheckout.self,
            from: json(#"{"status":"checkout_required","checkoutUrl":"https://pay.example/checkout","subscriptionId":null,"tipId":null,"giftId":null}"#)
        )
        XCTAssertTrue(needsCheckout.needsCheckout)
        let active = try GreenfieldValueDecoder.decode(
            MonetisationCheckout.self,
            from: json(#"{"status":"active","checkoutUrl":null,"subscriptionId":"s1","tipId":null,"giftId":null}"#)
        )
        XCTAssertFalse(active.needsCheckout)
        let noUrl = try GreenfieldValueDecoder.decode(
            MonetisationCheckout.self,
            from: json(#"{"status":"checkout_required","checkoutUrl":null,"subscriptionId":null,"tipId":null,"giftId":null}"#)
        )
        XCTAssertFalse(noUrl.needsCheckout, "checkout_required without a URL is not actionable")
    }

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
