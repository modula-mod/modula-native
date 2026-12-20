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
        XCTAssertEqual(about.verificationTitle, "Verified from an application modula reviewed")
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
        let flat = layout.allActions.map(\.id)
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

/// Andrei, 2026-12-16: Mute did nothing on screen, the dropdown was
/// the stock menu, About was a grey form. These pin the facts the new
/// panel is allowed to show -- a server mute state with a way back,
/// real doors only, safety in its own room, and only the report
/// categories production accepts.
@MainActor
final class IdentityMenuMuteTests: XCTestCase {
    private func list(_ ids: [String], hasMore: Bool? = nil) throws -> IdentityMuteList {
        var value: [String: JSONValue] = [
            "items": .array(ids.map { .object(["profileId": .string($0)]) })
        ]
        if let hasMore { value["hasMore"] = .bool(hasMore) }
        return try IdentityMuteList.decode(.object(value))
    }

    func testMuteStateComesFromTheServerListAndSurvivesRelaunch() throws {
        // A fresh launch has no memory of the tap: the same server
        // list is the whole persistence story, and it must answer
        // muted again.
        let read = try list(["profile-team", "profile-person"])
        XCTAssertEqual(read.state(profileID: "profile-team"), .muted)
        XCTAssertEqual(read.state(profileID: "profile-person"), .muted)
        XCTAssertEqual(read.state(profileID: "profile-other"), .unmuted)
        XCTAssertEqual(try list(["profile-team"]).state(profileID: "profile-team"), .muted)
    }

    func testTruncatedListNeverCallsAnAbsentIdentityUnmuted() throws {
        let full = try list((0..<IdentityMuteList.productionLimit).map { "p\($0)" })
        XCTAssertTrue(full.truncated)
        XCTAssertEqual(full.state(profileID: "p1"), .muted)
        XCTAssertEqual(full.state(profileID: "absent"), .unconfirmed)
        // Server #543's additive signal, when it lands.
        XCTAssertTrue(try list(["a"], hasMore: true).truncated)
        XCTAssertFalse(try list(["a"], hasMore: false).truncated)
        // Idempotent mute is still offerable; a failed read is not.
        XCTAssertEqual(IdentityMuteState.unconfirmed.requestedMuted, true)
        XCTAssertEqual(IdentityMuteState.muted.requestedMuted, false)
        XCTAssertNil(IdentityMuteState.failed.requestedMuted)
        XCTAssertNil(IdentityMuteState.loading.requestedMuted)
    }

    func testMenuSaysUnmuteOnlyWhenMutedAndRetryWhenUnknown() {
        func muteRow(_ state: IdentityMuteState, busy: Bool = false) -> ModulaContextAction? {
            var options = ProfileContextActions.IdentityOptions()
            options.muteState = state
            options.muteBusy = busy
            return ProfileContextActions.moreMenu(relationship: .other, options: options)
                .first { $0.id == "mute" || $0.id == "mute-retry" }
        }
        XCTAssertEqual(muteRow(.unmuted)?.title, "Mute")
        XCTAssertEqual(muteRow(.muted)?.title, "Unmute")
        XCTAssertEqual(muteRow(.failed)?.id, "mute-retry")
        XCTAssertEqual(muteRow(.loading)?.role, .loading)
        XCTAssertEqual(muteRow(.muted, busy: true)?.role, .loading)
    }

