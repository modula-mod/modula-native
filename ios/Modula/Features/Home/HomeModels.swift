import Foundation

enum HomeLoadState: Equatable {
    case idle
    case loading
    case loaded
    case refreshing
    case loadingMore
    case failed(String)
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

/// Home feed switcher segments, derived from feeds (single source).
/// v1 was the three Home modes, in Home order, keyed by their feed ids
/// (`following` / `for-you` / `modules` — the `HomeMode` raw values).
/// P3: pinned feeds from FeedsStore join this list — the switcher renders
/// whatever this list holds, so no call site hardcodes the three modes.
/// A segment's identity is its feed id (the server id); its title and
/// symbol come from the feed, or from the Home mode for the three built-in
/// timelines. `all` is the three modes (the fallback when no feeds have
/// loaded); `allSegments(feeds:)` is the live list.
struct HomeFeedSegment: Identifiable, Hashable, Sendable {
    /// Feed id: `following`, `for-you`, `modules`, a built-in id
    /// (`video`, `discover`, `week-summary`) or a custom-feed UUID.
    let feedID: String
    var id: String { feedID }
    var title: String
    var symbol: String

    /// The Home mode behind this segment, when it is one of the three
    /// social timelines; nil for a server feed (Video, Discover, custom).
    var mode: HomeMode? { HomeMode(rawValue: feedID) }

    init(mode: HomeMode) {
        self.feedID = mode.rawValue
        self.title = mode.heroSubtitle
        self.symbol = mode.feedSymbol
    }

    init(feed: ModulaFeed) {
        self.feedID = feed.id
        self.title = feed.title
        self.symbol = feed.symbol
    }

    init(feedID: String, title: String, symbol: String) {
        self.feedID = feedID
        self.title = title
        self.symbol = symbol
    }

    static let all: [HomeFeedSegment] = HomeMode.allCases.map { HomeFeedSegment(mode: $0) }

    /// The switcher list: the three Home modes first, then pinned feeds in
    /// pin order (Video, Discover, Week Summary, custom feeds), then Video
    /// when it is in My Feeds but unpinned — Video is the fourth launch
    /// segment (SPEC Q1), so it shows by default rather than hiding in
    /// the sheet. Unpinned feeds stay out of the bar; they live in the
    /// Feeds sheet and list until pinned.
    static func allSegments(feeds: [ModulaFeed]) -> [HomeFeedSegment] {
        var segments = HomeMode.allCases.map { HomeFeedSegment(mode: $0) }
        var seen = Set(segments.map(\.feedID))
        let pinned = feeds.filter(\.pinned)
        for feed in pinned where !seen.contains(feed.id) {
            segments.append(HomeFeedSegment(feed: feed))
            seen.insert(feed.id)
        }
        if let video = feeds.first(where: { $0.id == "video" }), !seen.contains(video.id) {
            segments.append(HomeFeedSegment(feed: video))
            seen.insert(video.id)
        }
        return segments
    }

    /// Next / previous segment in Home order (no wrap-around). The collapsed
    /// feed pill's swipe uses this, mirroring `ShellQuickTab.neighbour`.
    /// Defaults to the three-mode list; pass the live list when the pill
    /// must step through pinned feeds too.
    func neighbour(_ step: Int, in list: [HomeFeedSegment]? = nil) -> HomeFeedSegment? {
        let segments = list ?? Self.all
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
