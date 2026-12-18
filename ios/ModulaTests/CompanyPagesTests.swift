import Foundation
import XCTest
@testable import Modula

/// Company Pages (company-pages DESIGN §§1–3, §7): DTO decoding against
/// the shipped server contract (tip 170) and the acting-as store's
/// visible-fallback behaviour. Static verification only until the Mac
/// compile-check runs — these tests are the executable form of the
/// contract notes in `GreenfieldClient+CompanyPages.swift`.
@MainActor
final class CompanyPagesTests: XCTestCase {

    private func json(_ object: [String: Any]) -> JSONValue {
        let data = try! JSONSerialization.data(withJSONObject: object)
        return try! JSONDecoder().decode(JSONValue.self, from: data)
    }

    // MARK: DTO decoding

    func testPageBlockDecodesShippedShape() {
        let block = ProfilePageBlock.from(json([
            "category": "company",
            "about": "We make things.",
            "links": [["label": "Website", "url": "https://example.com"]],
            "verifiedOrganisation": true,
            "teamCount": 3,
        ]))
        XCTAssertEqual(block?.category, "company")
        XCTAssertEqual(block?.about, "We make things.")
        XCTAssertEqual(block?.links.count, 1)
        XCTAssertEqual(block?.verifiedOrganisation, true)
        XCTAssertEqual(block?.teamCount, 3)
    }

    func testPageBlockAbsentIsNil() {
        XCTAssertNil(ProfilePageBlock.from(nil))
        XCTAssertNil(ProfilePageBlock.from(json(["teamCount": 0])))
    }