    func testStrangerPanelOffersOnlyRealDoorsAndSafetyLast() {
        var options = ProfileContextActions.IdentityOptions()
        options.muteState = .muted
        options.isFollowing = true
        options.canFollow = true
        options.messageTitle = "Message"
        options.shelves = ["posts", "media", "followers", "not-a-shelf"]
        options.hasPhoto = true
        options.canCopyHandle = true
        options.canShowCode = true
        let actions = ProfileContextActions.moreMenu(relationship: .other, options: options)
        let ids = Set(actions.map(\.id))
        XCTAssertTrue(ids.isSuperset(of: [
            "mute", "modula-code", "about-identity", "block", "report",
            "share", "copy-link"]))
        // Slimmed 2026-12-18: Message and Follow/Unfollow are the
        // hero pills under the cover, the shelves stand in the shelf
        // bar, the picture opens by tapping it and the handle copies
        // by tapping it -- the dropdown repeats none of them, and
        // invents no doors either.
        for repeated in ["message", "follow-toggle", "shelf-posts", "shelf-media",
                         "shelf-followers", "shelf-following", "view-photo",
                         "view-cover", "copy-handle", "shelf-not-a-shelf"] {
            XCTAssertFalse(ids.contains(repeated), repeated)
        }
        let layout = ProfileMoreMenuLayout(actions: actions, isOwn: false)
        // One plain group, no Explore step, safety last -- no tile
        // row, no section cards (Andrei, 2026-12-17; slimmed
        // 2026-12-18).
        XCTAssertEqual(layout.groups.map { $0.map(\.id) },
                       [["share", "copy-link", "modula-code", "about-identity"]])
        XCTAssertTrue(layout.explore.isEmpty)
        XCTAssertEqual(layout.safety.map(\.id), ["mute", "block", "report"])
        XCTAssertEqual(Set(layout.allActions.map(\.id)), ids,
                       "No action vanishes between menu and panel")
        XCTAssertEqual(layout.allActions.count, ids.count, "Nothing appears twice")
    }

    func testOwnAndManagedIdentitiesNeverGetStrangerActions() {
        var options = ProfileContextActions.IdentityOptions()
        options.shelves = ["posts", "followers"]
        options.canCopyHandle = true
        options.canShowInsights = true
        options.canShowDashboard = true
        let primary = Set(ProfileContextActions.moreMenu(
            relationship: .primary, options: options).map(\.id))
        XCTAssertTrue(primary.isSuperset(of: ["insights"]))
        // Saved and Drafts live in the sidebar, not the dropdown
        // (Andrei, 2026-12-18).
        XCTAssertFalse(primary.contains("saved"))
        XCTAssertFalse(primary.contains("drafts"))
        // Edit and the dashboard stand on the page itself since the
        // 2026-12-18 slimming (toolbar pencil, dashboard row).
        XCTAssertFalse(primary.contains("edit"))
        XCTAssertFalse(primary.contains("dashboard"))
        for relationship in [ProfileViewerRelationship.primary, .acting, .owned, .pageRole] {
            let ids = Set(ProfileContextActions.moreMenu(
                relationship: relationship, canManageIdentity: true,
                canActAs: true, options: options).map(\.id))
            XCTAssertTrue(ids.isDisjoint(with: ["mute", "block", "report", "message", "follow-toggle"]),
                          "\(relationship)")
            XCTAssertTrue(ids.contains("about-identity"))
        }
        // Insights and monetisation are the primary's account surfaces.
        let team = Set(ProfileContextActions.moreMenu(
            relationship: .owned, canManageIdentity: true, options: options).map(\.id))
        XCTAssertFalse(team.contains("insights"))
        XCTAssertFalse(team.contains("dashboard"))
        XCTAssertTrue(team.contains("manage-identity"))
    }

    func testOwnMenuIsCompactGroupsAndNoExploreStep() {
        var options = ProfileContextActions.IdentityOptions()
        options.shelves = ["posts", "media", "modules", "followers", "following", "connections", "links"]
        options.hasPhoto = true
        options.hasCover = true
        options.canCopyHandle = true
        options.canShowInsights = true
        options.canShowDashboard = true
        let actions = ProfileContextActions.moreMenu(relationship: .primary, options: options)
        let layout = ProfileMoreMenuLayout(actions: actions, isOwn: true)
        XCTAssertEqual(layout.groups.map { $0.map(\.id) },
                       [["insights", "settings"],
                        ["profiles", "identities"],
                        ["copy-link", "preview-visitor", "about-identity"]])
        XCTAssertTrue(layout.explore.isEmpty)
        XCTAssertTrue(layout.safety.isEmpty)
        XCTAssertEqual(Set(layout.allActions.map(\.id)), Set(actions.map(\.id)))
        XCTAssertEqual(layout.allActions.count, actions.count, "Nothing appears twice")
        // Seven rows at rest since the 2026-12-18 slimming (Saved
        // and Drafts moved out to the sidebar), no Explore step;
        // the estimate stands on a phone screen.
        let rows = layout.groups.flatMap { $0 }.count
        XCTAssertEqual(rows, 7)
        XCTAssertLessThan(IdentityMenuDropdownLayout.estimatedListHeight(
            rowCount: rows, separatorCount: 3), 700)
        // Identity, not profile: the arrangements row says so.
        XCTAssertEqual(actions.first { $0.id == "profiles" }?.title, "Arrangements")
        XCTAssertTrue(actions.allSatisfy { !$0.title.contains("Profile") })
        // The dashboard door names what it opens, never Money: this
        // menu is ungated for a signed-in primary identity, minor
        // included, so no title or dashboard subtitle may name
        // monetisation, subscriptions, tips, gifts or payouts until
        // payments are real (PR #912 review 6391136363).
        // The dashboard door left the menu (its row stands on the
        // page); its pinned wording stays with the constants.
        XCTAssertNil(actions.first { $0.id == "dashboard" })
        XCTAssertEqual(ProfileContextActions.dashboardMenuTitle, "Creator dashboard")
        XCTAssertEqual(ProfileContextActions.dashboardMenuSubtitle,
                       "Insights and creator tools")
        for word in ["monetis", "monetiz", "subscription", "tip", "gift",
                     "payout", "earnings", "money"] {
            XCTAssertTrue(actions.allSatisfy { !$0.title.lowercased().contains(word) }, word)
            XCTAssertFalse(ProfileContextActions.dashboardMenuSubtitle
                .lowercased().contains(word), word)
        }
    }

