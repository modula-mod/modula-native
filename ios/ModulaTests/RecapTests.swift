import XCTest
@testable import Modula

/// P20 Year in Review: decoding against the REAL YearRecapDto shape
/// (server PR 362, packages/api-contracts/src/recap.ts). The first version
/// of the client decoded a guessed presentation shape and dropped every
/// server card; these tests pin the structured contract so that cannot
/// regress silently.
final class RecapTests: XCTestCase {

    private func dtoJSON(cards: [JSONValue], shareToken: JSONValue = .null) -> JSONValue {
        .object([
            "accountId": .string("acc-1"),
            "year": .number(2026),
            "complete": .bool(true),
            "windowStart": .string("2026-01-01T00:00:00.000Z"),
            "windowEnd": .string("2026-12-31T23:59:59.999Z"),
            "generatedAt": .string("2026-12-30T10:00:00.000Z"),
            "cardCount": .number(Double(cards.count)),
            "cards": .array(cards),
            "shareToken": shareToken,
            "shareCreatedAt": .null,
        ])
    }

    func testDecodesYearInNumbersCard() throws {
        let recap = try XCTUnwrap(YearRecapDecoder.recap(from: dtoJSON(cards: [
            .object([
                "kind": .string("yearInNumbers"),
                "posts": .number(128),
                "reactionsReceived": .number(1024),
                "commentsReceived": .number(96),
                "commentsWritten": .number(210),
                "reactionsGiven": .number(300),
                "followersGained": .number(45),
                "followsMade": .number(12),
                "postViews": .number(5000),
                "postReach": .number(3200),
                "storiesPosted": .number(9),
                "reelsPosted": .number(4),
                "gamesPlayed": .number(17),
                "molibooCareDays": .number(88),
            ]),
        ])))
        XCTAssertEqual(recap.year, 2026)
        XCTAssertTrue(recap.complete)
        XCTAssertEqual(recap.cards.count, 1)
        let card = recap.cards[0]
        XCTAssertEqual(card.kind, .yearInNumbers)
        XCTAssertEqual(card.value, "128")
        XCTAssertTrue(card.stats.contains(RecapStat(label: "Posts", value: "128")))
        XCTAssertTrue(card.stats.contains(RecapStat(label: "Reactions received", value: "1,024")))
    }

    func testDecodesTopPostsAndMostPlayedCards() throws {
        let recap = try XCTUnwrap(YearRecapDecoder.recap(from: dtoJSON(cards: [
            .object([
                "kind": .string("topPosts"),
                "posts": .array([
                    .object([
                        "postId": .string("post-1"),
                        "excerpt": .string("Hello world"),
                        "kind": .string("text"),
                        "createdAt": .string("2026-03-01T10:00:00.000Z"),
                        "likeCount": .number(42),
                        "reactionCount": .number(50),
                        "replyCount": .number(7),
                        "repostCount": .number(3),
                    ]),
                ]),
            ]),
            .object([
                "kind": .string("mostPlayed"),
                "games": .array([
                    .object([
                        "gameId": .string("game-1"),
                        "genre": .string("puzzle"),
                        "sessions": .number(21),
                        "totalPlaySeconds": .number(3600),
                        "firstPlayedAt": .string("2026-02-01T10:00:00.000Z"),
                        "lastPlayedAt": .string("2026-11-01T10:00:00.000Z"),
                    ]),
                ]),
            ]),
        ])))
        XCTAssertEqual(recap.cards.map(\.kind), [.topPosts, .mostPlayed])
        XCTAssertEqual(recap.cards[0].postID, "post-1")
        XCTAssertEqual(recap.cards[0].subtitle, "Hello world")
        XCTAssertEqual(recap.cards[1].label, "sessions of puzzle")
    }

    func testUnknownKindsAreDroppedAndCardsAreCapped() throws {
        var cards: [JSONValue] = [
            .object(["kind": .string("someFutureKind"), "posts": .number(1)]),
        ]
        for index in 0..<15 {
            cards.append(.object([
                "kind": .string("topHashtags"),
                "hashtags": .array([.object(["tag": .string("tag\(index)"), "count": .number(2)])]),
            ]))
        }
        let recap = try XCTUnwrap(YearRecapDecoder.recap(from: dtoJSON(cards: cards)))
        XCTAssertEqual(recap.cards.count, YearRecap.maxCards)
        XCTAssertTrue(recap.cards.allSatisfy { $0.kind == .topHashtags })
    }

    func testShareURLExistsOnlyWithAToken() throws {
        let without = try XCTUnwrap(YearRecapDecoder.recap(from: dtoJSON(cards: [])))
        XCTAssertNil(without.shareURL)
        let with = try XCTUnwrap(YearRecapDecoder.recap(from: dtoJSON(cards: [], shareToken: .string("tok-123"))))
        XCTAssertEqual(with.shareURL?.absoluteString, "https://api.modula.digital/v1/recap/share/tok-123")
    }

    func testEmptyStructuredCardsAreDropped() throws {
        let recap = try XCTUnwrap(YearRecapDecoder.recap(from: dtoJSON(cards: [
            .object(["kind": .string("topPosts"), "posts": .array([])]),
            .object(["kind": .string("topHashtags"), "hashtags": .array([])]),
            .object([
                "kind": .string("streaks"),
                "longestPostingStreakDays": .number(6),
                "longestCareStreakDays": .number(9),
            ]),
        ])))
        XCTAssertEqual(recap.cards.map(\.kind), [.streaks])
        XCTAssertEqual(recap.cards[0].value, "6 days")
    }
}
