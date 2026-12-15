import Foundation

/// Feeds as modules (design §1.1, Standard 2.1 `feeds` manifest group).
/// Custom feeds (P3, server migration 136) are user-created definitions
/// over public posts — they appear in this list alongside the built-ins,
/// with their owner, follow state and stored definition attached. Community
/// feed modules join the list in server phase 4 (`GET /v1/feeds/discover`);
/// until then the Discover New Feeds section hides itself rather than
/// faking a list — see FeedsScreen.
enum FeedKind: String, Hashable, Sendable {
    case algorithmic
    case curated
    case topic
    case following
    case video
    case unknown

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "algorithmic": self = .algorithmic
        case "curated": self = .curated
        case "topic": self = .topic
        case "following": self = .following
        case "video": self = .video
        default: self = .unknown
        }
    }
}

/// One row of `GET /v1/feeds` ("My Feeds", design §2). `installCount` is
/// null for built-ins — they are not installed through the marketplace —
/// and `installed` is always true for them. Community feeds (phase 4) fill
/// both in. Custom feeds carry their owner, follow state and stored
/// definition (the builder needs the definition to edit; the detail view
/// needs the owner to gate edit/delete and the follow state for follow).
/// New fields all have defaults so older call sites keep compiling.
struct ModulaFeed: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let description: String
    let icon: String?
    let kind: FeedKind
    let author: String
    var likeCount: Int
    var liked: Bool
    let installCount: Int?
    var pinned: Bool
    let installed: Bool
    var followed: Bool = false
    var followerCount: Int? = nil
    /// `var`, not `let`: a `let` with a default is excluded from the
    /// synthesized memberwise initializer, and the decoder passes the
    /// owner explicitly.
    var ownerAccountId: String? = nil
    var ranking: String? = nil
    var definition: CustomFeedDefinition? = nil

    /// Built-in ids are slugs; a custom feed id is a UUID, so it can never
    /// collide with one. A feed is custom when it has an owner, or when its
    /// id is not a known built-in.
    static let builtInIDs: Set<String> = ["discover", "following", "for-you", "video", "modules", "week-summary"]

    var isCustom: Bool { ownerAccountId != nil || !Self.builtInIDs.contains(id) }

    var followerCountLabel: String? {
        guard let followerCount, followerCount > 0 else { return nil }
        return followerCount == 1 ? "Followed by 1 user" : "Followed by \(followerCount) users"
    }

    /// The server sends no icon for built-ins; the symbol comes from the
    /// feed id first, then the kind, so a community feed with an icon name
    /// keeps its own while built-ins stay recognisable. An icon name this
    /// iOS cannot draw is no icon at all, so the kind answers instead of
    /// a blank slot.
    var symbol: String {
        switch id {
        case "discover": return "safari"
        case "following": return "person.2"
        case "for-you": return "sparkles"
        case "video": return "play.rectangle"
        case "modules": return "shippingbox"
        default: break
        }
        if let icon = ModulaSystemSymbol.existing(icon) { return icon }
        switch kind {
        case .algorithmic: return "sparkles"
        case .curated: return "safari"
        case .topic: return "tag"
        case .following: return "person.2"
        case .video: return "play.rectangle"
        case .unknown: return "rectangle.stack"
        }
    }

    var likeCountLabel: String? {
        guard likeCount > 0 else { return nil }
        return likeCount == 1 ? "Liked by 1 user" : "Liked by \(likeCount) users"
    }
}

enum FeedItemKind: String, Hashable, Sendable {
    case post
    case reel
    case trendingTopic = "trending-topic"
    case featuredModule = "featured-module"
    case suggestedProfile = "suggested-profile"
    case media
    case news
    case unknown

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "post": self = .post
        case "reel": self = .reel
        case "trending-topic": self = .trendingTopic
        case "featured-module": self = .featuredModule
        case "suggested-profile": self = .suggestedProfile
        case "media": self = .media
        case "news": self = .news
        default: self = .unknown
        }
    }
}

