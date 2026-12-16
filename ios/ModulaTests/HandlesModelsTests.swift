import XCTest
@testable import Modula

final class HandlesModelsTests: XCTestCase {
    private func value(_ json: String) -> JSONValue {
        try! JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }

    func testAvailableCarriesTheServersRarityWorkingVerbatim() {
        let result = HandleResult.parse(value("""
        {"handle":"nova","status":"available","watching":false,
         "rarity":{"tier":"epic","score":88,"rarityVersion":1,
                   "factors":[{"code":"length","points":80},{"code":"letters_only","points":8}]}}
        """), candidate: "nova")
        XCTAssertEqual(result?.status, .available)
        XCTAssertEqual(result?.rarity?.tier, .epic)
        XCTAssertEqual(result?.rarity?.score, 88)
        XCTAssertEqual(result?.rarity?.factors.map(\.label), ["Length", "Letters only"])
        XCTAssertEqual(result?.rarity?.factors.map(\.pointsLabel), ["+80", "+8"])
        XCTAssertEqual(result?.isWatchable, true)
    }

    func testTierSpellingAndNegativeFactors() {
        let result = HandleResult.parse(value("""
        {"handle":"nova123","status":"available",
         "rarity":{"tier":"Common","score":22,"rarityVersion":1,
                   "factors":[{"code":"length","points":34},{"code":"mixed","points":-6},
                              {"code":"trailing_digits","points":-6}]}}
        """))
        XCTAssertEqual(result?.rarity?.tier, .common)
        XCTAssertEqual(result?.rarity?.factors.last?.label, "Numbers at the end")
        XCTAssertEqual(result?.rarity?.factors.last?.pointsLabel, "-6")
    }

    func testAllFourTiersParseAndUnknownTierIsNoRarity() {
        for (raw, tier) in [("common", HandleRarityTier.common), ("Rare", .rare),
                            ("EPIC", .epic), ("legend", .legend)] {
            XCTAssertEqual(HandleRarityTier.parse(raw), tier)
        }
        XCTAssertNil(HandleRarityTier.parse("mythic"))
        let result = HandleResult.parse(value("""
        {"handle":"nova","status":"available","rarity":{"tier":"mythic","score":99,"factors":[]}}
        """))
        XCTAssertEqual(result?.status, .available)
        XCTAssertNil(result?.rarity)
    }

    /// The design fence: other people’s names are never graded, even if
    /// a server sent a score it should not have.
    func testRarityIsDroppedForEveryNonAvailableStatus() {
        for status in ["claimed", "reserved", "blocked", "invalid"] {
            let result = HandleResult.parse(value("""
            {"handle":"nova","status":"\(status)",
             "rarity":{"tier":"legend","score":128,"factors":[{"code":"length","points":100}]}}
            """))
            XCTAssertNotNil(result, status)
            XCTAssertNil(result?.rarity, status)
        }
    }

