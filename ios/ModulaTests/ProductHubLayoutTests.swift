import SwiftUI
import XCTest
@testable import Modula

/// The one-Hub model (overhaul 2026-12-11): unified registry + Gubic items,
/// sections that earn their place, honesty thresholds and human permissions.
/// The old Featured/Recommended derivation tests are gone with the labels.
final class ProductHubLayoutTests: XCTestCase {
    func testUpdatesRequireBothVersionsAndANewerRegistryRelease() {
        let notes = product("digital.modula.vault-notes", name: "Vault Notes", installable: true, version: "2.0.2")
        let same = product("digital.modula.basic-echo", name: "Basic Echo", installable: true, version: "1.0.0")
        let unknown = product("digital.modula.browser", name: "Browser", installable: true, version: nil)
        let installations = [
            notes.id: ModuleInstallation(moduleId: notes.id, status: "enabled", version: "2.0.0"),
            same.id: ModuleInstallation(moduleId: same.id, status: "enabled", version: "1.0.0"),
            unknown.id: ModuleInstallation(moduleId: unknown.id, status: "enabled", version: nil),
        ]
        let updates = ProductHubCatalogue.updates(products: [notes, same, unknown], installations: installations)
        XCTAssertEqual(updates.map(\.moduleId), [notes.moduleId])
    }

    func testRevokedQuarantinedOrUnverifiedLatestIsNeverAnUpdateOrDownload() {
        var revoked = product("revoked", name: "Revoked", installable: true, version: "2.0.0")
        revoked.trustSummary = .init(revoked: true, quarantined: false, verified: false)
        var quarantined = product("held", name: "Held", installable: true, version: "2.0.0")
        quarantined.trustSummary = .init(revoked: false, quarantined: true, verified: false)
        let unverified = product("unverified", name: "Unverified", installable: false, version: "2.0.0")
        let installations = Dictionary(uniqueKeysWithValues: [revoked, quarantined, unverified].map {
            ($0.id, ModuleInstallation(moduleId: $0.id, status: "enabled", version: "1.0.0"))
        })
        for candidate in [revoked, quarantined, unverified] {
            XCTAssertFalse(ProductHubCatalogue.hasUpdate(candidate, installations: installations),
                           "a newer release that cannot be downloaded is not an update")
            let detail = ModuleDetailPresentation(product: candidate, installation: installations[candidate.id],
                                                  operation: nil, bundled: false, bundledVersion: nil)
            XCTAssertFalse(detail.updateAvailable)
            XCTAssertEqual(detail.primaryAction, .open, "the installed version stays yours")
        }
        let items = ProductHubCatalogue.items(products: [revoked, quarantined], games: [],
                                              installations: [:], libraryIDs: [])
        XCTAssertEqual(items[0].state, .notAvailable("Revoked"))
        XCTAssertEqual(items[1].state, .notAvailable("Temporarily unavailable"))
        XCTAssertTrue(ProductHubCatalogue.discoverable([revoked, quarantined, unverified], installed: []).isEmpty)
    }

    func testOnlyValidInstallationListsProveAbsenceAndLegacyRowsCannotRun() throws {
        let legacy = JSONValue.object(["moduleId": .string("demo")])
        let rows = try GreenfieldClient.installations(from: .array([legacy]))
        XCTAssertTrue(try XCTUnwrap(rows.first).isPresent)
        XCTAssertFalse(try XCTUnwrap(rows.first).isRunnable)
        XCTAssertFalse(try XCTUnwrap(rows.first).needsEnable)
        XCTAssertThrowsError(try GreenfieldClient.installations(from: .object([:])))
        XCTAssertThrowsError(try GreenfieldClient.installations(from: .array([.object([:])])))
        XCTAssertThrowsError(try GreenfieldClient.installations(from: .array([legacy, legacy])))
        XCTAssertTrue(try GreenfieldClient.installations(from: .object(["items": .array([])])).isEmpty)
    }

    func testExplicitlyUnverifiedSummaryOverridesInstallableFlag() {
        var row = product("conflict", name: "Conflict", installable: true, version: "2.0.0")
        XCTAssertTrue(row.downloadable, "Older server response")
        row.trustSummary = .init(revoked: false, quarantined: false, verified: false)
        XCTAssertFalse(row.downloadable)
        XCTAssertTrue(ProductHubCatalogue.discoverable([row], installed: []).isEmpty)
        XCTAssertFalse(ProductHubCatalogue.hasUpdate(row, installations: [
            row.id: ModuleInstallation(moduleId: row.id, status: "enabled", version: "1.0.0")
        ]))
        XCTAssertEqual(ProductHubCatalogue.unavailableReason(row), "Release verification required")
        row.trustSummary = .init(revoked: false, quarantined: false, verified: true)
        XCTAssertTrue(row.downloadable)
    }

    func testDownloadedRNExplainsTheRestrictionBeforeReviewAndPreservesAnOlderInstall() throws {
        let row = product("demo", name: "Sample", installable: true, version: "2.0.0")
        let listing = try XCTUnwrap(ModuleListing(json: .object([
            "moduleId": .string(row.id), "latestVersion": .string("2.0.0"),
            "manifest": .object(["frontend": .object(["mode": .string("react-native")])])
        ])))
        let restriction = ModuleHostRuntime.restriction(for: listing, moduleID: row.id, version: row.latestVersion)
        XCTAssertEqual(restriction, .downloadedReactNative)
        XCTAssertNil(ModuleHostRuntime.restriction(for: listing, moduleID: row.id, version: "1.0.0"))
        XCTAssertNil(ModuleHostRuntime.restriction(for: listing, moduleID: "different", version: row.latestVersion))
        var state = ModuleDetailPresentation(product: row, installation: nil, operation: nil,
                                             bundled: false, bundledVersion: nil, latestRestriction: restriction)
        XCTAssertEqual(state.primaryAction, .unavailable)
        XCTAssertFalse(state.tags.contains("Installable"))
        state.installation = ModuleInstallation(moduleId: row.id, status: "enabled", version: "1.0.0")
        XCTAssertFalse(state.updateAvailable)
        XCTAssertEqual(state.primaryAction, .open)
        state.installation = ModuleInstallation(moduleId: row.id, status: "enabled", version: "2.0.0")
        XCTAssertEqual(state.primaryAction, .unavailable)
    }

    func testNotInstallableIsNotComingSoon() {
        let unavailable = product("gone", name: "Gone", installable: false, version: "1.0.0")
        let detail = ModuleDetailPresentation(product: unavailable, installation: nil,
                                              operation: nil, bundled: false, bundledVersion: nil)
        XCTAssertEqual(detail.primaryAction, .notAvailable)
        XCTAssertEqual(ProductHubCatalogue.unavailableReason(unavailable), "Not available yet")
        let incompatible = CatalogueProduct(
            moduleId: "future", productKind: "module", name: "Future", description: "",
            publisherId: "modula", publisherName: "Modula", latestVersion: "1.0.0",
            status: "published", installable: false, platforms: ["ios"], betaClassification: nil,
            installability: .init(status: "incompatible", reasonCode: nil, reason: nil))
        XCTAssertEqual(ModuleDetailPresentation(product: incompatible, installation: nil,
                                                operation: nil, bundled: false,
                                                bundledVersion: nil).primaryAction, .incompatible)
        XCTAssertEqual(ProductHubCatalogue.unavailableReason(incompatible),
                       "Not compatible with this version of Modula")
    }

    func testPurposesComeOnlyFromCatalogueKinds() {
        let products = [
            product("a", name: "A", kind: "module"),
            product("b", name: "B", kind: "module"),
            product("c", name: "C", kind: "game"),
        ]
        let purposes = ProductHubCatalogue.purposes(in: products)
        XCTAssertEqual(purposes.map(\.kind), ["module", "game"])
        XCTAssertEqual(purposes.map(\.count), [2, 1])
        XCTAssertEqual(purposes.map(\.title), ["Modules", "Games"])
    }

    func testComingSoonIsOnlyNotInstallable() {
        let ready = product("a", name: "A", installable: true)
        let later = product("b", name: "B", installable: false)
        XCTAssertEqual(ProductHubCatalogue.comingSoon([ready, later]).map(\.id), [later.id])
    }

    func testPlaceholdersAreNotBrowsable() {
        let notes = product("digital.modula.vault-notes", name: "Vault Notes", installable: true)
        let crm = product("crm", name: "CRM", installable: false)
        let tasks = product("tasks", name: "Tasks", installable: false)
        let installedLater = product("old", name: "Old", installable: false)
        let all = [crm, notes, tasks, installedLater]
        XCTAssertEqual(ProductHubCatalogue.browsable(all, installed: [installedLater.id]).map(\.id), [notes.id, installedLater.id])
        XCTAssertEqual(ProductHubCatalogue.discoverable(all, installed: [installedLater.id]).map(\.id), [notes.id])
        XCTAssertEqual(ProductHubCatalogue.comingSoon(all).map(\.id), [crm.id, tasks.id, installedLater.id])
    }

