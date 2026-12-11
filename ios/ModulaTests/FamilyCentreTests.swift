import XCTest
@testable import Modula

// P17 — Teen Accounts + Family Centre: payload decoding and patch
// encoding. Fixtures are real server payloads (server PR #370):
// the capabilities object, TeenAgeDto, TeenSafetySettingsDto (hour
// numbers, three messaging modes, boolean content flag), link lists
// with profile objects and `revoked`, the child summary (today + week
// minutes, three report buckets), and the report request shape
// (`targetType` + `targetId` + category mapping).
final class FamilyCentreTests: XCTestCase {
    private func capabilitiesValue() -> JSONValue {
        .object([
            "enabled": .bool(true),
            "teenAge": .number(18),
            "youngTeenAge": .number(16),
            "defaultDailyScreenTimeMinutes": .number(60),
            "quietHours": .object(["start": .number(22), "end": .number(7)]),
            "maxParentsPerTeen": .number(2),
            "parentCanSee": .array([.string("time spent"), .string("follows"), .string("reports")]),
            "parentCannotSee": .array([.string("DM content"), .string("message text"), .string("message counts"), .string("call content")])
        ])
    }

    private func teenProfileValue() -> JSONValue {
        .object([
            "actorId": .string("actor-teen-1"),
            "handle": .string("alex.modula"),
            "displayName": .string("Alex"),
            "avatarUrl": .string("https://cdn.modula.digital/avatars/alex.png")
        ])
    }

    private func parentProfileValue() -> JSONValue {
        .object([
            "actorId": .string("actor-parent-1"),
            "handle": .string("mum.modula"),
            "displayName": .string("Mum"),
            "avatarUrl": .null
        ])
    }

    private func settingsValue(limitsSetByParent: Bool = true) -> JSONValue {
        .object([
            "actorId": .string("actor-teen-1"),
            "ageGroup": .string("teen"),
            "dailyScreenTimeMinutes": .number(60),
            "limitsSetByParent": .bool(limitsSetByParent),
            "quietHoursEnabled": .bool(true),
            "quietHoursStart": .number(22),
            "quietHoursEnd": .number(7),
            "quietHoursTimeZone": .string("Europe/London"),
            "quietHoursActiveNow": .bool(false),
            "messagingMode": .string("followed-only"),
            "sensitiveContentLimited": .bool(true),
            "downloadsEnabled": .bool(false),
            "allowPublicProfile": .bool(false),
            "allowPublicProfileGrantedByActorId": .null,
            "updatedAt": .string("2026-12-01T09:00:00Z")
        ])
    }

    private func linkValue(status: String = "active") -> JSONValue {
        .object([
            "id": .string("link-1"),
            "parent": parentProfileValue(),
            "teen": teenProfileValue(),
            "status": .string(status),
            "requestedBy": .string("parent"),
            "parentAgeVerified": .bool(true),
            "createdAt": .string("2026-11-20T10:00:00Z"),
            "decidedAt": .string("2026-11-21T09:00:00Z"),
            "revokedAt": .null
        ])
    }

    private func linksValue() -> JSONValue {
        .object([
            "asParent": .array([linkValue()]),
            "asTeen": .array([
                linkValue(status: "pending"),
                linkValue(status: "revoked")
            ])
        ])
    }

    private func childrenValue() -> JSONValue {
        .object([
            "items": .array([
                .object([
                    "teen": teenProfileValue(),
                    "ageGroup": .string("teen"),
                    "linkId": .string("link-1"),
                    "linkedSince": .string("2026-11-21T09:00:00Z"),
                    "settings": settingsValue()
                ])
            ])
        ])
    }