/// The payload is the DTO the client already knows how to render (design
/// §1.3) — no new rendering primitives. A payload that fails to decode is
/// dropped by the decoder, never rendered as a blank row.
enum FeedItemPayload: Hashable, Sendable {
    case post(SocialPost)
    case reel(Reel)
    case topic(DiscoverTopic)
    case featuredModule(DiscoverFeaturedModule)
    case profile(DiscoverPerson)
    case media(DiscoverPostMedia)
    case news(NewsItem)
}

/// One story of the Week Summary feed (`week-summary`: BBC sources only,
/// past 7 days). The server sends the RSS one-line description as plain
/// text — never publisher HTML (no sanitizer exists in the repo) — so the
/// card renders title + summary as plain `Text` only.
struct NewsItem: Hashable, Sendable {
    let title: String
    let sourceName: String
    let url: URL
    let imageURL: URL?
    let publishedAt: Date?
    let summary: String?
}

/// One timeline entry of `GET /v1/feeds/:feedId/items` (design §1.3).
struct FeedItem: Identifiable, Hashable, Sendable {
    let kind: FeedItemKind
    let id: String
    let rankScore: Double?
    let rankedAt: Date?
    let payload: FeedItemPayload

    /// Identity for lists: ids are only unique within a kind (featured
    /// modules are `featured-module:<index>`), so the kind disambiguates.
    var stableID: String { "\(kind.rawValue):\(id)" }
}

struct FeedPage: Hashable, Sendable {
    var items: [FeedItem]
    var nextCursor: String?
    var hasMore: Bool
    var feedId: String
    var ranking: String?
}

struct FeedLikeState: Hashable, Sendable {
    let feedId: String
    var liked: Bool
    var likeCount: Int
}

struct FeedFollowState: Hashable, Sendable {
    let feedId: String
    var followed: Bool
    var followerCount: Int
}

struct FeedPin: Hashable, Sendable {
    let feedId: String
    let moduleId: String?
    let position: Int
    let pinnedAt: Date?
}

enum FeedsPayloadDecoder {
    static func myFeeds(from value: JSONValue) -> [ModulaFeed] {
        let items = value.array ?? value["items"]?.array ?? value["feeds"]?.array ?? []
        return items.compactMap(feed)
    }

    static func feed(_ value: JSONValue) -> ModulaFeed? {
        guard let id = value["id"]?.string ?? value["feedId"]?.string else { return nil }
        return ModulaFeed(
            id: id,
            title: value["title"]?.string ?? value["name"]?.string ?? id,
            description: value["description"]?.string ?? "",
            icon: value["icon"]?.string,
            kind: FeedKind(parsing: value["kind"]?.string),
            author: value["author"]?.string ?? "Modula",
            likeCount: value["likeCount"]?.int ?? value["like_count"]?.int ?? 0,
            liked: value["liked"]?.bool ?? false,
            installCount: value["installCount"]?.int ?? value["install_count"]?.int,
            pinned: value["pinned"]?.bool ?? false,
            installed: value["installed"]?.bool ?? true,
            followed: value["followed"]?.bool ?? false,
            followerCount: value["followerCount"]?.int ?? value["follower_count"]?.int,
            ownerAccountId: value["ownerAccountId"]?.string ?? value["owner_account_id"]?.string,
            ranking: value["ranking"]?.string,
            definition: CustomFeedDefinition.decode(from: value["definition"])
        )
    }

    static func feedPage(from value: JSONValue) -> FeedPage {
        let items = (value["items"]?.array ?? value.array ?? []).compactMap(feedItem)
        let nextCursor = value["nextCursor"]?.string ?? value["next_cursor"]?.string
        let hasMore = value["hasMore"]?.bool ?? value["has_more"]?.bool ?? (nextCursor != nil)
        return FeedPage(
            items: items,
            nextCursor: nextCursor,
            hasMore: hasMore,
            feedId: value["feedId"]?.string ?? value["feed_id"]?.string ?? "",
            ranking: value["ranking"]?.string
        )
    }

    static func feedItem(from value: JSONValue) -> FeedItem? {
        let kind = FeedItemKind(parsing: value["kind"]?.string ?? value["type"]?.string)
        guard let id = value["id"]?.string else { return nil }
        guard let payload = decodePayload(kind: kind, value: value["payload"] ?? value) else { return nil }
        return FeedItem(
            kind: kind,
            id: id,
            rankScore: value["rankScore"]?.number ?? value["rank_score"]?.number,
            rankedAt: decodeDate(value["rankedAt"]?.string ?? value["ranked_at"]?.string),
            payload: payload
        )
    }