    func testQueryMatchesNameAndIgnoresOtherKinds() {
        let notes = product("digital.modula.vault-notes", name: "Vault Notes", kind: "module")
        let game = product("digital.modula.game", name: "Vault Game", kind: "game")
        let matched = ProductHubCatalogue.matching([notes, game], query: "vault", kind: "module")
        XCTAssertEqual(matched.map(\.id), [notes.id])
    }

    // MARK: Unified items

    func testGameInRegistryAndGubicIsOneItem() {
        let registry = product("game-1", name: "Orbit", kind: "game", installable: true)
        let items = ProductHubCatalogue.items(
            products: [registry], games: [game("game-1", title: "Orbit"), game("game-2", title: "Drift")],
            installations: [:], libraryIDs: [])
        XCTAssertEqual(items.map(\.id), ["game-1", "game-2"])
        XCTAssertNotNil(items[0].product)
        XCTAssertNotNil(items[0].game)
        XCTAssertNil(items[1].product)
    }

    func testItemStateIsYoursUpdateOrNotAvailable() {
        let notes = product("notes", name: "Notes", version: "2.1.0")
        let echo = product("echo", name: "Echo", version: "1.0.0")
        let crm = product("crm", name: "CRM", installable: false, version: nil)
        let items = ProductHubCatalogue.items(
            products: [notes, echo, crm], games: [game("g", title: "Game")],
            installations: [
                "notes": ModuleInstallation(moduleId: "notes", status: "enabled", version: "2.0.2"),
                "echo": ModuleInstallation(moduleId: "echo", status: "enabled", version: "1.0.0"),
            ],
            libraryIDs: ["g"])
        XCTAssertEqual(items[0].state, .updateOffered)
        XCTAssertEqual(items[0].yourVersion, "2.0.2", "your version, never the latest dressed as yours")
        XCTAssertEqual(items[1].state, .yours)
        XCTAssertFalse(items[2].state.isBrowsable)
        XCTAssertEqual(items[3].state, .yours, "a Gubic library game is yours")
    }

    func testVerifiedSealOnlyForServerVerifiedTrust() {
        XCTAssertTrue(ProductHubHonesty.isVerified(trust: "firstParty"))
        XCTAssertTrue(ProductHubHonesty.isVerified(trust: "verifiedPublisher"))
        XCTAssertFalse(ProductHubHonesty.isVerified(trust: "reviewedCommunity"))
        XCTAssertFalse(ProductHubHonesty.isVerified(trust: nil))
        var impostor = product("x", name: "X")
        impostor = CatalogueProduct(moduleId: impostor.moduleId, productKind: "module", name: "X",
                                    description: "", publisherId: "p", publisherName: "Modula Labs",
                                    latestVersion: "1.0.0", status: "published", installable: true,
                                    platforms: ["ios"], betaClassification: nil, installability: nil)
        let item = ProductHubCatalogue.items(products: [impostor], games: [], installations: [:], libraryIDs: [])[0]
        XCTAssertFalse(item.publisherVerified, "a name containing Modula earns no seal")
    }

    // MARK: Sections earn their place

    func testSmallCatalogueIsOneListEachProductOnce() {
        let items = ProductHubCatalogue.items(
            products: [product("notes", name: "Vault Notes"), product("echo", name: "Basic Echo"),
                       product("crm", name: "CRM", installable: false, version: nil)],
            games: [], installations: ["notes": ModuleInstallation(moduleId: "notes", status: "enabled", version: "1.0.0")],
            libraryIDs: [])
        let sections = ProductHubSections.make(items: items, place: .discover, kind: nil, query: "",
                                               sort: .name, recents: ["notes"], saved: ["notes"])
        XCTAssertEqual(sections.map(\.id), ["hub", "waiting"])
        let shown = sections.flatMap { $0.items.map(\.id) }
        XCTAssertEqual(shown.count, Set(shown).count, "no product twice on one surface")
        XCTAssertFalse(sections.contains { $0.title.contains("Recommended") || $0.title.contains("Featured") })
    }

    func testKindShelvesOnlyWhenThereIsEnoughToShelve() {
        let modules = (0..<7).map { product("m\($0)", name: "Module \($0)") }
        let items = ProductHubCatalogue.items(
            products: modules, games: [game("g1", title: "One"), game("g2", title: "Two")],
            installations: [:], libraryIDs: [])
        let sections = ProductHubSections.make(items: items, place: .discover, kind: nil, query: "",
                                               sort: .name, recents: [], saved: [])
        XCTAssertEqual(sections.map(\.id), ["kind.module", "kind.game"])
    }

    func testEmptyKindHasNoSectionsAndAnHonestSentence() {
        let items = ProductHubCatalogue.items(products: [product("n", name: "Notes")], games: [],
                                              installations: [:], libraryIDs: [])
        let sections = ProductHubSections.make(items: items, place: .discover, kind: "theme", query: "",
                                               sort: .name, recents: [], saved: [])
        XCTAssertTrue(sections.isEmpty)
        XCTAssertEqual(ProductHubKinds.emptyMessage("theme"), "No themes are published yet.")
        XCTAssertTrue(ProductHubKinds.rail(present: ["module"]).contains("game"))
    }

    func testSearchSpansRegistryAndGamesAndRespectsKind() {
        let items = ProductHubCatalogue.items(
            products: [product("notes", name: "Vault Notes")],
            games: [game("g", title: "Vault Racer", genre: "racing")],
            installations: [:], libraryIDs: [])
        let all = ProductHubSections.make(items: items, place: .discover, kind: nil, query: "vault",
                                          sort: .name, recents: [], saved: [])
        XCTAssertEqual(Set(all.flatMap { $0.items.map(\.id) }), ["notes", "g"])
        let gamesOnly = ProductHubSections.make(items: items, place: .discover, kind: "game", query: "racing",
                                                sort: .name, recents: [], saved: [])
        XCTAssertEqual(gamesOnly.flatMap { $0.items.map(\.id) }, ["g"], "genre is searchable, kind still scopes")
    }

    func testYoursContinueLaunchesAndNeverRepeats() {
        let items = ProductHubCatalogue.items(
            products: [product("a", name: "A"), product("b", name: "B"), product("c", name: "C")],
            games: [],
            installations: ["a": ModuleInstallation(moduleId: "a", status: "enabled", version: "1.0.0"),
                            "b": ModuleInstallation(moduleId: "b", status: "enabled", version: "1.0.0")],
            libraryIDs: [])
        let sections = ProductHubSections.make(items: items, place: .yours, kind: nil, query: "",
                                               sort: .name, recents: ["a"], saved: ["c"])
        XCTAssertEqual(sections.map(\.id), ["continue", "yours", "saved"])
        XCTAssertTrue(sections[0].launches)
        let shown = sections.flatMap { $0.items.map(\.id) }
        XCTAssertEqual(shown.count, Set(shown).count)
    }

    // MARK: Honesty thresholds

    func testRatingAndChartThresholds() {
        XCTAssertFalse(ProductHubHonesty.showsRating(count: 1, average: 5.0), "one rating is not a 5.0")
        XCTAssertFalse(ProductHubHonesty.showsRating(count: 9, average: 5.0))
        XCTAssertTrue(ProductHubHonesty.showsRating(count: 10, average: 4.8))
        XCTAssertFalse(ProductHubHonesty.showsChart(rank: 1, total: 1), "a chart of one is not a chart")
        XCTAssertFalse(ProductHubHonesty.showsChart(rank: 1, total: nil))
        XCTAssertTrue(ProductHubHonesty.showsChart(rank: 3, total: 40))
    }

    // MARK: Human permissions

    func testPermissionsGroupByMeaningWithoutRawIdentifiers() {
        let permissions = ["backend.records.list", "backend.records.create", "backend.records.delete",
                           "finance.invoices.delete", "diagnostics.dataReady", "mystery.capability"]
            .map { ModuleListing.Permission(permission: $0, risk: "low", reason: "") }
        let groups = ProductHubPermissionLanguage.groups(permissions)
        XCTAssertEqual(groups.map(\.title), ["Data in your account", "Your Finance", "Inside Modula", "Other capabilities"])
        XCTAssertEqual(groups[0].line, "Read, create and delete the data it stores in your account.")
        for group in groups {
            XCTAssertFalse(group.line.contains("backend."), "raw identifiers stay in Technical details")
            XCTAssertFalse(group.title.contains("."))
        }
        XCTAssertTrue(groups[3].line.contains("can't describe yet"))
    }

    func testReadOnlyProductNeverClaimsItCanDelete() {
        let groups = ProductHubPermissionLanguage.groups(
            [ModuleListing.Permission(permission: "backend.records.get", risk: "low", reason: "")])
        XCTAssertEqual(groups.first?.line, "Read the data it stores in your account.")
    }

    @MainActor
    func testSessionPersistsAndResetsPerIdentity() {
        let session = ProductHubSession()
        session.adopt(accountID: "a")
        session.place = .yours
        session.kind = "game"
        session.query = "orbit"
        session.adopt(accountID: "a")
        XCTAssertEqual(session.kind, "game", "same identity keeps its Hub")
        session.adopt(accountID: "b")
        XCTAssertEqual(session.place, .discover)
        XCTAssertNil(session.kind)
        XCTAssertTrue(session.query.isEmpty, "nothing of the previous identity lingers")
    }

