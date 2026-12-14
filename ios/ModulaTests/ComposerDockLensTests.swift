import XCTest
@testable import Modula

@MainActor
final class ComposerDockLensTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "composer-dock-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testV1IsTheShippedOrderAndV2PutsFavouritesFirstAndHides() {
        var prefs = ComposerDockPrefs(version: .v1, favourites: ["poll"], hidden: ["voice"])
        XCTAssertEqual(prefs.ordered(["photo", "voice", "poll"]), ["photo", "voice", "poll"])
        prefs.version = .v2
        XCTAssertEqual(prefs.ordered(["photo", "voice", "poll"]), ["poll", "photo"])
        // An uninstalled Forge tool does not render, and comes back in place.
        prefs.favourites = ["forge.gone", "poll"]
        XCTAssertEqual(prefs.ordered(["photo", "poll"]), ["poll", "photo"])
        XCTAssertEqual(prefs.ordered(["photo", "poll", "forge.gone"]), ["forge.gone", "poll", "photo"])
    }

    func testFavouriteAndHiddenNeverBoth() {
        var prefs = ComposerDockPrefs()
        prefs.setHidden("poll", true)
        prefs.toggleFavourite("poll")
        XCTAssertEqual(prefs.favourites, ["poll"])
        XCTAssertTrue(prefs.hidden.isEmpty)
        prefs.setHidden("poll", true)
        XCTAssertTrue(prefs.favourites.isEmpty)
    }

    func testLayoutsArePerIdentityAndContextAndPurgedOnAccountSwitch() {
        let defaults = defaults()
        let store = ComposerDockStore(defaults: defaults)
        store.activate(accountID: "a1")
        let post = ComposerDockScope(accountID: "a1", actingActorID: nil, context: .post)
        let company = ComposerDockScope(accountID: "a1", actingActorID: "actor-co", context: .company)
        let chat = ComposerDockScope(accountID: "a1", actingActorID: nil, context: .chat)
        store.update(post) { $0.toggleFavourite("poll") }
        store.update(company) { $0.version = .v1 }
        XCTAssertEqual(store.prefs(for: post).favourites, ["poll"])
        XCTAssertEqual(store.prefs(for: company).version, .v1)
        XCTAssertTrue(store.prefs(for: chat).favourites.isEmpty)
        // Reloaded from disk for the same account.
        XCTAssertEqual(ComposerDockStore(defaults: defaults).prefs(for: post).favourites, ["poll"])
        // A different account purges the blob whole; the old layouts
        // are neither readable nor on disk.
        store.activate(accountID: "a2")
        XCTAssertTrue(store.prefs(for: post).favourites.isEmpty)
        XCTAssertNil(defaults.data(forKey: ComposerDockStore.storageKey))
        store.activate(accountID: nil)
        XCTAssertTrue(store.entries.isEmpty)
    }

    func testLensVerdictsFailClosedForCompanyFollower() {
        XCTAssertEqual(ComposerIdentityLens.verdict(.everyone, audience: .everyone), .yes)
        XCTAssertEqual(ComposerIdentityLens.verdict(.nonFollower, audience: .followers), .no)
        XCTAssertEqual(ComposerIdentityLens.verdict(.follower, audience: .followers), .yes)
        if case .yes = ComposerIdentityLens.verdict(.companyOrPage, audience: .followers) {
            XCTFail("a company identity must not be assumed to follow the author")
        }
        XCTAssertEqual(ComposerIdentityLens.verdict(.follower, audience: .onlyMe), .no)
        XCTAssertEqual(ComposerIdentityLens.verdict(.you, audience: .onlyMe), .yes)
    }

    func testLensSaysThereIsNoDownloadSwitch() {
        let rows = ComposerIdentityLens.rows(
            audience: .everyone, identityName: "Modula", identityKind: "company identity",
            hasMedia: true, scheduled: false)
        XCTAssertTrue(rows.first { $0.id == "download" }!.answer.contains("no download switch"))
        XCTAssertTrue(rows.first { $0.id == "reply" }!.answer.contains("no separate reply limit"))
    }

    func testWrongIdentityGuard() {
        XCTAssertNil(ComposerIdentityGuard.problem(
            draftAccountID: "a", currentAccountID: "a", draftActorID: nil, currentActorID: nil, scheduled: false))
        // Primary draft while acting as a company: the direct-create
        // fallback would send the company header.
        XCTAssertEqual(ComposerIdentityGuard.problem(
            draftAccountID: "a", currentAccountID: "a", draftActorID: nil, currentActorID: "co", scheduled: false),
            .identityChanged)
        XCTAssertEqual(ComposerIdentityGuard.problem(
            draftAccountID: "a", currentAccountID: "a", draftActorID: "co", currentActorID: nil, scheduled: false),
            .identityChanged)
        // Scheduling carries no acting identity on the server.
        XCTAssertEqual(ComposerIdentityGuard.problem(
            draftAccountID: "a", currentAccountID: "a", draftActorID: "co", currentActorID: "co", scheduled: true),
            .scheduledAsNonPrimary)
        XCTAssertEqual(ComposerIdentityGuard.problem(
            draftAccountID: "a", currentAccountID: "b", draftActorID: nil, currentActorID: nil, scheduled: false),
            .accountChanged)
    }

    private func draft(audience: AudienceSelection = .everyone, text: String = "hello") -> CreationDraft {
        var draft = CreationDraft.fresh(kind: .post, accountID: "a", audience: audience)
        draft.text = text
        return draft
    }

    func testPreflightLocationScreenshotPrivateTextAndMismatch() {
        var d = draft(text: "mail me at a@b.co")
        d.location = LocationAttachment(placeID: "p", name: "King's Lynn", subtitle: nil)
        d.media = [CreationMedia(id: "m1", kind: .image, filename: "Screenshot.png", altText: "",
                                 pixelWidth: 1170, pixelHeight: 2532, byteCount: 1, duration: nil,
                                 sensitive: false, mimeType: "image/png")]
        let findings = ComposerPrivacyPreflight.findings(
            draft: d, imageMetadata: ["m1": .init(hasLocation: true, hasCamera: true)],
            chosenDefaultAudience: .followers, isCompanyIdentity: false)
        XCTAssertEqual(Set(findings.map(\.id)),
                       ["exif-location", "public-location", "screenshot", "private-text", "wider-than-default"])
    }

    func testPreflightQuietForPrivateAndClean() {
        var d = draft(audience: .onlyMe, text: "a@b.co")
        d.media = [CreationMedia(id: "m1", kind: .video, filename: "v.mp4", altText: "",
                                 pixelWidth: nil, pixelHeight: nil, byteCount: 1, duration: 3, sensitive: false)]
        XCTAssertTrue(ComposerPrivacyPreflight.findings(
            draft: d, imageMetadata: [:], chosenDefaultAudience: nil, isCompanyIdentity: false).isEmpty)
        XCTAssertTrue(ComposerPrivacyPreflight.findings(
            draft: draft(), imageMetadata: [:], chosenDefaultAudience: .everyone, isCompanyIdentity: false).isEmpty)
        // A company test post is named, not blocked.
        XCTAssertEqual(ComposerPrivacyPreflight.findings(
            draft: draft(audience: .onlyMe), imageMetadata: [:],
            chosenDefaultAudience: nil, isCompanyIdentity: true).map(\.id), ["company-private"])
    }

    func testPrivateTextHeuristicsAreConservative() {
        XCTAssertTrue(ComposerPrivacyPreflight.privateTextKinds("we shipped 2026, 12 things").isEmpty)
        XCTAssertFalse(ComposerPrivacyPreflight.privateTextKinds("card 4242 4242 4242 4242").isEmpty)
        XCTAssertFalse(ComposerPrivacyPreflight.privateTextKinds("the password is hunter2").isEmpty)
    }
}
