import Foundation

enum HomeLoadState: Equatable {
    case idle
    case loading
    case loaded
    case refreshing
    case loadingMore
    case failed(String)

    /// Only a feed that has never loaded loads itself on entry. A loaded
    /// feed may honestly be empty (a new Following feed is), and a failed
    /// feed already offers Try Again — neither should refetch, and flash a
    /// skeleton, every time Home is revisited or the feed is switched back to.
    var needsInitialLoad: Bool { self == .idle }
}

struct HomeFeedDisplayOptions: Equatable, Codable, Sendable {
    var mediaOnly = false
    var hideModules = false
}

struct HomeModeState: Equatable {
    var items: [SocialPost] = []
    var nextCursor: String?
    var hasMore = false
    var loadState: HomeLoadState = .idle
    var lastRefresh: Date?
    var lastError: String?
    var rankingVersion: String?
    var scrollAnchor: String?
    var newerAvailable = false
    /// What the "New posts" pill shows: how many posts arrived above the old top (nil when the
    /// old top post is no longer on the first page) and up to three of their authors.
    var newer: HomeNewerSummary?
    /// Set when the next page failed. The list end stays visible so the user can retry —
    /// the row `onAppear` that normally pages won't fire again for rows already on screen.
    var loadMoreError: String?
}

struct HomeNewerSummary: Equatable, Sendable {
    var count: Int?
    var authors: [SocialAuthor]

    /// "3 new posts", "1 new post", or "New posts" when the count isn't known.
    var title: String {
        guard let count, count > 0 else { return "New posts" }
        return count == 1 ? "1 new post" : "\(count) new posts"
    }

    static func make(previousFirstID: String, fresh: [SocialPost], maxAuthors: Int = 3) -> HomeNewerSummary {
        let index = fresh.firstIndex(where: { $0.id == previousFirstID })
        let newPosts = index.map { Array(fresh[..<$0]) } ?? fresh
        var seen = Set<String>()
        let authors = newPosts.compactMap(\.author).filter { seen.insert($0.id).inserted }
        return HomeNewerSummary(count: index, authors: Array(authors.prefix(maxAuthors)))
    }
}

extension HomeMode {
    /// Query value for `GET /v1/feed/home?mode=`.
    var apiQueryValue: String {
        switch self {
        case .following: "following"
        case .forYou: "forYou"
        case .modules: "modules"
        }
    }

    var heroTitle: String {
        switch self {
        case .following: "Your people, in focus."
        case .forYou: "More of what matters."
        case .modules: "Your tools, in motion."
        }
    }

    var heroSubtitle: String {
        switch self {
        case .following: "Following"
        case .forYou: "For You"
        case .modules: "Modules"
        }
    }

    var requiresAuth: Bool { self == .following }
}

/// Home feed switcher segments, backed by feed ids — the segments ARE the
/// feeds. The three Home modes are feeds with ids `following` / `for-you` /
/// `modules` (the `HomeMode` raw values); server feeds (Video, Discover,
/// Week Summary, community) join from `FeedsStore`. The switcher renders
/// whatever `segments(from:userUnpinned:)` returns, so no call site
/// hardcodes the three modes.
struct HomeFeedSegment: Identifiable, Hashable, Sendable {
    /// Feed id: the server feed id (`following`, `for-you`, `modules`,
    /// `video`, `discover`, `week-summary`, …).
    let id: String
    let title: String
    let symbol: String

    /// The social timeline behind this segment, if it is one of the three
    /// Home modes. Nil for server feeds (Video, Discover, …), whose items
    /// come from `FeedsStore`.
    var mode: HomeMode? { HomeMode(rawValue: id) }

    init(id: String, title: String, symbol: String) {
        self.id = id
        self.title = title
        self.symbol = symbol
    }

    init(mode: HomeMode) {
        self.init(id: mode.rawValue, title: mode.heroSubtitle, symbol: mode.feedSymbol)
    }

    init(feed: ModulaFeed) {
        self.init(id: feed.id, title: feed.title, symbol: feed.symbol)
    }

    /// The Video segment. Video is a server built-in (`built-ins.ts`); its
    /// title and symbol are recorded here so the launch segments exist
    /// before the feed list loads.
    static let video = HomeFeedSegment(id: "video", title: "Video", symbol: "play.rectangle")

    /// Segment for a feed id before the feed list has loaded (or while it
    /// fails): the six built-ins carry their static titles/symbols
    /// (server `built-ins.ts` — Discover and Week Summary are `curated`,
    /// so they share the `safari` symbol `ModulaFeed.symbol` gives them).
    /// Any other id keeps its id as the title with the generic symbol, so
    /// the segment never falls back to a different feed's segment — a
    /// deep-linked Video feed is Video while the list is still loading,
    /// not a duplicated For You.
    static func unloaded(id: String) -> HomeFeedSegment {
        switch id {
        case "following": return HomeFeedSegment(mode: .following)
        case "for-you": return HomeFeedSegment(mode: .forYou)
        case "modules": return HomeFeedSegment(mode: .modules)
        case "video": return video
        case "discover": return HomeFeedSegment(id: id, title: "Discover", symbol: "safari")
        case "week-summary": return HomeFeedSegment(id: id, title: "Week Summary", symbol: "safari")
        default: return HomeFeedSegment(id: id, title: id, symbol: "rectangle.stack")
        }
    }

