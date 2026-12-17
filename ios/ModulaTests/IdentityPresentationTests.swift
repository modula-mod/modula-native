import Foundation
import SwiftUI
import XCTest
@testable import Modula

/// Identity-kind layouts (Andrei, 2026-12-14 10:03): the resolver
/// matrix over the server's real taxonomy, section and action sets per
/// architecture and standing, the must-not-show gates, and the
/// founding state machine. Pure values throughout; no simulator.
@MainActor
final class IdentityPresentationTests: XCTestCase {

    private func json(_ object: [String: Any]) -> JSONValue {
        let data = try! JSONSerialization.data(withJSONObject: object)
        return try! JSONDecoder().decode(JSONValue.self, from: data)
    }

    // MARK: Resolver matrix

    func testPersonOrganisationTeam() {
        XCTAssertEqual(IdentityPresentation.resolve(rawKind: "person", pageCategory: nil), .personal)
        XCTAssertEqual(IdentityPresentation.resolve(rawKind: "organisation", pageCategory: nil), .organisation)
        XCTAssertEqual(IdentityPresentation.resolve(rawKind: "team", pageCategory: nil), .team)
    }

    func testEveryCategoryOnBothKinds() {
        for category in PageCategory.allCases {
            XCTAssertEqual(
                IdentityPresentation.resolve(rawKind: "organisation", pageCategory: category.rawValue),
                .page(kind: .organisation, category: category))
            // A team can hold a company page; the flat enum this
            // replaces would have misrendered exactly this.
            XCTAssertEqual(
                IdentityPresentation.resolve(rawKind: "team", pageCategory: category.rawValue),
                .page(kind: .team, category: category))
        }
    }

    func testGhostsBotsAndAbsenceNeverBecomeAPerson() {
        for raw in ["creator", "professional", "service", "", "something-new"] {
            let resolved = IdentityPresentation.resolve(rawKind: raw, pageCategory: nil)
            XCTAssertNotEqual(resolved, .personal, raw)
            if case .unknown = resolved {} else { XCTFail("\(raw) should be plain unknown") }
            XCTAssertFalse(resolved.showsPersonFurniture, raw)
        }
    }

    func testPrimaryIsPersonalByFactAndAPageOnAPersonIsNotGuessed() {
        XCTAssertEqual(IdentityPresentation.resolve(rawKind: "", pageCategory: nil, isPrimary: true), .personal)
        if case .unknown = IdentityPresentation.resolve(rawKind: "person", pageCategory: "company") {} else {
            XCTFail("a page block on a person is a contract break, not a layout")
        }
    }

    func testUnknownCategoryKeepsThePageArchitecture() {
        XCTAssertEqual(
            IdentityPresentation.resolve(rawKind: "organisation", pageCategory: "cooperative"),
            .page(kind: .organisation, category: nil))
    }

    func testSilhouettes() {
        XCTAssertEqual(IdentityPresentation.personal.markShape, .circle)
        XCTAssertEqual(IdentityPresentation.organisation.markShape, .seal)
        XCTAssertEqual(IdentityPresentation.team.markShape, .cluster)
        XCTAssertEqual(IdentityPresentation.page(kind: .team, category: .company).markShape, .cluster)
        XCTAssertEqual(IdentityPresentation.page(kind: .organisation, category: .creator).markShape, .seal)
        XCTAssertEqual(IdentityPresentation.unknown("x").markShape, .plain)
    }

    // MARK: Sections

    private var full: IdentitySurfaceFacts {
        IdentitySurfaceFacts(hasDetails: true, hasAbout: true, hasLinks: true, teamCount: 12,
                             hasAffiliations: true, hasPublicCommunitiesOrChannels: true)
    }

    func testCategoryOrders() {
        func sections(_ category: PageCategory?) -> [IdentitySurfaceSection] {
            IdentityPresentation.page(kind: .organisation, category: category)
                .sections(facts: full, standing: .visitor)
        }
        XCTAssertEqual(sections(.company), [.about, .details, .links, .people, .affiliations, .communities, .posts])
        XCTAssertEqual(sections(.brand), [.posts, .about, .details, .links, .people, .affiliations, .communities])
        XCTAssertEqual(sections(.publication), [.posts, .about, .details, .links, .communities, .people, .affiliations])
        XCTAssertEqual(sections(.community), [.communities, .people, .affiliations, .about, .details, .links, .posts])
        XCTAssertEqual(sections(.creator), [.posts, .about, .details, .links, .communities, .people, .affiliations])
        XCTAssertEqual(sections(nil), [.about, .details, .links, .people, .affiliations, .communities, .posts])
    }

    func testEmptyFactsOmitSectionsAndPostsAlwaysStands() {
        let empty = IdentitySurfaceFacts()
        for category in PageCategory.allCases {
            XCTAssertEqual(
                IdentityPresentation.page(kind: .team, category: category)
                    .sections(facts: empty, standing: .visitor),
                [.posts], category.rawValue)
        }
        // A zero people count is also an unmet verification gate.
        var facts = full
        facts.teamCount = 0
        XCTAssertFalse(IdentityPresentation.page(kind: .organisation, category: .company)
            .sections(facts: facts, standing: .owner).contains(.people))
    }