    private func summaryValue() -> JSONValue {
        .object([
            "teen": teenProfileValue(),
            "ageGroup": .string("teen"),
            "screenTime": .object([
                "todayMinutes": .number(45),
                "weekMinutes": .number(320),
                "dailyLimitMinutes": .number(60),
                "quietHours": .object([
                    "enabled": .bool(true), "start": .number(22), "end": .number(7),
                    "timeZone": .string("Europe/London"), "activeNow": .bool(false)
                ])
            ]),
            "follows": .object([
                "followingCount": .number(12),
                "followersCount": .number(8),
                "recentFollows": .array([
                    .object(["handle": .string("moliboo"), "displayName": .string("Moliboo"), "followedAt": .string("2026-12-01T09:00:00Z")])
                ])
            ]),
            "reports": .object([
                "filedByTeen": .object([
                    "count": .number(1),
                    "recent": .array([
                        .object(["id": .string("rep-1"), "targetType": .string("profile"), "category": .string("spam"), "status": .string("open"), "createdAt": .string("2026-12-02T09:00:00Z")])
                    ])
                ]),
                "filedAgainstTeen": .object(["count": .number(0), "recent": .array([])]),
                "filedOnBehalf": .object([
                    "count": .number(2),
                    "recent": .array([
                        .object(["id": .string("rep-2"), "targetType": .string("post"), "category": .string("harassment"), "status": .string("reviewing"), "createdAt": .string("2026-12-03T09:00:00Z")])
                    ])
                ])
            ]),
            "settings": settingsValue()
        ])
    }

    // MARK: - Capabilities

    func testDecodesCapabilities() {
        let capabilities = FamilyCentrePayloadDecoder.capabilities(from: capabilitiesValue())
        XCTAssertTrue(capabilities.enabled)
        XCTAssertEqual(capabilities.teenAge, 18)
        XCTAssertEqual(capabilities.youngTeenAge, 16)
        XCTAssertEqual(capabilities.defaultDailyScreenTimeMinutes, 60)
        XCTAssertEqual(capabilities.quietHoursStart, 22)
        XCTAssertEqual(capabilities.quietHoursEnd, 7)
        XCTAssertEqual(capabilities.maxParentsPerTeen, 2)
        XCTAssertEqual(capabilities.parentCanSee, ["time spent", "follows", "reports"])
        XCTAssertTrue(capabilities.parentCannotSee.contains("DM content"))
    }

    // MARK: - Age

    func testDecodesTeenAge() {
        let value: JSONValue = .object([
            "ageGroup": .string("young-teen"),
            "dateOfBirthSet": .bool(true),
            "dateOfBirth": .string("2011-04-02")
        ])
        let age = FamilyCentrePayloadDecoder.age(from: value)
        XCTAssertEqual(age?.ageGroup, .youngTeen)
        XCTAssertEqual(age?.dateOfBirthSet, true)
        XCTAssertEqual(age?.dateOfBirth, "2011-04-02")
        XCTAssertEqual(age?.ageGroup.isTeen, true)
    }

    func testDecodesAdultAgeWithoutDateOfBirth() {
        let value: JSONValue = .object([
            "ageGroup": .string("adult"),
            "dateOfBirthSet": .bool(false),
            "dateOfBirth": .null
        ])
        let age = FamilyCentrePayloadDecoder.age(from: value)
        XCTAssertEqual(age?.ageGroup, .adult)
        XCTAssertEqual(age?.dateOfBirthSet, false)
        XCTAssertNil(age?.dateOfBirth)
        XCTAssertEqual(age?.ageGroup.isTeen, false)
    }

    // MARK: - Settings