    func testAffiliationBylineDecodesShippedShape() {
        let rows = AffiliationByline.decodeList(.array([
            .object([
                "pageActorId": .string("actor-1"),
                "pageHandle": .string("milea-studio"),
                "pageDisplayName": .string("Milea Studio"),
                "title": .string("Designer"),
            ]),
        ]))
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.pageHandle, "milea-studio")
        XCTAssertEqual(rows.first?.title, "Designer")
        XCTAssertEqual(rows.first?.pageInitials, "MS")
    }

    // MARK: Byline badge model (I2)

    func testAffiliationBadgeModelZeroOneAndThree() {
        func row(_ id: String, _ handle: String, _ name: String) -> AffiliationByline {
            AffiliationByline(pageActorId: id, pageHandle: handle,
                              pageDisplayName: name, title: "")
        }
        let acme = row("a1", "acme", "Acme")
        let beta = row("a2", "beta", "Beta Studio")
        let gamma = row("a3", "gamma", "Gamma")

        // No displayable rows, no badge — nothing is invented.
        XCTAssertNil(AffiliationBadgeModel([]))

        // One page: the mark alone, no overflow, the old wording.
        let one = AffiliationBadgeModel([acme])
        XCTAssertEqual(one?.primary, acme)
        XCTAssertEqual(one?.overflowCount, 0)
        XCTAssertNil(one?.overflowText)
        XCTAssertEqual(one?.accessibilityLabel, "Affiliated with Acme")
        XCTAssertEqual(one?.accessibilityHint, "Opens the page")

        // Three pages: first row stays the mark and the destination
        // (server order, no client ranking), "+2" for the eye and
        // every page named for VoiceOver.
        let three = AffiliationBadgeModel([acme, beta, gamma])
        XCTAssertEqual(three?.primary, acme)
        XCTAssertEqual(three?.primary.pageHandle, "acme")
        XCTAssertEqual(three?.overflowCount, 2)
        XCTAssertEqual(three?.overflowText, "+2")
        XCTAssertEqual(three?.accessibilityLabel,
                       "Affiliated with Acme, Beta Studio, Gamma")
        XCTAssertEqual(three?.accessibilityHint, "Opens Acme, the first page")

        // Order is the DTO's, not alphabetical: reversing the rows
        // reverses the mark.
        XCTAssertEqual(AffiliationBadgeModel([gamma, acme])?.primary, gamma)
        XCTAssertEqual(AffiliationBadgeModel([gamma, acme])?.overflowText, "+1")

        // A page sent twice counts once, in first-seen order, and a
        // blank display name is read as its handle, never as silence.
        let repeated = AffiliationBadgeModel([acme, acme, beta])
        XCTAssertEqual(repeated?.overflowCount, 1)
        XCTAssertEqual(repeated?.accessibilityLabel, "Affiliated with Acme, Beta Studio")
        XCTAssertEqual(AffiliationBadgeModel([row("a9", "quiet", "  ")])?.accessibilityLabel,
                       "Affiliated with quiet")
    }

    /// #675 B1/B2 pure pieces: the row-label fragment, named action
    /// and tile name the messages pattern and sibling badge share.
    /// SwiftUI nesting and VoiceOver behaviour are phone QA, not
    /// claimed here.
    func testAffiliationBadgeModelRowActionAndTile() {
        func row(_ id: String, _ handle: String, _ name: String) -> AffiliationByline {
            AffiliationByline(pageActorId: id, pageHandle: handle,
                              pageDisplayName: name, title: "")
        }
        let acme = row("a1", "acme", "Acme Studio")
        let beta = row("a2", "beta", "Beta")
        let gamma = row("a3", "gamma", "Gamma")

        // Zero rows: no model, so no fragment, action or mark.
        XCTAssertNil(AffiliationBadgeModel([]))

        let one = AffiliationBadgeModel([acme])
        XCTAssertEqual(one?.rowLabelFragment, "Affiliated with Acme Studio")
        XCTAssertEqual(one?.actionTitle, "Open Acme Studio")
        XCTAssertEqual(one?.destinationHandle, "acme")
        XCTAssertEqual(one?.primaryInitials, "AS")

        let three = AffiliationBadgeModel([acme, beta, gamma])
        XCTAssertEqual(three?.rowLabelFragment, "Affiliated with Acme Studio, Beta, Gamma")
        XCTAssertEqual(three?.actionTitle, "Open Acme Studio")
        XCTAssertEqual(three?.destinationHandle, "acme")

        // A non-adjacent repeat counts once, in first-seen order.
        let repeated = AffiliationBadgeModel([acme, beta, acme])
        XCTAssertEqual(repeated?.overflowText, "+1")
        XCTAssertEqual(repeated?.rowLabelFragment, "Affiliated with Acme Studio, Beta")

        // Two-digit overflow is exact, never capped.
        let many = AffiliationBadgeModel((0..<12).map { row("p\($0)", "page\($0)", "Page \($0)") })
        XCTAssertEqual(many?.overflowText, "+11")
        XCTAssertEqual(many?.actionTitle, "Open Page 0")

        // A blank display name falls back to the handle for the label,
        // the action and the tile — never a blank tile.
        let blank = AffiliationBadgeModel([row("a9", "quiet", "  ")])
        XCTAssertEqual(blank?.primaryName, "quiet")
        XCTAssertEqual(blank?.primaryInitials, "QU")
        XCTAssertEqual(blank?.actionTitle, "Open quiet")
        XCTAssertEqual(blank?.rowLabelFragment, "Affiliated with quiet")
    }

    func testMyPageDecodesOwnedAndRoleHeld() {
        let owned = MyPage.from(json([
            "actorId": "a1", "handle": "acme", "displayName": "Acme",
            "category": "company", "access": "owner", "role": NSNull(),
        ]))
        XCTAssertEqual(owned?.isOwned, true)
        XCTAssertEqual(owned?.accessLabel, "Owner")
        let held = MyPage.from(json([
            "actorId": "a2", "handle": "beta", "displayName": "Beta",
            "category": "brand", "access": "editor", "role": "editor",
        ]))
        XCTAssertEqual(held?.isOwned, false)
        XCTAssertEqual(held?.accessLabel, "Editor")
    }

    func testCategoryEnumMatchesServerEnum() {
        XCTAssertEqual(
            PageCategory.allCases.map(\.rawValue),
            ["company", "brand", "publication", "community", "creator"]
        )
    }

    func testProfileDecodesPageAndAffiliations() {
        let profile = ProfilePayloadDecoder.profile(from: json([
            "id": "profile-1",
            "actorId": "actor-1",
            "handle": "acme",
            "displayName": "Acme",
            "kind": "organisation",
            "page": [
                "category": "company",
                "links": [],
                "verifiedOrganisation": false,
                "teamCount": 0,
            ],
            "affiliations": [
                ["pageActorId": "actor-9", "pageHandle": "other", "pageDisplayName": "Other", "title": "Advisor"],
            ],
        ]))
        XCTAssertEqual(profile?.page?.category, "company")
        XCTAssertEqual(profile?.affiliations.count, 1)
        XCTAssertEqual(profile?.affiliations.first?.title, "Advisor")
    }

    func testProfileWithoutPageBlocksStaysPlain() {
        let profile = ProfilePayloadDecoder.profile(from: json([
            "id": "profile-2",
            "handle": "alex",
            "displayName": "Alex",
            "kind": "person",
        ]))
        XCTAssertNil(profile?.page)
        XCTAssertEqual(profile?.affiliations.isEmpty, true)
    }

    // MARK: Acting-as store

    func testActingStoreStartsAsPrimary() {
        let store = ActingActorStore(client: GreenfieldClient(baseURL: nil))
        XCTAssertNil(store.actingActorId)
        XCTAssertNil(store.actingIdentityName)
        XCTAssertFalse(store.isActingAsNonPrimary)
    }

    func testActingActorResolutionFailureStaysOnPrimaryVisibly() async {
        // An unconfigured client fails the profile fetch deterministically:
        // resolve-first must leave no acting context behind — neither in
        // the store nor (by construction, commit happens only after a
        // successful resolve) in the client's X-Acting-Actor state — and
        // the fallback must be visible, never silent (§3.2, §8 rule 3).
        let store = ActingActorStore(client: GreenfieldClient(baseURL: nil))
        await store.setActingActor(actorId: "actor-x", handle: "acme")
        XCTAssertNil(store.actingActorId)
        XCTAssertNil(store.actingIdentityName)
        XCTAssertFalse(store.isActingAsNonPrimary)
        XCTAssertNotNil(store.fallbackNotice, "A failed switch falls back visibly")
    }

    func testActingAuthorisationFailureWithoutContextIsNoOp() {
        let store = ActingActorStore(client: GreenfieldClient(baseURL: nil))
        store.handleActingAuthorisationFailure()
        XCTAssertNil(store.fallbackNotice, "No context, no fallback, no notice")
    }

    func testResetClearsPagesAndContext() async {
        let store = ActingActorStore(client: GreenfieldClient(baseURL: nil))
        store.resetForAccountChange()
        XCTAssertNil(store.actingActorId)
        XCTAssertTrue(store.pages.isEmpty)
        XCTAssertNil(store.fallbackNotice)
    }

    // MARK: Affiliation manage DTO

    func testAffiliationDecodesManageShape() {
        let affiliation = PageAffiliation.from(json([
            "affiliationId": "aff-1",
            "pageActorId": "actor-1",
            "pageHandle": "acme",
            "pageDisplayName": "Acme",
            "personActorId": "actor-2",
            "personHandle": "alex",
            "personDisplayName": "Alex",
            "title": "Designer",
            "state": "active",
            "invitedBy": "page",
            "personHidden": false,
            "pageHidden": true,
            "createdAt": "2026-12-09T00:00:00.000Z",
            "acceptedAt": "2026-12-09T01:00:00.000Z",
        ]))
        XCTAssertEqual(affiliation?.isActive, true)
        XCTAssertEqual(affiliation?.showsOnPageRoster, false, "Page-hidden rows never show on the roster")
    }

    func testMyPageMissingAccessIsDropped() {
        // Fail-closed (review minor): a switcher row without the
        // server-sent `access` standing is dropped, never defaulted
        // to "owner".
        let row = MyPage.from(json([
            "actorId": "a1", "handle": "acme", "displayName": "Acme", "category": "company",
        ]))
        XCTAssertNil(row)
    }

    func testPageTeamDecodesFullPayload() {
        let team = PageTeam.from(json([
            "pageActorId": "actor-1",
            "pageHandle": "acme",
            "roles": [[
                "personActorId": "actor-2", "personHandle": "alex", "personDisplayName": "Alex",
                "role": "admin", "grantedByAccountId": "acct-1", "createdAt": "2026-12-09T00:00:00.000Z",
            ]],
            "affiliations": [[
                "affiliationId": "aff-1", "pageActorId": "actor-1", "pageHandle": "acme",
                "pageDisplayName": "Acme", "personActorId": "actor-2", "personHandle": "alex",
                "personDisplayName": "Alex", "title": "Designer", "state": "active",
                "invitedBy": "page", "personHidden": false, "pageHidden": false,
            ]],
        ]))
        XCTAssertEqual(team?.roles.count, 1)
        XCTAssertEqual(team?.roles.first?.role, "admin")
        XCTAssertEqual(team?.affiliations.count, 1)
        XCTAssertEqual(team?.affiliations.first?.title, "Designer")
    }

    func testPublicRosterRequiresVerificationGate() {
        // §2.3: identical manage payload — the public header roster is
        // empty while the page owner's organisation verification gate
        // is unmet (matching the DTO's teamCount of 0), and shows the
        // active, not-page-hidden rows once it is met.
        let team = PageTeam.from(json([
            "pageActorId": "actor-1",
            "pageHandle": "acme",
            "roles": [],
            "affiliations": [[
                "affiliationId": "aff-1", "pageActorId": "actor-1", "pageHandle": "acme",
                "pageDisplayName": "Acme", "personActorId": "actor-2", "personHandle": "alex",
                "personDisplayName": "Alex", "title": "Designer", "state": "active",
                "invitedBy": "page", "personHidden": false, "pageHidden": false,
            ]],
        ]))
        XCTAssertEqual(team?.publicRoster(verifiedOrganisation: false).count, 0)
        XCTAssertEqual(team?.publicRoster(verifiedOrganisation: true).count, 1)
        XCTAssertEqual(team?.publicRoster(verifiedOrganisation: true).first?.personHandle, "alex")
    }

    func testInvitesListDecodesWrappedShape() {
        // The inbox payload wraps rows in an `invites` key — the exact
        // extraction `listAffiliationInvites` performs.
        let payload = json([
            "invites": [[
                "affiliationId": "aff-9", "pageActorId": "actor-1", "pageHandle": "acme",
                "pageDisplayName": "Acme", "personActorId": "actor-2", "personHandle": "alex",
                "personDisplayName": "Alex", "title": "Advisor", "state": "invited",
                "invitedBy": "person", "personHidden": false, "pageHidden": false,
            ]],
        ])
        let invites = PageAffiliation.decodeList(payload["invites"] ?? payload)
        XCTAssertEqual(invites.count, 1)
        XCTAssertEqual(invites.first?.isInvited, true)
        XCTAssertEqual(invites.first?.invitedBy, "person")
    }
}

