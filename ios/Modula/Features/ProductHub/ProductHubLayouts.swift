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
    case name, yoursFirst
    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: "Name"
        case .yoursFirst: "Yours first"
        }
    }
}

/// The Hub's memory for the session, scoped to one identity: place, kind,
/// query and sort persist across detail, install and back. Clearing them is
/// an explicit act, never a side effect of navigation. Scroll position is
/// the navigation stack's own — the Hub view stays mounted under a pushed
/// detail, so back lands exactly where you left.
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

    /// The one manual place change (segment, swipe, empty-state button).
    func select(_ newPlace: ProductHubPlace) {
        if newPlace != place { waitingOnly = false }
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

    func reset() {
        place = .discover
        kind = nil
        query = ""
        sort = .name
        waitingOnly = false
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
        case "firstParty": "Made by Modula"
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
         ProductHubKinds.singular(kind), ProductHubKinds.plural(kind)]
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
        products.filter { $0.installable || installed.contains($0.id) }
    }

    static func installedProducts(_ products: [CatalogueProduct], installed: Set<String>) -> [CatalogueProduct] {
        products.filter { installed.contains($0.id) }
    }

    static func discoverable(_ products: [CatalogueProduct], installed: Set<String>) -> [CatalogueProduct] {
        products.filter { $0.installable && !installed.contains($0.id) }
    }

    /// The one update definition, shared by the Hub, the detail page and
    /// the Modules Dock: both versions published and the registry version
    /// newer.
    static func hasUpdate(_ product: CatalogueProduct, installations: [String: ModuleInstallation]) -> Bool {
        guard let current = installations[product.id]?.version, let latest = product.latestVersion else { return false }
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
            } else if product.installable {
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
        switch product.installability?.status.lowercased() {
        case "coming_soon", "comingsoon": "Coming soon"
        case "quarantined": "Temporarily unavailable"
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
                subtitle: "Real records you cannot install yet — labelled, not dressed up.",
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
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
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
        HapticEngine.shared.play(.selection)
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
        .modulaHorizontalRail()
        .accessibilityIdentifier("product-hub.kinds")
    }

    private func chip(title: String, symbol: String, count: Int, kind: String?) -> some View {
        let isSelected = selected == kind
        return Button {
            HapticEngine.shared.play(.selection)
            onSelect(kind)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.caption.weight(.semibold))
                Text(title).font(.subheadline.weight(.semibold))
                if count > 0 {
                    Text("\(count)").font(.caption.weight(.bold).monospacedDigit()).opacity(0.7)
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
        .accessibilityIdentifier("product.\(item.id)")
    }

    private var accessibilityText: String {
        [item.name, ProductHubKinds.singular(item.kind), item.publisher.isEmpty ? nil : item.publisher,
         item.publisherVerified ? "verified publisher" : nil, item.stateLine]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private var cell: some View {
        HStack(spacing: 14) {
            artwork
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.headline).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Text(ProductHubKinds.singular(item.kind))
                    if !item.publisher.isEmpty {
                        Text("·")
                        Text(item.publisher).lineLimit(1)
                        if item.publisherVerified {
                            Image(systemName: "checkmark.seal.fill").accessibilityHidden(true)
                        }
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                if !item.summary.isEmpty {
                    Text(item.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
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
        let account = runtime.accountID ?? auth.account?.accountId
        let cached = moduleActivation.active(accountID: account, moduleId: id)?.version
        if let installed, cached != installed {
            navigation.open(.productHub(.module(id, .overview)))
            return
        }
        ProductHubRecents.note(id)
        navigation.open(.module(id, localPath: nil))
    }
}
