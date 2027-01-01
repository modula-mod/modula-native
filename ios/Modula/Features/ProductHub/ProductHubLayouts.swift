import AVFoundation
import Observation
import SwiftUI
import UIKit

// MARK: - Product Hub core (overhaul 2026-12-11)
//
// One Hub, one layout, one truth model. This file used to hold four whole
// layouts (Story / List / Your space / Store) re-skinning the same few
// products, a "FEATURED" carousel that was simply the first row, and a
// "Recommended for you" rail that was literally `discover + installed`.
// All of that is gone. What remains is the model the single Hub renders:
//
//   * registry products and Gubic games as ONE deduped item list, so search,
//     kind shelves and counts read the same loaded list (a missing
//     source is said out loud, never passed off as complete);
//   * sections that earn their place — at today's catalogue size the Hub is
//     one honest list with each product exactly once, and kind shelves only
//     appear when there is enough to shelve;
//   * honesty thresholds in one place (verified seal, ratings, charts);
//   * a session that keeps place, kind, query and sort while you go into a
//     product and come back, so the Hub is one continuous place rather than
//     a stack of unrelated screens.
//
// The lifecycle engine (`ProductHubStore`), package plans, permission review
// and version switching are untouched. Gubic's own detail, Library and
// module settings are owned by their files; this file only reads Gubic data.

/// Where in the Hub you are. Changing place changes a layer of one surface;
/// it never pushes a different screen.
enum ProductHubPlace: String, CaseIterable, Identifiable {
    case discover, yours, updates
    var id: String { rawValue }
    var title: String {
        switch self {
        case .discover: "Discover"
        case .yours: "Yours"
        case .updates: "Updates"
        }
    }
}

/// Nameable sorts only. There is no ranking signal on the server, so there
/// is no "best" or "trending" order to offer.
enum ProductHubSort: String, CaseIterable, Identifiable {
    case name, yoursFirst, publisher
    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: "Name"
        case .yoursFirst: "Yours first"
        case .publisher: "Publisher"
        }
    }
}

/// Once-only consumption of the shared session's explicit
/// unfiltered-Discover landing, for one mounted Hub view
/// (review 6319466392). The landing signal must be session-stable:
/// a view's session follows its route (shared for featured, private
/// otherwise), and each session counts landings separately, so
/// observing the current session's counter made a plain route change
/// under a mounted tab look like a new landing request — scrolling
/// featured to the top on an ordinary return, and closing a search
/// field the incoming search route had just presented. Instead the
/// view observes the shared request directly and asks this tracker:
/// a request is acted on only while featured, only if it is not the
/// one already handled, and a request made while another route was
/// showing stays pending until featured arrives. The baseline is
/// the request at mount, so a landing from before this view existed
/// (its filters already cleared, its anchor already dropped) is
/// never replayed over a place the person has since chosen.
struct ProductHubDiscoverLandingTracker {
    private(set) var lastHandledRequest: Int

    init(request: Int) { lastHandledRequest = request }

    /// True exactly once per new request, and only for featured.
    mutating func consume(request: Int, route: ProductHubRoute) -> Bool {
        guard route == .featured, request != lastHandledRequest else { return false }
        lastHandledRequest = request
        return true
    }
}

/// The Hub's memory for the session, scoped to one identity: place, kind,
/// query and sort persist across detail, install and back. Clearing them is
/// an explicit act, never a side effect of navigation. Each district also
/// keeps its own scroll anchor (POLISH-SELECTION P1), by item id, so
/// returning to a shelf lands where you left it; under a pushed detail the
/// Hub view stays mounted, so back needs no anchor at all.
@MainActor @Observable
final class ProductHubSession {
    static let shared = ProductHubSession()

    var place = ProductHubPlace.discover
    /// Normalised kind, nil for everything.
    var kind: String?
    var query = ""
    var sort = ProductHubSort.name
    /// The Coming soon collection route: only records that cannot be had
    /// yet. A Discover-only layer (review 6307658573 B): it is never
    /// effective in Yours or Updates, and a manual place change clears
    /// it, so it cannot scope another place to not-available records or
    /// resurrect when you come back.
    var waitingOnly = false
    var isWaiting: Bool { waitingOnly && place == .discover }
    /// Whitespace is no query anywhere in the Hub: the catalogue, the
    /// empty state and the doors must all agree, or an empty state can
    /// point at a Handles door the spaces hid.
    var queryIsBlank: Bool { query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// Bumped by an explicit unfiltered-Discover landing (What's New),
    /// so a Hub already mounted and scrolled down returns to the top
    /// instead of merely changing filters underneath the person.
    var discoverLandingRequest = 0

    /// Per-district scroll anchors, by item id (P1). Not rendered, so
    /// observation-ignored: writing one on scroll settle never recomputes
    /// the catalogue. Session only — a relaunch starts at the top, and an
    /// identity change resets them with everything else.
    @ObservationIgnored var scrollAnchors: [String: ProductHubScrollAnchor] = [:]

    /// The scroll location these anchors are keyed by: the district id
    /// (`ProductHubDistrict.id`), with the Coming soon layer named so it
    /// can never borrow Discover's place.
    var scrollLocation: String {
        "\(place.rawValue).\(kind ?? "all")\(isWaiting ? ".waiting" : "")"
    }

    /// One settled scroll, recorded: the top is a real answer (it clears
    /// the anchor), an item replaces it.
    func recordScroll(_ capture: ProductHubScrollAnchors.Capture, for location: String) {
        switch capture {
        case .top: scrollAnchors[location] = nil
        case .item(let anchor): scrollAnchors[location] = anchor
        }
    }

    /// The one manual place change (segment, swipe, empty-state button).
    /// While the District Spine is the control, places are districts and
    /// only Discover has kind districts — so a neighbouring swipe (or
    /// Browse) must clear the kind, or it lands on (Yours, Modules),
    /// which is no district and the spine would vanish under the
    /// gesture (review 6307956112 #2). With segment + rail showing,
    /// the kind filter persists across places, as the rail displays it.
    func select(_ newPlace: ProductHubPlace, spinePresent: Bool = false) {
        if newPlace != place {
            waitingOnly = false
            if spinePresent { kind = nil }
        }
        place = newPlace
    }
    private var accountID: String?
    private var adopted = false

    /// Identity scope: a different account starts with a clean Hub. Nothing
    /// of the previous identity's filters or place lingers.
    /// Returns true when the identity actually changed (and the session was
    /// reset), so the caller can re-apply its route on the clean session.
    @discardableResult
    func adopt(accountID: String?) -> Bool {
        guard adopted else {
            adopted = true
            self.accountID = accountID
            return false
        }
        guard accountID != self.accountID else { return false }
        self.accountID = accountID
        reset()
        return true
    }

    /// One specific route, every layer defined. A route never inherits a
    /// kind, query, sort or waiting filter from wherever the Hub was before,
    /// so Coming soon followed by Installed cannot show an empty Yours.
    /// Returns true when the route wants the search field presented. The
    /// tab's own route (featured) and routes other surfaces own leave the
    /// session as it is.
    @discardableResult
    func apply(_ route: ProductHubRoute) -> Bool {
        func land(_ place: ProductHubPlace, kind: String? = nil, query: String = "", waitingOnly: Bool = false) {
            self.place = place
            self.kind = kind
            self.query = query
            self.sort = .name
            self.waitingOnly = waitingOnly
        }
        switch route {
        case .collection(.installed): land(.yours)
        case .collection(.updates): land(.updates)
        case .collection(.comingSoon): land(.discover, waitingOnly: true)
        case .collection(.modules): land(.discover, kind: "module")
        case .collection(.tools): land(.discover, kind: "tool")
        case .collection(.functions): land(.discover, kind: "function")
        case .collection(.plugins): land(.discover, kind: "plugin")
        case .collection(.connections): land(.discover, kind: "connector")
        case .collection(.widgets): land(.discover, kind: "widget")
        case .category(let id): land(.discover, kind: ProductHubKinds.normalize(id))
        case .search(let text):
            land(.discover, query: text ?? "")
            return true
        case .collection(.featured), .collection(.developer), .gubic, .publisher, .module:
            break
        }
        return false
    }

    /// The explicit "take me to Discover with no filters" act (What's
    /// New's Handles row). The featured route alone deliberately keeps
    /// wherever the tab was left, so a row promising unfiltered
    /// Discover must say so here first: every layer cleared, that
    /// district's scroll anchor dropped, and the view told to return
    /// to the top. Other districts keep their anchors.
    func landUnfilteredDiscover() {
        place = .discover
        kind = nil
        query = ""
        sort = .name
        waitingOnly = false
        scrollAnchors[scrollLocation] = nil
        discoverLandingRequest += 1
    }

    func reset() {
        place = .discover
        kind = nil
        query = ""
        sort = .name
        waitingOnly = false
        scrollAnchors = [:]
    }

    var hasFilters: Bool {
        isWaiting || kind != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sort != .name
    }

    func clearFilters() {
        kind = nil
        query = ""
        sort = .name
        waitingOnly = false
    }
}

// MARK: Kinds — one vocabulary

/// User-facing kind language. The registry has fourteen kind words and the
/// old Hub capitalised them raw ("3 modules" under a Games tile). Kinds a
/// person can choose get a name, a plural and an honest empty sentence;
/// internal kinds (function, service, engine…) only appear if the server
/// actually sends a product of that kind.
enum ProductHubKinds {
    /// Consumer kinds in stable rail order. New arrivals do not reshuffle
    /// learned positions; kinds present in data but not listed here are
    /// appended after, in name order.
    static let consumer = ["module", "game", "panel", "tool", "plugin", "extension", "widget", "connector", "theme", "addon"]

    static func normalize(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "games": "game"
        case "modules": "module"
        case "panels", "composerpanel": "panel"
        case "tools", "utility", "utilities", "power-up", "powerup": "tool"
        case "plugins": "plugin"
        case "extensions", "browserextension", "browser-extension": "extension"
        case "widgets": "widget"
        case "connectors", "connection", "connections", "integration": "connector"
        case "themes": "theme"
        case "addons", "add-on": "addon"
        case let other: other
        }
    }

    static func singular(_ kind: String) -> String {
        switch kind {
        case "module": "Module"
        case "game": "Game"
        case "panel": "Panel"
        case "tool": "Power-Up"
        case "plugin": "Plugin"
        case "extension": "Browser extension"
        case "widget": "Widget"
        case "connector": "Connector"
        case "theme": "Theme"
        case "addon": "Add-on"
        default: kind.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    static func plural(_ kind: String) -> String {
        switch kind {
        case "module": "Modules"
        case "game": "Games"
        case "panel": "Panels"
        case "tool": "Power-Ups"
        case "plugin": "Plugins"
        case "extension": "Browser extensions"
        case "widget": "Widgets"
        case "connector": "Connectors"
        case "theme": "Themes"
        case "addon": "Add-ons"
        default: singular(kind) + "s"
        }
    }

    static func symbol(_ kind: String) -> String {
        switch kind {
        case "game": "gamecontroller"
        case "panel": "rectangle.bottomhalf.inset.filled"
        case "tool": "wand.and.stars"
        case "plugin": "puzzlepiece.extension"
        case "extension": "safari"
        case "widget": "square.dashed"
        case "connector": "link"
        case "theme": "paintpalette"
        case "addon": "plus.square.on.square"
        case "function": "function"
        default: "square.grid.2x2"
        }
    }

    /// One true sentence for an empty kind. Never "coming soon" theatre,
    /// never ghost tiles — what is not here, said plainly.
    static func emptyMessage(_ kind: String) -> String {
        switch kind {
        case "game": "No games are published yet. The first ones will live here, inside the Hub."
        case "panel": "No panels are published yet."
        case "tool": "No Power-Ups are published yet."
        case "plugin": "No plugins are available yet."
        case "extension": "No browser extensions are published yet."
        case "widget": "No widgets are published yet."
        case "connector": "No connectors are published yet."
        case "theme": "No themes are published yet."
        case "addon": "No add-ons are available yet."
        case "module": "No modules are published yet."
        default: "Nothing of this kind is published yet."
        }
    }

    /// Rail order for the kinds on offer: every consumer kind (an empty kind
    /// says so honestly rather than vanishing), then any extra kind the
    /// server actually sent.
    static func rail(present: Set<String>) -> [String] {
        consumer + present.subtracting(consumer).sorted()
    }
}

// MARK: Honesty thresholds

/// The rules that keep store theatre out, stated once and tested. A chart
/// of one is not a chart; one rating is not a 5.0; a seal is not decoration.
enum ProductHubHonesty {
    /// Ratings render only from this many real ratings.
    static let ratingMinimum = 10
    /// A chart rank renders only in a category at least this large, with
    /// the category size known.
    static let chartMinimum = 20

    static func showsRating(count: Int, average: Double?) -> Bool {
        count >= ratingMinimum && average != nil
    }

    static func showsChart(rank: Int?, total: Int?) -> Bool {
        guard let rank, let total else { return false }
        return total >= chartMinimum && rank >= 1 && rank <= total
    }

    /// The verified seal, only for a trust level the server actually
    /// verified. A publisher whose name merely contains "Modula" earns
    /// nothing.
    static func isVerified(trust: String?) -> Bool {
        trust == "firstParty" || trust == "verifiedPublisher"
    }

    static func trustTitle(_ trust: String) -> String {
        switch trust {
        case "firstParty": "Made by modula"
        case "verifiedPublisher": "Verified publisher"
        case "reviewedCommunity": "Reviewed community publisher"
        default: "Publisher not verified"
        }
    }
}

// MARK: One item model

/// One thing in the Hub, whatever silo served it. A game that exists in
/// both the registry and Gubic is ONE item (registry identity and install
/// state, enriched with Gubic facts), never two products.
struct ProductHubItem: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// In the catalogue, not yours.
        case available
        /// Installed for this identity, or in your Gubic library.
        case yours
        /// Yours, and a newer version is offered — an offer, never a nag.
        case updateOffered
        /// A real record that cannot be had yet, with the plain reason.
        case notAvailable(String)
        /// A caller said installed but no installation row verifies it.
        /// Never dressed as enabled, available or yours.
        case unknown

        var isYours: Bool { self == .yours || self == .updateOffered }
        var isBrowsable: Bool { if case .notAvailable = self { false } else { true } }
    }