    private static func decodePayload(kind: FeedItemKind, value: JSONValue) -> FeedItemPayload? {
        switch kind {
        case .post:
            guard let post = SocialPayloadDecoder.post(value) else { return nil }
            return .post(post)
        case .reel:
            guard let reel = ReelPayloadDecoder.reel(value) else { return nil }
            return .reel(reel)
        case .trendingTopic:
            // Blank beats stale (Andrei, 2026-12-12): same rule as Discover.
            // Preview seeds keep score 0; only a positive computed score is
            // evidence anything is trending. Positive but old rows cannot be
            // aged native-side until the server sends computed-at or retires
            // them when the window is empty.
            guard let score = value["score"]?.number, score > 0,
                  let topic = DiscoverPayloadDecoder.topic(value) else { return nil }
            return .topic(topic)
        case .featuredModule:
            guard let module = DiscoverPayloadDecoder.featuredModule(value) else { return nil }
            return .featuredModule(module)
        case .suggestedProfile:
            guard let person = DiscoverPayloadDecoder.person(value) else { return nil }
            return .profile(person)
        case .media:
            guard let media = DiscoverPayloadDecoder.mediaItem(value) else { return nil }
            return .media(media)
        case .news:
            guard let news = newsItem(from: value) else { return nil }
            return .news(news)
        case .unknown:
            return nil
        }
    }

    /// News DTO (`title, sourceName, url, imageUrl, publishedAt, summary`).
    /// Title + a valid http(s) URL are required — without either the card
    /// has nothing to show or nowhere to go, so the item is dropped like
    /// any other undecodable payload. `imageUrl` / `publishedAt` / `summary`
    /// are optional; snake_case spellings are accepted like the rest of
    /// this decoder.
    static func newsItem(from value: JSONValue) -> NewsItem? {
        guard let title = value["title"]?.string, !title.isEmpty,
              let urlString = value["url"]?.string,
              let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return nil }
        let imageURL = (value["imageUrl"]?.string ?? value["image_url"]?.string)
            .flatMap(URL.init(string:))
        return NewsItem(
            title: title,
            sourceName: value["sourceName"]?.string ?? value["source_name"]?.string ?? "",
            url: url,
            imageURL: imageURL,
            publishedAt: decodeDate(value["publishedAt"]?.string ?? value["published_at"]?.string),
            summary: value["summary"]?.string
        )
    }

    static func likeState(from value: JSONValue) -> FeedLikeState? {
        guard let feedId = value["feedId"]?.string ?? value["feed_id"]?.string else { return nil }
        return FeedLikeState(
            feedId: feedId,
            liked: value["liked"]?.bool ?? false,
            likeCount: value["likeCount"]?.int ?? value["like_count"]?.int ?? 0
        )
    }

    /// Follow state from `POST/DELETE /v1/feeds/:feedId/follow`
    /// (`{feedId, followed, followerCount}`). Built-ins cannot be followed,
    /// so this only ever arrives for custom feeds.
    static func followState(from value: JSONValue) -> FeedFollowState? {
        guard let feedId = value["feedId"]?.string ?? value["feed_id"]?.string else { return nil }
        return FeedFollowState(
            feedId: feedId,
            followed: value["followed"]?.bool ?? false,
            followerCount: value["followerCount"]?.int ?? value["follower_count"]?.int ?? 0
        )
    }

    static func pin(from value: JSONValue) -> FeedPin? {
        guard let feedId = value["feedId"]?.string ?? value["feed_id"]?.string else { return nil }
        return FeedPin(
            feedId: feedId,
            moduleId: value["moduleId"]?.string ?? value["module_id"]?.string,
            position: value["position"]?.int ?? 0,
            pinnedAt: decodeDate(value["pinnedAt"]?.string ?? value["pinned_at"]?.string)
        )
    }

    static func decodeDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        return ModulaISODate.parse(raw)
    }
}
