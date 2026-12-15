import XCTest
@testable import Modula

/// Finds 406 and 408, native side. The server owns the truth (live
/// blocks, audiences and counts; the coarse record); these pin the
/// client to sending exactly what was set and reading back only what
/// the server sent.
final class SavedSearchAboutTests: XCTestCase {
    func testEmptyFiltersSendNothing() {
        let filters = AdvancedSearchFilters()
        XCTAssertTrue(filters.isEmpty)
        XCTAssertEqual(filters.activeCount, 0)
        XCTAssertTrue(filters.queryParameters.isEmpty)
        XCTAssertTrue(filters.bodyFields.isEmpty)
    }

    func testFiltersBecomeExactParameters() {
        var filters = AdvancedSearchFilters()
        filters.exactPhrase = " bright comet "
        filters.excludeWords = "dull, grey"
        filters.authorHandles = "@somebody"
        filters.hasMedia = true
        filters.hasLink = false
        filters.minLikes = 5
        filters.postKinds = ["media", "link"]
        filters.sort = "recent"
        let params = Dictionary(uniqueKeysWithValues: filters.queryParameters)
        XCTAssertEqual(params["exactPhrase"], "bright comet")
        XCTAssertEqual(params["excludeWords"], "dull, grey")
        XCTAssertEqual(params["authorHandles"], "@somebody")
        XCTAssertEqual(params["hasMedia"], "true")
        XCTAssertEqual(params["hasLink"], "false")
        XCTAssertEqual(params["minLikes"], "5")
        XCTAssertEqual(params["postKinds"], "link,media")
        XCTAssertEqual(params["sort"], "recent")
        XCTAssertNil(params["mentionedHandles"])
        XCTAssertNil(params["minReplies"])
        XCTAssertEqual(filters.bodyFields["hasMedia"], .bool(true))
        XCTAssertEqual(filters.bodyFields["minLikes"], .number(5))
        XCTAssertEqual(filters.bodyFields["excludeWords"], .array([.string("dull"), .string("grey")]))
    }

    func testSavedSearchReadsBackWhatTheServerStored() throws {
        let value: JSONValue = .object([
            "savedSearchId": .string("saved-1"),
            "name": .string("Comets"),
            "query": .string("comet"),
            "filters": .object([
                "entityTypes": .array([.string("post")]),
                "authorHandles": .array([.string("somebody")]),
                "excludeWords": .array([.string("dull")]),
                "hasMedia": .bool(true),
                "minLikes": .number(5),
                "postKinds": .array([.string("media")]),
                "sort": .string("relevance"),
                "createdAfter": .string("2026-12-01T00:00:00.000Z"),
            ]),
        ])
        let item = try XCTUnwrap(SavedSocialSearch(value: value))
        XCTAssertEqual(item.name, "Comets")
        XCTAssertEqual(item.entityTypes, ["post"])
        XCTAssertEqual(item.filters.authorHandles, "somebody")
        XCTAssertEqual(item.filters.hasMedia, true)
        XCTAssertEqual(item.filters.minLikes, 5)
        XCTAssertEqual(item.filters.postKinds, ["media"])
        // Relevance is the default, not a filter that does nothing.
        XCTAssertNil(item.filters.sort)
        XCTAssertNotNil(item.filters.createdAfter)
        XCTAssertNil(SavedSocialSearch(value: .object(["name": .string("No id")])))
    }

    func testSearchStateIdentityIncludesFilters() {
        var state = DiscoverSearchState()
        state.query = "comet"
        state.section = .posts
        XCTAssertTrue(state.matches(query: " comet ", section: .posts))
        var filters = AdvancedSearchFilters()
        filters.hasMedia = true
        XCTAssertFalse(state.matches(query: "comet", section: .posts, filters: filters))
        state.filters = filters
        XCTAssertTrue(state.matches(query: "comet", section: .posts, filters: filters))
        XCTAssertFalse(state.matches(query: "comet", section: .posts))
    }

    func testAboutIsCoarseAndExplainsItsMark() throws {
        let value: JSONValue = .object([
            "handle": .string("somebody"),
            "displayName": .string("Somebody"),
            "kind": .string("person"),
            "joinedMonth": .string("2026-03"),
            "verification": .object([
                "status": .string("verified"),
                "type": .string("person"),
                "basis": .object(["via": .string("application")]),
            ]),
            "affiliations": .array([.object([
                "pageHandle": .string("modula"),
                "pageDisplayName": .string("Modula"),
                "title": .string("Founder"),
                "basis": .string("dual_consent_verified_organisation"),
            ])]),
            "handleHistory": .object([
                "recorded": .bool(true),
                "changes": .number(1),
                "lastChangedMonth": .string("2026-11"),
            ]),
        ])
        let about = try XCTUnwrap(IdentityAbout(value: value))
        XCTAssertEqual(about.kindTitle, "Person")
        XCTAssertEqual(IdentityAbout.monthTitle(about.joinedMonth), "March 2026")
        XCTAssertEqual(about.verificationTitle, "Verified from an application Modula reviewed")
        XCTAssertEqual(about.affiliations.first?.title, "Founder")
        XCTAssertEqual(about.handleChanges, 1)
        XCTAssertNil(about.pageCategory)
    }

    func testAboutUnverifiedSecondaryAndBadPayload() throws {
        let value: JSONValue = .object([
            "handle": .string("second"),
            "displayName": .string("Second"),
            "kind": .string("team"),
            "joinedMonth": .string("2026-12"),
            "verification": .object(["status": .string("unverified"), "type": .null, "basis": .null]),
            "affiliations": .array([]),
            "handleHistory": .object(["recorded": .bool(false)]),
        ])
        let about = try XCTUnwrap(IdentityAbout(value: value))
        XCTAssertFalse(about.verified)
        XCTAssertEqual(about.verificationTitle, "Not verified")
        XCTAssertFalse(about.handleHistoryRecorded)
        XCTAssertNil(about.handleChanges)
        XCTAssertNil(IdentityAbout(value: .object(["handle": .string("x")])))
        XCTAssertEqual(IdentityAbout.monthTitle("not-a-month"), "not-a-month")
        XCTAssertEqual(IdentityAbout.verificationTypeTitle("organization"), "Organisation")
    }

    func testAboutIsInEveryIdentityMenuBeforeDestructive() {
        for relationship in [ProfileViewerRelationship.primary, .other, .acting, .owned, .pageRole] {
            let menu = ProfileContextActions.moreMenu(relationship: relationship)
            XCTAssertTrue(menu.contains { $0.id == "about-identity" }, "\(relationship)")
        }
        let stranger = ProfileContextActions.moreMenu(relationship: .other)
        let layout = ProfileMoreMenuLayout(actions: stranger, isOwn: false)
        let flat = layout.sections.flatMap { $0.map(\.id) }
        let aboutIndex = flat.firstIndex(of: "about-identity")
        let blockIndex = flat.firstIndex(of: "block")
        XCTAssertNotNil(aboutIndex)
        XCTAssertNotNil(blockIndex)
        if let aboutIndex, let blockIndex { XCTAssertLessThan(aboutIndex, blockIndex) }
    }
}
