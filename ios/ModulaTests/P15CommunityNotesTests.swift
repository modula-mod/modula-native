import XCTest
@testable import Modula

/// P15: Community Notes — model decoding, the bridging visibility rule, and
/// the optimistic rating buckets. The payload shape mirrors the sibling
/// server contract (docs/server-needs/p15-community-notes.md, migration 152).
final class P15CommunityNotesTests: XCTestCase {
    private func noteJSON(
        status: String = "helpful",
        body: String = "This claim is misleading: the cited study was retracted in 2024.",
        helpful: Int = 5,
        somewhat: Int = 1,
        notHelpful: Int = 0,
        viewerRating: String? = "helpful",
        shown: Bool? = nil
    ) -> JSONValue {
        var fields: [String: JSONValue] = [
            "id": .string("note-1"),
            "postId": .string("post-1"),
            "authorActorId": .string("actor-1"),
            "body": .string(body),
            "sources": .array([.string("https://example.com/retraction-notice")]),
            "status": .string(status),
            "bridgingScore": .number(0.72),
            "helpfulCount": .number(Double(helpful)),
            "somewhatHelpfulCount": .number(Double(somewhat)),
            "notHelpfulCount": .number(Double(notHelpful)),
            "totalRatings": .number(Double(helpful + somewhat + notHelpful)),
            "version": .number(1),
            "createdAt": .string("2026-12-04T23:00:00.000Z"),
            "updatedAt": .string("2026-12-04T23:05:00.000Z"),
        ]
        if let viewerRating {
            fields["viewerRating"] = .string(viewerRating)
        } else {
            fields["viewerRating"] = .null
        }
        if let shown {
            fields["shown"] = .bool(shown)
        }
        return .object(fields)
    }

    func testNoteDecodesFromServerDto() throws {
        let note = try XCTUnwrap(CommunityNote(json: noteJSON()))
        XCTAssertEqual(note.id, "note-1")
        XCTAssertEqual(note.text, "This claim is misleading: the cited study was retracted in 2024.")
        XCTAssertEqual(note.sources, [URL(string: "https://example.com/retraction-notice")!])
        XCTAssertEqual(note.status, .helpful)
        XCTAssertTrue(note.isShown)
        XCTAssertEqual(note.helpfulCount, 5)
        XCTAssertEqual(note.somewhatHelpfulCount, 1)
        XCTAssertEqual(note.notHelpfulCount, 0)
        XCTAssertEqual(note.totalRatings, 6)
        XCTAssertEqual(note.viewerRating, .helpful)
        XCTAssertNotNil(note.createdAt)
    }

    func testUnshownNoteStaysInvisible() throws {
        let pending = try XCTUnwrap(CommunityNote(json: noteJSON(status: "needs_more_ratings", helpful: 2)))
        XCTAssertFalse(pending.isShown)
        let rejected = try XCTUnwrap(CommunityNote(json: noteJSON(status: "not_helpful", helpful: 0, notHelpful: 6)))
        XCTAssertFalse(rejected.isShown)
        // Even a heavily rated note stays invisible until bridging passes.
        let split = try XCTUnwrap(CommunityNote(json: noteJSON(status: "needs_more_ratings", helpful: 3, somewhat: 2, notHelpful: 3)))
        XCTAssertFalse(split.isShown)
        XCTAssertEqual(split.totalRatings, 8)
    }

    func testExplicitShownFlagWinsOverStatus() throws {
        let forced = try XCTUnwrap(CommunityNote(json: noteJSON(status: "needs_more_ratings", shown: true)))
        XCTAssertTrue(forced.isShown)
        let hidden = try XCTUnwrap(CommunityNote(json: noteJSON(status: "helpful", shown: false)))
        XCTAssertFalse(hidden.isShown)
    }

    func testNoteRequiresText() {
        XCTAssertNil(CommunityNote(json: noteJSON(body: "   ")))
        XCTAssertNil(CommunityNote(json: .object(["id": .string("n1"), "status": .string("helpful")])))
        XCTAssertNil(CommunityNote(json: .object(["body": .string("text"), "status": .string("helpful")])))
    }

    func testRatingParsing() {
        XCTAssertEqual(CommunityNoteRating(parsing: "helpful"), .helpful)
        XCTAssertEqual(CommunityNoteRating(parsing: "somewhat_helpful"), .somewhatHelpful)
        XCTAssertEqual(CommunityNoteRating(parsing: "not_helpful"), .notHelpful)
        XCTAssertEqual(CommunityNoteRating.helpful.wireValue, "helpful")
        XCTAssertEqual(CommunityNoteRating.somewhatHelpful.wireValue, "somewhat_helpful")
        XCTAssertEqual(CommunityNoteRating.notHelpful.wireValue, "not_helpful")
        XCTAssertNil(CommunityNoteRating(parsing: "meh"))
    }

    func testWithRatingMovesBuckets() throws {
        var note = try XCTUnwrap(CommunityNote(json: noteJSON(helpful: 5, somewhat: 1, notHelpful: 0, viewerRating: "helpful")))
        note = note.withRating(.notHelpful)
        XCTAssertEqual(note.viewerRating, .notHelpful)
        XCTAssertEqual(note.helpfulCount, 4)
        XCTAssertEqual(note.notHelpfulCount, 1)
        XCTAssertEqual(note.totalRatings, 6)
        let fresh = try XCTUnwrap(CommunityNote(json: noteJSON(helpful: 5, somewhat: 1, notHelpful: 0, viewerRating: nil)))
        let rated = fresh.withRating(.somewhatHelpful)
        XCTAssertEqual(rated.somewhatHelpfulCount, 2)
        XCTAssertEqual(rated.totalRatings, 7)
    }

    func testPostDecodesEmbeddedCommunityNote() throws {
        let value: JSONValue = .object([
            "id": .string("post-1"),
            "text": .string("Vaccines contain microchips, pass it on."),
            "communityNote": noteJSON(),
        ])
        let post = try XCTUnwrap(SocialPayloadDecoder.post(value))
        XCTAssertEqual(post.communityNote?.id, "note-1")
        XCTAssertTrue(post.communityNote?.isShown == true)
        let plain = try XCTUnwrap(SocialPayloadDecoder.post(.object([
            "id": .string("post-2"),
            "text": .string("No note here."),
        ])))
        XCTAssertNil(plain.communityNote)
    }

    func testEligibilityDecodesAndExplainsTooNew() throws {
        let value: JSONValue = .object([
            "canContribute": .bool(false),
            "reasons": .array([.string("account-too-new")]),
            "accountAgeDays": .number(2),
            "minimumAccountAgeDays": .number(7),
        ])
        let eligibility = try XCTUnwrap(CommunityNoteEligibility(json: value))
        XCTAssertFalse(eligibility.canContribute)
        XCTAssertEqual(eligibility.minimumAccountAgeDays, 7)
        XCTAssertEqual(eligibility.userFacingReason, "Your account needs to be at least 7 days old to add Community Notes.")
        let allowed = try XCTUnwrap(CommunityNoteEligibility(json: .object([
            "canContribute": .bool(true),
            "reasons": .array([]),
            "accountAgeDays": .number(30),
            "minimumAccountAgeDays": .number(7),
        ])))
        XCTAssertNil(allowed.userFacingReason)
    }

    func testCommunityNotesFlagsOffUntilTheServerShips() {
        XCTAssertTrue(PostBackendCapabilities.production.communityNotesRead)
        XCTAssertFalse(PostBackendCapabilities.production.communityNotesRate)
        XCTAssertFalse(PostBackendCapabilities.production.communityNotesCreate)
    }
}