    // MARK: Review 6307555667 fixes

    func testGrantSummaryIsFailClosed() {
        typealias L = ProductHubPermissionLanguage
        XCTAssertEqual(L.grantSummary(installed: true, declared: ["a"], verifiedGrants: nil, failed: false), .checking)
        XCTAssertEqual(L.grantSummary(installed: true, declared: ["a"], verifiedGrants: nil, failed: true), .unverified)
        XCTAssertEqual(L.grantSummary(installed: true, declared: ["a", "b"], verifiedGrants: ["a"], failed: false),
                       .partial(missing: 1, total: 2, lastVerifiedOnly: false))
        XCTAssertEqual(L.grantSummary(installed: true, declared: ["a"], verifiedGrants: ["a"], failed: true),
                       .allGranted(lastVerifiedOnly: true))
        XCTAssertEqual(L.grantSummary(installed: false, declared: ["a"], verifiedGrants: ["a"], failed: false), .notInstalled)
    }

    func testSingleCapabilityLinesNeverOverclaim() {
        func line(_ id: String) -> String {
            ProductHubPermissionLanguage.groups(
                [ModuleListing.Permission(permission: id, risk: "low", reason: "")]).first?.line ?? ""
        }
        XCTAssertEqual(line("finance.invoices.delete"), "Delete invoices.")
        XCTAssertEqual(line("finance.preferences.get"), "Read Finance preferences on this iPhone.")
        XCTAssertEqual(line("finance.biometric.confirm"), "Ask you to confirm with Face ID or Touch ID.")
        XCTAssertEqual(line("haptics.selection"), "Use a gentle selection haptic.")
        XCTAssertEqual(line("diagnostics.fail"), "Tell Modula something failed.")
        XCTAssertEqual(line("notifications"), "Notify you about its activity.")
        XCTAssertEqual(line("secureStorage"), "Store secrets for it in the Keychain.")
        for unknown in ["finance.crypto.trade", "browser.pages.rewrite", "backend.records.export",
                        "network.fetch", "media.library.all", "ai.completion"] {
            XCTAssertTrue(line(unknown).contains("can't describe yet"), "\(unknown) must fail honest, not by prefix")
        }
    }

    func testRegistryGameResolvesLibraryAndAvailability() {
        let inLibrary = product("g1", name: "One", kind: "game", installable: false)
        let restricted = product("g2", name: "Two", kind: "game", installable: true)
        let items = ProductHubCatalogue.items(
            products: [inLibrary, restricted],
            games: [game("g1", title: "One"), game("g2", title: "Two", availability: "region-restricted")],
            installations: [:], libraryIDs: ["g1"])
        XCTAssertEqual(items[0].state, .yours, "library game is yours without a module installation")
        XCTAssertNil(items[0].yourVersion)
        XCTAssertFalse(items[1].state.isBrowsable, "Gubic unavailability wins over registry installable")
    }

    func testCardWithoutInstallationRowIsUnknownNotEnabled() {
        let item = ProductHubCatalogue.cardItem(product("a", name: "A"), installed: true, installation: nil)
        XCTAssertEqual(item?.state, .unknown)
    }

    func testCountsExcludeSavedAndWaitingAndFollowQuery() {
        let items = ProductHubCatalogue.items(
            products: [product("notes", name: "Vault Notes"), product("echo", name: "Basic Echo"),
                       product("crm", name: "CRM", installable: false, version: nil)],
            games: [], installations: ["notes": ModuleInstallation(moduleId: "notes", status: "enabled", version: "1.0.0")],
            libraryIDs: [])
        XCTAssertEqual(ProductHubSections.counted(items, place: .discover, query: "", waitingOnly: false).map(\.id).sorted(),
                       ["echo", "notes"], "not-available is not a catalogue count")
        XCTAssertEqual(ProductHubSections.counted(items, place: .yours, query: "", waitingOnly: false).map(\.id), ["notes"])
        XCTAssertEqual(ProductHubSections.counted(items, place: .discover, query: "vault", waitingOnly: false).map(\.id), ["notes"],
                       "rail counts follow the active query")
        XCTAssertEqual(ProductHubSections.counted(items, place: .discover, query: "", waitingOnly: true).map(\.id), ["crm"])
    }

    @MainActor
    func testEveryRouteDefinesEveryLayer() {
        let session = ProductHubSession()
        session.adopt(accountID: "a")
        session.apply(.collection(.comingSoon))
        XCTAssertTrue(session.waitingOnly)
        session.apply(.collection(.installed))
        XCTAssertEqual(session.place, .yours)
        XCTAssertFalse(session.waitingOnly, "Coming soon then Installed must not show an empty Yours")
        XCTAssertNil(session.kind)
        XCTAssertTrue(session.query.isEmpty)
        session.apply(.collection(.tools))
        session.query = "stale"
        XCTAssertTrue(session.apply(.search("orbit")))
        XCTAssertEqual(session.place, .discover)
        XCTAssertNil(session.kind)
        XCTAssertEqual(session.query, "orbit")
        XCTAssertFalse(session.waitingOnly)
        session.apply(.collection(.updates))
        XCTAssertEqual(session.place, .updates)
        XCTAssertTrue(session.query.isEmpty)
        // Identity change resets, reports it, and the route reapplies clean.
        XCTAssertTrue(session.adopt(accountID: "b"))
        XCTAssertEqual(session.place, .discover)
        session.apply(.collection(.installed))
        XCTAssertEqual(session.place, .yours)
        XCTAssertFalse(session.adopt(accountID: "b"))
    }

    @MainActor
    func testExplicitDiscoverLandingClearsEveryLayer() {
        // What's New promises unfiltered Discover; the featured route
        // alone keeps the session as left (review 6319343759 #1).
        let session = ProductHubSession()
        session.apply(.collection(.comingSoon))
        session.kind = "module"
        session.query = "stale"
        session.sort = .publisher
        session.place = .yours
        let requests = session.discoverLandingRequest
        session.landUnfilteredDiscover()
        XCTAssertEqual(session.place, .discover)
        XCTAssertNil(session.kind)
        XCTAssertTrue(session.query.isEmpty)
        XCTAssertEqual(session.sort, .name)
        XCTAssertFalse(session.waitingOnly)
        XCTAssertFalse(session.hasFilters)
        XCTAssertEqual(session.discoverLandingRequest, requests + 1)
        // Whitespace is no query, so the doors agree with the empty state.
        session.query = "   "
        XCTAssertTrue(session.queryIsBlank)
        session.query = " orbit "
        XCTAssertFalse(session.queryIsBlank)
    }

    func testDiscoverLandingIsConsumedOnceAndOnlyForFeatured() {
        // Review 6319466392: the session follows the route and each
        // session counts landings separately, so observing the
        // current session made a plain route change under a mounted
        // tab fire the landing handler. The shared request is
        // consumed once, only for featured.
        var tracker = ProductHubDiscoverLandingTracker(request: 1)
        // The request already standing at mount is never replayed,
        // whichever route arrives — including the return to featured
        // a featured guard alone would not have saved.
        XCTAssertFalse(tracker.consume(request: 1, route: .collection(.installed)))
        XCTAssertFalse(tracker.consume(request: 1, route: .search(nil)))
        XCTAssertFalse(tracker.consume(request: 1, route: .featured))
        // A new request while another route shows stays pending: it
        // must not close the search field that route just presented,
        // and it is not lost.
        XCTAssertFalse(tracker.consume(request: 2, route: .search(nil)))
        XCTAssertFalse(tracker.consume(request: 2, route: .collection(.installed)))
        // Featured arriving consumes it exactly once.
        XCTAssertTrue(tracker.consume(request: 2, route: .featured))
        XCTAssertFalse(tracker.consume(request: 2, route: .featured))
        XCTAssertFalse(tracker.consume(request: 2, route: .search(nil)))
        XCTAssertFalse(tracker.consume(request: 2, route: .featured))
        // The next explicit landing is a new act.
        XCTAssertTrue(tracker.consume(request: 3, route: .featured))
    }

    // MARK: Review 6307658573 A — registry permission vocabulary

    func testRegistryPermissionsSayExactlyWhatTheHostAllows() {
        func line(_ id: String) -> String {
            ProductHubPermissionLanguage.groups(
                [ModuleListing.Permission(permission: id, risk: "low", reason: "")]).first?.line ?? ""
        }
        // ModulePolicy.registryAllows: storage:records covers every
        // backend.records action, so consent is full access, never read.
        XCTAssertEqual(line("storage:records"),
                       "Read, create, change and delete the data it stores in your account.")
        XCTAssertEqual(ModuleHostPermissions.purpose(for: "storage:records"),
                       "Read, create, change and delete records this module stores on your account")
        XCTAssertEqual(line("records:notes:delete"), "Delete the data it stores in your account.")
        XCTAssertEqual(line("records:notes:read"), "Read the data it stores in your account.")
        XCTAssertEqual(line("records:module.x.note:write"),
                       "Create and change the data it stores in your account.")
        XCTAssertEqual(line("finance:earnings:read"),
                       "See your Finance overview and creator earnings.")
        XCTAssertEqual(line("finance:bookkeeping:read"),
                       "Read your Finance activity, settings, entries and invoices.")
        let write = line("finance:bookkeeping:write")
        for verb in ["settings", "create, change and delete", "sent or void",
                     "record or void invoice payments", "share links"] {
            XCTAssertTrue(write.contains(verb), "bookkeeping write must not hide: \(verb)")
        }
        // Only as far as the host proves: picker and share sheet.
        XCTAssertEqual(line("media:photos:write"), "Open the system photo or file picker.")
        XCTAssertEqual(line("sharing:links:read"), "Open the system share sheet.")
        XCTAssertEqual(ModuleHostPermissions.purpose(for: "records:notes:delete"),
                       "Delete the data it stores in your account.")
        for unknown in ["finance:earnings:write", "finance:bookkeeping:delete",
                        "records:notes:export", "records::read", "records:read",
                        "media:photos:delete", "sharing:links:delete", "storage:all"] {
            XCTAssertTrue(line(unknown).contains("can't describe yet"), "\(unknown) must fail honest")
        }
    }