/// Phone feedback 2026-12-11: profile-package Board ids and the identity
/// summary shape. The server package validator accepts only lowercase,
/// unique ids (max 48); Board kinds are camelCase.
@MainActor
final class Phone1211IdentityCorrectnessTests: XCTestCase {
    func testBoardWidgetWireIDsAreLowercaseUniqueAndRoundTrip() {
        let ids = ProfileAssemblyApplier.boardWidgetWireIDs(
            [.worldClock, .clock, .worldClock, .molibooCare, .callsFavourites]
        )
        XCTAssertEqual(ids, ["world-clock", "clock", "moliboo-care", "calls-favourites"])
        for id in ids {
            XCTAssertNotNil(id.range(of: "^[a-z0-9][a-z0-9._-]{0,79}$", options: .regularExpression), id)
        }
        for kind in BoardWidgetKind.allCases {
            let wire = ProfileAssemblyApplier.boardWidgetWireIDs([kind])
            XCTAssertEqual(wire.count, 1)
            XCTAssertEqual(ProfileAssemblyApplier.boardWidgetKind(wireID: wire[0]), kind, kind.rawValue)
        }
        // Legacy camelCase documents still apply.
        XCTAssertEqual(ProfileAssemblyApplier.boardWidgetKind(wireID: "worldClock"), .worldClock)
    }

    func testIdentitySummaryDecodesBroadcastChannels() {
        let data = try! JSONSerialization.data(withJSONObject: [
            "followers": 2, "following": 3, "posts": 4, "communities": 1,
            "broadcastChannels": 5, "publishers": 0, "notMoved": ["personal_moliboo"],
        ])
        let value = try! JSONDecoder().decode(JSONValue.self, from: data)
        let summary = IdentitySummary.from(value)
        XCTAssertEqual(summary.moves.channels, 5)
        XCTAssertEqual(summary.moves.posts, 4)
        XCTAssertEqual(summary.doesNotMove, ["personal_moliboo"])
    }
}

/// I6 My Affiliations (SCREEN-IDENTITY.md): the person-side list in
/// every state, against `GET /v1/me/affiliations` as registered on
/// server main (`listMyAffiliations`, `{affiliations: [...]}`).
@MainActor
final class MyAffiliationsTests: XCTestCase {