    func testMenuGeometryKeepsMarginsAndNeverClaimsTheCap() {
        // Dropdown-wide on a large phone, never the old panel's
        // width; margins kept on a small one, the usable width at
        // accessibility sizes.
        XCTAssertEqual(IdentityMenuDropdownLayout.width(availableWidth: 440, accessibilitySize: false), 284)
        XCTAssertEqual(IdentityMenuDropdownLayout.width(availableWidth: 280, accessibilitySize: false), 256)
        XCTAssertEqual(IdentityMenuDropdownLayout.width(availableWidth: 393, accessibilitySize: true), 369)
        XCTAssertEqual(IdentityMenuDropdownLayout.width(availableWidth: 10, accessibilitySize: false), 0)
        // Measured rows stand; the cap only bounds scrolling.
        XCTAssertEqual(IdentityMenuDropdownLayout.listHeight(measured: 300, estimated: 400, cap: 700), 300)
        XCTAssertEqual(IdentityMenuDropdownLayout.listHeight(measured: 900, estimated: 400, cap: 700), 700)
        XCTAssertEqual(IdentityMenuDropdownLayout.listHeight(measured: 0, estimated: 400, cap: 700), 400)
        XCTAssertEqual(IdentityMenuDropdownLayout.listHeight(measured: 0, estimated: 400, cap: -5), 0)
    }

    func testDropdownDropsFromTheMeasuredEllipsisButton() {
        // In a tab: trailing edges aligned with the button, one
        // gap under it, and only the room below that point.
        let tab = IdentityMenuDropdownLayout.placement(
            containerSize: CGSize(width: 393, height: 852), containerOrigin: .zero,
            anchor: CGRect(x: 341, y: 59, width: 40, height: 40), menuWidth: 284)
        XCTAssertEqual(tab, .init(leading: 97, top: 107, availableHeight: 733))
        XCTAssertEqual(tab.leading + 284, 381, "the button's trailing edge, not the screen's")

        // Inside the identity panel the overlay does not start at
        // the window's corner: the same button, read globally,
        // lands in the panel's own coordinates.
        let panel = IdentityMenuDropdownLayout.placement(
            containerSize: CGSize(width: 361, height: 720),
            containerOrigin: CGPoint(x: 16, y: 90),
            anchor: CGRect(x: 321, y: 110, width: 40, height: 40), menuWidth: 284)
        XCTAssertEqual(panel, .init(leading: 61, top: 68, availableHeight: 640))

        // Margins win over the anchor at either edge, a button low
        // on the screen leaves no height to claim, and an anchor
        // that has not measured yet falls back to the trailing
        // margin rather than a guessed button.
        XCTAssertEqual(IdentityMenuDropdownLayout.placement(
            containerSize: CGSize(width: 393, height: 852), containerOrigin: .zero,
            anchor: CGRect(x: 20, y: 59, width: 40, height: 40), menuWidth: 284).leading, 12)
        XCTAssertEqual(IdentityMenuDropdownLayout.placement(
            containerSize: CGSize(width: 393, height: 852), containerOrigin: .zero,
            anchor: CGRect(x: 370, y: 59, width: 40, height: 40), menuWidth: 284).leading, 97)
        XCTAssertEqual(IdentityMenuDropdownLayout.placement(
            containerSize: CGSize(width: 393, height: 852), containerOrigin: .zero,
            anchor: CGRect(x: 341, y: 800, width: 40, height: 40), menuWidth: 284).availableHeight, 0)
        XCTAssertEqual(IdentityMenuDropdownLayout.placement(
            containerSize: CGSize(width: 393, height: 852), containerOrigin: .zero,
            anchor: .zero, menuWidth: 284),
            .init(leading: 97, top: 12, availableHeight: 828))
    }

