import XCTest
@testable import Modula

// P17 — Teen Accounts + Family Centre: payload decoding and patch
// encoding. Fixtures use the contract shapes in FamilyCentreModels;
// the server may answer in camelCase or snake_case, so both spellings
// are covered.
final class FamilyCentreTests: XCTestCase {
    private func teenStatusValue() -> JSONValue {
        .object([
            "isTeen": .bool(true),
            "ageBand": .string("13-15"),
            "privateByDefault": .bool(true),
            "messaging": .string("friends"),
            "messagingOptions": .array([.string("followers"), .string("friends"), .string("nobody")]),
            "contentLevel": .string("strict"),
            "allowDuetStitch": .bool(false),
            "allowDownloads": .bool(false),
            "discoverableInForYou": .bool(false),
            "pushNotificationsOvernight": .bool(false),
            "dailyScreenTimeMinutes": .number(60),
            "screenTimeOptionsMinutes": .array([.number(30), .number(60), .number(90)]),
            "quietHours": .object([
                "enabled": .bool(true), "start": .string("22:00"), "end": .string("07:00")
            ]),
            "parentControlled": .array([.string("dailyScreenTimeMinutes")]),
            "ageLocked": .array([.string("privateByDefault")]),
            "parentalLink": .object([
                "id": .string("link-1"), "teenHandle": .string("alex.modula"),
                "parentHandle": .string("mum.modula"), "status": .string("active")
            ]),
            "policyNote": .string("Under-16 accounts are private and can’t loosen messaging without a parent.")
        ])
    }

    private func linksValue() -> JSONValue {
        .object([
            "asParent": .array([
                .object([
                    "id": .string("link-1"), "teenHandle": .string("alex.modula"),
                    "teenDisplayName": .string("Alex"),
                    "parentHandle": .string("mum.modula"), "status": .string("active"),
                    "createdAt": .string("2026-11-20T10:00:00Z"),
                    "dailyScreenTimeMinutes": .number(60)
                ])
            ]),
            "asTeen": .array([]),
            "pendingInvites": .array([])
        ])
    }

    private func dashboardValue() -> JSONValue {
        .object([
            "teenHandle": .string("alex.modula"),
            "teenDisplayName": .string("Alex"),
            "periodDays": .number(7),
            "timeSpent": .object([
                "totalMinutes": .number(320),
                "dailyAverageMinutes": .number(45),
                "bySurface": .array([
                    .object(["surface": .string("chat"), "minutes": .number(120)]),
                    .object(["surface": .string("stories"), "minutes": .number(90)])
                ])
            ]),
            "follows": .object([
                "count": .number(3),
                "recent": .array([
                    .object(["handle": .string("moliboo"), "displayName": .string("Moliboo"), "followedAt": .string("2026-12-01T09:00:00Z")])
                ])
            ]),
            "reports": .object([
                "count": .number(1),
                "recent": .array([
                    .object(["id": .string("rep-1"), "category": .string("Spam or scam"), "status": .string("open"), "createdAt": .string("2026-12-02T09:00:00Z")])
                ])
            ])
        ])
    }

    // MARK: - Status

    func testDecodesTeenStatus() {
        let status = FamilyCentrePayloadDecoder.status(from: teenStatusValue())
        XCTAssertNotNil(status)
        XCTAssertEqual(status?.isTeen, true)
        XCTAssertEqual(status?.ageBand, .age13to15)
        XCTAssertEqual(status?.privateByDefault, true)
        XCTAssertEqual(status?.messaging, .friends)
        XCTAssertEqual(status?.messagingOptions, [.followers, .friends, .nobody])
        XCTAssertEqual(status?.contentLevel, .strict)
        XCTAssertEqual(status?.dailyScreenTimeMinutes, 60)
        XCTAssertEqual(status?.screenTimeOptionsMinutes, [30, 60, 90])
        XCTAssertEqual(status?.quietHours?.display, "22:00 – 07:00")
        XCTAssertEqual(status?.parentalLink?.id, "link-1")
        XCTAssertEqual(status?.policyNote?.contains("Under-16"), true)
    }

    func testLockedKeysAreReportedWithReasons() {
        let status = FamilyCentrePayloadDecoder.status(from: teenStatusValue())
        XCTAssertEqual(status?.isLocked("dailyScreenTimeMinutes"), true)
        XCTAssertEqual(status?.lockReason("dailyScreenTimeMinutes"), "Set by your parent")
        XCTAssertEqual(status?.isLocked("privateByDefault"), true)
        XCTAssertEqual(status?.lockReason("privateByDefault"), "Set by your age group")
        XCTAssertEqual(status?.isLocked("messaging"), false)
        XCTAssertNil(status?.lockReason("messaging"))
    }

    func testStatusRequiresATeenFlag() {
        XCTAssertNil(FamilyCentrePayloadDecoder.status(from: .object(["ageBand": .string("adult")])))
    }