    private func row(
        id: String = "aff-1", state: String = "active", invitedBy: String = "page",
        personHidden: Bool = false, pageHidden: Bool = false,
        pageHandle: String = "acme", pageDisplayName: String = "Acme"
    ) -> PageAffiliation {
        PageAffiliation(
            affiliationId: id, pageActorId: "actor-1", pageHandle: pageHandle,
            pageDisplayName: pageDisplayName, personActorId: "actor-2",
            personHandle: "alex", personDisplayName: "Alex", title: "Designer",
            state: state, invitedBy: invitedBy,
            personHidden: personHidden, pageHidden: pageHidden,
            createdAt: "2026-12-09T00:00:00.000Z", acceptedAt: nil
        )
    }

    func testMyAffiliationsPayloadDecodesEveryStateIncludingHidden() {
        let data = try! JSONSerialization.data(withJSONObject: [
            "affiliations": [
                ["affiliationId": "a1", "pageActorId": "p1", "pageHandle": "acme", "pageDisplayName": "Acme",
                 "personActorId": "me", "title": "Designer", "state": "active", "invitedBy": "page",
                 "personHidden": true, "pageHidden": false, "createdAt": "2026-12-09T00:00:00.000Z",
                 "updatedAt": "2026-12-09T00:00:00.000Z", "acceptedAt": "2026-12-09T01:00:00.000Z"],
                ["affiliationId": "a2", "pageActorId": "p2", "pageHandle": "beta", "pageDisplayName": "Beta",
                 "personActorId": "me", "title": "Advisor", "state": "revoked", "invitedBy": "person",
                 "personHidden": false, "pageHidden": false],
                ["affiliationId": "a3", "pageActorId": "p3", "pageHandle": "gamma", "pageDisplayName": "Gamma",
                 "personActorId": "me", "title": "Founder", "state": "invited", "invitedBy": "person",
                 "personHidden": false, "pageHidden": false],
                ["affiliationId": "a4", "pageActorId": "p4", "pageHandle": "delta", "pageDisplayName": "Delta",
                 "personActorId": "me", "title": "Coach", "state": "declined", "invitedBy": "page",
                 "personHidden": false, "pageHidden": false],
            ],
        ])
        let payload = try! JSONDecoder().decode(JSONValue.self, from: data)
        let rows = PageAffiliation.decodeMyAffiliations(payload) ?? []
        XCTAssertEqual(rows.map(\.affiliationId), ["a1", "a2", "a3", "a4"], "Server order and closed rows are kept")
        XCTAssertEqual(rows.map(\.state), ["active", "revoked", "invited", "declined"], "Every state, declined included")
        XCTAssertEqual(rows.first?.personHidden, true, "A hidden row is listed to its owner")
    }

    func testControlsFollowWhatTheServerAccepts() {
        // patchAffiliation: active only. revokeAffiliation: invited/active.
        XCTAssertTrue(row(state: "active").canChangePersonVisibility)
        XCTAssertFalse(row(state: "invited").canChangePersonVisibility)
        XCTAssertFalse(row(state: "declined").canChangePersonVisibility)
        XCTAssertFalse(row(state: "revoked").canChangePersonVisibility)
        XCTAssertTrue(row(state: "invited").canRevoke)
        XCTAssertTrue(row(state: "active").canRevoke)
        XCTAssertFalse(row(state: "declined").canRevoke)
        XCTAssertFalse(row(state: "revoked").canRevoke)
        XCTAssertFalse(row(state: "something-new").canRevoke, "Unknown states offer no action")
        XCTAssertFalse(row(state: "something-new").canChangePersonVisibility)
    }

    func testStateLabelsNameDirectionAndBothHideFlags() {
        XCTAssertEqual(row(state: "invited", invitedBy: "page").personStateLabel, "Invited — waiting for you")
        XCTAssertEqual(row(state: "invited", invitedBy: "person").personStateLabel, "Requested — waiting for the page")
        XCTAssertEqual(row().personStateLabel, "Active")
        XCTAssertEqual(row(personHidden: true).personStateLabel, "Active — hidden by you")
        XCTAssertEqual(row(pageHidden: true).personStateLabel, "Active — hidden by the page")
        XCTAssertEqual(row(personHidden: true, pageHidden: true).personStateLabel, "Active — hidden by you and by the page")
        XCTAssertEqual(row(state: "declined").personStateLabel, "Declined")
        XCTAssertEqual(row(state: "revoked").personStateLabel, "Revoked")
    }

    func testWithdrawingOwnRequestIsNotLabelledRevoke() {
        XCTAssertEqual(row(state: "invited", invitedBy: "person").revokeActionLabel, "Withdraw request")
        XCTAssertEqual(row(state: "invited", invitedBy: "page").revokeActionLabel, "Revoke")
        XCTAssertEqual(row(state: "active", invitedBy: "person").revokeActionLabel, "Revoke")
    }

    func testHiddenAndRevokedRowsStayListedInPlace() {
        let rows = [row(id: "a1"), row(id: "a2")]
        let hidden = CompanyPagesStore.replacing(row(id: "a1", personHidden: true), in: rows)
        XCTAssertEqual(hidden.map(\.affiliationId), ["a1", "a2"])
        XCTAssertEqual(hidden.first?.personHidden, true)
        let revoked = CompanyPagesStore.replacing(row(id: "a1", state: "revoked"), in: hidden)
        XCTAssertEqual(revoked.map(\.affiliationId), ["a1", "a2"], "Revoking does not drop the row")
        XCTAssertEqual(revoked.first?.state, "revoked")
    }

    func testSomebodyElsesRowIsNeverInserted() {
        // Accepting a request to a page you manage returns that
        // person's row; it must not appear in your own list.
        let rows = [row(id: "a1")]
        XCTAssertEqual(CompanyPagesStore.replacing(row(id: "other"), in: rows), rows)
    }