    // MARK: Review 6307658573 B — waiting, failure, empty

    @MainActor
    func testWaitingIsDiscoverOnlyAndPlaceChangeClearsIt() {
        let items = ProductHubCatalogue.items(
            products: [product("notes", name: "Vault Notes"),
                       product("crm", name: "CRM", installable: false, version: nil)],
            games: [], installations: ["notes": ModuleInstallation(moduleId: "notes", status: "enabled", version: "1.0.0")],
            libraryIDs: [])
        // Even if waitingOnly is somehow set, other places count themselves.
        XCTAssertEqual(ProductHubSections.counted(items, place: .yours, query: "", waitingOnly: true).map(\.id), ["notes"])
        XCTAssertEqual(ProductHubSections.counted(items, place: .updates, query: "", waitingOnly: true).map(\.id), [])
        XCTAssertEqual(ProductHubSections.counted(items, place: .discover, query: "", waitingOnly: true).map(\.id), ["crm"])
        let session = ProductHubSession()
        session.apply(.collection(.comingSoon))
        XCTAssertTrue(session.isWaiting)
        session.select(.yours)
        XCTAssertFalse(session.waitingOnly, "a manual place change clears waiting")
        XCTAssertEqual(ProductHubSections.make(items: items, place: session.place, kind: nil, query: "",
                                               sort: .name, recents: [], saved: []).flatMap { $0.items.map(\.id) },
                       ["notes"], "an account with installs never sees an empty Yours from Coming soon")
        session.select(.discover)
        XCTAssertFalse(session.isWaiting, "waiting does not resurrect")
    }

    func testEmptyStatePutsFailureAndFilterFirst() {
        typealias E = ProductHubEmptyContent
        XCTAssertEqual(E.resolve(place: .discover, kind: nil, query: "", waitingOnly: true, sourceFailed: false),
                       .nothingWaiting)
        XCTAssertEqual(E.resolve(place: .discover, kind: "panel", query: "", waitingOnly: true, sourceFailed: false),
                       .nothingWaiting, "never No panels yet while published products may exist")
        XCTAssertEqual(E.resolve(place: .discover, kind: "game", query: "", waitingOnly: false, sourceFailed: true),
                       .sourceFailed, "a failed games source never headlines No games published")
        XCTAssertEqual(E.resolve(place: .yours, kind: nil, query: "x", waitingOnly: true, sourceFailed: true),
                       .sourceFailed)
        XCTAssertEqual(E.resolve(place: .discover, kind: nil, query: "x", waitingOnly: true, sourceFailed: false),
                       .noMatches)
        XCTAssertEqual(E.resolve(place: .yours, kind: nil, query: "", waitingOnly: true, sourceFailed: false), .yours)
        XCTAssertEqual(E.resolve(place: .discover, kind: "theme", query: "", waitingOnly: false, sourceFailed: false),
                       .kind("theme"))
        // Relevance: games touch All/Games only, never Updates; catalogue always.
        XCTAssertTrue(E.sourceFailed(catalogue: false, games: true, library: false, place: .discover, kind: "game"))
        XCTAssertTrue(E.sourceFailed(catalogue: false, games: false, library: true, place: .yours, kind: nil))
        XCTAssertFalse(E.sourceFailed(catalogue: false, games: true, library: true, place: .updates, kind: nil))
        XCTAssertFalse(E.sourceFailed(catalogue: false, games: true, library: false, place: .discover, kind: "module"))
        XCTAssertTrue(E.sourceFailed(catalogue: true, games: false, library: false, place: .updates, kind: "module"))
    }

    // MARK: Gestures — conflict rules, statically

    func testPlaceSwipeRefusesEdgesAndVerticalFingers() {
        typealias G = ProductHubGesture
        let left = CGSize(width: -600, height: 40)
        XCTAssertTrue(G.shouldBegin(startX: 200, windowWidth: 393, velocity: left))
        XCTAssertFalse(G.shouldBegin(startX: 11, windowWidth: 393, velocity: CGSize(width: 600, height: 0)),
                       "left edge stays the sidebar / system Back")
        XCTAssertFalse(G.shouldBegin(startX: 393 - 14, windowWidth: 393, velocity: left),
                       "right edge stays the profile strip")
        XCTAssertFalse(G.shouldBegin(startX: 43, windowWidth: 393, velocity: left))
        XCTAssertFalse(G.shouldBegin(startX: 200, windowWidth: 393, velocity: CGSize(width: 80, height: 600)),
                       "scroll, Modules, Search and pull actions are vertical")
        XCTAssertFalse(G.shouldBegin(startX: 200, windowWidth: 393, velocity: CGSize(width: -300, height: 300)),
                       "a diagonal scroll is not a place change")
    }

    func testPlaceSwipeDestinationThresholdsAndEnds() {
        typealias G = ProductHubGesture
        XCTAssertEqual(G.destination(from: .discover, translationX: -80, velocityX: 0), .yours)
        XCTAssertEqual(G.destination(from: .yours, translationX: 80, velocityX: 0), .discover)
        XCTAssertEqual(G.destination(from: .yours, translationX: -32, velocityX: -900), .updates, "clear flick")
        XCTAssertNil(G.destination(from: .yours, translationX: -32, velocityX: 900), "flick back cancels")
        XCTAssertNil(G.destination(from: .yours, translationX: -40, velocityX: 0), "short drag stays")
        XCTAssertNil(G.destination(from: .updates, translationX: -120, velocityX: -900), "no wrap")
        XCTAssertNil(G.destination(from: .discover, translationX: 120, velocityX: 900), "no wrap")
        XCTAssertEqual(G.damped(-400, canMove: true), -56)
        XCTAssertEqual(G.damped(-400, canMove: false), -20, "firmer resistance at an end")
        XCTAssertFalse(G.canMove(from: .updates, translationX: -10))
        XCTAssertTrue(G.canMove(from: .updates, translationX: 10))
    }

    private func game(_ id: String, title: String, genre: String = "", availability: String = "available") -> GubicGame {
        GubicGame(json: .object([
            "gameId": .string(id), "title": .string(title), "genre": .string(genre),
            "availability": .string(availability),
            "publisher": .object(["displayName": .string("Studio"), "verified": .bool(true)]),
        ]))!
    }

    private func product(_ id: String, name: String, kind: String = "module", installable: Bool = true, version: String? = "1.0.0") -> CatalogueProduct {
        CatalogueProduct(
            moduleId: id,
            productKind: kind,
            name: name,
            description: "\(name) description",
            publisherId: "modula",
            publisherName: "Modula",
            latestVersion: version,
            status: "published",
            installable: installable,
            platforms: ["ios"],
            betaClassification: nil,
            installability: nil
        )
    }
}