    func testUnnamedActionStillStandsBeforeSafety() {
        let actions = ProfileContextActions.moreMenu(isOwn: false)
            + [ModulaContextAction(id: "someday", title: "Someday", systemImage: "sparkles")]
        let layout = ProfileMoreMenuLayout(actions: actions, isOwn: false)
        XCTAssertTrue(layout.groups.flatMap { $0 }.contains { $0.id == "someday" })
        XCTAssertEqual(layout.safety.map(\.id), ["mute", "block", "report"])
    }

    func testReportReasonsAreExactlyWhatProductionAccepts() {
        XCTAssertEqual(Set(IdentityReportReason.all.map(\.id)),
                       ["spam", "harassment", "impersonation", "illegal-content", "privacy", "other"])
    }

    func testAccountChangeDropsMuteState() {
        let store = ProfileStore(client: GreenfieldClient(baseURL: nil))
        XCTAssertEqual(store.muteState(profileID: "anyone"), .loading)
        store.resetForAccountChange()
        XCTAssertNil(store.muteList)
        XCTAssertFalse(store.muteListLoaded)
        XCTAssertTrue(store.muteBusyIDs.isEmpty)
    }

    func testKindsStayDistinctInThePassport() {
        XCTAssertEqual(IdentityPresentation.resolve(rawKind: "person", pageCategory: nil), .personal)
        XCTAssertEqual(IdentityPresentation.resolve(rawKind: "team", pageCategory: nil), .team)
        XCTAssertEqual(IdentityPresentation.resolve(rawKind: "organisation", pageCategory: nil), .organisation)
        XCTAssertNotEqual(IdentityPresentation.resolve(rawKind: "team", pageCategory: "community"), .team)
    }

    func testMalformedMutesResponseFailsInsteadOfGuessingUnmuted() throws {
        // A real empty list is a fact; a malformed one is not.
        let empty = try IdentityMuteList.decode(.object(["items": .array([])]))
        XCTAssertFalse(empty.truncated)
        XCTAssertEqual(empty.state(profileID: "anyone"), .unmuted)
        let malformed: [JSONValue] = [
            .object([:]),
            .object(["items": .null]),
            .object(["items": .object([:])]),
            .object(["items": .array([.object([:])])]),
            .object(["items": .array([.object(["profileId": .string("")])])]),
            .object(["items": .array([.object(["profileId": .string("  ")])])]),
            .object(["items": .array([.object(["profileId": .number(7)])])]),
            .object(["items": .array([
                .object(["profileId": .string("real")]),
                .object(["handle": .string("no-id")])])]),
            .object(["items": .array([]), "hasMore": .string("yes")]),
            .array([]),
        ]
        for value in malformed {
            XCTAssertThrowsError(try IdentityMuteList.decode(value), "\(value)") { error in
                XCTAssertEqual(error as? IdentityMuteList.DecodeError, .malformed)
            }
        }
    }

    func testMalformedMutesReadLandsInRetryStateNotUnmuted() async {
        let service = FakeIdentityMuteService(
            list: IdentityMuteList(profileIDs: [], truncated: false),
            readError: IdentityMuteList.DecodeError.malformed)
        let store = ProfileStore(client: GreenfieldClient(baseURL: nil), muteService: service)
        await store.loadMuteStateIfNeeded()
        XCTAssertEqual(store.muteState(profileID: "anyone"), .failed)
        XCTAssertFalse(store.muteListLoaded)
    }