    func testDecodesTeenSafetySettings() {
        let settings = FamilyCentrePayloadDecoder.settingsValue(settingsValue())
        XCTAssertNotNil(settings)
        XCTAssertEqual(settings?.actorId, "actor-teen-1")
        XCTAssertEqual(settings?.ageGroup, .teen)
        XCTAssertEqual(settings?.dailyScreenTimeMinutes, 60)
        XCTAssertEqual(settings?.limitsSetByParent, true)
        XCTAssertEqual(settings?.quietHoursEnabled, true)
        XCTAssertEqual(settings?.quietHoursStart, 22)
        XCTAssertEqual(settings?.quietHoursEnd, 7)
        XCTAssertEqual(settings?.quietHoursTimeZone, "Europe/London")
        XCTAssertEqual(settings?.quietHoursActiveNow, false)
        XCTAssertEqual(settings?.messagingMode, .followedOnly)
        XCTAssertEqual(settings?.sensitiveContentLimited, true)
        XCTAssertEqual(settings?.downloadsEnabled, false)
        XCTAssertEqual(settings?.allowPublicProfile, false)
        XCTAssertNil(settings?.allowPublicProfileGrantedByActorId)
        XCTAssertEqual(settings?.quietHours.display, "22:00 – 07:00")
    }

    func testSettingsRequiresAnActorId() {
        XCTAssertNil(FamilyCentrePayloadDecoder.settingsValue(.object(["ageGroup": .string("teen")])))
    }

    func testUnknownAgeGroupDecodesAsUnknown() {
        var value = settingsValue()
        if case .object(var fields) = value {
            fields["ageGroup"] = .string("under13")
            value = .object(fields)
        }
        XCTAssertEqual(FamilyCentrePayloadDecoder.settingsValue(value)?.ageGroup, .unknown)
    }

    // MARK: - Links

    func testDecodesLinksWithProfileObjects() {
        let page = FamilyCentrePayloadDecoder.links(from: linksValue())
        XCTAssertEqual(page.asParent.count, 1)
        XCTAssertEqual(page.asTeen.count, 2)
        XCTAssertEqual(page.asParent.first?.teen.handle, "alex.modula")
        XCTAssertEqual(page.asParent.first?.teen.displayName, "Alex")
        XCTAssertEqual(page.asParent.first?.teen.avatarUrl, "https://cdn.modula.digital/avatars/alex.png")
        XCTAssertEqual(page.asParent.first?.parent.handle, "mum.modula")
        XCTAssertEqual(page.asParent.first?.parentAgeVerified, true)
        XCTAssertEqual(page.asParent.first?.status, .active)
        XCTAssertEqual(page.asParent.first?.teenTitle, "Alex")
        XCTAssertEqual(page.link(id: "link-1")?.teen.handle, "alex.modula")
        XCTAssertNil(page.link(id: "missing"))
    }

    func testPendingInvitesDerivedFromAsTeen() {
        let page = FamilyCentrePayloadDecoder.links(from: linksValue())
        XCTAssertEqual(page.pendingInvites.count, 1)
        XCTAssertEqual(page.pendingInvites.first?.status, .pending)
    }

    func testRevokedLinkDecodes() {
        let revoked = FamilyCentrePayloadDecoder.linkValue(linkValue(status: "revoked"))
        XCTAssertEqual(revoked?.status, .revoked)
        XCTAssertEqual(revoked?.status.title, "Unlinked")
    }

    func testLinkUpdateReachesTheRightSide() {
        var page = FamilyCentrePayloadDecoder.links(from: linksValue())
        XCTAssertTrue(page.updateLink(id: "link-1") { $0.status = .revoked })
        XCTAssertEqual(page.asParent.first?.status, .revoked)
        XCTAssertFalse(page.updateLink(id: "missing") { $0.status = .revoked })
    }

    // MARK: - Children

    func testDecodesChildrenList() {
        let children = FamilyCentrePayloadDecoder.children(from: childrenValue())
        XCTAssertEqual(children.count, 1)
        XCTAssertEqual(children.first?.teen.handle, "alex.modula")
        XCTAssertEqual(children.first?.ageGroup, .teen)
        XCTAssertEqual(children.first?.linkId, "link-1")
        XCTAssertEqual(children.first?.settings.dailyScreenTimeMinutes, 60)
        XCTAssertEqual(children.first?.settings.messagingMode, .followedOnly)
    }

    // MARK: - Summary