@MainActor
final class ProductHubAccountIsolationTests: XCTestCase {
    /// Seed account data through the local-development path (the pattern
    /// ModuleHostEcosystemTests uses), then verify an account change drops
    /// every account-derived field and re-arms the load flags.
    func testResetForAccountChangeClearsSeededAccountData() async throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("devmodules-\(UUID().uuidString)", isDirectory: true)
        let v1 = workspace.appendingPathComponent("digital.modula.basic/0.1.0", isDirectory: true)
        try FileManager.default.createDirectory(at: v1, withIntermediateDirectories: true)
        try Self.frontend(title: "Basic 0.1.0").write(to: v1.appendingPathComponent("frontend.manifest.json"))
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)", isDirectory: true)
        let store = ProductHubStore(client: GreenfieldClient(baseURL: nil))
        store.localDevRoots = [workspace]
        store.accountID = "acct-a"
        store.activation = ModuleActivationController(store: ModuleArtifactStore(root: cache))
        store.mergeLocalDevModules()
        let installed = await store.install("digital.modula.basic", permissions: ["settings:register"])
        XCTAssertTrue(installed)
        XCTAssertFalse(store.products.isEmpty)
        XCTAssertFalse(store.installations.isEmpty)
        XCTAssertFalse(store.localDevVersions.isEmpty)
        XCTAssertFalse(store.reviewedGrants.isEmpty)
        store.error = "seeded error"
        store.lifecycleErrors["digital.modula.basic"] = "seeded"

        let reviews = try XCTUnwrap(store.activation?.reviews)
        XCTAssertTrue(reviews.allows(moduleId: "digital.modula.basic", releaseId: "local:digital.modula.basic@0.1.0",
                                     requested: ["settings:register"]))
        store.resetForAccountChange()
        XCTAssertFalse(reviews.allows(moduleId: "digital.modula.basic", releaseId: "local:digital.modula.basic@0.1.0",
                                      requested: ["settings:register"]))

        XCTAssertTrue(store.products.isEmpty)
        XCTAssertTrue(store.installations.isEmpty)
        XCTAssertTrue(store.listings.isEmpty)
        XCTAssertTrue(store.operations.isEmpty)
        XCTAssertTrue(store.versionLists.isEmpty)
        XCTAssertTrue(store.verifiedDescriptors.isEmpty)
        XCTAssertTrue(store.localDevVersions.isEmpty)
        XCTAssertTrue(store.reviewedGrants.isEmpty)
        XCTAssertTrue(store.lifecycleErrors.isEmpty)
        XCTAssertNil(store.error)
        XCTAssertFalse(store.loaded)
        XCTAssertFalse(store.loading)
    }

    /// A direct switch assigns the new account id first: that assignment alone
    /// must clear the previous account's data and delete its grants file.
    func testAssigningNewAccountClearsPreviousAccountData() async throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("devmodules-\(UUID().uuidString)", isDirectory: true)
        let v1 = workspace.appendingPathComponent("digital.modula.basic/0.1.0", isDirectory: true)
        try FileManager.default.createDirectory(at: v1, withIntermediateDirectories: true)
        try Self.frontend(title: "Basic 0.1.0").write(to: v1.appendingPathComponent("frontend.manifest.json"))
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)", isDirectory: true)
        let store = ProductHubStore(client: GreenfieldClient(baseURL: nil))
        store.localDevRoots = [workspace]
        store.accountID = "acct-a"
        store.activation = ModuleActivationController(store: ModuleArtifactStore(root: cache))
        store.mergeLocalDevModules()
        let installed = await store.install("digital.modula.basic", permissions: ["settings:register"])
        XCTAssertTrue(installed)
        XCTAssertFalse(store.installations.isEmpty)

        store.accountID = "acct-b"

        XCTAssertEqual(store.accountID, "acct-b")
        XCTAssertTrue(store.products.isEmpty)
        XCTAssertTrue(store.installations.isEmpty)
        XCTAssertTrue(store.reviewedGrants.isEmpty)
        XCTAssertFalse(store.loaded)
    }

    private static func frontend(title: String, productId: String = "digital.modula.basic", version: String = "0.1.0") -> Data {
        let json = """
        {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","mpsVersion":"1.0","productId":"\(productId)","releaseVersion":"\(version)","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"collection","title":"\(title)","bindings":[{"id":"items","source":"record.query","recordType":"item"}],"root":{"type":"section","children":[{"type":"text","text":"\(title)"},{"type":"search","text":"Search"},{"type":"recordList","binding":"items","action":"openRecord","children":[{"type":"recordRow","binding":"items","children":[{"type":"text","binding":"items","valuePath":"title"}]}]},{"type":"button","text":"New","action":"createRecord"}]},"states":{"loading":{"type":"loadingState","text":"Loading"},"empty":{"type":"emptyState","text":"Empty"},"error":{"type":"errorState","text":"Error"}}}],"actions":[{"id":"openRecord","family":"route.open","label":"Open","route":"/"},{"id":"createRecord","family":"record.create","label":"Create","recordType":"item"}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
        """
        return Data(json.utf8)
    }
}

@MainActor
final class ModulaViewerPositionsAccountIsolationTests: XCTestCase {
    func testResetClearsSavedPositions() {
        let url = URL(string: "https://example.invalid/video.mp4")!
        ModulaViewerPositions.save(42, duration: 120, for: url)
        XCTAssertEqual(ModulaViewerPositions.position(for: url), 42)
        ModulaViewerPositions.reset()
        XCTAssertNil(ModulaViewerPositions.position(for: url))
    }
}

@MainActor
final class ProductHubDistrictSpineTests: XCTestCase {
    private func item(_ id: String, kind: String, state: ProductHubItem.State = .available) -> ProductHubItem {
        ProductHubItem(id: id, kind: kind, name: id, summary: "", publisher: "Modula",
                       publisherVerified: false, state: state, yourVersion: nil,
                       latestVersion: nil, product: nil, game: nil)
    }

    /// Today's honest Hub: no node for an empty kind, Gubic designed,
    /// no Studio, Updates kept because it is a real live place.
    func testDistrictsAreRealOnly() {
        let districts = ProductHubDistricts.make(
            items: [item("a", kind: "module"), item("b", kind: "module", state: .yours),
                    item("c", kind: "tool", state: .notAvailable("Coming soon"))],
            query: "", gubicEnabled: true)
        XCTAssertEqual(districts.map(\.title), ["Discover", "Modules", "Gubic", "Yours", "Updates"])
        XCTAssertEqual(districts[1].count, 2)
        XCTAssertEqual(districts[2].count, 0)
        XCTAssertEqual(ProductHubDistricts.index(of: districts, place: .discover, kind: "game"), 2)
        XCTAssertNil(ProductHubDistricts.index(of: districts, place: .yours, kind: "module"))
    }

    func testYoursDynamicShelvesAreRealStateOnly() {
        // Find 54: offered updates shelf themselves; a small library
        // stays one list, and nothing appears twice.
        let small = [item("a", kind: "module", state: .updateOffered),
                     item("b", kind: "module", state: .yours),
                     item("c", kind: "game", state: .available)]
        let sections = ProductHubSections.make(items: small, place: .yours, kind: nil, query: "",
                                               sort: .name, recents: [], saved: [])
        XCTAssertEqual(sections.map(\.id), ["yours.updates", "yours"])
        XCTAssertEqual(sections[0].items.map(\.id), ["a"])
        // No offered update, no shelf — never an empty one.
        let plain = ProductHubSections.make(items: [item("b", kind: "module", state: .yours)],
                                            place: .yours, kind: nil, query: "",
                                            sort: .name, recents: [], saved: [])
        XCTAssertEqual(plain.map(\.id), ["yours"])
        // A large mixed library shelves by kind; searching or a kind
        // scope stays one list.
        let large = (0..<5).map { item("m\($0)", kind: "module", state: .yours) }
            + (0..<4).map { item("g\($0)", kind: "game", state: .yours) }
        let shelved = ProductHubSections.make(items: large, place: .yours, kind: nil, query: "",
                                              sort: .name, recents: [], saved: [])
        XCTAssertEqual(Set(shelved.map(\.id)), ["yours.kind.module", "yours.kind.game"])
        XCTAssertEqual(shelved.flatMap { $0.items.map(\.id) }.count, 9)
        let scoped = ProductHubSections.make(items: large, place: .yours, kind: "module", query: "",
                                             sort: .name, recents: [], saved: [])
        XCTAssertEqual(scoped.map(\.id), ["yours"])
        // One kind, however many, is one list.
        let oneKind = (0..<10).map { item("m\($0)", kind: "module", state: .yours) }
        XCTAssertEqual(ProductHubSections.make(items: oneKind, place: .yours, kind: nil, query: "",
                                               sort: .name, recents: [], saved: []).map(\.id), ["yours"])
    }

    /// A looping reel through a fixed notch: content follows the
    /// finger, the position is continuous and unwrapped, and either
    /// end comes round again with no seam.
    func testReelLoopsAndFollowsTheFinger() {
        let pitch = ProductHubDistricts.pitch
        // Drag up one pitch: the next district. Down: the one above.
        XCTAssertEqual(ProductHubDistricts.reelPosition(start: 0, translationY: -pitch), 1)
        XCTAssertEqual(ProductHubDistricts.reelPosition(start: 2, translationY: pitch), 1)
        // Continuous between detents, not stepped.
        XCTAssertEqual(ProductHubDistricts.reelPosition(start: 2, translationY: -pitch / 2), 2.5)
        // The loop: past Updates is Discover, before Discover is Updates.
        XCTAssertEqual(ProductHubDistricts.wrapped(5, count: 5), 0)
        XCTAssertEqual(ProductHubDistricts.wrapped(-1, count: 5), 4)
        XCTAssertEqual(ProductHubDistricts.wrapped(12, count: 5), 2)
        XCTAssertEqual(ProductHubDistricts.wrapped(-7, count: 5), 3)
        XCTAssertEqual(ProductHubDistricts.wrapped(3, count: 0), 0)
        XCTAssertEqual(ProductHubDistricts.detent(position: 4.6), 5)
        XCTAssertEqual(
            ProductHubDistricts.wrapped(ProductHubDistricts.detent(position: 4.6), count: 5), 0)
    }