    /// Review 6382779046: Settings unmute and the comment mute used to
    /// write around ProfileStore, so its once-per-account cache lied
    /// until relaunch. Both callers now call setMuted; this pins that
    /// the shared cache moves with those exact writes, with no reload
    /// (loadMuteStateIfNeeded returns once loaded), and rolls back
    /// when the server refuses.
    func testSettingsUnmuteAndCommentMuteUpdateTheSharedCache() async {
        let service = FakeIdentityMuteService(
            list: IdentityMuteList(profileIDs: ["settings-person"], truncated: false))
        let store = ProfileStore(client: GreenfieldClient(baseURL: nil), muteService: service)
        await store.loadMuteStateIfNeeded()
        XCTAssertEqual(store.muteState(profileID: "settings-person"), .muted)
        XCTAssertEqual(store.muteState(profileID: "comment-author"), .unmuted)

        // The Settings RelationshipListView undo write.
        let unmuted = await store.setMuted(false, profileID: "settings-person")
        XCTAssertTrue(unmuted)
        await store.loadMuteStateIfNeeded()
        XCTAssertEqual(store.muteState(profileID: "settings-person"), .unmuted)

        // The PostCommentsView muteAuthor write.
        let muted = await store.setMuted(true, profileID: "comment-author")
        XCTAssertTrue(muted)
        await store.loadMuteStateIfNeeded()
        XCTAssertEqual(store.muteState(profileID: "comment-author"), .muted)
        let writes = await service.writes
        XCTAssertEqual(writes, ["unmute:settings-person", "mute:comment-author"])

        // A refused write puts the previous fact back.
        await service.setFailWrites(true)
        let refused = await store.setMuted(false, profileID: "comment-author")
        XCTAssertFalse(refused)
        XCTAssertEqual(store.muteState(profileID: "comment-author"), .muted)
    }

    func testMessageIsPersonalStrangersOnly() {
        func title(_ relationship: ProfileViewerRelationship,
                   _ presentation: IdentityPresentation) -> String? {
            ProfileContextActions.identityMessageTitle(
                relationship: relationship, presentation: presentation,
                availableTitle: "Message")
        }
        XCTAssertEqual(title(.other, .personal), "Message")
        // Secondary actors: messaging them is unproven in production.
        XCTAssertNil(title(.other, .team))
        XCTAssertNil(title(.other, .organisation))
        XCTAssertNil(title(.other, IdentityPresentation.resolve(rawKind: "team", pageCategory: "community")))
        XCTAssertNil(title(.other, IdentityPresentation.resolve(rawKind: "organisation", pageCategory: "company")))
        XCTAssertNil(title(.other, .unknown("service")))
        for relationship in [ProfileViewerRelationship.primary, .acting, .owned, .pageRole] {
            XCTAssertNil(title(relationship, .personal), "\(relationship)")
        }
        // No send capability, no door, even for a person.
        XCTAssertNil(ProfileContextActions.identityMessageTitle(
            relationship: .other, presentation: .personal, availableTitle: nil))

        // The panel itself: a team stranger's Follow and Message
        // live on the hero pills, never in the dropdown (2026-12-18).
        var options = ProfileContextActions.IdentityOptions()
        options.canFollow = true
        options.messageTitle = title(.other, .team)
        let ids = Set(ProfileContextActions.moreMenu(relationship: .other, options: options).map(\.id))
        XCTAssertFalse(ids.contains("follow-toggle"))
        XCTAssertFalse(ids.contains("message"))
    }
}

/// In-memory mute service: the store tests above must never touch a
/// network or a real identity.
private actor FakeIdentityMuteService: IdentityMuteService {
    private var list: IdentityMuteList
    private let readError: IdentityMuteList.DecodeError?
    private var failWrites = false
    private(set) var writes: [String] = []

    init(list: IdentityMuteList, readError: IdentityMuteList.DecodeError? = nil) {
        self.list = list
        self.readError = readError
    }

    func setFailWrites(_ value: Bool) { failWrites = value }

    func mutedIdentities() async throws -> IdentityMuteList {
        if let readError { throw readError }
        return list
    }

    func mute(profileID: ProfileID) async throws {
        if failWrites { throw IdentityMuteList.DecodeError.malformed }
        writes.append("mute:" + profileID)
        list.profileIDs.insert(profileID)
    }

    func unmute(profileID: ProfileID) async throws {
        if failWrites { throw IdentityMuteList.DecodeError.malformed }
        writes.append("unmute:" + profileID)
        list.profileIDs.remove(profileID)
    }
}