    func testDecodesChildSummary() {
        let summary = FamilyCentrePayloadDecoder.summary(from: summaryValue())
        XCTAssertNotNil(summary)
        XCTAssertEqual(summary?.teenTitle, "Alex")
        XCTAssertEqual(summary?.ageGroup, .teen)
        XCTAssertEqual(summary?.screenTime.todayMinutes, 45)
        XCTAssertEqual(summary?.screenTime.weekMinutes, 320)
        XCTAssertEqual(summary?.screenTime.dailyLimitMinutes, 60)
        XCTAssertEqual(summary?.screenTime.quietHours.startHour, 22)
        XCTAssertEqual(summary?.screenTime.quietHours.endHour, 7)
        XCTAssertEqual(summary?.followingCount, 12)
        XCTAssertEqual(summary?.followersCount, 8)
        XCTAssertEqual(summary?.recentFollows.first?.handle, "moliboo")
        XCTAssertEqual(summary?.reportsFiledByTeen.count, 1)
        XCTAssertEqual(summary?.reportsFiledByTeen.recent.first?.category, "spam")
        XCTAssertEqual(summary?.reportsFiledAgainstTeen.count, 0)
        XCTAssertTrue(summary?.reportsFiledAgainstTeen.recent.isEmpty == true)
        XCTAssertEqual(summary?.reportsFiledOnBehalf.count, 2)
        XCTAssertEqual(summary?.reportsFiledOnBehalf.recent.first?.category, "harassment")
        XCTAssertEqual(summary?.reportsFiledOnBehalf.recent.first?.statusTitle, "Reviewing")
        XCTAssertEqual(summary?.settings.messagingMode, .followedOnly)
        XCTAssertEqual(summary?.settings.sensitiveContentLimited, true)
    }

    func testSummaryRequiresATeenProfile() {
        XCTAssertNil(FamilyCentrePayloadDecoder.summary(from: .object([:])))
    }

    // MARK: - Patches send only changed keys, flat

    func testSettingsPatchEncodesFlatKeysOnly() {
        var patch = TeenSafetySettingsPatch()
        patch.messagingMode = .parentsOnly
        patch.quietHoursStart = 21
        patch.quietHoursEnd = 6
        patch.dailyScreenTimeMinutes = .some(nil)
        let json = patch.json
        XCTAssertEqual(json["messagingMode"]?.string, "parents-only")
        XCTAssertEqual(json["quietHoursStart"]?.int, 21)
        XCTAssertEqual(json["quietHoursEnd"]?.int, 6)
        XCTAssertEqual(json["dailyScreenTimeMinutes"], .null)
        XCTAssertNil(json["quietHours"])
        XCTAssertNil(json["messaging"])
        XCTAssertNil(json["contentLevel"])
        XCTAssertNil(json["privateByDefault"])
    }

    func testSettingsPatchEncodesContentFlagAndDownloads() {
        let patch = TeenSafetySettingsPatch(sensitiveContentLimited: true, downloadsEnabled: false)
        XCTAssertEqual(patch.json["sensitiveContentLimited"]?.bool, true)
        XCTAssertEqual(patch.json["downloadsEnabled"]?.bool, false)
        XCTAssertNil(patch.json["quietHoursEnabled"])
    }

    // MARK: - Reports carry a real target

    func testReportCategoryMapping() {
        XCTAssertEqual(FamilyReportDraft.serverCategory(for: "Bullying or harassment"), "harassment")
        XCTAssertEqual(FamilyReportDraft.serverCategory(for: "Impersonation"), "impersonation")
        XCTAssertEqual(FamilyReportDraft.serverCategory(for: "Spam or scam"), "spam")
        XCTAssertEqual(FamilyReportDraft.serverCategory(for: "Inappropriate content"), "other")
        XCTAssertEqual(FamilyReportDraft.serverCategory(for: "Self-harm concern"), "other")
        XCTAssertEqual(FamilyReportDraft.serverCategory(for: "Something else"), "other")
    }

