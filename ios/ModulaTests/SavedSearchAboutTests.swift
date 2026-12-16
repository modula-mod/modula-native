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

/// X finds B (689–866 range), native list batch: the pure rules behind
/// Saved scopes/pick/selection, the Collections filter and the scheduled
/// countdown. Screens themselves need the Mac compile and Andrei's
/// phone; these pin only what must never be guessed.
final class FindsBListToolsTests: XCTestCase {
    func testSavedScopesAreMutuallyExclusive() {
        XCTAssertTrue(SavedListTools.matches(query: "comet", scope: .text, text: "A Comet",
                                             displayName: "Ana", handle: "ana"))
        XCTAssertFalse(SavedListTools.matches(query: "comet", scope: .people, text: "A Comet",
                                              displayName: "Ana", handle: "ana"))
        XCTAssertTrue(SavedListTools.matches(query: "@ana", scope: .people, text: "x",
                                             displayName: "Ana", handle: "ana"))
        XCTAssertFalse(SavedListTools.matches(query: "@ana", scope: .text, text: "x",
                                              displayName: "Ana", handle: "ana"))
        XCTAssertTrue(SavedListTools.matches(query: "  ", scope: .text, text: nil,
                                             displayName: nil, handle: nil))
    }

    func testPickStaysInsideShownAndRerollAvoidsCurrent() {
        XCTAssertNil(SavedListTools.pick(from: [], avoiding: nil, random: 3))
        XCTAssertEqual(SavedListTools.pick(from: ["a"], avoiding: "a", random: 9), "a")
        for random in 0..<20 {
            let picked = SavedListTools.pick(from: ["a", "b", "c"], avoiding: "b", random: random)
            XCTAssertNotNil(picked)
            XCTAssertNotEqual(picked, "b")
        }
    }

    func testSelectionReconcilesToLoadedOnly() {
        XCTAssertEqual(SavedListTools.reconciled(["a", "ghost"], loadedIDs: ["a", "b"]), ["a"])
    }

    func testOnlyWithPostsNeverHidesDefaultSaved() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func collection(_ id: String, items: [String], isDefault: Bool = false) -> ModulaCollection {
            ModulaCollection(id: id, name: id, storage: .local, itemIDs: items,
                             createdAt: now, updatedAt: now, isDefault: isDefault)
        }
        let visible = CollectionsListPresentation.visible(
            [collection("saved", items: [], isDefault: true),
             collection("empty", items: []),
             collection("full", items: ["p1"])],
            query: "", sort: .name, onlyWithPosts: true)
        XCTAssertEqual(visible.map(\.id), ["saved", "full"])
    }

    func testCountdownGranularityAndDueIsNotPublished() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(ScheduledPostPresentation.countdown(publishAt: now.addingTimeInterval(-60), now: now),
                       "Due now — waiting for the server")
        XCTAssertEqual(ScheduledPostPresentation.countdown(publishAt: now.addingTimeInterval(30), now: now),
                       "Publishes in under a minute")
        XCTAssertEqual(ScheduledPostPresentation.countdown(publishAt: now.addingTimeInterval(90), now: now),
                       "Publishes in 1 minute")
        XCTAssertEqual(ScheduledPostPresentation.countdown(publishAt: now.addingTimeInterval(2 * 3600 + 14 * 60), now: now),
                       "Publishes in 2h 14m")
        XCTAssertEqual(ScheduledPostPresentation.countdown(publishAt: now.addingTimeInterval(3 * 86_400 + 2 * 3600), now: now),
                       "Publishes in 3d 2h")
    }

    func testCombinedSearchAndFilterEmptyStates() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func collection(_ id: String, name: String, items: [String],
                        isDefault: Bool = false) -> ModulaCollection {
            ModulaCollection(id: id, name: name, storage: .local, itemIDs: items,
                             createdAt: now, updatedAt: now, isDefault: isDefault)
        }
        let all = [collection("saved", name: "Saved posts", items: [], isDefault: true),
                   collection("trips", name: "Trips", items: []),
                   collection("ideas", name: "Saved ideas", items: []),
                   collection("food", name: "Food", items: ["p1"])]
        func state(_ query: String, _ only: Bool) -> CollectionsListPresentation.EmptyState? {
            CollectionsListPresentation.emptyState(all, query: query, onlyWithPosts: only)
        }
        // Names the filter hid are never "no match" — with the default
        // matching too ("saved" hits the default) and without it ("trips").
        XCTAssertEqual(state("trips", true), .matchesHiddenByFilter)
        XCTAssertEqual(state("saved", true), .matchesHiddenByFilter)
        XCTAssertEqual(state("zzz", true), .noNameMatch)
        XCTAssertEqual(state("zzz", false), .noNameMatch)
        // Filter off, or a visible match, or only the default matching:
        // nothing to explain.
        XCTAssertNil(state("trips", false))
        XCTAssertNil(state("food", true))
        XCTAssertNil(state("posts", true))
        XCTAssertNil(state("", true))
        let emptyOnly = [all[0], all[1]]
        XCTAssertEqual(CollectionsListPresentation.emptyState(emptyOnly, query: "",
                                                              onlyWithPosts: true),
                       .allHiddenByFilter)
        XCTAssertNil(CollectionsListPresentation.emptyState(emptyOnly, query: "",
                                                            onlyWithPosts: false))
        XCTAssertNil(CollectionsListPresentation.emptyState([all[0]], query: "",
                                                            onlyWithPosts: true))
    }}

/// Batch P: the shared ISO pair and the fixed UTC formatters keep the
/// exact answers the per-call formatters gave. Written, not run in
/// this batch (no Mac compile).
final class BatchPFixedFormatterTests: XCTestCase {
    // IdentitiesView is main-actor isolated; the fixed-formatter
    // test below stays nonisolated on purpose.
    @MainActor
    func testTransferDayLabelReadsBothISOSShapes() {
        // Midday UTC is the same local day for the plain and the
        // fractional spelling in every time zone.
        let plain = IdentitiesView.dayLabel("2026-12-16T12:00:00Z")
        XCTAssertNotNil(plain)
        XCTAssertEqual(IdentitiesView.dayLabel("2026-12-16T12:00:00.500Z"), plain)
        XCTAssertNil(IdentitiesView.dayLabel(nil))
        XCTAssertNil(IdentitiesView.dayLabel(""))
        XCTAssertNil(IdentitiesView.dayLabel("not-a-date"))
        XCTAssertNil(IdentitiesView.dayLabel("2026-12-16"))
    }

    func testFixedUTCFormattersAreStableAcrossReads() {
        // 2026-12-09 12:00 UTC, the care tests' fixed today.
        let today = Date(timeIntervalSince1970: 1_796_817_600)
        XCTAssertEqual(MolibooBondingMath.daysSinceLastCare(lastCareDate: "2026-12-08", today: today), 1)
        XCTAssertEqual(MolibooBondingMath.daysSinceLastCare(lastCareDate: "2026-12-08", today: today), 1)
        XCTAssertNil(MolibooBondingMath.daysSinceLastCare(lastCareDate: "not-a-date", today: today))
        for kind in LegalDocument.Kind.allCases {
            let document = LegalDocument.document(kind)
            XCTAssertNotNil(document.lastUpdatedDate)
            XCTAssertEqual(document.lastUpdatedDate, document.lastUpdatedDate)
        }
    }
}