    let id: String
    let kind: String
    let name: String
    let summary: String
    let publisher: String
    let publisherVerified: Bool
    let state: State
    /// Your installed version, never the latest dressed as yours.
    let yourVersion: String?
    let latestVersion: String?
    /// Registry identity when there is one (detail, install, versions).
    let product: CatalogueProduct?
    /// Gubic facts when this is a game Gubic knows.
    let game: GubicGame?

    /// Everything search may match beyond name/publisher/kind.
    var searchText: String {
        [summary, game?.genre ?? "", (game?.categories ?? []).joined(separator: " "),
         ProductHubKinds.singular(kind), ProductHubKinds.plural(kind),
         latestVersion ?? "", yourVersion ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The quiet state line on a cell. Words, never colour alone.
    var stateLine: String? {
        switch state {
        case .available: nil
        case .yours: yourVersion.map { "Yours · version \($0)" } ?? (game != nil ? "In your library" : "Yours")
        case .updateOffered:
            if let latestVersion { "Version \(latestVersion) is available" } else { "An update is available" }
        case .notAvailable(let reason): reason
        case .unknown: "Installation state couldn’t be verified"
        }
    }
}

struct ProductHubPurpose: Equatable, Identifiable, Sendable {
    var id: String { kind }
    let kind: String
    let title: String
    let count: Int
    var symbol: String { ProductHubKinds.symbol(kind) }
}

enum ProductHubCatalogue {
    /// What the Hub may present as a product: installable now, or already
    /// installed. Placeholder rows stay reachable only where the label says
    /// what they are.
    static func browsable(_ products: [CatalogueProduct], installed: Set<String>) -> [CatalogueProduct] {
        products.filter { $0.downloadable || installed.contains($0.id) }
    }

    static func installedProducts(_ products: [CatalogueProduct], installed: Set<String>) -> [CatalogueProduct] {
        products.filter { installed.contains($0.id) }
    }

    static func discoverable(_ products: [CatalogueProduct], installed: Set<String>) -> [CatalogueProduct] {
        products.filter { $0.downloadable && !installed.contains($0.id) }
    }

    /// The one update definition, shared by the Hub, the detail page and
    /// the Modules Dock: both versions published, the registry version
    /// newer, and that release actually downloadable. A newer release
    /// that was revoked, quarantined or never verified is not an update
    /// offer; the installed version simply stays yours.
    static func hasUpdate(_ product: CatalogueProduct, installations: [String: ModuleInstallation]) -> Bool {
        guard product.downloadable,
              let current = installations[product.id]?.version, let latest = product.latestVersion else { return false }
        return ModuleVersion.isOlder(current, than: latest)
    }

    static func updates(products: [CatalogueProduct], installations: [String: ModuleInstallation]) -> [CatalogueProduct] {
        products.filter { hasUpdate($0, installations: installations) }
    }

    static func purposes(in products: [CatalogueProduct]) -> [ProductHubPurpose] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for product in products {
            let kind = ProductHubKinds.normalize(product.productKind)
            guard !kind.isEmpty else { continue }
            if counts[kind] == nil { order.append(kind) }
            counts[kind, default: 0] += 1
        }
        return order.map { ProductHubPurpose(kind: $0, title: ProductHubKinds.plural($0), count: counts[$0] ?? 0) }
    }

    static func matching(_ products: [CatalogueProduct], query: String, kind: String?) -> [CatalogueProduct] {
        products.filter { product in
            let matchesKind = kind == nil || ProductHubKinds.normalize(product.productKind) == kind
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard matchesKind else { return false }
            guard !trimmed.isEmpty else { return true }
            return product.name.localizedCaseInsensitiveContains(trimmed)
                || product.description.localizedCaseInsensitiveContains(trimmed)
                || product.publisherName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// The publisher's other real records, each once, name order. This is
    /// provenance, not a recommendation: no similarity is claimed, and a
    /// not-available record keeps the labelled state its card derives.
    static func moreFromPublisher(_ products: [CatalogueProduct], excluding id: String,
                                  publisherID: String) -> [CatalogueProduct] {
        var seen = Set<String>()
        return products
            .filter { $0.publisherId == publisherID && $0.id != id && seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func comingSoon(_ products: [CatalogueProduct]) -> [CatalogueProduct] {
        products.filter { !$0.installable }
    }

    // MARK: The unified list

    /// Registry + Gubic, deduped by id, with account state resolved once.
    /// Dedupe by id is the server contract, not an assumption: Gubic's
    /// catalogue is built from registry releases and emits
    /// `gameId: resolveCanonicalModuleId(item.moduleId)`
    /// (gubic-service.ts), and library game ids are canonicalised the same
    /// way, so a game and its registry product share one canonical id.
    /// State resolves BOTH sources: a registry game in the Gubic library
    /// is yours even with no module installation row, and a game Gubic
    /// says is unavailable is never offered as available on the registry
    /// copy's word alone.
    static func items(
        products: [CatalogueProduct],
        games: [GubicGame],
        installations: [String: ModuleInstallation],
        libraryIDs: Set<String>
    ) -> [ProductHubItem] {
        let gamesByID = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var out: [ProductHubItem] = []
        for product in products where seen.insert(product.id).inserted {
            let game = gamesByID[product.id]
            let installation = installations[product.id]
            let installed = installation?.isPresent == true
            let inLibrary = libraryIDs.contains(product.id)
            let state: ProductHubItem.State
            if installed {
                state = hasUpdate(product, installations: installations) ? .updateOffered : .yours
            } else if inLibrary {
                // Yours through Gubic. No installation row means no verified
                // version, so no update is claimed either.
                state = .yours
            } else if let game, game.availability != "available" {
                state = .notAvailable(gameUnavailableReason(game.availability))
            } else if product.downloadable {
                state = .available
            } else {
                state = .notAvailable(unavailableReason(product))
            }
            out.append(ProductHubItem(
                id: product.id,
                kind: ProductHubKinds.normalize(product.productKind),
                name: product.name,
                summary: product.displayDescription,
                publisher: product.publisherName,
                publisherVerified: ProductHubHonesty.isVerified(trust: product.trustLevel) || game?.publisherVerified == true,
                state: state,
                yourVersion: installed ? installation?.version : nil,
                latestVersion: product.latestVersion,
                product: product,
                game: game
            ))
        }
        for game in games where seen.insert(game.id).inserted {
            let state: ProductHubItem.State
            if libraryIDs.contains(game.id) {
                state = .yours
            } else if game.availability == "available" {
                state = .available
            } else {
                state = .notAvailable(gameUnavailableReason(game.availability))
            }
            out.append(ProductHubItem(
                id: game.id,
                kind: "game",
                name: game.title,
                summary: game.summary,
                publisher: game.publisher,
                publisherVerified: game.publisherVerified,
                state: state,
                yourVersion: nil,
                latestVersion: game.version.isEmpty ? nil : game.version,
                product: nil,
                game: game
            ))
        }
        return out
    }

    /// A card outside the Hub. When the caller says installed but the store
    /// has no installation row, the state is explicitly unknown — an
    /// enabled installation is never fabricated to make the card render.
    static func cardItem(_ product: CatalogueProduct, installed: Bool, installation: ModuleInstallation?) -> ProductHubItem? {
        guard let item = items(products: [product], games: [],
                               installations: installation.map { [product.id: $0] } ?? [:],
                               libraryIDs: []).first else { return nil }
        guard installed, installation?.isPresent != true else { return item }
        return ProductHubItem(id: item.id, kind: item.kind, name: item.name, summary: item.summary,
                              publisher: item.publisher, publisherVerified: item.publisherVerified,
                              state: .unknown, yourVersion: nil, latestVersion: item.latestVersion,
                              product: item.product, game: item.game)
    }

    /// Plain words for the server's installability, never its reason codes.
    static func unavailableReason(_ product: CatalogueProduct) -> String {
        if product.latestRevoked { return "Revoked" }
        if product.latestQuarantined { return "Temporarily unavailable" }
        if product.trustSummary?.verified == false { return "Release verification required" }
        return switch product.installability?.status.lowercased() {
        case "coming_soon", "coming-soon", "comingsoon": "Coming soon"
        case "quarantined": "Temporarily unavailable"
        case "revoked": "Revoked"
        case "incompatible": "Not compatible with this version of modula"
        default:
            product.status.lowercased() == "planned" ? "Coming soon" : "Not available yet"
        }
    }

    static func gameUnavailableReason(_ availability: String) -> String {
        switch availability {
        case "coming-soon": "Coming soon"
        case "region-restricted": "Not available in your region"
        default: "Not available yet"
        }
    }
}

// MARK: The complete catalogue (server #442 cursors)

/// The registry list, followed to the end. The old client read one
/// unparameterised page, so everything past the server's default 50 was
/// silently missing from shelves, search, counts and publisher pages.
/// Server #442 made the cursor real (keyset over canonical id); older
/// servers returned the limit itself as a fake numeric cursor and ignored
/// it, so a numeric, repeated or empty cursor is never followed — the
/// list is then exactly what that server sent, and truncation is said
/// only when a full page suggests there really is more.
enum ProductHubCataloguePaging {
    static let pageSize = 100
    /// A hard stop (2,000 products) so a misbehaving server cannot keep
    /// the Hub loading for ever; hitting it is reported as truncation.
    static let maxPages = 20

    struct Page: Equatable, Sendable {
        let products: [CatalogueProduct]
        let nextCursor: String?
    }

    struct Result: Equatable, Sendable {
        let products: [CatalogueProduct]
        let truncated: Bool
    }

    /// Strict about the items (a malformed product fails the load, as the
    /// single-page decode always did), lenient about the cursor (absent
    /// on older servers simply means one page).
    static func page(from value: JSONValue) -> Page? {
        guard let items = value["items"], items.array != nil,
              let data = try? JSONEncoder().encode(items),
              let products = try? JSONDecoder().decode([CatalogueProduct].self, from: data)
        else { return nil }
        let cursor = value["nextCursor"]?.string
        return Page(products: products, nextCursor: (cursor?.isEmpty ?? true) ? nil : cursor)
    }

    /// The cursor worth following, or nil. Numeric is the pre-#442 fake;
    /// a repeat or a page that added nothing would loop; the cap is ours.
    static func follow(_ cursor: String?, seen: Set<String>, added: Int, pages: Int) -> String? {
        guard let cursor, !cursor.isEmpty, added > 0, pages < maxPages,
              !seen.contains(cursor),
              !cursor.allSatisfy({ $0.isNumber }) else { return nil }
        return cursor
    }

    /// More may exist only when the server offered a cursor we could not
    /// use and the page was full (or our own cap stopped us). A small
    /// catalogue with an old server's fake cursor is complete, not
    /// truncated.
    static func isTruncated(cursor: String?, lastPageCount: Int, pages: Int) -> Bool {
        cursor != nil && (lastPageCount >= pageSize || pages >= maxPages)
    }
}

extension GreenfieldClient {
    /// Every registry product, page by page, deduped by id in server
    /// order. Panels and browser extensions arrive through this same
    /// list once the server publishes them (#442 completed the kind set);
    /// no kind is requested or invented here.
    func completeCatalogue() async throws -> ProductHubCataloguePaging.Result {
        var products: [CatalogueProduct] = []
        var ids = Set<String>()
        var seenCursors = Set<String>()
        var cursor: String?
        var pages = 0
        var truncated = false
        while true {
            var path = "/v1/registry/products?limit=\(ProductHubCataloguePaging.pageSize)"
            if let cursor {
                let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
                guard let encoded = cursor.addingPercentEncoding(withAllowedCharacters: safe) else { break }
                path += "&cursor=\(encoded)"
                seenCursors.insert(cursor)
            }
            let value = try await publicJSON("GET", path: path)
            guard let page = ProductHubCataloguePaging.page(from: value) else {
                throw APIError.invalidResponse
            }
            pages += 1
            var added = 0
            for product in page.products where ids.insert(product.id).inserted {
                products.append(product)
                added += 1
            }
            guard let next = ProductHubCataloguePaging.follow(
                page.nextCursor, seen: seenCursors, added: added, pages: pages) else {
                truncated = ProductHubCataloguePaging.isTruncated(
                    cursor: page.nextCursor, lastPageCount: page.products.count, pages: pages)
                break
            }
            cursor = next
        }
        return ProductHubCataloguePaging.Result(products: products, truncated: truncated)
    }
}

// MARK: Sections that earn their place

struct ProductHubSection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    var subtitle: String?
    let items: [ProductHubItem]
    /// Continue rows launch the product; every other row opens its detail
    /// in place. A row that says Resume must resume.
    var launches = false
}

enum ProductHubSections {
    /// Below this many browsable products, Discover is one list — no hero,
    /// no shelves, no product twice. Small is designed, not padded.
    static let shelfThreshold = 9

    /// The collection counts describe, for one place under the active
    /// query: Discover counts only what can be had (not-available records
    /// are a labelled section, not a number), Yours counts only yours
    /// (Saved bookmarks are shown, never counted as yours), and the
    /// waiting view counts only waiting records. Segment and rail both
    /// derive from this, so they cannot disagree.
    static func counted(_ items: [ProductHubItem], place: ProductHubPlace, query: String, waitingOnly: Bool) -> [ProductHubItem] {
        let scoped: [ProductHubItem]
        if waitingOnly, place == .discover {
            scoped = items.filter { !$0.state.isBrowsable }
        } else {
            switch place {
            case .discover: scoped = items.filter { $0.state.isBrowsable }
            case .yours: scoped = items.filter { $0.state.isYours }
            case .updates: scoped = items.filter { $0.state == .updateOffered }
            }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? scoped : ProductHubSearch.rank(scoped, query: trimmed)
    }

    static func make(
        items: [ProductHubItem],
        place: ProductHubPlace,
        kind: String?,
        query: String,
        sort: ProductHubSort,
        recents: [String],
        saved: [String]
    ) -> [ProductHubSection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let scoped = items.filter { kind == nil || $0.kind == kind }
        let ordered = trimmed.isEmpty ? sorted(scoped, by: sort) : ProductHubSearch.rank(scoped, query: trimmed)

        switch place {
        case .updates:
            let offered = ordered.filter { $0.state == .updateOffered }
            return offered.isEmpty ? [] : [ProductHubSection(
                id: "updates", title: "Updates offered",
                subtitle: "Your version stays yours. Update when you want, or stay.",
                items: offered)]
        case .yours:
            return yours(ordered, kind: kind, searching: !trimmed.isEmpty, recents: recents, saved: saved)
        case .discover:
            return discover(ordered, kind: kind, searching: !trimmed.isEmpty)
        }
    }

    private static func discover(_ ordered: [ProductHubItem], kind: String?, searching: Bool) -> [ProductHubSection] {
        let browsable = ordered.filter { $0.state.isBrowsable }
        let waiting = ordered.filter { !$0.state.isBrowsable }
        var sections: [ProductHubSection] = []
        if searching {
            if !browsable.isEmpty {
                sections.append(ProductHubSection(id: "results", title: "Results", items: browsable))
            }
        } else if let kind {
            if !browsable.isEmpty {
                sections.append(ProductHubSection(id: "kind.\(kind)", title: ProductHubKinds.plural(kind), items: browsable))
            }
        } else if browsable.count < shelfThreshold {
            if !browsable.isEmpty {
                sections.append(ProductHubSection(id: "hub", title: "In the Hub", items: browsable))
            }
        } else {
            // Enough to shelve: one shelf per kind that has something real,
            // in stable rail order, each product exactly once.
            let present = Set(browsable.map(\.kind))
            for shelfKind in ProductHubKinds.rail(present: present) {
                let shelf = browsable.filter { $0.kind == shelfKind }
                guard !shelf.isEmpty else { continue }
                sections.append(ProductHubSection(id: "kind.\(shelfKind)", title: ProductHubKinds.plural(shelfKind), items: shelf))
            }
        }
        if !waiting.isEmpty {
            sections.append(ProductHubSection(
                id: "waiting", title: "Not available yet",
                subtitle: "These products don’t have an installable release for your account yet.",
                items: waiting))
        }
        return sections
    }

    private static func yours(_ ordered: [ProductHubItem], kind: String?, searching: Bool, recents: [String], saved: [String]) -> [ProductHubSection] {
        let mine = ordered.filter { $0.state.isYours }
        var sections: [ProductHubSection] = []
        var rest = mine
        if !searching, kind == nil {
            // Continue is functional, not a second showing: recent products
            // move up here and leave the list below.
            let recent = recents.compactMap { id in mine.first { $0.id == id && $0.product != nil } }
            if !recent.isEmpty {
                sections.append(ProductHubSection(id: "continue", title: "Continue", items: recent, launches: true))
                let recentIDs = Set(recent.map(\.id))
                rest = mine.filter { !recentIDs.contains($0.id) }
            }
            // Dynamic shelves (find 54), from state the Hub really holds
            // and nothing else: an offered update is a verified version
            // comparison, a kind is the catalogue's own. No "unplayed",
            // "multiplayer" or "recently updated" shelf — play counts,
            // player counts and release dates do not reach this list, and
            // absence from this iPhone's recents does not mean never
            // opened. Continue wins over Updates: a product you just used
            // resumes where you left it, on the version you kept. Empty
            // shelves are omitted and every product appears exactly once.
            let offered = rest.filter { $0.state == .updateOffered }
            if !offered.isEmpty {
                sections.append(ProductHubSection(
                    id: "yours.updates", title: "Updates offered",
                    subtitle: "Your version stays yours. Update when you want, or stay.",
                    items: offered))
                let offeredIDs = Set(offered.map(\.id))
                rest = rest.filter { !offeredIDs.contains($0.id) }
            }
            // A large library shelves by kind, like Discover; a small one
            // stays one honest list rather than shelves of one.
            let present = Set(rest.map(\.kind))
            if rest.count >= shelfThreshold, present.count > 1 {
                for shelfKind in ProductHubKinds.rail(present: present) {
                    let shelf = rest.filter { $0.kind == shelfKind }
                    guard !shelf.isEmpty else { continue }
                    sections.append(ProductHubSection(
                        id: "yours.kind.\(shelfKind)",
                        title: ProductHubKinds.plural(shelfKind), items: shelf))
                }
                rest = []
            }
        }
        if !rest.isEmpty {
            sections.append(ProductHubSection(id: "yours", title: sections.isEmpty ? "Yours" : "Everything else of yours", items: rest))
        }
        if !searching {
            let bookmarked = saved.compactMap { id in ordered.first { $0.id == id && !$0.state.isYours } }
            if !bookmarked.isEmpty {
                sections.append(ProductHubSection(id: "saved", title: "Saved", items: bookmarked))
            }
        }
        return sections
    }

    static func sorted(_ items: [ProductHubItem], by sort: ProductHubSort) -> [ProductHubItem] {
        items.sorted { lhs, rhs in
            if sort == .yoursFirst, lhs.state.isYours != rhs.state.isYours { return lhs.state.isYours }
            if sort == .publisher {
                let byPublisher = lhs.publisher.localizedStandardCompare(rhs.publisher)
                if byPublisher != .orderedSame { return byPublisher == .orderedAscending }
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

// MARK: Per-district scroll anchors (POLISH-SELECTION P1)

/// Where a district was left: an item id and the section it sat in, never
/// an offset — offsets lie when counts, type size or the spine inset
/// change, and an id either still exists or honestly does not.
struct ProductHubScrollAnchor: Equatable, Sendable {
    let sectionID: String
    let itemID: String
}

/// One rendered card's frame in the Hub scroll view's own coordinate
/// space, tagged with the location it was rendered for so a crossfading
/// outgoing shelf can never be recorded as the incoming one's place.
struct ProductHubScrollFrame: Equatable, Sendable {
    let location: String
    let sectionID: String
    let itemID: String
    let minY: CGFloat
    let maxY: CGFloat
}

extension ProductHubScrollFrame {
    /// A measured card frame, in whole points (audit B1). The probe
    /// under every card reports through the preference system, and a
    /// frame that jitters by a fraction of a point between layout
    /// passes is a new preference value on every pass: the graph
    /// never settles and the Hub burns the main thread re-reporting
    /// frames nobody moved (sampled at 100% CPU in the view graph,
    /// Product Hub frozen for minutes). Whole points are all the
    /// anchor capture reads -- it already allows a point of slack --
    /// so the value is rounded where it is measured.
    init(location: String, sectionID: String, itemID: String, frame: CGRect) {
        self.location = location
        self.sectionID = sectionID
        self.itemID = itemID
        self.minY = frame.minY.rounded()
        self.maxY = frame.maxY.rounded()
    }
}

struct ProductHubScrollFrameKey: PreferenceKey {
    static let defaultValue: [ProductHubScrollFrame] = []
    static func reduce(value: inout [ProductHubScrollFrame],
                       nextValue: () -> [ProductHubScrollFrame]) {
        value += nextValue()
    }
}

/// The scroll view's own geometry, from `onScrollGeometryChange`: the
/// true offset (0 at the top, the repo's `contentOffset + insets`
/// reading, because a content sentinel lies under a large title) and
/// the top inset, which is where the visible shelf actually begins in
/// the named coordinate space the card frames are reported in. Held in
/// a non-observable tracker with the frames — never root state, so a
/// scroll frame invalidates nothing; the session is written on settle.
struct ProductHubScrollGeometry: Equatable, Sendable {
    var offset: CGFloat = 0
    var topInset: CGFloat = 0
}

enum ProductHubScrollAnchors {
    static let coordinateSpace = "productHub.scroll"
    static let topTarget = "product-hub.top"
    static func sectionTarget(_ sectionID: String) -> String { "product-hub.section-target.\(sectionID)" }
    static func itemTarget(_ itemID: String) -> String { "product-hub.item.\(itemID)" }

    /// A settled scroll, read honestly: the top, or the first card still
    /// on screen. Nil when nothing on screen belongs to this location
    /// (mid-transition, an empty shelf), so a stored anchor is never
    /// overwritten by a view that was not really there.
    enum Capture: Equatable, Sendable {
        case top
        case item(ProductHubScrollAnchor)
    }

    static func capture(location: String, geometry: ProductHubScrollGeometry,
                        frames: [ProductHubScrollFrame]) -> Capture? {
        if geometry.offset <= 1 { return .top }
        let mine = frames
            .filter { $0.location == location && $0.maxY > geometry.topInset + 1 }
            .sorted { $0.minY < $1.minY }
        guard let first = mine.first else { return nil }
        return .item(ProductHubScrollAnchor(sectionID: first.sectionID, itemID: first.itemID))
    }

    /// Where a returning district lands. The item wins wherever it now
    /// sits (Continue may have moved it); a gone item lands at the top of
    /// its section; a gone section, or no anchor, is the top of the Hub.
    /// Never a guessed offset.
    enum Landing: Equatable, Sendable {
        case top
        case section(String)
        case item(sectionID: String, itemID: String)
    }

    static func landing(anchor: ProductHubScrollAnchor?,
                        sections: [ProductHubSection]) -> Landing {
        guard let anchor, !sections.isEmpty else { return .top }
        if let section = sections.first(where: { $0.items.contains { $0.id == anchor.itemID } }) {
            return .item(sectionID: section.id, itemID: anchor.itemID)
        }
        if sections.contains(where: { $0.id == anchor.sectionID }) {
            return .section(anchor.sectionID)
        }
        return .top
    }
}

/// The live scroll observation, deliberately not observable: frames
/// and geometry arrive every scroll frame and must invalidate nothing.
/// Only a settled user scroll is written to the session, so a scrub's
/// preview shelves — restored, clamped or crossfading — can never
/// overwrite the place they were left in.
@MainActor
final class ProductHubScrollTracker {
    var frames: [ProductHubScrollFrame] = []
    var geometry = ProductHubScrollGeometry()
    /// The location the user's own finger is scrolling, from the scroll
    /// phase. Programmatic restores never set it.
    var userScrolledLocation: String?
    /// Latest restore wins: a fast scrub coalesces to its last detent,
    /// never a queue of stale landings.
    var restoreToken = 0
}

// MARK: Empty states — filter and failure first

/// What an empty Hub may say (review 6307658573 B). A failed source that
/// affects the view outranks every confident sentence: Modula cannot say
/// nothing is published, nothing matches or nothing is yours when part of
/// the list never arrived. Then the active filter (search, then the
/// Discover-only waiting layer), and only then place, kind and Hub.
enum ProductHubEmptyContent: Equatable {
    case sourceFailed, noMatches, nothingWaiting, updates, yours, kind(String), hub

    /// Whether a failed source affects this exact view. The catalogue
    /// carries every kind, so it always does. Games and the library only
    /// touch All/Games, and never Updates, which no game can enter.
    static func sourceFailed(catalogue: Bool, games: Bool, library: Bool,
                             place: ProductHubPlace, kind: String?) -> Bool {
        if catalogue { return true }
        guard kind == nil || kind == "game", place != .updates else { return false }
        return games || library
    }

    static func resolve(place: ProductHubPlace, kind: String?, query: String,
                        waitingOnly: Bool, sourceFailed: Bool) -> ProductHubEmptyContent {
        if sourceFailed { return .sourceFailed }
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .noMatches }
        if waitingOnly, place == .discover { return .nothingWaiting }
        switch place {
        case .updates: return .updates
        case .yours: return .yours
        case .discover: return kind.map(ProductHubEmptyContent.kind) ?? .hub
        }
    }
}

// MARK: Gestures and motion
//
// One feedback vocabulary (POLISH-SELECTION P3), audited against every
// call site in the Hub and its detail. Silence is a word in it, and the
// system always wins: silent switch and VoiceOver for the tick (ambient
// session, `ProductHubSpineTick`), the Settings haptics gate inside
// `HapticEngine`, and the reel's own toggles for spine feedback.
//
//   Event                              Haptic              Sound
//   Detent crossed                     selection           the tick, if on
//   District committed, panel opened   drop (soft), once   none
//   A real selection (kind chip,       selection           none
//     version, Save toggle)
//   Card tap                           the press style's   none
//                                      own, never doubled
//   Install / switch / uninstall       success, once, on   none in the Hub
//     confirmed by the server          confirmation only
//   Failure the user must act on       failure             none
//   Cancel, spine ends, touch-down,    nothing             nothing
//     scroll, dismiss, Clear, Open
//
// The tick is the Hub's only sound. No install or unlock jingle until
// there is a real unlock to celebrate, designed once, Modula-wide.
//

// Conflict map, checked against the shell before adding anything:
//   * Left edge 22pt is the sidebar at a tab root and the system Back
//     gesture when pushed; right edge 28pt is the profile strip. The Hub
//     swipe refuses 44pt at both edges, and those strips sit above the
//     content anyway, so an edge finger is never ours.
//   * Modules (up), Search (down), pull actions and ordinary scrolling
//     are vertical. This pan only begins when horizontal velocity beats
//     vertical by 1.8x, decided once by the recogniser delegate (the
//     ActivityHorizontalPan pattern), so a scroll or a pull that turns
//     sideways late never becomes a place change. Pull actions also need
//     over 36pt of downward travel, which a horizontal pan cannot give.
//   * The kind rail is a horizontal scroll view in the chrome; the swipe
//     is attached only to content sections and the empty state, never to
//     chrome, the rail, the segment or the tab capsule above it. Kinds
//     therefore stay a tap on a visible chip — a second horizontal swipe
//     axis for kinds would fight both the rail and this one.
//   * A recognised pan cancels touches in the card under it, so a swipe
//     ending inside a wide card cannot also tap it. Long-press is the
//     system context menu, which scroll and tap already arbitrate.
//   * Every gesture is an accelerator: the segment changes place, a tap
//     opens a card, and the visible ellipsis menu carries the same
//     actions as the long-press. Search being presented disables swipe.
//
// Performance budget: during a swipe one section moves by a damped
// transform and at most 12% opacity — no layout, blur, shadow or material
// is animated, laziness is preserved (no container forces the list to
// realise), and the offset state lives in the modifier, so a drag frame
// never recomputes the catalogue in the Hub body. Place/kind changes
// crossfade with an 8pt rise; Reduce Motion keeps the swipe's outcome
// with no tracking, no rise and no spring.

enum ProductHubGesture {
    static let edgeExclusion: CGFloat = 44
    static let commitDistance: CGFloat = 64

    static func shouldBegin(startX: CGFloat, windowWidth: CGFloat, velocity: CGSize) -> Bool {
        startX >= edgeExclusion && startX <= windowWidth - edgeExclusion
            && abs(velocity.width) > abs(velocity.height) * 1.8
    }

    /// Left is the next place, right the previous, never wrapping: at
    /// Updates a left swipe resists and stays. A clear flick in the same
    /// direction commits shorter; a flick back against the travel does not.
    static func destination(from place: ProductHubPlace, translationX: CGFloat,
                            velocityX: CGFloat) -> ProductHubPlace? {
        let flick = abs(translationX) >= 28 && abs(velocityX) >= 700
            && (translationX < 0) == (velocityX < 0)
        guard abs(translationX) >= commitDistance || flick else { return nil }
        let places = ProductHubPlace.allCases
        guard let index = places.firstIndex(of: place) else { return nil }
        let next = index + (translationX < 0 ? 1 : -1)
        return places.indices.contains(next) ? places[next] : nil
    }

    static func canMove(from place: ProductHubPlace, translationX: CGFloat) -> Bool {
        translationX < 0 ? place != .updates : place != .discover
    }

    /// Finger-following but bounded, with firmer resistance at an end.
    static func damped(_ translationX: CGFloat, canMove: Bool) -> CGFloat {
        let limit: CGFloat = canMove ? 56 : 20
        return max(-limit, min(limit, translationX * 0.45))
    }
}

/// Direction-locked pan, the ActivityHorizontalPan shape: the delegate
/// decides once, so vertical scroll keeps every vertical finger.
struct ProductHubHorizontalPan: UIGestureRecognizerRepresentable {
    var onChange: (CGFloat) -> Void
    var onEnd: (CGFloat, CGFloat) -> Void
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .changed: onChange(pan.translation(in: pan.view).x)
        case .ended: onEnd(pan.translation(in: pan.view).x, pan.velocity(in: pan.view).x)
        case .cancelled, .failed: onEnd(0, 0)
        default: break
        }
    }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer, let window = pan.view?.window
            else { return false }
            let velocity = pan.velocity(in: pan.view)
            return ProductHubGesture.shouldBegin(
                startX: pan.location(in: window).x, windowWidth: window.bounds.width,
                velocity: CGSize(width: velocity.x, height: velocity.y))
        }
    }
}

struct ProductHubPlaceSwipe: ViewModifier {
    let place: ProductHubPlace
    let enabled: Bool
    var select: (ProductHubPlace) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0

    func body(content: Content) -> some View {
        if enabled {
            content
                .offset(x: reduceMotion ? 0 : offset)
                .opacity(reduceMotion ? 1 : 1 - min(abs(offset) / 56, 1) * 0.12)
                .gesture(ProductHubHorizontalPan(onChange: changed, onEnd: ended))
        } else {
            content
        }
    }

    private func changed(_ dx: CGFloat) {
        guard !reduceMotion else { return }
        offset = ProductHubGesture.damped(dx, canMove: ProductHubGesture.canMove(from: place, translationX: dx))
    }

    private func ended(_ dx: CGFloat, _ velocity: CGFloat) {
        guard let destination = ProductHubGesture.destination(
            from: place, translationX: dx, velocityX: velocity) else {
            withAnimation(reduceMotion ? nil : .snappy) { offset = 0 }
            return
        }
        // A committed place is the vocabulary's one soft drop, the same
        // word the spine uses — selection belongs to detents.
        HapticEngine.shared.play(.drop)
        if reduceMotion {
            offset = 0
            select(destination)
        } else {
            withAnimation(.snappy) {
                select(destination)
                offset = 0
            }
        }
    }
}

// MARK: Kind rail

/// Flat chips on canvas — glass belongs to chrome, and a rail of glass
/// capsules is a sampling pass per kind. Counts come from the same item
/// list the shelves render.
struct ProductHubKindRail: View {
    let kinds: [String]
    let counts: [String: Int]
    let total: Int
    let selected: String?
    var onSelect: (String?) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "All", symbol: "square.grid.2x2", count: total, kind: nil)
                ForEach(kinds, id: \.self) { kind in
                    chip(title: ProductHubKinds.plural(kind), symbol: ProductHubKinds.symbol(kind),
                         count: counts[kind] ?? 0, kind: kind)
                }
            }
            .padding(.vertical, 2)
        }
        // Find 621: the rail scrolls edge to edge instead of clipping
        // chips at the page margins; the first and last chip still rest
        // on the content inset, in either layout direction. The spine
        // and this rail never show together, so nothing slides under
        // the notch.
        .modulaEdgeToEdgeRail()
        .accessibilityIdentifier("product-hub.kinds")
    }