    func testReportDraftEncodesRealTargetAndOnBehalf() {
        let draft = FamilyReportDraft(
            categoryLabel: "Spam or scam",
            details: "Fake giveaway post",
            targetType: "profile",
            targetId: "profile-123",
            onBehalfOfActorId: "actor-teen-1"
        )
        XCTAssertEqual(draft.json["targetType"]?.string, "profile")
        XCTAssertEqual(draft.json["targetId"]?.string, "profile-123")
        XCTAssertEqual(draft.json["category"]?.string, "spam")
        XCTAssertEqual(draft.json["details"]?.string, "Fake giveaway post")
        XCTAssertEqual(draft.json["onBehalfOfActorId"]?.string, "actor-teen-1")
        XCTAssertNil(draft.json["targetHandle"])
    }

    func testProfileResolutionYieldsTheReportTargetId() {
        let value: JSONValue = .object([
            "id": .string("profile-123"),
            "handle": .string("scam.modula"),
            "displayName": .string("Scam"),
            "kind": .string("person")
        ])
        XCTAssertEqual(FamilyCentrePayloadDecoder.resolvedProfileId(from: value), "profile-123")
    }

    // MARK: - Formatting

    func testMinutesFormatting() {
        XCTAssertEqual(FamilyCentreFormatting.minutes(45), "45 min")
        XCTAssertEqual(FamilyCentreFormatting.minutes(60), "1 h")
        XCTAssertEqual(FamilyCentreFormatting.minutes(80), "1 h 20 min")
    }

    func testClockHourFormatting() {
        XCTAssertEqual(FamilyCentreFormatting.clockHour(22), "22:00")
        XCTAssertEqual(FamilyCentreFormatting.clockHour(7), "07:00")
        XCTAssertEqual(FamilyCentreFormatting.clockHour(0), "00:00")
        XCTAssertEqual(FamilyCentreFormatting.hourOptions.count, 24)
        XCTAssertEqual(FamilyCentreFormatting.hourOptions.first, 0)
        XCTAssertEqual(FamilyCentreFormatting.hourOptions.last, 23)
    }

    func testDateOfBirthStringFormatting() {
        var components = DateComponents()
        components.year = 2010
        components.month = 6
        components.day = 15
        components.hour = 12
        let date = Calendar.current.date(from: components)
        XCTAssertNotNil(date)
        XCTAssertEqual(date.map(FamilyCentreFormatting.dateOfBirthString(from:)), "2010-06-15")
    }

    func testAgeGroupTitles() {
        XCTAssertEqual(TeenAgeGroup.teen.title, "16 to 17")
        XCTAssertEqual(TeenAgeGroup.youngTeen.title, "Under 16")
        XCTAssertEqual(TeenAgeGroup.adult.title, "Adult")
        XCTAssertEqual(TeenAgeGroup.adult.isTeen, false)
        XCTAssertEqual(TeenAgeGroup.youngTeen.isTeen, true)
        XCTAssertEqual(TeenAgeGroup.teen.isTeen, true)
    }

    func testMessagingModesAreExactlyThree() {
        XCTAssertEqual(TeenMessagingMode.allCases.count, 3)
        XCTAssertEqual(TeenMessagingMode.followedOnly.rawValue, "followed-only")
        XCTAssertEqual(TeenMessagingMode.parentsOnly.rawValue, "parents-only")
        XCTAssertEqual(TeenMessagingMode.off.rawValue, "off")
    }

    // MARK: - Account change