    /// A flick carries the reel a little past the finger, never
    /// spins it round the Hub; a gentle release stays where it was.
    func testSettleBelievesTheFlickOnlySoFar() {
        let pitch = ProductHubDistricts.pitch
        // No velocity: nearest detent to the finger.
        XCTAssertEqual(ProductHubDistricts.settleTarget(
            start: 2, translationY: -pitch * 0.4, predictedY: -pitch * 0.4), 2)
        // A real flick up carries one district further.
        XCTAssertEqual(ProductHubDistricts.settleTarget(
            start: 2, translationY: -pitch * 0.6, predictedY: -pitch * 1.6), 4)
        // An absurd prediction is believed for a district and a half.
        XCTAssertEqual(ProductHubDistricts.settleTarget(
            start: 2, translationY: 0, predictedY: -4000), 4)
        XCTAssertEqual(ProductHubDistricts.settleTarget(
            start: 2, translationY: 0, predictedY: 4000), 1)
    }

    /// The notch's geometry: the named pill gets room, neighbours
    /// peek inside the cut, longer names get longer pills, and the
    /// whole window can never reach the tab capsule.
    func testNotchGeometryAndPlacement() {
        XCTAssertEqual(ProductHubDistricts.slotOffset(distance: 0), 0)
        XCTAssertEqual(ProductHubDistricts.slotOffset(distance: 1), 76)
        XCTAssertEqual(ProductHubDistricts.slotOffset(distance: -1), -76)
        // Second neighbour compresses towards the end, still inside
        // the 220pt notch's half by the time it has faded.
        XCTAssertEqual(ProductHubDistricts.slotOffset(distance: 2), 118)
        XCTAssertGreaterThan(ProductHubDistricts.pillHeight(title: "Integrations"),
                             ProductHubDistricts.pillHeight(title: "Gubic"))
        XCTAssertLessThanOrEqual(ProductHubDistricts.pillHeight(title: "A very long district"), 112)
        // A tall phone: a little above the middle.
        let tall = ProductHubDistricts.notchTop(containerHeight: 800, bottomClearance: 84)
        XCTAssertEqual(tall, 800 * 0.46 - 110)
        // A short container: chrome clearance wins over the wanted spot.
        let short = ProductHubDistricts.notchTop(containerHeight: 420, bottomClearance: 84)
        XCTAssertLessThanOrEqual(short + ProductHubDistricts.notchHeight, 420 - 84)
        // Shorter still: never negative, never under the capsule by choice.
        XCTAssertGreaterThanOrEqual(
            ProductHubDistricts.notchTop(containerHeight: 260, bottomClearance: 84), 0)
        // Taps: middle is the named list, neighbours are a step.
        XCTAssertNil(ProductHubDistricts.tapStep(locationY: 110))
        XCTAssertEqual(ProductHubDistricts.tapStep(locationY: 20), -1)
        XCTAssertEqual(ProductHubDistricts.tapStep(locationY: 200), 1)
    }

    /// The Hub still previews live after the reel was shared with the
    /// Moliboo home: every new detent selects, and a release only
    /// adds the detent a flick carried past the finger.
    func testHubReelStillSelectsLive() {
        let timing = ModulaEdgeReelSelectionTiming.live
        XCTAssertEqual(timing.dragSelection(target: 2), 2)
        XCTAssertNil(timing.releaseSelection(start: 0, target: 2, previewed: 2))
        XCTAssertEqual(timing.releaseSelection(start: 0, target: 3, previewed: 2), 3)
        XCTAssertEqual(timing.releaseSelection(start: 2, target: 2, previewed: 3), 2,
                       "A live reel flicked back home hands the starting district back.")
    }

    /// The shell strip yields exactly the notch window, on that side
    /// only, measured -- the rest of the edge stays the shell's.
    func testEdgeStripYieldsOnlyTheNotchWindow() {
        let strip = CGRect(x: 365, y: 100, width: 28, height: 600)
        let window = SpatialEdgeNotchWindow(owner: "hub", side: .right, minY: 300, maxY: 520)
        XCTAssertEqual(
            SpatialEdgeNotchWindow.segments(stripFrame: strip, side: .right, window: window),
            [.init(top: 0, height: 200), .init(top: 420, height: 180)])
        // Other side, no window, unmeasured: whole, whole, nothing.
        XCTAssertEqual(
            SpatialEdgeNotchWindow.segments(stripFrame: strip, side: .left, window: window),
            [.init(top: 0, height: 600)])
        XCTAssertEqual(
            SpatialEdgeNotchWindow.segments(stripFrame: strip, side: .right, window: nil),
            [.init(top: 0, height: 600)])
        XCTAssertTrue(SpatialEdgeNotchWindow.segments(
            stripFrame: .zero, side: .right, window: window).isEmpty)
        // A window hanging off either end clamps, with no empty segment.
        let high = SpatialEdgeNotchWindow(owner: "hub", side: .right, minY: 0, maxY: 250)
        XCTAssertEqual(
            SpatialEdgeNotchWindow.segments(stripFrame: strip, side: .right, window: high),
            [.init(top: 150, height: 450)])
    }

    /// The place swipe and Browse cannot make the spine vanish: with
    /// the spine present a place change clears the kind and lands on a
    /// real district; with the rail showing, the filter persists.
    func testSwipeFromAKindStaysADistrict() {
        let items = [item("a", kind: "module")]
        let districts = ProductHubDistricts.make(items: items, query: "", gubicEnabled: true)
        let session = ProductHubSession()
        session.kind = "module"
        session.select(.yours, spinePresent: true)
        XCTAssertNil(session.kind)
        XCTAssertNotNil(ProductHubDistricts.index(
            of: districts, place: session.place, kind: session.kind))
        session.select(.discover, spinePresent: true)
        XCTAssertNotNil(ProductHubDistricts.index(
            of: districts, place: session.place, kind: session.kind))
        session.kind = "module"
        session.select(.updates, spinePresent: true)
        XCTAssertNil(session.kind)
        // Segment + rail: the rail shows the filter, so it stays.
        session.kind = "module"
        session.select(.yours)
        XCTAssertEqual(session.kind, "module")
    }

    /// A disabled Gubic gets no node, and the minimum can actually
    /// fail: nothing browsable, no spine.
    func testGubicFlagAndHonestMinimum() {
        let items = [item("a", kind: "module"), item("g", kind: "game")]
        let disabled = ProductHubDistricts.make(items: items, query: "", gubicEnabled: false)
        XCTAssertEqual(disabled.map(\.title), ["Discover", "Modules", "Yours", "Updates"])
        XCTAssertTrue(ProductHubDistricts.meetsMinimum(districts: disabled, items: items))
        let waiting = [item("a", kind: "module", state: .notAvailable("Coming soon")),
                       item("b", kind: "tool", state: .notAvailable("Coming soon"))]
        let districts = ProductHubDistricts.make(items: waiting, query: "", gubicEnabled: true)
        XCTAssertEqual(districts.count, 4)
        XCTAssertFalse(ProductHubDistricts.meetsMinimum(districts: districts, items: waiting))
    }

    func testPanelIsCappedAtTheNotch() {
        XCTAssertEqual(ProductHubDistricts.panelHeight(count: 4), 4 * ProductHubDistricts.rowHeight)
        XCTAssertEqual(ProductHubDistricts.panelHeight(count: 14), ProductHubDistricts.notchHeight)
    }

    func testArbitration() {
        XCTAssertNil(ProductHubDistricts.isVertical(translation: CGSize(width: 4, height: 4)))
        XCTAssertEqual(ProductHubDistricts.isVertical(translation: CGSize(width: 30, height: 4)), false)
        XCTAssertEqual(ProductHubDistricts.isVertical(translation: CGSize(width: 4, height: 30)), true)
        XCTAssertTrue(ProductHubDistricts.isCancel(translationX: -80, side: .right))
        XCTAssertFalse(ProductHubDistricts.isCancel(translationX: 80, side: .right))
        XCTAssertTrue(ProductHubDistricts.isCancel(translationX: 80, side: .left))
        // Flush, not floating: the cut is shallower than its target,
        // and the target is a full one.
        XCTAssertLessThan(ProductHubDistricts.notchDepth, ProductHubDistricts.hitWidth)
        XCTAssertEqual(ProductHubDistricts.hitWidth, 44)
    }

    /// Shared-reel enhancement (2026-12-13): a host list that
    /// shrinks or empties under a mounted reel can never strand it
    /// on a stop that does not exist.
    func testEdgeReelResolvedIndex() {
        XCTAssertNil(ProductHubDistricts.resolvedIndex(0, count: 0))
        XCTAssertEqual(ProductHubDistricts.resolvedIndex(-3, count: 4), 0)
        XCTAssertEqual(ProductHubDistricts.resolvedIndex(2, count: 4), 2)
        XCTAssertEqual(ProductHubDistricts.resolvedIndex(9, count: 4), 3)
    }