    func testOwnRequestInsertsNewestFirstWithoutDuplicates() {
        let rows = [row(id: "a1")]
        let created = row(id: "a2", state: "invited", invitedBy: "person")
        XCTAssertEqual(CompanyPagesStore.insertingOwn(created, in: rows).map(\.affiliationId), ["a2", "a1"])
        XCTAssertEqual(
            CompanyPagesStore.insertingOwn(created, in: [created] + rows).map(\.affiliationId),
            ["a2", "a1"]
        )
    }

    func testLoadFailureIsAnErrorNotAnEmptyList() async {
        let store = CompanyPagesStore(client: GreenfieldClient(baseURL: nil))
        await store.loadMyAffiliations()
        XCTAssertFalse(store.myAffiliationsLoaded, "A failed load never reads as no affiliations")
        XCTAssertNotNil(store.myAffiliationsError)
        XCTAssertTrue(store.myAffiliations.isEmpty)
        XCTAssertFalse(store.isLoadingMyAffiliations)
    }

    func testConflictCopyTellsThePersonToReload() {
        // The server's CONFLICT for an already-closed row, through the
        // same mapper the store's hide/revoke errors use.
        XCTAssertEqual(
            IdentityStore.message(APIError.rejected(409, "CONFLICT"), fallback: "Unable to revoke that affiliation."),
            "That changed elsewhere. Reload and try again."
        )
    }

    func testResetClearsMyAffiliations() async {
        let store = CompanyPagesStore(client: GreenfieldClient(baseURL: nil))
        await store.loadMyAffiliations()
        XCTAssertNotNil(store.myAffiliationsError)
        store.resetForAccountChange()
        XCTAssertTrue(store.myAffiliations.isEmpty)
        XCTAssertFalse(store.myAffiliationsLoaded)
        XCTAssertNil(store.myAffiliationsError)
        XCTAssertFalse(store.isLoadingMyAffiliations)
    }

    func testMalformedMyAffiliationsPayloadIsAFailedReadNotAnEmptyList() {
        func payload(_ object: [String: Any]) -> JSONValue {
            let data = try! JSONSerialization.data(withJSONObject: object)
            return try! JSONDecoder().decode(JSONValue.self, from: data)
        }
        XCTAssertNil(PageAffiliation.decodeMyAffiliations(payload([:])), "A missing key is not no affiliations")
        XCTAssertNil(PageAffiliation.decodeMyAffiliations(payload(["affiliations": "nope"])))
        XCTAssertNil(
            PageAffiliation.decodeMyAffiliations(payload(["affiliations": [["state": "active"]]])),
            "A malformed row fails the read instead of silently shortening the list"
        )
        XCTAssertEqual(PageAffiliation.decodeMyAffiliations(payload(["affiliations": [Any]()])), [])
    }

    func testMutationStartedForOneAccountIsNeverAcceptedIntoAnother() {
        var sync = AffiliationSyncGuard()
        let loadA = sync.beginMyAffiliationsLoad()
        let mutationA = sync.beginMutation("a1")
        XCTAssertNotNil(mutationA)
        sync.resetForAccountChange()
        XCTAssertFalse(sync.acceptsMyAffiliations(loadA), "The previous account's load cannot repopulate the list")
        XCTAssertFalse(sync.isCurrentAccount(mutationA!), "Its mutation completion, error and follow-on load are all dropped")
        XCTAssertFalse(sync.isMutating("a1"), "In-flight state does not survive the switch")
        // The new account starts the same row; the stale completion
        // finishing afterwards must not clear the new entry.
        let mutationB = sync.beginMutation("a1")
        XCTAssertNotNil(mutationB)
        sync.endMutation("a1", generation: mutationA!)
        XCTAssertTrue(sync.isMutating("a1"), "A stale end never unlocks the new account's write")
        sync.endMutation("a1", generation: mutationB!)
        XCTAssertFalse(sync.isMutating("a1"))
    }

    func testOnlyTheNewestLoadMayLand() {
        var sync = AffiliationSyncGuard()
        let older = sync.beginMyAffiliationsLoad()
        let newer = sync.beginMyAffiliationsLoad()
        XCTAssertFalse(sync.acceptsMyAffiliations(older), "An older response or error arriving late is dropped")
        XCTAssertTrue(sync.acceptsMyAffiliations(newer))
        let invites = sync.beginInvitesLoad()
        XCTAssertTrue(sync.acceptsInvites(invites))
        XCTAssertTrue(sync.acceptsMyAffiliations(newer), "The invites sequence does not invalidate the list")
        let olderInvites = invites
        _ = sync.beginInvitesLoad()
        XCTAssertFalse(sync.acceptsInvites(olderInvites))
    }

    func testSecondMutationOnTheSameRowIssuesNothing() {
        var sync = AffiliationSyncGuard()
        let first = sync.beginMutation("a1")
        XCTAssertNotNil(first)
        XCTAssertNil(sync.beginMutation("a1"), "Hide and revoke on one row cannot race, even across reopen")
        XCTAssertNotNil(sync.beginMutation("a2"), "Another row is unaffected")
        sync.endMutation("a1", generation: first!)
        XCTAssertNotNil(sync.beginMutation("a1"), "The row frees when its write finishes")
    }

    func testUnhidingNeverPromisesPublicDisplay() {
        XCTAssertEqual(row().personVisibilityActionLabel, "Hide from my identity")
        // Clearing personHidden is all the client controls; display
        // also needs the page owner's organisation verification.
        XCTAssertEqual(row(personHidden: true).personVisibilityActionLabel, "Stop hiding")
        XCTAssertEqual(
            row(state: "invited", invitedBy: "page").personInvitePointer,
            "Accept or decline this invite in Page invites."
        )
        XCTAssertNil(row(state: "invited", invitedBy: "person").personInvitePointer)
        XCTAssertNil(row().personInvitePointer)
    }