    func testAnAnswerNamingAnotherHandleIsNoAnswer() {
        XCTAssertNil(HandleResult.parse(
            value(#"{"handle":"other","status":"available"}"#), candidate: "nova"))
        XCTAssertNil(HandleResult.parse(value(#"{"handle":"nova","status":"for_sale"}"#)))
        XCTAssertNil(HandleResult.parse(value(#"{"status":"available"}"#)))
    }

    func testStatusCopyIsTruthfulAndLeaksNothing() {
        let claimed = HandleResult.parse(value(#"{"handle":"nova","status":"claimed"}"#))
        XCTAssertEqual(claimed?.message, "Someone has this handle.")
        XCTAssertEqual(claimed?.isWatchable, true)

        let held = HandleResult.parse(value(
            #"{"handle":"modula","status":"reserved","reasonCode":"system"}"#))
        XCTAssertEqual(held?.message, "Held by modula.")
        let released = HandleResult.parse(value(
            #"{"handle":"nova","status":"reserved","reasonCode":"recently_released"}"#))
        XCTAssertEqual(released?.message, "Recently released — held for a while.")

        let blocked = HandleResult.parse(value(
            #"{"handle":"m0dula","status":"blocked","reasonCode":"not_allowed"}"#))
        XCTAssertEqual(blocked?.message, "This handle isn’t allowed.")
        XCTAssertEqual(blocked?.isWatchable, false)

        let invalid = HandleResult.parse(value(
            #"{"handle":"ab","status":"invalid","reasonCode":"too_short"}"#))
        XCTAssertEqual(invalid?.message, "Handles need at least 3 characters.")
        XCTAssertEqual(invalid?.isWatchable, false)

        let mine = HandleResult.parse(value(
            #"{"handle":"nova","status":"claimed","isCurrent":true}"#))
        XCTAssertEqual(mine?.message, "This is you.")
        XCTAssertEqual(mine?.isWatchable, false)
    }

    func testWatchlistShapesFreshStatusesAndFailClosedRows() {
        let items = HandleResult.parseWatchlist(value("""
        {"items":[{"handle":"nova","status":"claimed","addedAt":"2026-12-11T00:00:00Z"},
                  {"handle":"pixel","status":"available",
                   "rarity":{"tier":"rare","score":70,"factors":[]}}]}
        """))
        XCTAssertEqual(items?.map(\.handle), ["nova", "pixel"])
        XCTAssertEqual(items?.allSatisfy(\.watching), true)
        XCTAssertEqual(items?.last?.rarity?.tier, .rare)

        XCTAssertEqual(HandleResult.parseWatchlist(value("[]"))?.count, 0)
        XCTAssertEqual(HandleResult.parseWatchlist(value(
            #"{"watchlist":[{"handle":"nova","status":"reserved"}]}"#))?.count, 1)
        // A malformed row or a missing list is a failed read, never a
        // silently shorter or empty watchlist.
        XCTAssertNil(HandleResult.parseWatchlist(value(
            #"{"items":[{"handle":"nova","status":"claimed"},{"handle":"x"}]}"#)))
        XCTAssertNil(HandleResult.parseWatchlist(value(#"{"ok":true}"#)))
    }

    func testFailureKindsStayDistinct() {
        XCTAssertEqual(HandlesFailure.classify(APIError.rejected(404, "NOT_FOUND")), .notDeployed)
        XCTAssertEqual(HandlesFailure.classify(APIError.rejected(429, "RATE_LIMITED")), .rateLimited)
        XCTAssertEqual(HandlesFailure.classify(APIError.unauthenticated), .signedOut)
        XCTAssertEqual(HandlesFailure.classify(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(HandlesFailure.classify(APIError.rejected(409, "HANDLE_CHANGE_COOLDOWN")), .cooldown)
        XCTAssertEqual(HandlesFailure.classify(APIError.rejected(409, "WATCHLIST_FULL")), .watchlistFull)
        XCTAssertEqual(HandlesFailure.classify(APIError.rejected(500, "SERVER_UNAVAILABLE")), .failed)
        XCTAssertEqual(HandlesFailure.classify(APIError.rejected(409, "CONFLICT")), .failed)
    }

    /// The real undeployed answer, verified live 2026-12-11: Fastify's
    /// default non-envelope 404. Fed through the actual decode path —
    /// fabricating `rejected(404, ...)` is what let this ship broken.
    func testFastifyNonEnvelope404IsNotDeployed() {
        let body = Data(#"{"message":"Route GET:/v1/me/handle-watchlist not found","error":"Not Found","statusCode":404}"#.utf8)
        let response = HTTPURLResponse(
            url: URL(string: "https://api.modula.digital/v1/me/handle-watchlist")!,
            statusCode: 404, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        XCTAssertThrowsError(
            try GreenfieldClient.decodeEnvelope(body, response: response, method: "GET",
                                                path: "/v1/me/handle-watchlist") as JSONValue
        ) { error in
            XCTAssertEqual(error as? APIError, .routeNotFound)
            XCTAssertEqual(HandlesFailure.classify(error), .notDeployed)
        }
        // A missing route is not a missing resource: callers that treat
        // an envelope 404 as "already gone" must not see this as one.
        XCTAssertFalse(APIError.routeNotFound == .rejected(404, "NOT_FOUND"))
        XCTAssertTrue(APIError.routeNotFound.isRouteNotFound)
        // And a malformed 200 is still not an undeployed route.
        XCTAssertEqual(GreenfieldClient.nonEnvelopeError(status: 200), .invalidResponse)
    }

    func testMalformedFactorFailsRarityNotStatusAndRepeatedCodesKeepIdentity() {
        let malformed = HandleResult.parse(value("""
        {"handle":"nova","status":"available",
         "rarity":{"tier":"epic","score":88,"rarityVersion":1,
                   "factors":[{"code":"length","points":80},{"code":"letters_only"}]}}
        """))
        XCTAssertEqual(malformed?.status, .available)
        XCTAssertNil(malformed?.rarity)
        let noList = HandleResult.parse(value(
            #"{"handle":"nova","status":"available","rarity":{"tier":"epic","score":88}}"#))
        XCTAssertNil(noList?.rarity)
        let repeated = HandleResult.parse(value("""
        {"handle":"a.b-c","status":"available",
         "rarity":{"tier":"rare","score":48,"rarityVersion":1,
                   "factors":[{"code":"length","points":62},{"code":"separator","points":-7},
                              {"code":"separator","points":-7}]}}
        """))
        XCTAssertEqual(repeated?.rarity?.factors.count, 3)
        XCTAssertEqual(Set(repeated?.rarity?.factors.map(\.id) ?? []).count, 3)
    }

    func testPinnedContractCodesAndWatchlistCopy() {
        XCTAssertEqual(HandlesFailure.classify(APIError.rejected(409, "WATCHLIST_FULL")), .watchlistFull)
        XCTAssertEqual(HandlesFailure.classify(APIError.rejected(409, "HANDLE_CHANGE_COOLDOWN")), .cooldown)
        XCTAssertFalse(HandlesFailure.rateLimited.watchlistMessage.contains("checked"))
        XCTAssertFalse(HandlesFailure.offline.watchlistMessage.contains("couldn’t check"))
    }

    func testUnknownFactorCodeIsShownNotHidden() {
        XCTAssertEqual(HandleRarityFactor(code: "vowel_balance", points: 3).label, "Vowel Balance")
    }
}

final class HandlePastePolicyTests: XCTestCase {
    func testExactHandlesOnly() {
        XCTAssertEqual(HandlePastePolicy.candidate(from: " @Nova-1\n"), "nova-1")
        XCTAssertEqual(HandlePastePolicy.candidate(from: "nova"), "nova")
        XCTAssertNil(HandlePastePolicy.candidate(from: "hello world"))
        XCTAssertNil(HandlePastePolicy.candidate(from: "nova!"))
        XCTAssertNil(HandlePastePolicy.candidate(from: "@@nova"))
        XCTAssertNil(HandlePastePolicy.candidate(from: "ab"))
        XCTAssertNil(HandlePastePolicy.candidate(from: String(repeating: "a", count: 65)))
        XCTAssertNil(HandlePastePolicy.candidate(from: ""))
    }
}
