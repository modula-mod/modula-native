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