    func testSetupCardIsTheOwnersAlone() {
        for presentation in [IdentityPresentation.organisation, .team] {
            // No page is not an empty identity: DTO details, public
            // links and server-gated affiliations still stand, and
            // the setup card remains the owner's alone.
            XCTAssertEqual(presentation.sections(facts: full, standing: .owner),
                           [.setup, .details, .links, .affiliations, .posts])
            XCTAssertEqual(presentation.sections(facts: full, standing: .visitor),
                           [.details, .links, .affiliations, .posts])
            XCTAssertEqual(presentation.sections(facts: full, standing: .editor),
                           [.details, .links, .affiliations, .posts])
        }
        XCTAssertEqual(IdentityPresentation.unknown("x").sections(facts: full, standing: .owner), [.details, .links, .posts])
        XCTAssertEqual(IdentityPresentation.personal.sections(facts: full, standing: .primary), [])
    }

    func testBrandOpensOnMediaOnlyWhenMediaExists() {
        let brand = IdentityPresentation.page(kind: .organisation, category: .brand)
        XCTAssertEqual(brand.initialShelfKey(hasMedia: true), "media")
        XCTAssertEqual(brand.initialShelfKey(hasMedia: false), "posts")
        XCTAssertEqual(IdentityPresentation.page(kind: .organisation, category: .company)
            .initialShelfKey(hasMedia: true), "posts")
    }

    // MARK: Must not show

    func testNonPeopleCarryNoPersonFurnitureOrDeadShelves() {
        let all: [IdentityPresentation] = [.organisation, .team, .unknown("x")]
            + PageCategory.allCases.map { .page(kind: .organisation, category: $0) }
            + PageCategory.allCases.map { .page(kind: .team, category: $0) }
        for presentation in all {
            XCTAssertFalse(presentation.showsPersonFurniture)
            for dead in ["modules", "saved", "reels", "liked", "replies"] {
                XCTAssertFalse(presentation.shelfKeys.contains(dead), "\(presentation) \(dead)")
            }
        }
        XCTAssertEqual(IdentityPresentation.organisation.shelfKeys, ["posts", "media"])
        XCTAssertEqual(IdentityPresentation.unknown("x").shelfKeys, ["posts"])
    }

    func testCompanyVerificationIsThePageFieldAlone() {
        XCTAssertTrue(IdentityPresentation.page(kind: .organisation, category: .company)
            .showsVerifiedOrganisation(pageVerifiedOrganisation: true))
        XCTAssertFalse(IdentityPresentation.page(kind: .organisation, category: .company)
            .showsVerifiedOrganisation(pageVerifiedOrganisation: false))
        // No page, no marker -- whatever the owner's account holds.
        XCTAssertFalse(IdentityPresentation.organisation
            .showsVerifiedOrganisation(pageVerifiedOrganisation: true))
        XCTAssertFalse(IdentityPresentation.team
            .showsVerifiedOrganisation(pageVerifiedOrganisation: true))
    }

    func testPrivateCommunitiesNeverReachTheSurface() {
        let rows = [
            PageCommunityRef(communityId: "1", slug: "open", name: "Open",
                             description: nil, category: nil, visibility: "public"),
            PageCommunityRef(communityId: "2", slug: "closed", name: "Closed",
                             description: nil, category: nil, visibility: "private"),
            PageCommunityRef(communityId: "3", slug: "unsaid", name: "Unsaid",
                             description: nil, category: nil, visibility: nil),
        ]
        XCTAssertEqual(IdentityPresentation.publicCommunities(rows).map(\.communityId), ["1"])
    }

    func testAbsentCountsAndKindStayAbsent() {
        let identity = OwnedIdentity.from(json([
            "actorId": "actor-1", "handle": "acme", "displayName": "Acme",
            "kind": "organisation", "isPrimary": false, "transferable": true,
        ]))
        XCTAssertNil(identity?.followerCount)
        XCTAssertNil(identity?.postCount)
        let kindless = OwnedIdentity.from(json(["actorId": "actor-2", "handle": "x"]))
        XCTAssertEqual(kindless?.kind, "")
        XCTAssertNotEqual(kindless?.presentation, .personal)
    }

    func testBotsAreNotListedOrActable() {
        let bot = OwnedIdentity.from(json([
            "actorId": "actor-bot", "handle": "", "displayName": "",
            "kind": "service", "isPrimary": false, "transferable": false,
        ]))!
        XCTAssertFalse(bot.isListedIdentity)
        XCTAssertFalse(bot.isActableIdentity)
        let team = OwnedIdentity.from(json([
            "actorId": "actor-3", "handle": "crew", "displayName": "Crew",
            "kind": "team", "isPrimary": false, "transferable": true,
        ]))!
        XCTAssertTrue(team.isListedIdentity)
        XCTAssertTrue(team.isActableIdentity)
    }

    // MARK: Standing and actions

    func testStandingRefinesTheRelationshipWithoutGuessing() {
        XCTAssertEqual(IdentityStanding.resolve(relationship: .primary, hasOwnedRecord: false, pageAccess: nil), .primary)
        XCTAssertEqual(IdentityStanding.resolve(relationship: .other, hasOwnedRecord: false, pageAccess: nil), .visitor)
        XCTAssertEqual(IdentityStanding.resolve(relationship: .acting, hasOwnedRecord: true, pageAccess: "owner"), .owner)
        XCTAssertEqual(IdentityStanding.resolve(relationship: .owned, hasOwnedRecord: false, pageAccess: nil), .owner)
        XCTAssertEqual(IdentityStanding.resolve(relationship: .pageRole, hasOwnedRecord: false, pageAccess: "admin"), .admin)
        XCTAssertEqual(IdentityStanding.resolve(relationship: .pageRole, hasOwnedRecord: false, pageAccess: "editor"), .editor)
        XCTAssertEqual(IdentityStanding.resolve(relationship: .pageRole, hasOwnedRecord: false, pageAccess: nil), .roleHeld)
    }