    private func chip(title: String, symbol: String, count: Int, kind: String?) -> some View {
        let isSelected = selected == kind
        return Button {
            // Already selected is not a selection: no haptic, no work.
            guard !isSelected else { return }
            HapticEngine.shared.play(.selection)
            onSelect(kind)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.caption.weight(.semibold))
                Text(title).font(.subheadline.weight(.semibold))
                if count > 0 {
                    // Find 532: only the changed digits move when a
                    // shelf count really changes; still under Reduce Motion.
                    Text("\(count)").font(.caption.weight(.bold).monospacedDigit()).opacity(0.7)
                        .contentTransition(.numericText(value: Double(count)))
                        .animation(reduceMotion ? nil : .snappy, value: count)
                }
            }
            .foregroundStyle(isSelected ? Color.modulaOnPrimary : .primary)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(isSelected ? app.appearance.liveAccent : Color.primary.opacity(0.06), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // Transform only, and only the chip that changed.
        .scaleEffect(reduceMotion || isSelected ? 1 : 0.98)
        .animation(reduceMotion ? nil : .snappy, value: isSelected)
        .accessibilityIdentifier("producthub.kind.\(kind ?? "all")")
        .accessibilityLabel(count > 0 ? "\(title), \(count)" : title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: The one cell

/// Every kind, one cell: real art, name, kind and publisher (seal only when
/// verified), a human line, and the state in words. Flat surface, no glass,
/// no blur, no shadow — artwork provides the colour. Tapping a registry
/// product zooms this exact cell into its detail (the shared hero morph);
/// a Gubic-only game opens Gubic's own detail.
struct ProductHubItemCard: View {
    let item: ProductHubItem
    var launches = false
    var gubicStore: GubicStore?
    /// Hub cards carry a visible ellipsis menu and the same actions on
    /// long-press, with the cell itself as the preview. Cards borrowed by
    /// Search, Discover and publisher keep their plain tap.
    var showsActions = false
    /// Find 519 coverage: Search's term, marked in name, publisher and
    /// summary where it really occurs. Nil on every other surface.
    var highlightQuery: String? = nil
    var onOpen: (CatalogueProduct) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.modulaHeroScope) private var heroScope
    @State private var savedOverride: Bool?

    private var isSaved: Bool { savedOverride ?? ProductHubSaved.contains(item.id) }

    var body: some View {
        if showsActions {
            core
                .overlay(alignment: .trailing) {
                    Menu {
                        cardActions
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Actions for \(item.name)")
                    .accessibilityIdentifier("product.actions.\(item.id)")
                }
                .contextMenu {
                    cardActions
                } preview: {
                    // The real cell at a fixed readable width: one cell,
                    // no extra fetch, no invented detail.
                    cell.frame(width: 320)
                }
        } else {
            core
        }
    }

    /// One action list for the button and the long-press, so they cannot
    /// drift. Opening stays the card tap itself for a Gubic-only game;
    /// saving is the real on-device Saved list the Yours section renders.
    @ViewBuilder private var cardActions: some View {
        if let product = item.product {
            if launches {
                Button("Open", systemImage: "play") { app.openInstalledModule(product.id) }
            }
            Button("View details", systemImage: "info.circle") { onOpen(product) }
        }
        Button(isSaved ? "Remove from Saved" : "Save",
               systemImage: isSaved ? "bookmark.slash" : "bookmark") {
            savedOverride = ProductHubSaved.toggle(item.id)
            HapticEngine.shared.play(.selection)
        }
    }

    private var core: some View {
        Group {
            if let product = item.product {
                Button {
                    if launches {
                        app.openInstalledModule(product.id)
                    } else {
                        ModulaHeroMorph.arm(
                            ModulaHeroMorph.sourceID(scope: heroScope, kind: "product", key: product.id),
                            for: .productHub(.module(product.id, .overview)))
                        onOpen(product)
                    }
                } label: { cell.modulaHeroSource("product", key: product.id) }
                .buttonStyle(.modulaPress)
                .accessibilityLabel(accessibilityText)
            } else if let game = item.game, let gubicStore {
                NavigationLink {
                    GubicGameDetailView(gameId: game.id, initial: game, store: gubicStore)
                } label: { cell }
                .buttonStyle(.modulaPress)
                .accessibilityLabel(accessibilityText)
            } else {
                // No action to take: one combined, non-interactive element.
                cell
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilityText)
            }
        }
        .modifier(ModulaAccessibleCardDetails(
            publisher: item.publisher.isEmpty ? nil
                : item.publisher + (item.publisherVerified ? ", verified publisher" : ""),
            summary: item.summary.isEmpty ? nil : item.summary))
        .accessibilityIdentifier("product.\(item.id)")
    }

    /// Find 563: name, kind and the decisive state first; publisher
    /// and summary are on-demand custom content above, so sweeping a
    /// Hub or Gubic list stays short without losing anything visible.
    private var accessibilityText: String {
        [item.name, ProductHubKinds.singular(item.kind), item.stateLine]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private var cell: some View {
        HStack(spacing: 14) {
            artwork
            VStack(alignment: .leading, spacing: 3) {
                Text(SearchHighlight.attributed(item.name, query: highlightQuery ?? ""))
                    .font(.headline).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Text(ProductHubKinds.singular(item.kind))
                    if !item.publisher.isEmpty {
                        Text("·")
                        Text(SearchHighlight.attributed(item.publisher, query: highlightQuery ?? ""))
                            .lineLimit(1)
                        if item.publisherVerified {
                            Image(systemName: "checkmark.seal.fill").accessibilityHidden(true)
                        }
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                if !item.summary.isEmpty {
                    Text(SearchHighlight.attributed(item.summary, query: highlightQuery ?? ""))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                if let line = item.stateLine {
                    Text(line)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(item.state == .updateOffered ? app.appearance.liveAccent : Color.secondary)
                }
            }
            Spacer(minLength: 6)
            if showsActions {
                // Room for the 44pt ellipsis button overlaid above, so
                // text never runs under it. The card tap still opens.
                if launches {
                    Image(systemName: "play.fill").font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                Color.clear.frame(width: 36, height: 1).accessibilityHidden(true)
            } else {
                Image(systemName: launches ? "play.fill" : "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ModulaPalette.resolve(app.appearance, scheme: scheme).surface,
                    in: RoundedRectangle(cornerRadius: 21, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous)
            .stroke(Color.primary.opacity(0.07), lineWidth: 0.75))
        .contentShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
        .opacity(item.state.isBrowsable ? 1 : 0.72)
    }

    @ViewBuilder private var artwork: some View {
        if let product = item.product {
            ProductArtwork(product: product, size: 64)
        } else if let game = item.game {
            ModuleArtImage(source: game.iconURL.map(ModuleArtSource.remote), maximumPixelSize: 256) {
                ZStack {
                    RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color(hex: "#343752"))
                    Image(systemName: "gamecontroller").font(.title3).foregroundStyle(.white.opacity(0.85))
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .accessibilityHidden(true)
        }
    }
}

// MARK: Continue / saved (real data; on-device)

/// Modules the user opened from the Hub, newest first. Stored on this iPhone only — there is no
/// "recently used modules" route.
enum ProductHubRecents {
    static let key = "productHub.recentModules"
    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    /// When each module was last opened, recorded alongside the order. A second
    /// key (not the order array) so older installs keep working - modules opened
    /// before timestamps landed simply have no date.
    static let openedAtKey = "productHub.recentModules.openedAt"
    static func note(_ id: String) {
        var list = load().filter { $0 != id }
        list.insert(id, at: 0)
        UserDefaults.standard.set(Array(list.prefix(12)), forKey: key)
        var openedAt = openedAtMap()
        openedAt[id] = Date().timeIntervalSince1970
        UserDefaults.standard.set(openedAt, forKey: openedAtKey)
    }
    /// When this module was last opened, if recorded.
    static func lastOpened(_ id: String) -> Date? {
        guard let interval = openedAtMap()[id] else { return nil }
        return Date(timeIntervalSince1970: interval)
    }
    private static func openedAtMap() -> [String: Double] {
        var map: [String: Double] = [:]
        for (key, value) in UserDefaults.standard.dictionary(forKey: openedAtKey) ?? [:] {
            if let number = value as? NSNumber { map[key] = number.doubleValue }
        }
        return map
    }
}

/// Modules the user bookmarked from a module page, newest first. Stored on this
/// iPhone only, same pattern as recents — there is no "saved modules" route
/// the Hub consumes yet.
enum ProductHubSaved {
    static let key = "productHub.savedModules"
    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func contains(_ id: String) -> Bool { load().contains(id) }
    static func toggle(_ id: String) -> Bool {
        var list = load()
        if let index = list.firstIndex(of: id) {
            list.remove(at: index)
            UserDefaults.standard.set(list, forKey: key)
            return false
        }
        list.insert(id, at: 0)
        UserDefaults.standard.set(Array(list.prefix(50)), forKey: key)
        return true
    }
}

extension AppEnvironment {
    /// The one launch choke point for an installed module. Opens it
    /// directly only when the installation is runnable and its verified
    /// frontend is already cached for the installed version; disabled,
    /// transitioning, unknown or uncached goes to the module page, where
    /// enable, progress and the redownload prompt live. Mirrors
    /// ModuleDetailV2View.openInstalledRelease's guard, without its
    /// confirmation sheet. Only a real launch notes a recent — looking at
    /// a store page never does.
    func openInstalledModule(_ id: String) {
        guard ModulesDockLaunch.decision(installation: catalogue.installations[id]) == .launch else {
            navigation.open(.productHub(.module(id, .overview)))
            return
        }
        let installed = catalogue.installations[id]?.version
        if catalogue.product(id)?.productKind == "theme" {
            let entry = catalogue.downloadedThemeEntry(id)
            if let installed, entry?.release.version != installed, entry?.pending?.version != installed {
                navigation.open(.productHub(.module(id, .overview)))
                return
            }
            navigation.open(.settings(.appearance(.root)))
            return
        }
        let account = runtime.accountID ?? auth.account?.accountId
        // Missing bytes, not merely a different version (B1): a panel
        // without its panel package goes to its page, where the
        // reviewed redownload lives, never to a refused surface.
        let cached = moduleActivation.active(accountID: account, moduleId: id)
        if let installed, ProductHubStore.needsReviewedRedownload(
            productKind: catalogue.product(id)?.productKind,
            installedVersion: installed, cached: cached) {
            navigation.open(.productHub(.module(id, .overview)))
            return
        }
        ProductHubRecents.note(id)
        if catalogue.product(id)?.productKind == "panel" {
            navigation.openDownloadedPanel(id)
        } else {
            navigation.open(.module(id, localPath: nil))
        }
    }
}

// MARK: - The District Spine (edge notch reel, 2026-12-12)
//
// Andrei, on the phone build of the floating capsule this replaces:
// "the edge picker is bad should be exactly like that, like inside the
// actual edge. Also the width of the screen should be full width." So
// the control is no longer an object floating over the shelf: it is a
// notch cut into the physical screen edge itself -- flush, its outer
// side offscreen, the canvas flowing into it through concave S-curves
// top and bottom -- and the districts run on a looping reel through
// that fixed notch. The district in the middle is a vertical accent
// pill carrying its name; its neighbours peek above and below inside
// the notch as quiet icons. The shelf underneath is full width with
// only the normal content inset: no reserved gutter, the notch simply
// overlays the edge it is cut into. Modula's own code, districts,
// accent and tick throughout; the reference supplied the mechanism,
// nothing else.
//
// Districts are unchanged and still only real ones: Discover, each
// kind that actually has something browsable (plus Gubic, whose empty
// state is a designed place), Yours, and Updates, because Updates is
// a real place in the live Hub. No Studio node (work mode is a
// deliberate threshold), no node for an empty kind, no "0". The reel
// loops, as the reference does: past Updates comes Discover again.
//
// Conflict map, and the bounded window that resolves it:
//   * The shell owns both edges: `SpatialSurfaceContainer` lays a
//     28pt strip on the right (Profile), `ShellSidebarContainer` a
//     22pt strip on the left (sidebar), each above the content with a
//     high-priority drag. The old capsule dodged them by floating
//     inside, which is exactly what looked wrong.
//   * Now the notch registers its one measured window (side + global
//     vertical span) with `SpatialNavigationCoordinator`, and the
//     strip on that side is built as the segments either side of the
//     window (`SpatialEdgeActivationStrip`). Inside the 220pt window
//     the reel is the only claimant; everywhere else on the edge the
//     sidebar and Profile swipes behave precisely as before, and on a
//     pushed Hub the system Back swipe keeps the whole edge except
//     this window. Axis is decided once, early, and locked: a
//     horizontal drag that starts in the notch is rejected, never
//     half a reel turn and half a panel.
//   * The notch exists only while browsing districts: detail is
//     pushed over it, panels cover it, Hub search hides it, and the
//     Coming soon collection (not a district) falls back to segment
//     + rail. Its window is unregistered the moment it leaves, so no
//     other screen ever has a hole in its edge.
//   * Vertically it is placed from the container's measured height
//     and the shell's occupied bottom chrome, so the notch can never
//     reach the floating tab capsule, on any phone.
//
// One ScrollView still, but each district keeps its own scroll anchor
// by item id (P1, `ProductHubScrollAnchors`): the reel previews each
// shelf where it was left as it turns, a cancelled turn returns the
// starting district and its anchor untouched, and only a settled user
// scroll is ever recorded. Query, sort and filters persist because
// they are the one session's, and turning the reel never fetches --
// every district renders from the warm item list.
//
// Dragging is never the only way: tapping the pill opens the named
// list, tapping a peeking neighbour goes there, VoiceOver gets an
// adjustable control plus a named action per district, Reduce Motion
// snaps detent to detent with no reel travel or growth, and side
// (left / right / off), haptics and sounds stay the user's toggles in
// Settings > Gestures.

enum ProductHubSpineSide: String, CaseIterable, Identifiable {
    case right, left, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .right: "Right"
        case .left: "Left"
        case .off: "Off"
        }
    }
    /// The shell strip this side's notch window is cut out of.
    var notchSide: SpatialEdgeNotchWindow.Side { self == .left ? .left : .right }
}

enum ProductHubSpinePreferences {
    static let sideKey = "productHub.spine.side"
    static let hapticsKey = "productHub.spine.haptics"
    static let soundsKey = "productHub.spine.sounds"
}

struct ProductHubDistrict: Equatable, Identifiable {
    let place: ProductHubPlace
    let kind: String?
    let title: String
    let symbol: String
    /// Under the active query, from the same counted collection the
    /// shelves render. Zero is never printed as a number.
    let count: Int
    var id: String { "\(place.rawValue).\(kind ?? "all")" }
}

enum ProductHubDistricts {
    /// Finger travel per district on the reel.
    static let pitch: CGFloat = 58
    /// One row of the named panel a tap on the pill opens.
    static let rowHeight: CGFloat = 44
    static let minimum = 4
    static let cancelDistance: CGFloat = 72
    /// The fixed notch: tall enough for the named pill and a peeking
    /// neighbour each side, no taller. Depth is how far the cut comes
    /// in from the physical edge at rest; it opens a little under the
    /// finger. The hit window is a full 44pt target either way -- the
    /// extra points are invisible, over the shelf's own edge.
    static let notchHeight: CGFloat = 220
    static let notchDepth: CGFloat = 32
    static let notchAwakeDepth: CGFloat = 38
    static let notchFlare: CGFloat = 38
    static let hitWidth: CGFloat = 44

    static func make(items: [ProductHubItem], query: String, gubicEnabled: Bool) -> [ProductHubDistrict] {
        let browsable = items.filter { $0.state.isBrowsable }
        let present = Set(browsable.map(\.kind))
        let ordered = ProductHubKinds.consumer
            + present.subtracting(ProductHubKinds.consumer).sorted()
        let discover = ProductHubSections.counted(items, place: .discover, query: query, waitingOnly: false)
        let kindCounts = Dictionary(grouping: discover, by: \.kind).mapValues(\.count)
        var districts = [ProductHubDistrict(
            place: .discover, kind: nil, title: "Discover", symbol: "house", count: discover.count)]
        // Gubic's designed empty place earns a node only while the
        // feature is enabled — a disabled feature gets no node, even
        // if a game record is in the list (review 6307956112 #4).
        for kind in ordered where (present.contains(kind) || kind == "game")
            && (kind != "game" || gubicEnabled) {
            districts.append(ProductHubDistrict(
                place: .discover, kind: kind,
                title: kind == "game" ? "Gubic" : ProductHubKinds.plural(kind),
                symbol: ProductHubKinds.symbol(kind), count: kindCounts[kind] ?? 0))
        }
        districts.append(ProductHubDistrict(
            place: .yours, kind: nil, title: "Yours", symbol: "books.vertical",
            count: ProductHubSections.counted(items, place: .yours, query: query, waitingOnly: false).count))
        districts.append(ProductHubDistrict(
            place: .updates, kind: nil, title: "Updates", symbol: "arrow.triangle.2.circlepath",
            count: ProductHubSections.counted(items, place: .updates, query: query, waitingOnly: false).count))
        return districts
    }

    /// The honest minimum: enough districts AND at least one browsable
    /// kind behind them. Discover + Gubic + Yours + Updates are always
    /// four on their own, so the count alone could never fail — a Hub
    /// of nothing but not-available records gets segment + rail, not
    /// a spine of promises (review 6307956112 #4).
    static func meetsMinimum(districts: [ProductHubDistrict], items: [ProductHubItem]) -> Bool {
        districts.count >= minimum && items.contains { $0.state.isBrowsable }
    }

    /// The named panel is capped at the notch's own height and
    /// scrolls inside it, so it can never outgrow the window it grew
    /// from or reach the tab capsule.
    static func panelHeight(count: Int, row: CGFloat = rowHeight) -> CGFloat {
        min(CGFloat(max(count, 0)) * max(row, rowHeight), notchHeight)
    }

    /// A host index as a stop that exists, or nil when there are no
    /// stops at all. Hosts can shrink a list underneath a mounted
    /// reel (a catalogue refresh, a mode list that changes); the
    /// shared control clamps once here instead of every surface
    /// having to prove its index again, and an empty reel is simply
    /// not built -- no cut, no shell window, no crash.
    static func resolvedIndex(_ index: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        return min(max(index, 0), count - 1)
    }

    static func index(of districts: [ProductHubDistrict], place: ProductHubPlace, kind: String?) -> Int? {
        districts.firstIndex { $0.place == place && $0.kind == kind }
    }

    /// Where the notch's top sits in its container: centred a little
    /// above the middle, where a thumb already is, then clamped so it
    /// never touches the top or the shell's bottom chrome (the tab
    /// capsule plus whatever accessory is drawn), however short the
    /// container. A container too short for both clamps keeps the
    /// chrome clear and gives up the top margin, never the reverse.
    static func notchTop(containerHeight: CGFloat, bottomClearance: CGFloat) -> CGFloat {
        let wanted = containerHeight * 0.46 - notchHeight / 2
        let lowest = containerHeight - bottomClearance - notchHeight
        return min(max(wanted, 8), max(lowest, 0))
    }

    /// The reel, unwrapped: a continuous position in districts, so
    /// turning past the last one is just a larger number and the loop
    /// has no seam to snap across. Content follows the finger, as a
    /// wheel does -- drag down and the reel comes down with you, so
    /// the district above arrives in the notch; drag up for the next.
    static func reelPosition(start: Int, translationY: CGFloat) -> CGFloat {
        CGFloat(start) - translationY / pitch
    }

    /// An unwrapped reel slot as a real district index. This is the
    /// whole loop: slot 5 of five districts is district 0 again, slot
    /// -1 is the last.
    static func wrapped(_ slot: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((slot % count) + count) % count
    }

    /// The span the notch publishes to the shell, in whole points
    /// (audit B1). The window is shared state the shell rebuilds its
    /// edge strips from, so a span that jitters by a fraction of a
    /// point between layout passes republishes on every pass and the
    /// two sides keep re-laying each other out -- the same unsettled
    /// graph as the card frames. The cut is a hit-test carve-out; a
    /// whole point is all the accuracy it can use, and a span that
    /// has not moved a whole point must not be republished.
    static func notchWindowSpan(minY: CGFloat, maxY: CGFloat) -> (minY: CGFloat, maxY: CGFloat) {
        (minY.rounded(), maxY.rounded())
    }

    /// The detent a reel position is in, unwrapped.
    static func detent(position: CGFloat) -> Int {
        Int(position.rounded())
    }

    /// Where a released reel settles: the finger's predicted end,
    /// believed only so far -- a flick may carry the reel a district
    /// and a half past where the finger left it, never spin it round
    /// the Hub -- then the nearest detent.
    static func settleTarget(start: Int, translationY: CGFloat,
                             predictedY: CGFloat) -> Int {
        let actual = reelPosition(start: start, translationY: translationY)
        let predicted = reelPosition(start: start, translationY: predictedY)
        let carried = min(max(predicted, actual - 1.5), actual + 1.5)
        return detent(position: carried)
    }

    /// How far a slot sits from the notch's centre, in points, for a
    /// distance in districts. Non-linear on purpose: the first
    /// district of travel is given room for the named pill, the rest
    /// compress towards the notch's ends, so neighbours peek inside
    /// the cut instead of being pushed out of it.
    static func slotOffset(distance: CGFloat) -> CGFloat {
        let magnitude = abs(distance)
        let points = magnitude <= 1
            ? magnitude * 76
            : 76 + (magnitude - 1) * 42
        return distance < 0 ? -points : points
    }

    /// The named pill's height for a district: its name, stood on
    /// end, with a breath each side -- longer names get a longer
    /// pill, within bounds the notch can hold.
    static func pillHeight(title: String) -> CGFloat {
        min(112, max(72, CGFloat(title.count) * 7.5 + 28))
    }

    /// A tap in the notch: the pill itself (the middle) opens the
    /// named list; a peeking neighbour above or below is a step that
    /// way round the loop. Nil means the middle.
    static func tapStep(locationY: CGFloat, pillHeight: CGFloat = 96) -> Int? {
        // The door is the pill that is actually drawn: a long name
        // (112pt, plus its awake breath) used to lose its own ends
        // to a fixed 48pt line, so tapping the end of the name
        // stepped the reel instead of opening the list. A short
        // pill keeps a full-size door.
        let door = max(44, pillHeight / 2 + 6)
        let fromCentre = locationY - notchHeight / 2
        if fromCentre < -door { return -1 }
        if fromCentre > door { return 1 }
        return nil
    }

    /// How long a released reel takes to come to rest, by how far
    /// it still has to travel: a detent the finger almost reached
    /// seats promptly, a flick carried a district and a half is
    /// given the time its travel needs, and nothing drifts.
    static func settleResponse(distance: CGFloat) -> Double {
        0.26 + Double(min(abs(distance), 2.5)) * 0.05
    }

    /// Sliding well away from the edge, inward, abandons the turn.
    static func isCancel(translationX: CGFloat, side: ProductHubSpineSide) -> Bool {
        side == .left ? translationX > cancelDistance : translationX < -cancelDistance
    }

    /// Pulling inward, continuously: nothing for the drift a
    /// vertical thumb naturally has, then a ramp through the cancel
    /// line to fully home. The reel used to teleport back to its
    /// start the frame the line was crossed (and teleport out again
    /// if the finger changed its mind); now it is drawn home by the
    /// finger and returns the same way, while `isCancel` alone still
    /// decides what a release means.
    static func cancelProgress(translationX: CGFloat, side: ProductHubSpineSide) -> CGFloat {
        let inward = side == .left ? translationX : -translationX
        return min(max((inward - 52) / 56, 0), 1)
    }

    /// The position a cancelling drag draws: the finger's own,
    /// eased towards the start by the cancel progress.
    static func displayedReelPosition(position: CGFloat, start: Int,
                                      cancelProgress: CGFloat) -> CGFloat {
        let progress = min(max(cancelProgress, 0), 1)
        let eased = progress * progress * (3 - 2 * progress)
        return position + (CGFloat(start) - position) * eased
    }

    /// Nil while undecided; then vertical (the reel's) or not, once.
    static func isVertical(translation: CGSize) -> Bool? {
        guard max(abs(translation.width), abs(translation.height)) > 10 else { return nil }
        return abs(translation.height) >= abs(translation.width) / 1.2
    }

    /// How the named panel arrives: it grows from its door -- the
    /// notch's centre on the spine's edge -- or, under Reduce Motion,
    /// it simply fades at final geometry. The panel is laid out at
    /// final size either way; entrance is transform and opacity only.
    enum PanelEntrance: Equatable {
        case fade
        case grow(UnitPoint)
    }

    static func panelEntrance(reduceMotion: Bool, side: ProductHubSpineSide) -> PanelEntrance {
        guard !reduceMotion else { return .fade }
        // Physical sides: the overlay is forced left-to-right, so a
        // left spine's panel grows from its leading edge.
        return .grow(UnitPoint(x: side == .left ? 0 : 1, y: 0.5))
    }
}

/// The spine's one-time hint (P1), per identity. The identity-scoped
/// route that exists is `FirstRunCompletionStore`'s: UserDefaults, a
/// per-account key, and the prefix family registered in
/// `AccountScopedDefaultsPurge` so a departed identity's key never
/// lingers. No identity, no hint — there is nobody to remember it for,
/// and a global flag would spend one person's hint on another.
struct ProductHubSpineHintStore: Sendable {
    nonisolated(unsafe) private let defaults: UserDefaults
    static let prefix = "productHub.spine.hintSeen.v1."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func isSeen(accountID: String?) -> Bool {
        guard let accountID, !accountID.isEmpty else { return true }
        return defaults.bool(forKey: Self.prefix + accountID)
    }

    func markSeen(accountID: String?) {
        guard let accountID, !accountID.isEmpty else { return }
        defaults.set(true, forKey: Self.prefix + accountID)
    }

    /// Shown only where the spine itself is honest: a signed-in
    /// identity who has not seen or answered it, and at least the
    /// spine's minimum of real districts.
    static func shouldShow(seen: Bool, districtCount: Int) -> Bool {
        !seen && districtCount >= ProductHubDistricts.minimum
    }
}

/// One synthesised tick, Modula's own: a short low-passed noise burst
/// over a dry body decay, identical at every detent — no pitch ladder,
/// no sampled or system sound. Ambient and mixed, so the silent switch
/// silences it and nothing is ducked; it refuses to reconfigure a
/// session something else owns (a call, playback), stays silent under
/// VoiceOver, and is rate-limited so a flick cannot machine-gun.
@MainActor
final class ProductHubSpineTick {
    static let shared = ProductHubSpineTick()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var buffer: AVAudioPCMBuffer?
    private var prepared = false
    private var lastTick = Date.distantPast

    func play() {
        guard !UIAccessibility.isVoiceOverRunning,
              Date().timeIntervalSince(lastTick) >= 0.04 else { return }
        let session = AVAudioSession.sharedInstance()
        guard session.category == .ambient || session.category == .soloAmbient else { return }
        lastTick = Date()
        if !prepared {
            guard let made = Self.synthesise() else { return }
            buffer = made
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: made.format)
            prepared = true
        }
        guard let buffer else { return }
        if session.category != .ambient {
            try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        }
        try? session.setActive(true)
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning else { return }
        if !player.isPlaying { player.play() }
        player.scheduleBuffer(buffer, at: nil)
    }

    private static func synthesise() -> AVAudioPCMBuffer? {
        let sampleRate = 44_100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(sampleRate * 0.035)),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = buffer.frameCapacity
        var seed: UInt64 = 0x4D6F64756C61
        var lowPassed = 0.0
        for frame in 0..<Int(buffer.frameLength) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let noise = Double(Int64(bitPattern: seed) >> 33) / Double(Int32.max)
            lowPassed += (noise - lowPassed) * 0.35
            let time = Double(frame) / sampleRate
            let body = sin(2 * .pi * 1_650 * time) * 0.35
            samples[frame] = Float((lowPassed * 0.8 + body) * exp(-time * 180) * 0.22)
        }
        return buffer
    }
}

/// The cut itself: flush with the physical edge, its outer side the
/// edge, the canvas flowing in through concave S-curves -- tangent
/// to the edge where they leave it, tangent to the notch's inner
/// wall where they arrive, so there is no corner anywhere. Drawn for
/// the right edge and mirrored for the left.
struct ProductHubNotchShape: Shape {
    let side: ProductHubSpineSide
    var flare: CGFloat = ProductHubDistricts.notchFlare

    func path(in rect: CGRect) -> Path {
        let width = rect.width
        let curve = min(flare, rect.height / 2)
        // Measured from the inner wall: 0 is the wall, `width` the
        // physical screen edge.
        func x(_ fromWall: CGFloat) -> CGFloat {
            side == .left ? rect.maxX - fromWall : rect.minX + fromWall
        }
        var path = Path()
        path.move(to: CGPoint(x: x(width), y: rect.minY))
        path.addCurve(
            to: CGPoint(x: x(0), y: rect.minY + curve),
            control1: CGPoint(x: x(width), y: rect.minY + curve * 0.55),
            control2: CGPoint(x: x(0), y: rect.minY + curve * 0.45))
        path.addLine(to: CGPoint(x: x(0), y: rect.maxY - curve))
        path.addCurve(
            to: CGPoint(x: x(width), y: rect.maxY),
            control1: CGPoint(x: x(0), y: rect.maxY - curve * 0.45),
            control2: CGPoint(x: x(width), y: rect.maxY - curve * 0.55))
        path.closeSubpath()
        return path
    }
}

/// One stop on the shared edge notch reel. `title` stands on end in
/// the selected pill; `label` is the horizontal truth beside it (the
/// Hub adds its real count there, Moliboo modes need no number).
struct ModulaEdgeReelItem: Equatable, Identifiable {
    let id: String
    let title: String
    let symbol: String
    let label: String
}

/// The one-time hint a host may lend the reel, with the host's own
/// accessibility identifiers. No hint is the ordinary case.
struct ModulaEdgeReelHint: Equatable {
    let text: String
    let identifier: String
    let dismissIdentifier: String
}

/// When a drag becomes a selection. The Hub previews live, detent by
/// detent, because its shelves are already warm and a cancelled turn
/// can hand the starting district straight back. A Moliboo mode is a
/// posture the user chooses: the reel may travel and tick under the
/// finger, but nothing is persisted, announced or suppressed until
/// the finger lets go on a different mode. Pure, so that fence is
/// testable without a phone.
enum ModulaEdgeReelSelectionTiming: Equatable {
    case live
    case onRelease

    /// The selection a new detent under a still-moving finger makes,
    /// if any. The caller only asks when the detent actually changed.
    func dragSelection(target: Int) -> Int? {
        self == .live ? target : nil
    }

    /// The selection a released, non-cancelled reel makes, if any:
    /// live hosts have already applied every detent, so only a flick
    /// past the last one is new; on-release hosts commit exactly
    /// once, and only when the reel ends somewhere else.
    func releaseSelection(start: Int, target: Int, previewed: Int?) -> Int? {
        switch self {
        case .live: target != previewed ? target : nil
        case .onRelease: target != start ? target : nil
        }
    }
}

/// The Product Hub's district spine: the shared notch reel, fed real
/// districts and selecting live. Kept as the Hub's own door so its
/// labels, identifiers, hint and count flag cannot drift when another
/// surface (the Moliboo home) borrows the mechanism.
struct ProductHubDistrictSpine: View {
    let districts: [ProductHubDistrict]
    let currentIndex: Int
    let side: ProductHubSpineSide
    let query: String
    let haptics: Bool
    let sounds: Bool
    /// Owned by the Hub, so an outside tap and any district or
    /// search change underneath can dismiss it.
    @Binding var panelOpen: Bool
    /// The one-time hint (P1): shown until dismissed, and answered
    /// permanently by the first real use of the spine or the shelf's
    /// first settled scroll (audit B12) -- it never sits over content
    /// a person is already reading.
    var hintVisible = false
    var onHintAnswered: () -> Void = {}
    var onSelect: (ProductHubDistrict) -> Void

    var body: some View {
        ModulaEdgeNotchReel(
            items: districts.map {
                ModulaEdgeReelItem(id: $0.id, title: $0.title,
                                   symbol: $0.symbol, label: flagText($0))
            },
            currentIndex: currentIndex, side: side,
            haptics: haptics, sounds: sounds, panelOpen: $panelOpen,
            selectionTiming: .live,
            accessibilityLabel: "Hub district",
            accessibilityHint: "Swipe up or down to change district",
            accessibilityIdentifier: "product-hub.spine",
            rowIdentifier: { "product-hub.spine.district.\($0)" },
            hint: hintVisible ? ModulaEdgeReelHint(
                text: "Drag the edge to move around the Hub",
                identifier: "product-hub.spine.hint",
                dismissIdentifier: "product-hub.spine.hint.dismiss") : nil,
            onHintAnswered: onHintAnswered) { onSelect(districts[$0]) }
    }

    private func flagText(_ item: ProductHubDistrict) -> String {
        if item.count > 0 { return "\(item.title) · \(item.count)" }
        return query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? item.title : "\(item.title) · nothing matches"
    }
}

/// The reel's feedback after every fence, pure so the fences are
/// testable. The user's own toggles come first; a host may already
/// have silenced sound for its own truth (the Moliboo home does, in
/// Focus mode and while dozing); and the shared control itself
/// silences the tick whenever the person is quiet -- Do Not Disturb,
/// quiet hours or an iOS Focus filter (`ModulaFocus.quietActive`) --
/// on every surface, the Product Hub included, which used to tick
/// through all three. Touch is not sound: a detent under the finger
/// still answers haptically unless the person turned haptics off
/// (here, or globally in `HapticEngine`), and the tick additionally
/// stays silent under VoiceOver and the silent switch.
struct ModulaEdgeReelFeedback: Equatable {
    let haptics: Bool
    let sounds: Bool

    static func resolve(haptics: Bool, sounds: Bool, quiet: Bool) -> Self {
        Self(haptics: haptics, sounds: sounds && !quiet)
    }
}

/// The shared edge notch reel, born as the Hub's district spine
/// (above) and now also the Moliboo home's mode picker: one cut, one
/// reel, one gesture, one shell window -- hosts lend it stops and a
/// selection rule, never a second implementation.
struct ModulaEdgeNotchReel: View {
    let items: [ModulaEdgeReelItem]
    let currentIndex: Int
    let side: ProductHubSpineSide
    let haptics: Bool
    let sounds: Bool
    /// Owned by the host, so an outside tap and any change underneath
    /// can dismiss it.
    @Binding var panelOpen: Bool
    let selectionTiming: ModulaEdgeReelSelectionTiming
    let accessibilityLabel: String
    let accessibilityHint: String
    let accessibilityIdentifier: String
    let rowIdentifier: (String) -> String
    var hint: ModulaEdgeReelHint?
    var onHintAnswered: () -> Void = {}
    var onSelect: (Int) -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ModulaLivePalette private var palette
    @State private var startIndex: Int?
    @State private var applied: Int?
    /// The reel's continuous, unwrapped position while a finger (or
    /// its settle) owns it; nil at rest, when the current stop simply
    /// is the position.
    @State private var dragPosition: CGFloat?
    @State private var rejected = false
    @State private var axisLocked = false
    @State private var cancelling = false
    @State private var cancelProgress: CGFloat = 0
    /// True only while the gesture itself is alive. A system
    /// cancellation (a call, a competing gesture winning late)
    /// never calls `onEnded`; this resetting is how a stranded
    /// drag is noticed and handed back.
    @GestureState private var touching = false
    @State private var awake = false
    @State private var awakeToken = 0
    @State private var settleToken = 0
    /// Whose notch window is registered with the shell, so one host
    /// leaving can never clear another host's window.
    @State private var owner = UUID().uuidString
    @ScaledMetric(relativeTo: .subheadline) private var flagHeight: CGFloat = 40
    @ScaledMetric(relativeTo: .subheadline) private var scaledPanelWidth: CGFloat = 220
    @ScaledMetric(relativeTo: .subheadline) private var scaledRowHeight: CGFloat = 44

    /// Dynamic Type grows the named list and the flag with their
    /// text, within bounds a phone edge can hold; at accessibility
    /// sizes hosts do not build the reel at all and their named
    /// alternatives (segment and rail, the mode menu) carry it.
    private var panelWidth: CGFloat { min(scaledPanelWidth, 300) }
    private var panelRowHeight: CGFloat { max(scaledRowHeight, ProductHubDistricts.rowHeight) }

    private var feedback: ModulaEdgeReelFeedback {
        .resolve(haptics: haptics, sounds: sounds, quiet: ModulaFocus.quietActive())
    }

    private var resolvedCurrent: Int {
        ProductHubDistricts.resolvedIndex(currentIndex, count: items.count) ?? 0
    }

    private var currentItem: ModulaEdgeReelItem {
        items[resolvedCurrent]
    }

    /// What the horizontal flag names: the detent under the finger
    /// while a drag owns the reel (for an on-release host that stop
    /// is a preview, not yet a choice), else the current stop.
    private var displayedItem: ModulaEdgeReelItem {
        if let applied, items.indices.contains(applied) { return items[applied] }
        return currentItem
    }

    /// What the reel shows: the finger's position, snapped detent to
    /// detent under Reduce Motion, held at the start while a cancel
    /// is on offer, and the current district at rest.
    private var reelPosition: CGFloat {
        guard let dragPosition else { return CGFloat(resolvedCurrent) }
        if reduceMotion {
            if cancelling, let startIndex { return CGFloat(startIndex) }
            return CGFloat(ProductHubDistricts.detent(position: dragPosition))
        }
        guard let startIndex, cancelProgress > 0 else { return dragPosition }
        return ProductHubDistricts.displayedReelPosition(
            position: dragPosition, start: startIndex, cancelProgress: cancelProgress)
    }

    @ViewBuilder var body: some View {
        // No stops, no notch: an empty host list cuts no hole in
        // the edge and registers no shell window.
        if !items.isEmpty { reel }
    }

    private var reel: some View {
        HStack(spacing: 4) {
            if side == .left {
                notch
                inward
            } else {
                inward
                notch
            }
        }
        .frame(height: ProductHubDistricts.notchHeight)
        // A short spring for the grow; Reduce Motion keeps the fade
        // alone, at final geometry. Interruptible either way: an
        // outside tap or a turn mid-entrance simply wins.
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .snappy, value: panelOpen)
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .snappy, value: hint != nil)
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .snappy, value: awake)
        .onChange(of: touching) { _, touching in
            // A beat later, so an ordinary end -- which clears the
            // drag itself, whatever order SwiftUI reports the two
            // in -- is never mistaken for a cancellation, and a
            // new touch in between is left to its own gesture.
            guard !touching else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                if !self.touching { recoverCancelledDrag() }
            }
        }
        .onChange(of: currentIndex) { _, new in
            // A choice made elsewhere mid-settle wins at once: the
            // reel must never finish travelling to a stop the host
            // has already left. Its own release matches, so the
            // settle it started is left alone.
            guard startIndex == nil, let dragPosition,
                  let resolved = ProductHubDistricts.resolvedIndex(new, count: items.count),
                  ProductHubDistricts.wrapped(
                      ProductHubDistricts.detent(position: dragPosition),
                      count: items.count) != resolved else { return }
            settleToken += 1
            self.dragPosition = nil
        }
    }

