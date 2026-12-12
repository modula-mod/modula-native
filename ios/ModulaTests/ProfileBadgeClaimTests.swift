import XCTest
@testable import Modula

/// Find 196: badge claim details decode only when the server sent them;
/// an older payload keeps a plain, non-tappable chip.
final class ProfileBadgeClaimTests: XCTestCase {
    private func badge(_ fields: [String: JSONValue]) -> ProfileBadge? {
        ProfileBadge.from(.object(fields))
    }

    func testOldPayloadDecodesWithNoAffordance() throws {
        let badge = try XCTUnwrap(badge([
            "id": .string("founder"), "label": .string("Founder"),
            "icon": .string("founder_seal"), "kind": .string("granted"),
        ]))
        XCTAssertNil(badge.description)
        XCTAssertNil(badge.awardedAt)
        XCTAssertNil(badge.issuerLabel)
        XCTAssertNil(badge.status)
        XCTAssertNil(badge.expiresAt)
        XCTAssertFalse(badge.hasClaimDetails)
    }

    func testNewPayloadDecodesAllFields() throws {
        let badge = try XCTUnwrap(badge([
            "id": .string("influencer"), "label": .string("Influencer"),
            "icon": .string("influencer_star"), "kind": .string("earned"),
            "description": .string("Earned by an identity with at least 10,000 followers; revoked when followers fall below 9,000."),
            "awardedAt": .string("2026-11-20T09:15:00.000Z"),
            "issuerLabel": .string("Modula"),
            "status": .string("active"),
            "expiresAt": .null,
        ]))
        XCTAssertEqual(badge.kind, "earned")
        XCTAssertEqual(badge.issuerLabel, "Modula")
        XCTAssertEqual(badge.status, "active")
        XCTAssertNil(badge.expiresAt)
        XCTAssertTrue(badge.hasClaimDetails)
    }

    func testEmptyDescriptionOrBadDateMeansNoAffordance() throws {
        let empty = try XCTUnwrap(badge([
            "id": .string("founder"), "label": .string("Founder"),
            "description": .string("   "),
            "awardedAt": .string("2026-11-02T10:30:00.000Z"),
        ]))
        XCTAssertFalse(empty.hasClaimDetails)
        let badDate = try XCTUnwrap(badge([
            "id": .string("founder"), "label": .string("Founder"),
            "description": .string("Granted by a platform operator to the founding accounts."),
            "awardedAt": .string("not-a-date"),
        ]))
        XCTAssertFalse(badDate.hasClaimDetails)
    }
}