    func testActionsByStanding() {
        let page = IdentityPresentation.page(kind: .organisation, category: .company)

        let visitor = page.actions(standing: .visitor, isActing: false)
        XCTAssertTrue(visitor.follow && visitor.share && visitor.requestAffiliation && visitor.aboutIdentity)
        XCTAssertFalse(visitor.actAs || visitor.editPage || visitor.manageIdentity || visitor.createPage || visitor.pageTeam)
        // No page, no affiliation to request.
        XCTAssertFalse(IdentityPresentation.team.actions(standing: .visitor, isActing: false).requestAffiliation)

        let owner = page.actions(standing: .owner, isActing: false)
        XCTAssertTrue(owner.actAs && owner.editPage && owner.manageIdentity && owner.pageTeam)
        XCTAssertFalse(owner.follow || owner.createPage)

        let actingOwner = page.actions(standing: .owner, isActing: true)
        XCTAssertTrue(actingOwner.actAsYourself)
        XCTAssertFalse(actingOwner.actAs)

        let admin = page.actions(standing: .admin, isActing: false)
        XCTAssertTrue(admin.actAs && admin.editPage && admin.pageTeam)
        XCTAssertFalse(admin.manageIdentity)

        // An Editor acts, and that is all: page fields are owner/Admin.
        let editor = page.actions(standing: .editor, isActing: false)
        XCTAssertTrue(editor.actAs && editor.share)
        XCTAssertFalse(editor.editPage || editor.pageTeam || editor.manageIdentity || editor.follow || editor.requestAffiliation)

        let unnamed = page.actions(standing: .roleHeld, isActing: false)
        XCTAssertTrue(unnamed.actAs)
        XCTAssertFalse(unnamed.editPage)

        let plainOwner = IdentityPresentation.team.actions(standing: .owner, isActing: false)
        XCTAssertTrue(plainOwner.createPage && plainOwner.manageIdentity)
        XCTAssertFalse(plainOwner.editPage)

        // Unknown presumes nothing, whoever is looking.
        for standing in [IdentityStanding.visitor, .owner, .admin, .editor] {
            let actions = IdentityPresentation.unknown("x").actions(standing: standing, isActing: false)
            XCTAssertEqual(actions, IdentitySurfaceActions(share: true, aboutIdentity: true))
        }
    }

    func testCirclesNeverFiltersThePostsShelf() {
        // Builders, 2026-12-16: one text post, Posts selected.
        XCTAssertEqual(ProfileCirclesPolicy.content(mediaCount: 0, otherCount: 1), .gridOnly)
        XCTAssertEqual(ProfileCirclesPolicy.content(mediaCount: 2, otherCount: 1), .canvasAndGrid)
        XCTAssertEqual(ProfileCirclesPolicy.content(mediaCount: 2, otherCount: 0), .canvas)
        XCTAssertEqual(ProfileCirclesPolicy.content(mediaCount: 0, otherCount: 0), .empty)
    }

    func testCirclesEndSentinelIsIndependentOfTheSplit() {
        // Media-only had no grid tile to reach the end from, and a
        // mixed shelf stalled when a page added only media.
        XCTAssertTrue(ProfileCirclesPolicy.showsEndSentinel(mediaCount: 4, otherCount: 0, hasMore: true))
        XCTAssertTrue(ProfileCirclesPolicy.showsEndSentinel(mediaCount: 4, otherCount: 2, hasMore: true))
        XCTAssertTrue(ProfileCirclesPolicy.showsEndSentinel(mediaCount: 0, otherCount: 2, hasMore: true))
        XCTAssertFalse(ProfileCirclesPolicy.showsEndSentinel(mediaCount: 4, otherCount: 2, hasMore: false))
        XCTAssertFalse(ProfileCirclesPolicy.showsEndSentinel(mediaCount: 0, otherCount: 0, hasMore: true),
                       "An empty shelf keeps its own load-more, never a bare spinner")
        // A page that adds posts is a new sentinel, so one already on
        // screen asks again rather than sitting spent.
        XCTAssertNotEqual(ProfileCirclesPolicy.endKey(postCount: 6, lastPostID: "a"),
                          ProfileCirclesPolicy.endKey(postCount: 9, lastPostID: "b"))
        XCTAssertNotEqual(ProfileCirclesPolicy.endKey(postCount: 6, lastPostID: "a"),
                          ProfileCirclesPolicy.endKey(postCount: 9, lastPostID: "a"))
    }