    func testDecodesSnakeCaseStatus() {
        let value: JSONValue = .object([
            "is_teen": .bool(true), "age_band": .string("16-17"),
            "private_by_default": .bool(true), "messaging": .string("followers"),
            "content_level": .string("standard"),
            "daily_screen_time_minutes": .number(90)
        ])
        let status = FamilyCentrePayloadDecoder.status(from: value)
        XCTAssertEqual(status?.ageBand, .age16to17)
        XCTAssertEqual(status?.messaging, .followers)
        XCTAssertEqual(status?.contentLevel, .standard)
        XCTAssertEqual(status?.dailyScreenTimeMinutes, 90)
    }

    // MARK: - Links

    func testDecodesLinksSplitByRole() {
        let page = FamilyCentrePayloadDecoder.links(from: linksValue())
        XCTAssertEqual(page.asParent.count, 1)
        XCTAssertEqual(page.asTeen.count, 0)
        XCTAssertEqual(page.pendingInvites.count, 0)
        XCTAssertEqual(page.asParent.first?.teenTitle, "Alex")
        XCTAssertEqual(page.asParent.first?.status, .active)
        XCTAssertEqual(page.link(id: "link-1")?.teenHandle, "alex.modula")
        XCTAssertNil(page.link(id: "missing"))
    }

    func testLinkUpdateReachesTheRightSide() {
        var page = FamilyCentrePayloadDecoder.links(from: linksValue())
        XCTAssertTrue(page.updateLink(id: "link-1") { $0.dailyScreenTimeMinutes = 90 })
        XCTAssertEqual(page.asParent.first?.dailyScreenTimeMinutes, 90)
        XCTAssertFalse(page.updateLink(id: "missing") { $0.dailyScreenTimeMinutes = 30 })
    }

    // MARK: - Dashboard

    func testDecodesDashboardWithoutMessageContent() {
        let dashboard = FamilyCentrePayloadDecoder.dashboard(from: dashboardValue(), linkId: "link-1")
        XCTAssertNotNil(dashboard)
        XCTAssertEqual(dashboard?.teenTitle, "Alex")
        XCTAssertEqual(dashboard?.periodDays, 7)
        XCTAssertEqual(dashboard?.timeSpentTotalMinutes, 320)
        XCTAssertEqual(dashboard?.timeSpentDailyAverageMinutes, 45)
        XCTAssertEqual(dashboard?.timeSpentBySurface.map(\.title), ["Chat", "Stories"])
        XCTAssertEqual(dashboard?.followsCount, 3)
        XCTAssertEqual(dashboard?.recentFollows.first?.handle, "moliboo")
        XCTAssertEqual(dashboard?.reportsCount, 1)
        XCTAssertEqual(dashboard?.recentReports.first?.statusTitle, "Open")
    }

    func testDashboardRequiresATeenHandle() {
        XCTAssertNil(FamilyCentrePayloadDecoder.dashboard(from: .object([:]), linkId: "link-1"))
    }

    // MARK: - Patches send only changed keys

    func testTeenPatchEncodesOnlySetFields() {
        var patch = TeenSafetyPatch()
        patch.messaging = .friends
        patch.dailyScreenTimeMinutes = .some(nil)
        let json = patch.json
        XCTAssertEqual(json["messaging"]?.string, "friends")
        XCTAssertEqual(json["dailyScreenTimeMinutes"], .null)
        XCTAssertNil(json["privateByDefault"])
        XCTAssertNil(json["quietHours"])
    }

    func testLimitsPatchEncodesQuietHours() {
        let patch = FamilyLimitsPatch(quietHours: .some(TeenQuietHours(enabled: true, startMinutes: 22 * 60, endMinutes: 7 * 60)))
        XCTAssertEqual(patch.json["quietHours"]?["start"]?.string, "22:00")
        XCTAssertEqual(patch.json["quietHours"]?["end"]?.string, "07:00")
        XCTAssertNil(patch.json["messaging"])
    }

    func testReportDraftEncodesCategoryAndDetails() {
        let draft = FamilyReportDraft(category: "Spam or scam", details: "Fake giveaway post", targetHandle: "scam.modula")
        XCTAssertEqual(draft.json["category"]?.string, "Spam or scam")
        XCTAssertEqual(draft.json["targetHandle"]?.string, "scam.modula")
    }

    // MARK: - Formatting

    func testMinutesFormatting() {
        XCTAssertEqual(FamilyCentreFormatting.minutes(45), "45 min")
        XCTAssertEqual(FamilyCentreFormatting.minutes(60), "1 h")
        XCTAssertEqual(FamilyCentreFormatting.minutes(80), "1 h 20 min")
    }

    func testClockRoundTrip() {
        XCTAssertEqual(FamilyCentreFormatting.clock(22 * 60), "22:00")
        XCTAssertEqual(FamilyCentreFormatting.clock(7 * 60 + 30), "07:30")
        XCTAssertEqual(FamilyCentreFormatting.minutes(fromClock: "22:00"), 22 * 60)
        XCTAssertNil(FamilyCentreFormatting.minutes(fromClock: "25:00"))
    }

    func testAgeBandTitles() {
        XCTAssertEqual(TeenAgeBand.age13to15.title, "13 to 15")
        XCTAssertEqual(TeenAgeBand.adult.isTeen, false)
        XCTAssertEqual(TeenAgeBand.under13.isTeen, true)
    }
}