    func testDeletedPageNeverRendersABareAtSign() {
        let deleted = row(pageHandle: "", pageDisplayName: "")
        XCTAssertEqual(deleted.pageDisplayLabel, "A page that is no longer available")
        XCTAssertNil(deleted.pageHandleLabel)
        XCTAssertEqual(row(pageDisplayName: "").pageDisplayLabel, "@acme")
        XCTAssertEqual(row().pageDisplayLabel, "Acme")
        XCTAssertEqual(row().pageHandleLabel, "@acme")
    }

    func testConflictFailureCarriesItsRowAndReload() {
        let conflict = CompanyPagesStore.affiliationRowFailure(
            affiliationId: "a1", error: APIError.rejected(409, "CONFLICT"),
            fallback: "Unable to revoke that affiliation."
        )
        XCTAssertEqual(conflict.affiliationId, "a1", "The recovery renders in the stale row itself")
        XCTAssertTrue(conflict.needsReload)
        XCTAssertEqual(conflict.message, "That changed elsewhere. Reload and try again.")
        let other = CompanyPagesStore.affiliationRowFailure(
            affiliationId: "a1", error: APIError.rejected(500, "INTERNAL"),
            fallback: "Unable to revoke that affiliation."
        )
        XCTAssertFalse(other.needsReload, "Only a conflict claims the row is stale")
    }

    // MARK: Identity panel target and standing (2026-12-14 phone video)

    func testIdentityPanelOpensTheActingIdentityNotTheMainAccount() {
        XCTAssertEqual(SpatialProfileTarget.current(actingActorID: nil, actingHandle: nil), .me)
        let acting = SpatialProfileTarget.current(actingActorID: "actor-page", actingHandle: "acme-studio")
        XCTAssertEqual(acting.userID, "acme-studio", "The swipe opens the acting identity by its own handle")
        XCTAssertNotEqual(acting, .me)
        // Switching back is clean: no context, the primary again.
        XCTAssertEqual(SpatialProfileTarget.current(actingActorID: nil, actingHandle: "acme-studio"), .me)
    }

    func testActingIdentityWithoutAHandleIsUnavailableNeverMain() {
        for handle in [nil, "", "   "] as [String?] {
            let target = SpatialProfileTarget.current(actingActorID: "actor-page", actingHandle: handle)
            XCTAssertTrue(target.actingUnavailable)
            XCTAssertNotEqual(target, .me, "An unloadable acting identity never silently shows the main account")
        }
    }

    func testActingStorePanelTargetStartsAndResetsAsPrimary() {
        let store = ActingActorStore(client: GreenfieldClient(baseURL: nil))
        XCTAssertEqual(store.identityPanelTarget, .me)
        store.resetForAccountChange()
        XCTAssertEqual(store.identityPanelTarget, .me)
        XCTAssertNil(store.actingHandle)
    }

    func testViewerRelationshipFromRealStandingFacts() {
        let owned = [(actorID: "actor-page", handle: "acme-studio")]
        let pages = [(actorID: "actor-page", handle: "acme-studio"),
                     (actorID: "actor-held", handle: "beta")]
        func resolve(isPrimary: Bool = false, actorID: String?, handle: String,
                     actingID: String? = nil, actingHandle: String? = nil) -> ProfileViewerRelationship {
            ProfileViewerRelationship.resolve(
                isPrimary: isPrimary, actorID: actorID, handle: handle,
                actingActorID: actingID, actingHandle: actingHandle,
                owned: owned, pages: pages)
        }
        XCTAssertEqual(resolve(isPrimary: true, actorID: "actor-me", handle: "modula.digital"), .primary)
        XCTAssertEqual(resolve(actorID: "actor-page", handle: "acme-studio",
                               actingID: "actor-page", actingHandle: "acme-studio"), .acting,
                       "Acting wins over owned: it is the current voice")
        XCTAssertEqual(resolve(actorID: "actor-page", handle: "acme-studio"), .owned)
        XCTAssertEqual(resolve(actorID: "actor-held", handle: "beta"), .pageRole)
        XCTAssertEqual(resolve(actorID: "actor-other", handle: "someone"), .other)
        // A DTO without an actor id still matches by handle, case-insensitively.
        XCTAssertEqual(resolve(actorID: nil, handle: "ACME-Studio"), .owned)
        // Actor ids are authoritative: a different actor never matches
        // on a recycled-looking handle alone.
        XCTAssertEqual(resolve(actorID: "actor-other", handle: "acme-studio"), .other)
        // The main account viewed while acting stays the primary, and a
        // stranger stays a stranger while acting.
        XCTAssertEqual(resolve(isPrimary: true, actorID: "actor-me", handle: "modula.digital",
                               actingID: "actor-page", actingHandle: "acme-studio"), .primary)
        XCTAssertEqual(resolve(actorID: "actor-other", handle: "someone",
                               actingID: "actor-page", actingHandle: "acme-studio"), .other)
    }