    func testPageBlockIsGatedToAPageAlone() {
        let block = ProfilePageBlock(
            category: "company", about: "About",
            links: [PageLinkItem(label: "Site", url: "https://example.com")],
            verifiedOrganisation: true, teamCount: 4)
        XCTAssertEqual(IdentityPresentation.page(kind: .organisation, category: .company)
            .gatedPageBlock(block), block)
        // The contract breaks the resolver refused, and every plain
        // architecture: no category, no verified claim, no page links.
        for presentation in [IdentityPresentation.unknown("person"), .unknown("service"),
                             .unknown("something-new"), .organisation, .team, .personal] {
            XCTAssertNil(presentation.gatedPageBlock(block), "\(presentation)")
        }
        XCTAssertNil(IdentityPresentation.resolve(rawKind: "person", pageCategory: "company")
            .gatedPageBlock(block))
    }

    func testUnknownWithFullPageBlockShowsNoPageFactsOrStandingMark() {
        // The #903 passport and identity panel read the page block and
        // the about route's page fields ungated, so an identity the
        // resolver refused could still wear a company category,
        // opening hours, a page About, a people count, page links and
        // a verified-organisation claim. Every one of those reads now
        // goes through these gates, and this is the block they gate.
        let block = ProfilePageBlock(
            category: "company", about: "About this company",
            links: [PageLinkItem(label: "Site", url: "https://example.com")],
            verifiedOrganisation: true, teamCount: 4, openNow: true)
        let unknown = IdentityPresentation.resolve(
            rawKind: "something-new", pageCategory: "company")
        for presentation in [unknown, .unknown("person"), .unknown("service"),
                             .organisation, .team, .personal] {
            XCTAssertNil(presentation.gatedPageBlock(block), "\(presentation)")
            XCTAssertNil(presentation.gatedAboutPageCategory("company"), "\(presentation)")
            XCTAssertNil(presentation.gatedAboutVerifiedOrganisation(true), "\(presentation)")
        }
        // Neither the page claim nor the generic mark reaches the
        // standing line of an identity that is not a page or a person.
        for presentation in [unknown, .unknown("person"), .organisation, .team] {
            XCTAssertNil(presentation.standingVerificationTitle(
                pageBlock: block, isVerified: true), "\(presentation)")
        }

        let page = IdentityPresentation.page(kind: .organisation, category: .company)
        XCTAssertEqual(page.gatedPageBlock(block), block)
        XCTAssertEqual(page.gatedAboutPageCategory("company"), "company")
        XCTAssertEqual(page.gatedAboutVerifiedOrganisation(true), true)
        // A page the server said is not a verified organisation keeps
        // that honest false, never a missing row.
        XCTAssertEqual(page.gatedAboutVerifiedOrganisation(false), false)
        XCTAssertEqual(page.standingVerificationTitle(pageBlock: block, isVerified: false),
                       "Verified organisation")
        // The generic mark is the owner's account verification: a page
        // whose own claim is false wears nothing from it.
        var unverified = block
        unverified.verifiedOrganisation = false
        XCTAssertNil(page.standingVerificationTitle(pageBlock: unverified, isVerified: true))

        // A person wears the generic mark alone, block or no block.
        XCTAssertEqual(IdentityPresentation.personal.standingVerificationTitle(
            pageBlock: block, isVerified: true), "Verified")
        XCTAssertNil(IdentityPresentation.personal.standingVerificationTitle(
            pageBlock: block, isVerified: false))
        XCTAssertNil(IdentityPresentation.personal.standingVerificationTitle(
            pageBlock: nil, isVerified: false))
    }

    func testSurfaceLinksCountOnlyWebLinks() {
        XCTAssertNotNil(IdentitySurfaceLinkPolicy.webURL("https://example.com"))
        XCTAssertNotNil(IdentitySurfaceLinkPolicy.webURL("HTTP://example.com"))
        for raw in ["mailto:someone@example.com", "tel:+441234", "example.com",
                    "/relative", "javascript:alert(1)", ""] {
            XCTAssertNil(IdentitySurfaceLinkPolicy.webURL(raw), raw)
        }
    }

    func testMonogramInkNeverVanishes() {
        // Pale and bright choices, the extremes, and seeded art in
        // both schemes: the weakest point of the ground still carries
        // the ink at 4.5:1, where white ink used to vanish.
        let chosen: [Color] = [.white, .black, .yellow, .gray,
                               Color(red: 0.98, green: 0.92, blue: 0.55),
                               Color(red: 0.55, green: 0.85, blue: 0.95),
                               Color(red: 0.2, green: 0.6, blue: 0.3)]
        for colour in chosen {
            for dark in [false, true] {
                XCTAssertGreaterThanOrEqual(
                    identityMarkPalette(chosen: colour, handle: "acme", name: "Acme", dark: dark)
                        .minimumContrast, 4.5)
            }
        }
        for index in 0..<60 {
            for dark in [false, true] {
                XCTAssertGreaterThanOrEqual(
                    identityMarkPalette(chosen: nil, handle: "identity-\(index)",
                                        name: "Identity \(index)", dark: dark).minimumContrast,
                    4.5, "identity-\(index) dark=\(dark)")
            }
        }
    }

    func testArtSeedIsStableAndHandleKeyed() {
        XCTAssertEqual(IdentityArtSeed.hue(handle: "builders.modula", name: "Builders"),
                       IdentityArtSeed.hue(handle: " Builders.Modula ", name: "Renamed"))
        XCTAssertTrue((0..<1).contains(IdentityArtSeed.hue(handle: "design.modula")))
    }