    /// Cancelling is drawn by the finger, not teleported: ordinary
    /// thumb drift moves nothing, the pull ramps through the cancel
    /// line on either edge, and the drawn position eases home and
    /// back the same way.
    func testEdgeReelCancelPullIsContinuous() {
        XCTAssertEqual(ProductHubDistricts.cancelProgress(translationX: -52, side: .right), 0)
        XCTAssertEqual(ProductHubDistricts.cancelProgress(translationX: 80, side: .right), 0,
                       "Outward is never a cancel.")
        XCTAssertEqual(ProductHubDistricts.cancelProgress(translationX: -80, side: .right), 0.5)
        XCTAssertEqual(ProductHubDistricts.cancelProgress(translationX: 80, side: .left), 0.5)
        XCTAssertEqual(ProductHubDistricts.cancelProgress(translationX: -200, side: .right), 1)
        XCTAssertEqual(ProductHubDistricts.displayedReelPosition(
            position: 4, start: 2, cancelProgress: 0), 4)
        XCTAssertEqual(ProductHubDistricts.displayedReelPosition(
            position: 4, start: 2, cancelProgress: 0.5), 3)
        XCTAssertEqual(ProductHubDistricts.displayedReelPosition(
            position: 4, start: 2, cancelProgress: 1), 2)
        // The release rule itself is unchanged.
        XCTAssertFalse(ProductHubDistricts.isCancel(translationX: -72, side: .right))
        XCTAssertTrue(ProductHubDistricts.isCancel(translationX: -73, side: .right))
    }

    /// The pill's own ends are its door, however long its name; a
    /// short pill keeps a full-size one. A settle is given the time
    /// its travel needs and no more.
    func testEdgeReelTapDoorAndSettle() {
        // 112pt pill in a 220pt notch: 55pt from centre is the name.
        XCTAssertNil(ProductHubDistricts.tapStep(locationY: 165, pillHeight: 112))
        XCTAssertEqual(ProductHubDistricts.tapStep(locationY: 180, pillHeight: 112), 1)
        XCTAssertEqual(ProductHubDistricts.tapStep(locationY: 40, pillHeight: 112), -1)
        XCTAssertEqual(ProductHubDistricts.tapStep(locationY: 160, pillHeight: 72), 1)
        XCTAssertEqual(ProductHubDistricts.settleResponse(distance: 0), 0.26, accuracy: 0.0001)
        XCTAssertGreaterThan(ProductHubDistricts.settleResponse(distance: 1.5),
                             ProductHubDistricts.settleResponse(distance: 0.2))
        XCTAssertEqual(ProductHubDistricts.settleResponse(distance: -10),
                       ProductHubDistricts.settleResponse(distance: 10), accuracy: 0.0001)
        XCTAssertLessThanOrEqual(ProductHubDistricts.settleResponse(distance: 10), 0.39)
    }

    /// Quiet silences the tick on every surface; touch still
    /// answers unless the person turned it off. Larger type gets
    /// taller named rows, still capped at the notch.
    func testEdgeReelFeedbackFencesAndPanelType() {
        XCTAssertEqual(ModulaEdgeReelFeedback.resolve(haptics: true, sounds: true, quiet: false),
                       ModulaEdgeReelFeedback(haptics: true, sounds: true))
        XCTAssertEqual(ModulaEdgeReelFeedback.resolve(haptics: true, sounds: true, quiet: true),
                       ModulaEdgeReelFeedback(haptics: true, sounds: false))
        XCTAssertEqual(ModulaEdgeReelFeedback.resolve(haptics: false, sounds: false, quiet: false),
                       ModulaEdgeReelFeedback(haptics: false, sounds: false))
        XCTAssertEqual(ProductHubDistricts.panelHeight(count: 3, row: 56), 168)
        XCTAssertEqual(ProductHubDistricts.panelHeight(count: 4, row: 56),
                       ProductHubDistricts.notchHeight)
        XCTAssertEqual(ProductHubDistricts.panelHeight(count: 3, row: 20),
                       3 * ProductHubDistricts.rowHeight,
                       "A row never shrinks below a full target.")
    }

    // MARK: Polish P1-P3 (POLISH-SELECTION)

    /// A settled scroll is an item id, the top is a real answer, and a
    /// shelf that is not this location's records nothing.
    func testScrollAnchorCapture() {
        let frames = [
            ProductHubScrollFrame(location: "discover.module", sectionID: "kind.module",
                                  itemID: "a", minY: -80, maxY: -10),
            ProductHubScrollFrame(location: "discover.module", sectionID: "kind.module",
                                  itemID: "b", minY: 0, maxY: 70),
            ProductHubScrollFrame(location: "discover.module", sectionID: "kind.module",
                                  itemID: "c", minY: 80, maxY: 150),
            // The crossfading outgoing shelf, still realised.
            ProductHubScrollFrame(location: "yours.all", sectionID: "yours",
                                  itemID: "z", minY: -20, maxY: 50),
        ]
        XCTAssertEqual(
            ProductHubScrollAnchors.capture(
                location: "discover.module",
                geometry: ProductHubScrollGeometry(offset: 400, topInset: 0), frames: frames),
            .item(ProductHubScrollAnchor(sectionID: "kind.module", itemID: "b")))
        // Under a large title the visible shelf begins at the inset.
        XCTAssertEqual(
            ProductHubScrollAnchors.capture(
                location: "discover.module",
                geometry: ProductHubScrollGeometry(offset: 400, topInset: 100), frames: frames),
            .item(ProductHubScrollAnchor(sectionID: "kind.module", itemID: "c")))
        XCTAssertEqual(
            ProductHubScrollAnchors.capture(
                location: "discover.module",
                geometry: ProductHubScrollGeometry(offset: 0, topInset: 100), frames: frames),
            .top)
        XCTAssertNil(ProductHubScrollAnchors.capture(
            location: "updates.all",
            geometry: ProductHubScrollGeometry(offset: 400, topInset: 0), frames: frames))
    }

    /// Returning lands on the item wherever it now sits; a gone item
    /// lands at its section's top; a gone section is the Hub's top.
    func testScrollAnchorLandingAndMissingItem() {
        let sections = [
            ProductHubSection(id: "continue", title: "Continue", items: [item("b", kind: "module")]),
            ProductHubSection(id: "yours", title: "Yours", items: [item("a", kind: "module")]),
        ]
        XCTAssertEqual(
            ProductHubScrollAnchors.landing(
                anchor: ProductHubScrollAnchor(sectionID: "yours", itemID: "b"), sections: sections),
            .item(sectionID: "continue", itemID: "b"))
        XCTAssertEqual(
            ProductHubScrollAnchors.landing(
                anchor: ProductHubScrollAnchor(sectionID: "yours", itemID: "gone"), sections: sections),
            .section("yours"))
        XCTAssertEqual(
            ProductHubScrollAnchors.landing(
                anchor: ProductHubScrollAnchor(sectionID: "saved", itemID: "gone"), sections: sections),
            .top)
        XCTAssertEqual(ProductHubScrollAnchors.landing(anchor: nil, sections: sections), .top)
        XCTAssertEqual(
            ProductHubScrollAnchors.landing(
                anchor: ProductHubScrollAnchor(sectionID: "yours", itemID: "a"), sections: []),
            .top)
    }

    /// The session keeps one anchor per district, the top clears it, a
    /// preview location cannot touch the start's (the cancelled scrub),
    /// and an identity reset leaves none behind.
    func testSessionAnchorsPerDistrictAndCancelSafety() {
        let session = ProductHubSession()
        session.kind = "module"
        XCTAssertEqual(session.scrollLocation, "discover.module")
        let start = ProductHubScrollAnchor(sectionID: "kind.module", itemID: "b")
        session.recordScroll(.item(start), for: "discover.module")
        // Scrub previews record nothing in the view; even a recorded
        // neighbour is its own key, so cancelling back finds the start
        // exactly as it was left.
        session.recordScroll(.top, for: "yours.all")
        XCTAssertEqual(session.scrollAnchors["discover.module"], start)
        XCTAssertNil(session.scrollAnchors["yours.all"])
        session.recordScroll(.top, for: "discover.module")
        XCTAssertNil(session.scrollAnchors["discover.module"])
        session.recordScroll(.item(start), for: "discover.module")
        session.reset()
        XCTAssertTrue(session.scrollAnchors.isEmpty)
        // Coming soon never borrows Discover's place.
        session.waitingOnly = true
        XCTAssertEqual(session.scrollLocation, "discover.all.waiting")
    }

    /// Once per identity, answered for good, never without one, and
    /// only where the spine is honest.
    func testSpineHintShownOncePerIdentity() throws {
        let suite = "productHub.spine.hint.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ProductHubSpineHintStore(defaults: defaults)
        XCTAssertFalse(store.isSeen(accountID: "one"))
        XCTAssertTrue(ProductHubSpineHintStore.shouldShow(seen: false, districtCount: 4))
        XCTAssertFalse(ProductHubSpineHintStore.shouldShow(seen: false, districtCount: 3))
        store.markSeen(accountID: "one")
        XCTAssertTrue(store.isSeen(accountID: "one"))
        XCTAssertFalse(ProductHubSpineHintStore.shouldShow(
            seen: store.isSeen(accountID: "one"), districtCount: 5))
        // Another identity has its own hint; no identity has none.
        XCTAssertFalse(store.isSeen(accountID: "two"))
        XCTAssertTrue(store.isSeen(accountID: nil))
        XCTAssertTrue(store.isSeen(accountID: ""))
    }