    func testManagedIdentityMenuHasNoStrangerOrPrimaryPrivateActions() {
        let stranger: Set<String> = ["mute", "block", "report"]
        let primaryPrivate: Set<String> = ["saved", "drafts", "edit", "settings", "preview-visitor", "profiles"]
        for relationship in [ProfileViewerRelationship.acting, .owned, .pageRole] {
            let ids = Set(ProfileContextActions.moreMenu(
                relationship: relationship, canManageIdentity: true, canActAs: true).map(\.id))
            XCTAssertTrue(ids.isDisjoint(with: stranger), "\(relationship) offered \(ids.intersection(stranger))")
            XCTAssertTrue(ids.isDisjoint(with: primaryPrivate),
                          "\(relationship) leaked the main account's \(ids.intersection(primaryPrivate))")
            XCTAssertFalse(ids.contains("share"),
                           "\(relationship) repeated the hero Share pill")
            XCTAssertTrue(ids.contains("copy-link"))
            XCTAssertFalse(relationship.showsStrangerActions)
        }
        let acting = Set(ProfileContextActions.moreMenu(
            relationship: .acting, canManageIdentity: true, canActAs: true).map(\.id))
        XCTAssertTrue(acting.contains("manage-identity"))
        XCTAssertTrue(acting.contains("act-as-yourself"))
        XCTAssertFalse(acting.contains("act-as"))
        let owned = Set(ProfileContextActions.moreMenu(
            relationship: .owned, canManageIdentity: true, canActAs: true).map(\.id))
        XCTAssertTrue(owned.contains("act-as"))
        // No management record, no management row: never a dead control.
        let held = Set(ProfileContextActions.moreMenu(relationship: .pageRole).map(\.id))
        XCTAssertFalse(held.contains("manage-identity"))
        XCTAssertFalse(held.contains("act-as"))
        // The established menus are untouched.
        XCTAssertTrue(Set(ProfileContextActions.moreMenu(relationship: .other).map(\.id)).isSuperset(of: stranger))
        let primary = Set(ProfileContextActions.moreMenu(relationship: .primary).map(\.id))
        XCTAssertTrue(primary.contains("settings"))
        // Saved and Drafts are sidebar items, not dropdown rows
        // (Andrei, 2026-12-18).
        XCTAssertFalse(primary.contains("saved"))
        XCTAssertFalse(primary.contains("drafts"))
        XCTAssertFalse(primary.contains("edit"), "Edit is the toolbar pencil since 2026-12-18")
        XCTAssertTrue(ProfileViewerRelationship.other.showsStrangerActions)
        XCTAssertTrue(ProfileViewerRelationship.acting.isCurrentVoice)
        XCTAssertFalse(ProfileViewerRelationship.owned.isCurrentVoice,
                       "Posting from an owned-but-not-acting page would post as someone else")
    }

    func testIdentitySessionsAreFencedByIdentity() {
        let store = ProfileStore(client: GreenfieldClient(baseURL: nil))
        XCTAssertEqual(store.sessionKey(.me, handleHint: "modula.digital"), "me")
        XCTAssertEqual(store.sessionKey(.handle("acme-studio"), handleHint: "modula.digital"), "acme-studio",
                       "A main-account hint can never rekey another identity's session")
        XCTAssertNotEqual(store.sessionKey(.me, handleHint: nil),
                          store.sessionKey(.handle("acme-studio"), handleHint: nil))
        XCTAssertEqual(store.sessionKey(.handle("ACME-Studio"), handleHint: nil), "acme-studio")
    }
}

// MARK: - No wrong-name tap (Council session 2, slice 1)

@MainActor
final class NoWrongNameTapTests: XCTestCase {
    private func post() -> SocialPost {
        var value = SocialPost(
            id: "p1",
            author: SocialAuthor(id: "a", handle: "ada", displayName: "Ada", avatarURL: nil),
            createdAt: Date(), editedAt: nil, feed: "forYou", text: "Hello",
            kind: .text, visibility: .public, audience: "public",
            media: [], link: nil, module: nil, glowColour: nil,
            engagement: PostEngagement(
                liked: false, saved: false, reposted: false, viewerReaction: nil,
                likeCount: 3, replyCount: 0, repostCount: 1, quoteCount: 0,
                reactionCount: 3))
        value.poll = SocialPostPoll(
            id: "poll1", question: "Yes?",
            options: [.init(id: "o1", text: "Yes", votes: 1),
                      .init(id: "o2", text: "No", votes: 0)])
        return value
    }

    func testActingPausesEveryListedWriteWithNoOptimisticState() async {
        let client = GreenfieldClient(baseURL: nil)
        await client.setActingActorId("company-1")
        for action in PrimaryOnlyEngagement.allCases {
            let paused = await client.primaryOnlyEngagementIsPaused(action)
            XCTAssertTrue(paused, "\(action) must pause while acting")
        }
        let state = PostStateStore()
        let actions = PostActionController(client: client, state: state)
        let original = post()
        actions.ingest(original)
        await actions.toggleLike(original)
        await actions.setReaction(original, reaction: .like)
        await actions.toggleRepost(original)
        let voted = await actions.votePoll(original, optionID: "o1")
        XCTAssertNil(voted)
        let shown = actions.resolved(original)
        XCTAssertFalse(shown.liked)
        XCTAssertFalse(shown.reposted)
        XCTAssertNil(shown.viewerReaction)
        XCTAssertEqual(shown.likeCount, 3)
        XCTAssertEqual(shown.repostCount, 1)
        XCTAssertEqual(shown.poll?.totalVotes, 1)
        XCTAssertTrue(shown.poll?.viewerVotes.isEmpty ?? false)
        XCTAssertNil(actions.lastError, "A pause is not a failed request")

        let profile = ProfileStore(client: client)
        let followed = await profile.follow(profileID: "a", handle: "ada")
        XCTAssertFalse(followed)
        XCTAssertNil(profile.actionError)
    }

    func testPrimaryIsUnchangedAndSwitchBackReenables() async {
        let client = GreenfieldClient(baseURL: nil)
        for action in PrimaryOnlyEngagement.allCases {
            let paused = await client.primaryOnlyEngagementIsPaused(action)
            XCTAssertFalse(paused)
        }
        await client.setActingActorId("company-1")
        await client.setActingActorId(nil)
        let actions = PostActionController(client: client, state: PostStateStore())
        let original = post()
        actions.ingest(original)
        // Unconfigured client: an attempted write fails and rolls back,
        // which is exactly how a re-enabled primary differs from a pause.
        await actions.toggleRepost(original)
        XCTAssertNotNil(actions.lastError)
        XCTAssertFalse(actions.resolved(original).reposted)
    }