    func testMonogram() {
        XCTAssertEqual(IdentityMonogram.initials(name: "Acme Studio"), "AS")
        XCTAssertEqual(IdentityMonogram.initials(name: "Modula"), "MO")
        XCTAssertEqual(IdentityMonogram.initials(name: "", handle: "acme-studio"), "AS")
        XCTAssertEqual(IdentityMonogram.initials(name: "  ", handle: ""), "?")
    }

    // MARK: Founding

    private func makeDraft() -> IdentityFoundingDraft {
        var draft = IdentityFoundingDraft()
        draft.kind = .organisation
        draft.displayName = "Acme Studio"
        draft.handle = "acme-studio"
        return draft
    }

    func testFoundingCapsAreTheTighterHonestNumbers() {
        var draft = makeDraft()
        XCTAssertTrue(draft.nameStepIsValid(handleAvailable: true))
        XCTAssertTrue(draft.nameStepIsValid(handleAvailable: nil),
                      "an unanswered check does not block; the server decides")
        XCTAssertFalse(draft.nameStepIsValid(handleAvailable: false))

        draft.displayName = String(repeating: "a", count: 51)
        XCTAssertFalse(draft.nameStepIsValid(handleAvailable: true))
        draft = makeDraft()
        draft.bio = String(repeating: "b", count: 161)
        XCTAssertFalse(draft.nameStepIsValid(handleAvailable: true))
        draft = makeDraft()
        draft.handle = "ab"
        XCTAssertFalse(draft.nameStepIsValid(handleAvailable: true))
        draft.handle = "-acme-"
        XCTAssertFalse(draft.nameStepIsValid(handleAvailable: true))
    }

    func testFoundingPageStep() {
        var draft = makeDraft()
        XCTAssertTrue(draft.pageStepIsValid, "no page is a real end state")
        draft.wantsPage = true
        XCTAssertFalse(draft.pageStepIsValid, "a page needs a category")
        draft.category = .company
        XCTAssertTrue(draft.pageStepIsValid)
        draft.links = [PageLinkItem(label: "", url: "")]
        XCTAssertTrue(draft.pageStepIsValid, "a blank row is not a link")
        draft.links = [PageLinkItem(label: "Website", url: "example.com")]
        XCTAssertFalse(draft.pageStepIsValid, "http or https only")
        draft.links = [PageLinkItem(label: "Website", url: "https://example.com")]
        XCTAssertTrue(draft.pageStepIsValid)
        draft.links = (0..<9).map { PageLinkItem(label: "L\($0)", url: "https://example.com") }
        XCTAssertFalse(draft.pageStepIsValid)
        draft.links = []
        draft.about = String(repeating: "a", count: 5_001)
        XCTAssertFalse(draft.pageStepIsValid)
    }

    func testFoundingPresentationFollowsTheChoices() {
        var draft = makeDraft()
        XCTAssertEqual(draft.presentation, .organisation)
        draft.kind = .team
        XCTAssertEqual(draft.presentation, .team)
        draft.wantsPage = true
        draft.category = .publication
        XCTAssertEqual(draft.presentation, .page(kind: .team, category: .publication))
    }

    func testPartialFailureRetriesThePageAlone() {
        let identity = OwnedIdentity.from(json([
            "actorId": "actor-9", "handle": "acme-studio", "displayName": "Acme Studio",
            "kind": "organisation", "isPrimary": false, "transferable": true,
        ]))!
        XCTAssertEqual(IdentityFoundingProgress.editing.claimingSubmit(wantsPage: false).target, .identityOnly)
        XCTAssertEqual(IdentityFoundingProgress.editing.claimingSubmit(wantsPage: true).target, .identityThenPage)
        XCTAssertEqual(
            IdentityFoundingProgress.pageFailed(identity: identity, message: "refused")
                .claimingSubmit(wantsPage: true).target,
            .pageOnly(identity: identity))
        XCTAssertEqual(
            IdentityFoundingProgress.working(createdIdentity: nil).claimingSubmit(wantsPage: true).target,
            .none)
        XCTAssertEqual(
            IdentityFoundingProgress.done(identity: identity, pageCreated: true)
                .claimingSubmit(wantsPage: true).target,
            .none)
    }

    /// The review blocker: the claim itself must move progress to
    /// working, in the button action and before any Task, so a second
    /// tap claims nothing -- and a page retry keeps the created
    /// identity through the working state.
    func testSubmitClaimTransitionClaimsOnceAndKeepsTheCreatedIdentity() {
        let identity = OwnedIdentity.from(json([
            "actorId": "actor-9", "handle": "acme-studio", "displayName": "Acme Studio",
            "kind": "organisation", "isPrimary": false, "transferable": true,
        ]))!

        let first = IdentityFoundingProgress.editing.claimingSubmit(wantsPage: true)
        XCTAssertEqual(first.progress, .working(createdIdentity: nil))
        XCTAssertEqual(first.target, .identityThenPage)
        let secondTap = first.progress.claimingSubmit(wantsPage: true)
        XCTAssertEqual(secondTap.progress, first.progress, "a second tap changes nothing")
        XCTAssertEqual(secondTap.target, .none, "a second tap sends no second POST")

        let retry = IdentityFoundingProgress.pageFailed(identity: identity, message: "refused")
            .claimingSubmit(wantsPage: true)
        XCTAssertEqual(retry.progress, .working(createdIdentity: identity))
        XCTAssertEqual(retry.target, .pageOnly(identity: identity))
        XCTAssertEqual(retry.progress.identityAwaitingPage, identity)
        XCTAssertEqual(retry.progress.claimingSubmit(wantsPage: true).target, .none)

        let done = IdentityFoundingProgress.done(identity: identity, pageCreated: true)
        XCTAssertEqual(done.claimingSubmit(wantsPage: true).progress, done)
        XCTAssertEqual(done.claimingSubmit(wantsPage: true).target, .none)
    }