    /// The panel grows from the notch's centre on the spine's edge;
    /// Reduce Motion is the fade alone.
    func testPanelEntranceBySideAndReduceMotion() {
        XCTAssertEqual(
            ProductHubDistricts.panelEntrance(reduceMotion: true, side: .right), .fade)
        XCTAssertEqual(
            ProductHubDistricts.panelEntrance(reduceMotion: false, side: .right),
            .grow(UnitPoint(x: 1, y: 0.5)))
        XCTAssertEqual(
            ProductHubDistricts.panelEntrance(reduceMotion: false, side: .left),
            .grow(UnitPoint(x: 0, y: 0.5)))
    }
}

/// Hub more/better (2026-12-12): the complete catalogue over #442
/// cursors, real reviews, publisher provenance and the new sort/search
/// facts. Pure logic only; no server is contacted.
final class ProductHubMoreTests: XCTestCase {
    private func product(_ id: String, name: String, kind: String = "module",
                         publisher: String = "modula", publisherName: String = "Modula",
                         version: String? = "1.0.0") -> CatalogueProduct {
        CatalogueProduct(moduleId: id, productKind: kind, name: name,
                         description: "\(name) description", publisherId: publisher,
                         publisherName: publisherName, latestVersion: version,
                         status: "published", installable: true, platforms: ["ios"],
                         betaClassification: nil, installability: nil)
    }

    func testCursorRulesRealFakeRepeatedAndCapped() {
        // #442 keyset cursors are opaque; the old server's was the limit.
        XCTAssertEqual(ProductHubCataloguePaging.follow("eyJ2Ijox", seen: [], added: 100, pages: 1), "eyJ2Ijox")
        XCTAssertNil(ProductHubCataloguePaging.follow("100", seen: [], added: 100, pages: 1))
        XCTAssertNil(ProductHubCataloguePaging.follow("abc", seen: ["abc"], added: 100, pages: 2))
        XCTAssertNil(ProductHubCataloguePaging.follow("abc", seen: [], added: 0, pages: 2))
        XCTAssertNil(ProductHubCataloguePaging.follow("abc", seen: [], added: 100,
                                                        pages: ProductHubCataloguePaging.maxPages))
        XCTAssertNil(ProductHubCataloguePaging.follow(nil, seen: [], added: 3, pages: 1))
    }

    func testTruncationOnlyWhenMoreMayReallyExist() {
        // Small catalogue, old fake cursor: complete.
        XCTAssertFalse(ProductHubCataloguePaging.isTruncated(cursor: "100", lastPageCount: 7, pages: 1))
        XCTAssertTrue(ProductHubCataloguePaging.isTruncated(cursor: "100", lastPageCount: 100, pages: 1))
        XCTAssertTrue(ProductHubCataloguePaging.isTruncated(
            cursor: "abc", lastPageCount: 100, pages: ProductHubCataloguePaging.maxPages))
        XCTAssertFalse(ProductHubCataloguePaging.isTruncated(cursor: nil, lastPageCount: 100, pages: 1))
    }

    func testPageDecodeKeepsPanelAndExtensionKinds() throws {
        let json = """
        {"items":[
          {"moduleId":"a.panel","productKind":"panel","name":"Panel","description":"d",
           "publisherId":"p","publisherName":"P","latestVersion":"1.0.0","status":"published",
           "installable":true,"platforms":["ios"],"betaClassification":null,"installability":null},
          {"moduleId":"a.ext","productKind":"extension","name":"Ext","description":"d",
           "publisherId":"p","publisherName":"P","latestVersion":"1.0.0","status":"published",
           "installable":true,"platforms":["ios"],"betaClassification":null,"installability":null}],
         "nextCursor":"eyJ2Ijox"}
        """
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let page = try XCTUnwrap(ProductHubCataloguePaging.page(from: value))
        XCTAssertEqual(page.products.map(\.productKind), ["panel", "extension"])
        XCTAssertEqual(page.nextCursor, "eyJ2Ijox")
        XCTAssertEqual(ProductHubKinds.singular("extension"), "Browser extension")
        XCTAssertNil(ProductHubCataloguePaging.page(from: .object(["items": .string("no")])))
    }

    func testReviewsParseRejectBadRatingsAndMergeOnce() throws {
        let json = """
        {"reviews":[
          {"reviewId":"r1","version":"2.0.2","rating":5,"reviewText":"  Lovely. ",
           "authorHandle":"sam.modula","isOwnReview":false,"createdAt":"2026-12-01T10:00:00Z"},
          {"reviewId":"bad","version":"2.0.2","rating":9,"reviewText":null,
           "authorHandle":null,"isOwnReview":false,"createdAt":null},
          {"reviewId":"r2","version":"2.0.0","rating":4,"reviewText":null,
           "authorHandle":null,"isOwnReview":true,"createdAt":null}],
         "nextCursor":"next"}
        """
        let page = ProductReviewPage(json: try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
        XCTAssertEqual(page.reviews.map(\.id), ["r1", "r2"])
        XCTAssertEqual(page.reviews[0].text, "Lovely.")
        XCTAssertEqual(page.reviews[0].authorLine, "@sam.modula")
        XCTAssertEqual(page.reviews[1].authorLine, "Your review")
        XCTAssertEqual(page.nextCursor, "next")
        XCTAssertEqual(ProductReviewPage.merging(page.reviews, page.reviews).map(\.id), ["r1", "r2"])
    }

    func testMoreFromPublisherExcludesSelfDuplicatesAndOthers() {
        let all = [product("a", name: "A"), product("b", name: "B"), product("b", name: "B again"),
                   product("c", name: "C", publisher: "other", publisherName: "Other")]
        XCTAssertEqual(
            ProductHubCatalogue.moreFromPublisher(all, excluding: "a", publisherID: "modula").map(\.id),
            ["b"])
    }

    func testPublisherSortAndVersionSearch() {
        let items = ProductHubCatalogue.items(
            products: [product("a", name: "Alpha", publisher: "z", publisherName: "Zeta", version: "2.0.2"),
                       product("b", name: "Beta", publisher: "a", publisherName: "Acme")],
            games: [], installations: [:], libraryIDs: [])
        XCTAssertEqual(ProductHubSections.sorted(items, by: .publisher).map(\.id), ["b", "a"])
        XCTAssertEqual(ProductHubSearch.rank(items, query: "2.0.2").map(\.id), ["a"])
    }

    // Find 773: the Apps catalogue never calls a failure empty.
    func testAppsCatalogueFailureIsNeverEmpty() {
        XCTAssertEqual(
            MiniAppCataloguePresentation.resolve(isLoading: false, hasLoaded: false, loadError: "down", isEmpty: true),
            .failed("down"))
        XCTAssertEqual(
            MiniAppCataloguePresentation.resolve(isLoading: false, hasLoaded: true, loadError: "down", isEmpty: true),
            .failed("down"))
    }

    func testAppsCatalogueEmptyOnlyAfterARealAnswer() {
        XCTAssertEqual(
            MiniAppCataloguePresentation.resolve(isLoading: false, hasLoaded: true, loadError: nil, isEmpty: true),
            .empty)
        XCTAssertEqual(
            MiniAppCataloguePresentation.resolve(isLoading: false, hasLoaded: false, loadError: nil, isEmpty: true),
            .loading)
        XCTAssertEqual(
            MiniAppCataloguePresentation.resolve(isLoading: true, hasLoaded: true, loadError: nil, isEmpty: true),
            .loading)
    }

    func testAppsCatalogueContentSurvivesAFailedRefresh() {
        XCTAssertEqual(
            MiniAppCataloguePresentation.resolve(isLoading: false, hasLoaded: true, loadError: "down", isEmpty: false),
            .content)
        XCTAssertEqual(
            MiniAppCataloguePresentation.resolve(isLoading: true, hasLoaded: false, loadError: nil, isEmpty: false),
            .content)
    }

    // MARK: Audit B1 -- geometry the Hub publishes is whole points

    func testMeasuredScrollFrameRoundsToWholePoints() {
        let frame = ProductHubScrollFrame(
            location: "discover.all", sectionID: "s", itemID: "i",
            frame: CGRect(x: 0, y: 100.25, width: 350, height: 120.5))
        XCTAssertEqual(frame.minY, 100)
        XCTAssertEqual(frame.maxY, 221)
    }

    func testMeasuredScrollFrameIsStableAcrossSubPointJitter() {
        let a = ProductHubScrollFrame(
            location: "discover.all", sectionID: "s", itemID: "i",
            frame: CGRect(x: 0, y: 100.2, width: 350, height: 120.4))
        let b = ProductHubScrollFrame(
            location: "discover.all", sectionID: "s", itemID: "i",
            frame: CGRect(x: 0, y: 100.3, width: 350, height: 120.3))
        XCTAssertEqual(a, b, "sub-point jitter must not read as a new frame")
    }

    func testNotchWindowSpanRoundsAndIsIdempotent() {
        let span = ProductHubDistricts.notchWindowSpan(minY: 300.4, maxY: 520.6)
        XCTAssertEqual(span.minY, 300)
        XCTAssertEqual(span.maxY, 521)
        let again = ProductHubDistricts.notchWindowSpan(minY: span.minY, maxY: span.maxY)
        XCTAssertEqual(again.minY, span.minY)
        XCTAssertEqual(again.maxY, span.maxY)
    }

}