    func testSafetyActionsAreNeverPaused() async {
        let client = GreenfieldClient(baseURL: nil)
        await client.setActingActorId("company-1")
        let profile = ProfileStore(client: client)
        let blocked = await profile.block(profileID: "a")
        XCTAssertFalse(blocked, "Unconfigured client cannot complete it")
        XCTAssertNotNil(profile.actionError,
                        "Block was attempted while acting, not paused")
        XCTAssertFalse(PrimaryOnlyEngagement.allCases.map(\.rawValue)
            .contains(where: { ["save", "block", "mute", "report"].contains($0) }))
    }

    func testNoticeNamesIdentityAndSaysShownStateIsYours() {
        let notice = EngagementPauseNotice(action: .like, actingName: "Milea Studio")
        XCTAssertTrue(notice.message.contains("acting as Milea Studio"))
        XCTAssertTrue(notice.message.contains("Nothing was sent"))
        XCTAssertTrue(notice.message.contains("state shown is still yours"))
        XCTAssertTrue(EngagementPauseNotice.hint(action: .follow, actingName: "Milea Studio")
            .contains("Paused while acting as Milea Studio"))
        let store = ActingActorStore(client: GreenfieldClient(baseURL: nil))
        store.noteEngagementPaused(.like)
        XCTAssertNil(store.engagementPause, "No pause notice as the primary")
        XCTAssertNil(store.engagementPauseHint(.like))
        store.resetForAccountChange()
        XCTAssertNil(store.engagementPause)
    }

    /// Review 6342253636, blocking 1: three reaction paths wrote the
    /// persistent emoji store before the paused server write was ever
    /// reached. The store now has one gated write path, and every one
    /// of those views goes through it before any burst or haptic.
    func testPausedReactionCommitsNoPersistentEmoji() {
        let suite = "NoWrongNameTapTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PostEmojiReactionStore(defaults: defaults)

        // The primary reacted earlier; that emoji is what is shown.
        XCTAssertTrue(store.commit("🔥", for: "p1", isPaused: false))
        // While acting, neither changing nor clearing it proceeds.
        XCTAssertFalse(store.commit("😂", for: "p1", isPaused: true))
        XCTAssertFalse(store.commit(nil, for: "p1", isPaused: true))
        XCTAssertEqual(store.emoji(for: "p1"), "🔥")
        // Nor does an unreacted post gain a latent emoji that could
        // surface when the primary later reacts.
        XCTAssertFalse(store.commit("🔥", for: "p2", isPaused: true))
        XCTAssertNil(store.emoji(for: "p2"))
        // Persistent, not just in memory: a fresh store over the same
        // defaults sees exactly the primary's state.
        let reloaded = PostEmojiReactionStore(defaults: defaults)
        XCTAssertEqual(reloaded.emoji(for: "p1"), "🔥")
        XCTAssertNil(reloaded.emoji(for: "p2"))
        // As the primary the same writes still work, clear included.
        XCTAssertTrue(store.commit("😂", for: "p1", isPaused: false))
        XCTAssertEqual(store.emoji(for: "p1"), "😂")
        XCTAssertTrue(store.commit(nil, for: "p1", isPaused: false))
        XCTAssertNil(store.emoji(for: "p1"))
    }

    /// Review 6342599441: view closures posted the mascot hearts
    /// or pop burst before the controller guard could pause, and a
    /// test cannot see a closure. The celebration is centralised
    /// instead, and this pins the one gate every like, reaction,
    /// repost and follow closure now goes through.
    func testPausedEngagementCelebratesNothing() {
        for event in [ModulaMascotEvent.like, .repost, .follow] {
            XCTAssertFalse(ActingActorStore.celebrate(event, isPaused: true),
                           "A paused \(event) must not burst")
        }
        XCTAssertTrue(ActingActorStore.celebrate(.like, isPaused: false),
                      "As the primary the celebration still proceeds")
        let store = ActingActorStore(client: GreenfieldClient(baseURL: nil))
        XCTAssertTrue(store.celebrateEngagement(.repost),
                      "A primary store is not paused")
    }

    /// The comment and Discover store paths the first tests missed: a
    /// pause is no error and no busy state, where the same write as the
    /// primary is attempted and fails on an unconfigured client.
    func testCommentPollAndDiscoverFollowPauseWhileActing() async {
        let comment = SocialComment(
            id: "c1", postID: "p1",
            author: SocialAuthor(id: "a", handle: "ada", displayName: "Ada", avatarURL: nil),
            createdAt: Date(), editedAt: nil, text: "Yes?", parentID: nil,
            replyCount: 0, liked: false, likeCount: 0, isPending: false)
        let person = DiscoverPerson(
            id: "a", handle: "ada", displayName: "Ada", kind: nil, bio: nil, avatarURL: nil,
            followerCount: 0, followingCount: 0, postCount: 0, isFollowing: false,
            followsViewer: false, isVerified: false, joinedAt: nil)

        let acting = GreenfieldClient(baseURL: nil)
        await acting.setActingActorId("company-1")
        let pausedComments = PostCommentsStore(client: acting, postState: PostStateStore(), postID: "p1")
        await pausedComments.vote(comment, option: 0)
        XCTAssertNil(pausedComments.composerError, "A paused comment vote is not a failed request")
        let pausedDiscover = DiscoverStore(client: acting)
        let followed = await pausedDiscover.follow(person, signedIn: true)
        XCTAssertFalse(followed)
        XCTAssertNil(pausedDiscover.actionError, "A paused follow is not a failed request")
        XCTAssertNil(pausedDiscover.followBusyID)

        let primary = GreenfieldClient(baseURL: nil)
        let primaryComments = PostCommentsStore(client: primary, postState: PostStateStore(), postID: "p1")
        await primaryComments.vote(comment, option: 0)
        XCTAssertNotNil(primaryComments.composerError, "As the primary the vote was attempted")
        let primaryDiscover = DiscoverStore(client: primary)
        _ = await primaryDiscover.follow(person, signedIn: true)
        XCTAssertNotNil(primaryDiscover.actionError, "As the primary the follow was attempted")
    }
}