    /// Segment membership for one feed, by the same derivation as
    /// `segments(from:userUnpinned:)` but without the For You fallback —
    /// the fallback keeps the bar non-empty, it is not membership. The
    /// pin controls in the Feeds sheet, list and detail header reflect
    /// this, not the server pin: the server seeds no pins, so a launch
    /// feed is a segment while showing as unpinned server-side.
    static func isMember(_ feed: ModulaFeed, in feeds: [ModulaFeed], userUnpinned: Set<String>) -> Bool {
        if userUnpinned.contains(feed.id) { return false }
        if HomeMode(rawValue: feed.id) != nil { return true }
        if feed.id == video.id { return feeds.contains(where: { $0.id == feed.id }) }
        return feed.pinned
    }

    /// Segments before the feed list has loaded: the three Home modes
    /// (built-ins, always available). Video joins once `GET /v1/feeds`
    /// confirms it exists.
    static let launch: [HomeFeedSegment] = HomeMode.allCases.map { HomeFeedSegment(mode: $0) }

    /// Segments for the switcher, from the loaded My Feeds list.
    ///
    /// Launch set: the three Home modes + Video, in that order. The server
    /// seeds no pins (a fresh account sees every built-in unpinned), so the
    /// launch set is a client default, not server state. A feed leaves the
    /// launch set only when the user unpins it (tracked in
    /// `FeedsStore.userUnpinnedFeedIDs`); any other pinned feed joins after
    /// it, in pin order, unless the user unpinned that one too. Unpinning
    /// everything falls back to For You alone,
    /// so the bar is never empty.
    static func segments(from feeds: [ModulaFeed], userUnpinned: Set<String>) -> [HomeFeedSegment] {
        var result: [HomeFeedSegment] = []
        for mode in HomeMode.allCases where !userUnpinned.contains(mode.rawValue) {
            result.append(HomeFeedSegment(mode: mode))
        }
        if feeds.contains(where: { $0.id == video.id }), !userUnpinned.contains(video.id) {
            result.append(video)
        }
        for feed in feeds where feed.pinned && !userUnpinned.contains(feed.id) && !result.contains(where: { $0.id == feed.id }) {
            result.append(HomeFeedSegment(feed: feed))
        }
        if result.isEmpty { result = [HomeFeedSegment(mode: .forYou)] }
        return result
    }

    /// Next / previous segment in the given list (no wrap-around). The
    /// collapsed feed pill's swipe uses this, mirroring
    /// `ShellQuickTab.neighbour`.
    func neighbour(_ step: Int, in segments: [HomeFeedSegment]) -> HomeFeedSegment? {
        guard let index = segments.firstIndex(of: self) else { return nil }
        let target = index + step
        return segments.indices.contains(target) ? segments[target] : nil
    }
}

/// Time-of-day greeting for the Home hero. The name comes from the signed-in profile;
/// the line and date are computed on device. Nothing here is a server metric.
enum HomeGreeting {
    static func line(for date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        return switch hour {
        case 5..<12: "Good morning,"
        case 12..<17: "Good afternoon,"
        case 17..<22: "Good evening,"
        default: "Good night,"
        }
    }

    static func symbol(for date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        return switch hour {
        case 5..<12: "sunrise.fill"
        case 12..<17: "sun.max.fill"
        case 17..<22: "sunset.fill"
        default: "moon.stars.fill"
        }
    }

    /// First token of the display name, otherwise the handle, otherwise a neutral greeting.
    static func name(displayName: String?, handle: String?) -> String {
        if let displayName {
            let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if let first = trimmed.split(whereSeparator: \.isWhitespace).first, !first.isEmpty {
                return String(first)
            }
        }
        if let handle {
            let trimmed = handle.trimmingCharacters(in: CharacterSet(charactersIn: "@").union(.whitespacesAndNewlines))
            if !trimmed.isEmpty { return trimmed }
        }
        return "there"
    }

    static func dateChip(_ date: Date, locale: Locale = .current) -> String {
        if locale == .current { return currentDateChipFormatter.string(from: date) }
        return dateChipFormatter(locale).string(from: date)
    }

    /// Home re-renders the greeting often; reuse the formatter for the current locale.
    nonisolated(unsafe) private static let currentDateChipFormatter = dateChipFormatter(.current)

    private static func dateChipFormatter(_ locale: Locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return formatter
    }
}