    @ViewBuilder private var inward: some View {
        if panelOpen {
            ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    Button {
                        panelOpen = false
                        if index != resolvedCurrent { commit(index) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.symbol).frame(width: 24)
                            Text(item.label)
                                .font(.subheadline.weight(index == resolvedCurrent ? .bold : .regular))
                                .lineLimit(2)
                            Spacer(minLength: 12)
                            if index == resolvedCurrent { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: panelRowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(rowIdentifier(item.id))
                }
            }
            .frame(width: panelWidth)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: panelWidth,
                   height: ProductHubDistricts.panelHeight(count: items.count, row: panelRowHeight))
            .background { surface(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
            .transition(panelTransition)
        } else if awake {
            // The count the pill has no room for, at the notch's own
            // centre -- the district it names is always the middle
            // one now, so the flag never has to chase a node.
            Text(cancelling ? "Release to stay" : displayedItem.label)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(side == .left ? .leading : .trailing)
                .padding(.horizontal, 14)
                .frame(minHeight: flagHeight)
                .background { surface(Capsule()) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
        } else if let hint {
            // One quiet line, once per identity, never a tour. Tapping
            // the pill, opening the panel or turning the reel answers
            // it for good; the close button is for people who need
            // none of it.
            HStack(spacing: 2) {
                Text(hint.text)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 14)
                    .padding(.vertical, 8)
                Button {
                    onHintAnswered()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss hint")
                .accessibilityIdentifier(hint.dismissIdentifier)
            }
            .frame(maxWidth: min(panelWidth + 10, 300))
            .background { surface(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
            .accessibilityIdentifier(hint.identifier)
            .transition(.opacity)
        }
    }

    /// The panel grows from its door: final layout from frame one,
    /// scale from the notch's centre plus opacity, one glass surface,
    /// no animated frame, blur or material. System menus stay system
    /// menus -- this is the one Hub panel that is ours.
    private var panelTransition: AnyTransition {
        switch ProductHubDistricts.panelEntrance(reduceMotion: reduceMotion, side: side) {
        case .fade:
            .opacity
        case .grow(let origin):
            .scale(scale: 0.82, anchor: origin).combined(with: .opacity)
        }
    }

    /// Shared glass, which is already opaque under Reduce Transparency.
    private func surface(_ shape: some Shape) -> some View {
        Color.clear.modulaGlass(in: shape, interactive: false)
    }

    /// The notch and the reel inside it. The cut is opaque and the
    /// theme's own -- the warm or cool near-black of a light canvas,
    /// a dark canvas's elevated tone taken halfway to black, so
    /// Midnight, Forest, Plum, Dim and OLED each cut their own edge
    /// instead of sharing one grey -- with a hairline rim, stronger
    /// under increased contrast, so the concave contour reads
    /// against anything scrolling underneath. The reel is clipped
    /// to the cut: a district exists in the notch or not at all.
    private var notch: some View {
        let depth = awake && !reduceMotion
            ? ProductHubDistricts.notchAwakeDepth
            : ProductHubDistricts.notchDepth
        let shape = ProductHubNotchShape(side: side)
        let centre = ProductHubDistricts.detent(position: reelPosition)
        return ZStack {
            shape.fill(scheme == .dark
                ? palette.elevated.mix(with: .black, by: 0.5)
                : palette.primary)
            ForEach(Array((centre - 3)...(centre + 3)), id: \.self) { slot in
                slotView(slot)
            }
        }
        .frame(width: depth, height: ProductHubDistricts.notchHeight)
        .clipShape(shape)
        .overlay {
            shape.stroke(
                Color.white.opacity(reduceTransparency || contrast == .increased
                    ? 0.3 : (scheme == .dark ? 0.16 : 0.08)),
                lineWidth: 0.5)
        }
        // Flush: the cut's outer side is the screen edge, and the
        // rest of the 44pt target is invisible, inward.
        .frame(width: ProductHubDistricts.hitWidth,
               height: ProductHubDistricts.notchHeight,
               alignment: side == .left ? .leading : .trailing)
        .contentShape(Rectangle())
        .gesture(turn)
        // The one measured window the shell's edge strip yields.
        // Registered from the real frame, never from assumed insets,
        // and handed back the moment the notch leaves.
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            let span = ProductHubDistricts.notchWindowSpan(minY: frame.minY, maxY: frame.maxY)
            app.navigation.spatial.setEdgeNotchWindow(SpatialEdgeNotchWindow(
                owner: owner, side: side.notchSide,
                minY: span.minY, maxY: span.maxY))
        }
        .onDisappear { app.navigation.spatial.clearEdgeNotchWindow(owner: owner) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue("\(currentItem.label), \(resolvedCurrent + 1) of \(items.count)")
        .accessibilityHint(accessibilityHint)
        .accessibilityIdentifier(accessibilityIdentifier)
        .accessibilityAdjustableAction { direction in
            // The loop, by voice as by finger: up is the next
            // district, down the one before, round either end.
            switch direction {
            case .increment:
                commit(ProductHubDistricts.wrapped(resolvedCurrent + 1, count: items.count))
            case .decrement:
                commit(ProductHubDistricts.wrapped(resolvedCurrent - 1, count: items.count))
            @unknown default: break
            }
        }
        .accessibilityActions {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Button(item.title) { commit(index) }
            }
        }
    }

    /// One slot of the reel. There is no separate pill and icon to
    /// swap: a slot IS both, interpolated by how close it is to the
    /// middle -- far away a quiet icon, arriving it grows the accent
    /// capsule and its name stands up inside it, leaving it gives
    /// both back. That is the whole morph, and it is continuous
    /// because the position is.
    private func slotView(_ slot: Int) -> some View {
        let item = items[ProductHubDistricts.wrapped(slot, count: items.count)]
        let distance = CGFloat(slot) - reelPosition
        let closeness = max(0, 1 - abs(distance))
        let named = ProductHubDistricts.pillHeight(title: item.title)
            + (awake && !reduceMotion ? 10 : 0)
        return ZStack {
            Capsule().fill(app.appearance.liveAccent.opacity(closeness))
            Text(item.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.modulaOnPrimary)
                .lineLimit(1)
                .fixedSize()
                // Read from the edge inwards: bottom-to-top on the
                // right, top-to-bottom on the left.
                .rotationEffect(.degrees(side == .left ? 90 : -90))
                .opacity(max(0, closeness * 2 - 1))
            Image(systemName: item.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(contrast == .increased ? 0.88 : 0.6))
                .opacity(1 - closeness)
        }
        .frame(width: 24 + closeness * 3,
               height: 30 + closeness * (named - 30))
        .clipShape(Capsule())
        .opacity(1 - max(0, abs(distance) - 1) * 0.45)
        .offset(y: ProductHubDistricts.slotOffset(distance: distance))
        .allowsHitTesting(false)
    }

    private var turn: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, touching, _ in touching = true }
            .onChanged { value in
                if startIndex == nil {
                    startIndex = resolvedCurrent
                    applied = resolvedCurrent
                    settleToken += 1
                    dragPosition = CGFloat(resolvedCurrent)
                    rejected = false
                    axisLocked = false
                    cancelling = false
                    cancelProgress = 0
                    awake = true
                    awakeToken += 1
                }
                guard !rejected, let start = startIndex else { return }
                if !axisLocked {
                    guard let vertical = ProductHubDistricts.isVertical(translation: value.translation) else { return }
                    guard vertical else {
                        // Horizontal belongs to the shell's edge,
                        // decided once. The window is bounded, so the
                        // same swipe a little above or below the notch
                        // is the sidebar's or Profile's, as always.
                        rejected = true
                        awake = false
                        return
                    }
                    axisLocked = true
                    // A real turn is the hint answered.
                    onHintAnswered()
                }
                panelOpen = false
                let position = ProductHubDistricts.reelPosition(
                    start: start, translationY: value.translation.height)
                dragPosition = position
                cancelling = ProductHubDistricts.isCancel(translationX: value.translation.width, side: side)
                cancelProgress = ProductHubDistricts.cancelProgress(
                    translationX: value.translation.width, side: side)
                let target = cancelling
                    ? start
                    : ProductHubDistricts.wrapped(
                        ProductHubDistricts.detent(position: position), count: items.count)
                if target != applied {
                    applied = target
                    // Live hosts preview the detent; on-release hosts
                    // (a Moliboo posture) have chosen nothing yet.
                    if let selection = selectionTiming.dragSelection(target: target) {
                        onSelect(selection)
                    }
                    if !cancelling {
                        if feedback.haptics { HapticEngine.shared.play(.selection) }
                        if feedback.sounds { ProductHubSpineTick.shared.play() }
                    }
                }
            }
            .onEnded { value in
                let start = startIndex
                let wasRejected = rejected
                let wasLocked = axisLocked
                let wasCancelling = cancelling
                let wasApplied = applied
                // What is on screen this frame, cancel pull and all:
                // the settle starts from the picture, never from
                // the raw finger position behind it.
                let shown = reelPosition
                startIndex = nil
                applied = nil
                rejected = false
                axisLocked = false
                cancelling = false
                cancelProgress = 0
                if wasLocked { dragPosition = shown }
                defer { restSoon() }
                guard !wasRejected, let start else {
                    dragPosition = nil
                    return
                }
                if !wasLocked {
                    // A tap: a peeking neighbour goes there, one turn
                    // of the reel; the pill itself opens the named
                    // list, so dragging is never required.
                    if let step = ProductHubDistricts.tapStep(
                        locationY: value.startLocation.y,
                        pillHeight: ProductHubDistricts.pillHeight(title: currentItem.title)
                            + (reduceMotion ? 0 : 10)) {
                        panelOpen = false
                        commit(ProductHubDistricts.wrapped(start + step, count: items.count))
                        settleReel(to: CGFloat(start + step))
                    } else {
                        dragPosition = nil
                        onHintAnswered()
                        panelOpen.toggle()
                        // Opening is the vocabulary's soft drop; closing
                        // is a dismissal, and dismissals are silent.
                        if panelOpen, feedback.haptics { HapticEngine.shared.play(.drop) }
                    }
                } else if wasCancelling {
                    settleReel(to: CGFloat(start))
                } else {
                    // The flick may carry it a little past the finger,
                    // then the nearest detent -- round the loop if
                    // that is where it lands.
                    let slot = ProductHubDistricts.settleTarget(
                        start: start, translationY: value.translation.height,
                        predictedY: value.predictedEndTranslation.height)
                    let target = ProductHubDistricts.wrapped(slot, count: items.count)
                    if let selection = selectionTiming.releaseSelection(
                        start: start, target: target, previewed: wasApplied) {
                        onSelect(selection)
                    }
                    // The flick carried the reel past the last detent
                    // the finger felt: that detent ticks too, whether
                    // or not it is where a choice was committed.
                    if target != wasApplied, feedback.sounds { ProductHubSpineTick.shared.play() }
                    if target != start, feedback.haptics { HapticEngine.shared.play(.drop) }
                    settleReel(to: CGFloat(slot))
                }
            }
    }

    /// The reel comes to rest on its detent, then hands the position
    /// back to the current district -- same picture, no seam, because
    /// an unwrapped slot and its district draw identically. Reduce
    /// Motion is already there.
    private func settleReel(to position: CGFloat) {
        settleToken += 1
        let token = settleToken
        guard !reduceMotion else {
            dragPosition = nil
            return
        }
        let response = ProductHubDistricts.settleResponse(
            distance: position - (dragPosition ?? position))
        withAnimation(.spring(response: response, dampingFraction: 0.82)) {
            dragPosition = position
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int((response + 0.15) * 1000)))
            if settleToken == token, startIndex == nil { dragPosition = nil }
        }
    }

    /// A drag the system took away without an end: nothing is
    /// committed by it. A live host is handed its starting stop
    /// back, exactly as a cancelled turn does; an on-release host
    /// had chosen nothing yet. Either way the reel settles home
    /// from the picture on screen instead of stranding mid-turn,
    /// awake, with a flag up.
    private func recoverCancelledDrag() {
        guard let start = startIndex else { return }
        let shown = reelPosition
        let wasApplied = applied
        let wasLocked = axisLocked
        startIndex = nil
        applied = nil
        rejected = false
        axisLocked = false
        cancelling = false
        cancelProgress = 0
        guard wasLocked else {
            dragPosition = nil
            awake = false
            return
        }
        dragPosition = shown
        if selectionTiming == .live, wasApplied != start { onSelect(start) }
        settleReel(to: CGFloat(start))
        restSoon()
    }

    private func commit(_ index: Int) {
        // The stop you are already on is not a commit: no haptic
        // for a VoiceOver action or panel row that changes nothing.
        guard items.indices.contains(index), index != resolvedCurrent else { return }
        onHintAnswered()
        onSelect(index)
        // One word for a committed stop, however it was reached:
        // the reel release's soft drop, not a second navigation tick.
        if feedback.haptics { HapticEngine.shared.play(.drop) }
        awake = true
        restSoon()
    }

    private func restSoon() {
        awakeToken += 1
        let token = awakeToken
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1_200))
            if awakeToken == token, startIndex == nil { awake = false }
        }
    }
}