    func testFoundingLimitCountIsUnknownUntilIdentitiesLoadAndLinksSubmitTrimmed() {
        XCTAssertNil(IdentityFoundingDraft.knownSecondaryCount(in: []),
                     "unloaded or failed is never 0 of 10")
        let primary = OwnedIdentity.from(json([
            "actorId": "actor-1", "handle": "owner", "kind": "person", "isPrimary": true,
        ]))!
        let service = OwnedIdentity.from(json([
            "actorId": "actor-2", "handle": "helper", "kind": "service", "isPrimary": false,
        ]))!
        XCTAssertEqual(IdentityFoundingDraft.knownSecondaryCount(in: [primary]), 0)
        XCTAssertEqual(IdentityFoundingDraft.knownSecondaryCount(in: [primary, service]), 1,
                       "service identities count")

        var draft = makeDraft()
        draft.links = [PageLinkItem(label: "  Website ", url: " https://example.com\n"),
                       PageLinkItem(label: " ", url: "")]
        XCTAssertEqual(draft.enteredLinks,
                       [PageLinkItem(label: "Website", url: "https://example.com")])
    }
}

/// Identity widgets (Andrei, 2026-12-16): show, hide and reorder the
/// blocks above the tabs, saved per account and identity on device.
/// Pure values; no simulator, no view.
final class IdentityWidgetLayoutTests: XCTestCase {

    func testDefaultIsTheStandingOrderWithEverythingShown() {
        let layout = IdentityWidgetLayout()
        XCTAssertEqual(layout.order, IdentityWidget.allCases)
        XCTAssertEqual(layout.visible, IdentityWidget.allCases)
        XCTAssertEqual(IdentityWidgetLayout(encoded: nil), layout)
        XCTAssertEqual(IdentityWidgetLayout(encoded: ""), layout)
        XCTAssertEqual(IdentityWidgetLayout(encoded: "nonsense"), layout,
                       "a corrupt slot is the standing order, never a crash")
    }

    func testHideShowAndReorderRoundTrip() {
        var layout = IdentityWidgetLayout()
        layout.setVisible(.postingActivity, false)
        layout.setVisible(.creatorStudio, false)
        layout.move(.links, by: -1)
        layout.move(.highlights, by: -1)
        XCTAssertEqual(layout.order.first, .highlights, "the top stays put")
        layout.move(.highlights, by: 1)
        XCTAssertFalse(layout.visible.contains(.postingActivity))
        XCTAssertFalse(layout.visible.contains(.creatorStudio))
        XCTAssertEqual(IdentityWidgetLayout(encoded: layout.encoded), layout)
        layout.setVisible(.postingActivity, true)
        XCTAssertTrue(layout.isVisible(.postingActivity))
        var ends = IdentityWidgetLayout()
        ends.move(.links, by: 1)
        XCTAssertEqual(ends.order.last, .links, "the bottom stays put")
    }

    func testUnknownRemovedAndDuplicateIDsAreDropped() {
        let layout = IdentityWidgetLayout(
            encoded: "links,removed-widget,links,highlights|links,removed-widget")
        XCTAssertEqual(layout.order.first, .links, "first place wins")
        XCTAssertEqual(Set(layout.order), Set(IdentityWidget.allCases))
        XCTAssertEqual(layout.order.count, IdentityWidget.allCases.count)
        XCTAssertEqual(layout.hidden, [.links])
    }

    func testAWidgetAddedSinceTheChoiceWasSavedAppearsShownInPlace() {
        // A choice saved before posting activity and showcase existed.
        let layout = IdentityWidgetLayout(
            encoded: "highlights,creator-studio,year-in-review,featured-modules,pinned-posts,links|")
        XCTAssertTrue(layout.isVisible(.postingActivity))
        XCTAssertTrue(layout.isVisible(.showcase))
        let order = layout.order
        XCTAssertEqual(order.firstIndex(of: .showcase),
                       order.firstIndex(of: .highlights).map { $0 + 1 },
                       "new blocks land after their standing neighbour")
        XCTAssertEqual(order.firstIndex(of: .postingActivity),
                       order.firstIndex(of: .pinnedPosts).map { $0 + 1 })
    }

    func testChoiceIsRememberedPerAccountAndIdentityOnly() {
        let defaults = UserDefaults(suiteName: "identity-widgets-tests")!
        defaults.removePersistentDomain(forName: "identity-widgets-tests")
        var layout = IdentityWidgetLayout()
        layout.setVisible(.showcase, false)
        layout.move(.postingActivity, by: -1)
        IdentityWidgetLayoutStore.save(layout, account: "Me", handle: "Ada", defaults: defaults)
        XCTAssertEqual(IdentityWidgetLayoutStore.load(account: "me", handle: "ada", defaults: defaults),
                       layout, "the durable slot is what a relaunch reads")
        XCTAssertEqual(IdentityWidgetLayoutStore.load(account: "me", handle: "bo", defaults: defaults),
                       IdentityWidgetLayout(), "switching identity never leaks a choice")
        XCTAssertEqual(IdentityWidgetLayoutStore.load(account: "other", handle: "ada", defaults: defaults),
                       IdentityWidgetLayout(), "no choice crosses accounts")
        XCTAssertGreaterThan(defaults.integer(forKey: IdentityWidgetLayoutStore.revisionKey), 0,
                             "a save bumps the revision an on-screen identity reads")
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes.contains {
            IdentityWidgetLayoutStore.key(account: "me", handle: "ada").hasPrefix($0)
        }, "the family leaves with the account")
    }
}