    /// Account switch: reset drops the previous account's family data and
    /// returns every section to `.idle`, so `loadIfNeeded()` refreshes for
    /// the new account instead of serving the previous account's links,
    /// children and teen-safety settings.
    @MainActor
    func testStoreResetForAccountChangeClearsAndRearms() async throws {
        let ageValue: JSONValue = .object([
            "ageGroup": .string("young-teen"),
            "dateOfBirthSet": .bool(true),
            "dateOfBirth": .string("2011-04-02")
        ])
        let stub = StubFamilyCentreRepository(
            capabilities: FamilyCentrePayloadDecoder.capabilities(from: capabilitiesValue()),
            age: try XCTUnwrap(FamilyCentrePayloadDecoder.age(from: ageValue)),
            settings: try XCTUnwrap(FamilyCentrePayloadDecoder.settingsValue(settingsValue())),
            links: FamilyCentrePayloadDecoder.links(from: linksValue()),
            children: FamilyCentrePayloadDecoder.children(from: childrenValue())
        )
        let store = FamilyCentreStore(repository: stub)
        await store.refresh()
        XCTAssertEqual(store.settingsState, .loaded)
        XCTAssertNotNil(store.settings)
        XCTAssertEqual(store.children?.count, 1)
        XCTAssertEqual(store.serverAvailable, true)

        store.resetForAccountChange()
        XCTAssertNil(store.serverAvailable)
        XCTAssertNil(store.capabilities)
        XCTAssertNil(store.age)
        XCTAssertNil(store.settings)
        XCTAssertNil(store.links)
        XCTAssertNil(store.children)
        XCTAssertEqual(store.capabilitiesState, .idle)
        XCTAssertEqual(store.settingsState, .idle)
        XCTAssertEqual(store.linksState, .idle)
        XCTAssertEqual(store.childrenState, .idle)

        // The next account's data loads through the re-armed guard.
        await store.loadIfNeeded()
        XCTAssertEqual(store.settingsState, .loaded)
        XCTAssertEqual(store.children?.count, 1)
    }
}

/// Minimal `FamilyCentreRepository` stub: serves the decoded fixtures for
/// the five reads `refresh()` performs; every other route throws, as the
/// store tests never call them.
actor StubFamilyCentreRepository: FamilyCentreRepository {
    private let capabilitiesResult: TeenSafetyCapabilities
    private let ageResult: TeenAge
    private let settingsResult: TeenSafetySettings
    private let linksResult: FamilyLinksPage
    private let childrenResult: [FamilyChild]

    init(capabilities: TeenSafetyCapabilities, age: TeenAge, settings: TeenSafetySettings, links: FamilyLinksPage, children: [FamilyChild]) {
        capabilitiesResult = capabilities
        ageResult = age
        settingsResult = settings
        linksResult = links
        childrenResult = children
    }

    func capabilities() async throws -> TeenSafetyCapabilities { capabilitiesResult }
    func age() async throws -> TeenAge { ageResult }
    func setDateOfBirth(_ dateOfBirth: String) async throws -> TeenAge { ageResult }
    func teenSafetySettings() async throws -> TeenSafetySettings { settingsResult }
    func updateTeenSafety(_ patch: TeenSafetySettingsPatch) async throws -> TeenSafetySettings { settingsResult }
    func familyLinks() async throws -> FamilyLinksPage { linksResult }
    func children() async throws -> [FamilyChild] { childrenResult }
    func updateChildLimits(teenActorId: String, patch: TeenSafetySettingsPatch) async throws -> TeenSafetySettings { settingsResult }
    func setAllowPublicProfile(teenActorId: String, allowed: Bool) async throws -> TeenSafetySettings { settingsResult }

    func linkTeen(handle: String) async throws -> FamilyLink { throw stubError() }
    func respondToInvite(linkId: String, accept: Bool) async throws -> FamilyLink { throw stubError() }
    func revokeLink(linkId: String) async throws -> FamilyLink { throw stubError() }
    func childSummary(teenActorId: String) async throws -> FamilyChildSummary { throw stubError() }
    func resolveProfileId(handle: String) async throws -> String { throw stubError() }
    func fileReport(_ draft: FamilyReportDraft) async throws { throw stubError() }

    private func stubError() -> NSError { NSError(domain: "StubFamilyCentreRepository", code: 1, userInfo: nil) }
}