/// Expressive default, transparent mode and the real-data cards
/// (2026-12-17). Pure values; tests are compiled, not run on a
/// simulator, under Andrei's native rule.
final class IdentitySurfaceTests: XCTestCase {

    private func profile(handle: String = "ada",
                         location: ProfileLocation? = nil,
                         website: ProfileLink? = nil,
                         focus: ProfileFocusStatus? = nil,
                         joined: Date? = nil,
                         languages: [String] = [],
                         visibility: ProfileVisibility? = .public) -> ModulaProfile {
        ModulaProfile(
            id: "p1", handle: handle, displayName: "Ada", kind: "person",
            avatarURL: nil, coverURL: nil, coverColour: nil, bio: "",
            pronouns: nil, location: location, website: website,
            languages: languages,
            followerCount: 2, followingCount: 3, moduleCount: 0, postCount: 4,
            joinedAt: joined, focusStatus: focus, identityClaims: [],
            links: [], featuredModuleIds: [], isFollowing: false,
            followsViewer: false, version: 1, visibility: visibility)
    }

    func testUnsetGetsExpressiveAndExplicitStandardIsNeverMigrated() {
        XCTAssertNil(IdentitySurfaceChoice().layout)
        XCTAssertEqual(IdentitySurfaceChoice().resolvedLayout, .expressive)
        XCTAssertFalse(IdentitySurfaceChoice().wantsTransparent)
        let explicit = IdentitySurfaceChoice(layout: .standard, transparent: false)
        XCTAssertEqual(IdentitySurfaceChoice(encoded: explicit.encoded), explicit)
        XCTAssertEqual(IdentitySurfaceChoice(encoded: explicit.encoded).resolvedLayout, .standard)
        // Transparency alone never turns an unset layout into a choice.
        let glassOnly = IdentitySurfaceChoice(encoded: IdentitySurfaceChoice(transparent: true).encoded)
        XCTAssertNil(glassOnly.layout)
        XCTAssertTrue(glassOnly.wantsTransparent)
        XCTAssertEqual(IdentitySurfaceChoice(encoded: "nonsense|nonsense"), IdentitySurfaceChoice())
    }

    func testChoiceIsPerAccountAndIdentityAndPurgedWithTheAccount() {
        let defaults = UserDefaults(suiteName: "identity-surface-tests")!
        defaults.removePersistentDomain(forName: "identity-surface-tests")
        let choice = IdentitySurfaceChoice(layout: .standard, transparent: true)
        IdentitySurfaceStore.save(choice, account: "Me", handle: "Ada", defaults: defaults)
        XCTAssertEqual(IdentitySurfaceStore.load(account: "me", handle: "ada", defaults: defaults), choice)
        XCTAssertEqual(IdentitySurfaceStore.load(account: "me", handle: "bo", defaults: defaults),
                       IdentitySurfaceChoice(), "switching identity never leaks a choice")
        XCTAssertEqual(IdentitySurfaceStore.load(account: "other", handle: "ada", defaults: defaults),
                       IdentitySurfaceChoice(), "no choice crosses accounts")
        XCTAssertGreaterThan(defaults.integer(forKey: IdentitySurfaceStore.revisionKey), 0)
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes.contains {
            IdentitySurfaceStore.key(account: "me", handle: "ada").hasPrefix($0)
        })
    }

    func testReduceTransparencyAlwaysWinsAndContrastThickensTheScrim() {
        XCTAssertTrue(IdentityTransparentPolicy.isActive(
            requested: true, systemReduceTransparency: false, inAppReduceTransparency: false))
        XCTAssertFalse(IdentityTransparentPolicy.isActive(
            requested: true, systemReduceTransparency: true, inAppReduceTransparency: false))
        XCTAssertFalse(IdentityTransparentPolicy.isActive(
            requested: true, systemReduceTransparency: false, inAppReduceTransparency: true))
        XCTAssertFalse(IdentityTransparentPolicy.isActive(
            requested: false, systemReduceTransparency: false, inAppReduceTransparency: false))
        // A gradient, not the flat wash that bleached the page:
        // the cover keeps colour at the top, the name's band is
        // already four-fifths canvas, and the ground only thickens
        // under the cards and posts below.
        let stops = IdentityTransparentPolicy.scrimStops(increasedContrast: false)
        XCTAssertEqual(stops.map(\.location), [0, 0.34, 1])
        XCTAssertGreaterThan(stops[0].opacity, 0.5, "never raw transparency, even at the top")
        XCTAssertLessThan(stops[0].opacity, stops[1].opacity)
        XCTAssertGreaterThanOrEqual(stops[1].opacity, 0.78,
                                    "text keeps a real ground from the name down")
        XCTAssertLessThan(stops[1].opacity, stops[2].opacity)
        XCTAssertTrue(IdentityTransparentPolicy.scrimStops(increasedContrast: true)
            .allSatisfy { $0.opacity >= 0.93 },
            "increased contrast brings the whole ground nearly to opaque")
    }

    func testCardsShowOnlyRealPublicFields() {
        let empty = IdentityExpressiveContent.make(profile())
        XCTAssertNil(empty.focus); XCTAssertNil(empty.place); XCTAssertFalse(empty.hasAbout)

        let privatePlace = IdentityExpressiveContent.make(profile(
            location: ProfileLocation(label: "Somewhere", visibility: .private),
            website: ProfileLink(id: "w", label: "Site",
                                 url: URL(string: "https://example.org"),
                                 domain: "example.org", visibility: .followers),
            focus: ProfileFocusStatus(id: "f", label: "Sharing publicly", message: nil)))
        XCTAssertNil(privatePlace.place, "a non-public place never becomes a public card")
        XCTAssertEqual(privatePlace.placeState, .missing,
                       "to anyone but the owner, not even its existence shows")
        XCTAssertNil(privatePlace.websiteLabel)
        XCTAssertNil(privatePlace.focus, "a visibility message is not a Focus status")

        let real = IdentityExpressiveContent.make(profile(
            location: ProfileLocation(label: " King's Lynn ", visibility: .public),
            focus: ProfileFocusStatus(id: "f", label: "Online Focus", message: "Building"),
            joined: Date(timeIntervalSince1970: 0),
            languages: ["English", "Romanian"],
            visibility: .followers))
        XCTAssertEqual(real.place, "King's Lynn")
        XCTAssertEqual(real.placeState, .shared("King's Lynn"))
        XCTAssertEqual(real.focus, "Building")
        XCTAssertTrue(real.hasAbout)
        XCTAssertEqual(real.restrictedTitle, "Followers only")
    }

    func testOwnerWithANonPublicPlaceIsNeverToldThereIsNoPlace() {
        let ownPrivate = IdentityExpressiveContent.make(
            profile(location: ProfileLocation(label: "  Somewhere  ", visibility: .private)),
            isOwn: true)
        XCTAssertEqual(ownPrivate.placeState, .ownerOnly(label: "Somewhere", visibility: .private))
        XCTAssertEqual(ownPrivate.placeState.ownerVisibilityTitle, "Private")
        XCTAssertNil(ownPrivate.place, "the owner's private words are still not the public place")

        let ownFollowers = IdentityExpressiveContent.make(
            profile(location: ProfileLocation(label: "Somewhere", visibility: .followers)),
            isOwn: true)
        XCTAssertEqual(ownFollowers.placeState, .ownerOnly(label: "Somewhere", visibility: .followers))
        XCTAssertEqual(ownFollowers.placeState.ownerVisibilityTitle, "Followers only")

        // Everyone else, and visitor preview (isOwn false), see missing.
        for visibility in [ProfileVisibility.private, .followers] {
            XCTAssertEqual(
                IdentityPlaceState.make(
                    location: ProfileLocation(label: "Somewhere", visibility: visibility),
                    isOwn: false),
                .missing)
        }
        XCTAssertEqual(IdentityPlaceState.make(location: nil, isOwn: true), .missing)
        XCTAssertEqual(
            IdentityPlaceState.make(
                location: ProfileLocation(label: "   ", visibility: .private), isOwn: true),
            .missing, "blank words are no place, even for the owner")
        XCTAssertEqual(
            IdentityPlaceState.make(
                location: ProfileLocation(label: "Somewhere", visibility: .public), isOwn: false),
            .shared("Somewhere"))
    }

    func testSuggestedPeopleRailOnlyMountsWhenItMayFetch() {
        func mounts(isExpressive: Bool = true, isOwn: Bool = true, visitorPreview: Bool = false,
                    isSignedIn: Bool = true, personalisationOn: Bool = true) -> Bool {
            IdentitySuggestedPeopleGate.shouldMount(
                isExpressive: isExpressive, isOwn: isOwn, visitorPreview: visitorPreview,
                isSignedIn: isSignedIn, personalisationOn: personalisationOn)
        }
        XCTAssertTrue(mounts())
        XCTAssertFalse(mounts(personalisationOn: false),
                       "personalisation off means no mount, so the rail's load never runs")
        XCTAssertFalse(mounts(isSignedIn: false), "signed out never fetches suggested people")
        XCTAssertFalse(mounts(isOwn: false), "never on somebody else's identity")
        XCTAssertFalse(mounts(visitorPreview: true))
        XCTAssertFalse(mounts(isExpressive: false), "Standard keeps its standing surface")
    }

    func testIdentityCodeIsTheCanonicalLinkWithNoQueryOrToken() {
        let subject = ModulaCodeSubject(profile: profile(handle: "ada"))
        XCTAssertEqual(subject.url.absoluteString, "https://modula.digital/profile/ada")
        let odd = ModulaShareLink.profile("ada lovelace?token=secret")
        XCTAssertEqual(odd.scheme, "https")
        XCTAssertEqual(odd.host, "modula.digital")
        XCTAssertNil(odd.query, "an odd handle can never smuggle a query into the code")
        XCTAssertFalse(odd.absoluteString.contains(" "))
    }
}
