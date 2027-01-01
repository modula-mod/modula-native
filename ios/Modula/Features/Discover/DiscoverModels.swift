import Foundation

enum DiscoverLoadState: Equatable {
    case idle
    case loading
    case loaded
    case refreshing
    case loadingMore
    case failed(String)

    /// Only a scope that has never loaded loads itself on entry: a loaded
    /// scope may honestly be empty, and a failed one offers Try Again.
    var needsInitialLoad: Bool { self == .idle }
}

struct DiscoverPerson: Identifiable, Hashable, Sendable {
    let id: String
    let handle: String
    let displayName: String
    let kind: String?
    let bio: String?
    let avatarURL: URL?
    let followerCount: Int?
    let followingCount: Int?
    let postCount: Int?
    let isFollowing: Bool
    let followsViewer: Bool
    let isVerified: Bool
    var verification: VerificationBadge = .unverified
    let joinedAt: Date?
    /// Company Pages (DESIGN §§1.3, 2.4, 5): additive — decoded only
    /// when the payload carries them (profile-sourced lists do; the
    /// search index result does not, so search rows render the badge /
    /// page marker only when a future contract supplies them — never
    /// invented). `page` drives the truthful "Page" kind marker in
    /// people rows.
    var page: ProfilePageBlock? = nil
    var affiliations: [AffiliationByline] = []

    /// The badge to render. The server's `verification` object wins; a legacy
    /// `isVerified: true` person falls back to the standard blue seal.
    var effectiveBadge: VerificationBadge {
        verification.isVerified ? verification : (isVerified ? .legacyVerified : .unverified)
    }

    var initials: String {
        let parts = displayName.split(separator: " ")
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        return String(displayName.prefix(2)).uppercased()
    }

    var routeID: String { handle.isEmpty ? id : handle }

    var usefulness: Int {
        var score = 0
        if let bio, !bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 4 }
        if (postCount ?? 0) > 0 { score += 3 }
        if (followerCount ?? 0) > 0 { score += 2 }
        return score
    }
}

enum FollowState: String, Hashable, Sendable {
    case none
    case following
    case requested

    var title: String {
        switch self {
        case .none: "Follow"
        case .following: "Following"
        case .requested: "Requested"
        }
    }
}

extension DiscoverPerson {
    var followState: FollowState { isFollowing ? .following : .none }
}

struct DiscoverTopic: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let postCount: Int?
    let summary: String?

    var query: String { label }

    var postCountLabel: String? {
        guard let postCount else { return nil }
        return Self.formatCount(postCount) + (postCount == 1 ? " post" : " posts")
    }

    static func formatCount(_ value: Int) -> String {
        let posix = Locale(identifier: "en_US_POSIX")
        if value >= 10_000 {
            return String(format: "%.1fK", locale: posix, Double(value) / 1_000).replacingOccurrences(of: ".0K", with: "K")
        }
        if value >= 1_000 {
            return String(format: "%.1fK", locale: posix, Double(value) / 1_000)
        }
        return "\(value)"
    }
}

enum DiscoverPostKind: String, Hashable, Sendable {
    case text, media, image, video, link, unknown

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "text": self = .text
        case "media": self = .media
        case "image", "photo": self = .image
        case "video": self = .video
        case "link": self = .link
        default: self = .unknown
        }
    }
}

struct DiscoverPostMedia: Hashable, Sendable {
    let url: URL?
    let altText: String?
    let colour: String?
    let title: String?
}

struct DiscoverPost: Identifiable, Hashable, Sendable {
    let id: String
    let author: DiscoverPerson?
    let createdAt: Date?
    let text: String?
    let kind: DiscoverPostKind
    let media: DiscoverPostMedia?
    let likeCount: Int?
    let replyCount: Int?
    let audience: String?
}

struct DiscoverFeaturedModule: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let status: String?
    let catalogueID: String?
}

struct DiscoverDashboard: Hashable, Sendable {
    var people: [DiscoverPerson]
    var topics: [DiscoverTopic]
    var posts: [DiscoverPost]
    var featuredModules: [DiscoverFeaturedModule]
    var media: [DiscoverPostMedia]
    var reels: [Reel]
}

struct DiscoverPage<Item: Hashable & Sendable>: Hashable, Sendable {
    var items: [Item]
    var nextCursor: String?
}

typealias PeoplePage = DiscoverPage<DiscoverPerson>
typealias TopicsPage = DiscoverPage<DiscoverTopic>
typealias PostsPage = DiscoverPage<DiscoverPost>
typealias ModulesPage = DiscoverPage<CatalogueProduct>

// MARK: - P10 — hashtags, Explore, "Your Algorithm"

/// P10 — hashtag identity. Tags arrive as "#Modula", "Modula" or "modula" from post
/// text, trending topics and deep links; the timeline is keyed by one form.
/// A topic IS a hashtag in Modula (no separate topic store), so topic preferences
/// use the same normalised key.
enum HashtagTag {
    // Compiled once, as in TrendingTagCounter: hashtags(in:) runs per
    // Explore post and reel matched against the person's preferences.
    // Unicode-aware: tags may contain letters beyond ASCII (e.g. #București).
    nonisolated(unsafe) private static let regex = try? NSRegularExpression(pattern: "#([\\p{L}\\p{N}_]+)")

    static func normalized(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .lowercased()
    }

    static func display(_ raw: String) -> String { "#\(normalized(raw))" }

    static func isValid(_ raw: String) -> Bool { !normalized(raw).isEmpty }

    /// Hashtags embedded in post text / reel captions, normalised and de-duplicated.
    /// Used to match "Your Algorithm" preferences against Explore items.
    static func hashtags(in text: String?) -> [String] {
        guard var text, !text.isEmpty else { return [] }
        // Find 253a B1: a hidden tag must not drive "Your Algorithm"
        // matching for a post or a reel.
        text = ModulaRichText.redactingHiddenContent(in: text)
        var seen = Set<String>()
        var out: [String] = []
        guard let regex else { return [] }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let tag = normalized(String(text[range]))
            if !tag.isEmpty, seen.insert(tag).inserted { out.append(tag) }
        }
        return out
    }
}

extension DiscoverTopic {
    /// Dashboard trending topics arrive with a hashtag label ("#modula") and a
    /// slug-like id ("topic-tag-modula"); the topic's hashtag is the id slug when
    /// it carries one, else the label with whitespace stripped. Only for dashboard
    /// trending topics — curated topic feeds (GET /v1/topics) are keyed by slug
    /// and open their own feed, not a hashtag timeline.
    var hashtagTag: String {
        // Longest prefix first: worker rows are "topic-tag-<tag>", and
        // stripping only "topic-" would open the hashtag "tag-<tag>".
        for prefix in ["topic-tag-", "topic-"] where id.hasPrefix(prefix) {
            let slug = String(id.dropFirst(prefix.count))
            if HashtagTag.isValid(slug) { return HashtagTag.normalized(slug) }
        }
        let compact = label.filter { !$0.isWhitespace }
        return HashtagTag.normalized(compact)
    }
}

/// P10 — one hashtag timeline, keyed by normalised tag in `DiscoverStore`.
struct HashtagTimelineState: Equatable {
    /// Normalised tag (no '#', lowercased).
    var tag: String
    var items: [DiscoverPost] = []
    var nextCursor: String?
    var postCount: Int?
    /// Follow state from the server timeline (`hashtag.followed`); nil while the
    /// timeline came from the search fallback, which carries no follow state.
    var followed: Bool? = nil
    var followerCount: Int? = nil
    var loadState: DiscoverLoadState = .idle
    var lastError: String?
    var lastRefresh: Date?
}

/// P10 — one curated topic feed, keyed by slug in `DiscoverStore`.
struct TopicFeedState: Equatable {
    /// Server topic-feed slug (e.g. "stem", "local").
    var slug: String
    var topic: DiscoverTopic? = nil
    var items: [DiscoverPost] = []
    var nextCursor: String?
    var loadState: DiscoverLoadState = .idle
    var lastError: String?
    var lastRefresh: Date?
}

/// P10 — one Explore grid item: a media post or a reel, both with an image to show.
enum ExploreItem: Identifiable, Hashable, Sendable {
    case post(DiscoverPost)
    case reel(Reel)

    var id: String {
        switch self {
        case .post(let post): "post.\(post.id)"
        case .reel(let reel): "reel.\(reel.id)"
        }
    }

    var imageURL: URL? {
        switch self {
        case .post(let post): post.media?.url
        case .reel(let reel): reel.media?.posterURL ?? reel.media?.url
        }
    }

    var colour: String? {
        switch self {
        case .post(let post): post.media?.colour
        case .reel(let reel): reel.posterColor
        }
    }

    var isVideo: Bool {
        switch self {
        case .post(let post): post.kind == .video
        case .reel: true
        }
    }

    var createdAt: Date? {
        switch self {
        case .post(let post): post.createdAt
        case .reel(let reel): reel.createdAt
        }
    }

    var likeCount: Int {
        switch self {
        case .post(let post): post.likeCount ?? 0
        case .reel(let reel): reel.engagement.likeCount
        }
    }

    var replyCount: Int {
        switch self {
        case .post(let post): post.replyCount ?? 0
        case .reel(let reel): reel.engagement.replyCount
        }
    }

    /// Hashtags this item is about, for "Your Algorithm" matching.
    var hashtags: [String] {
        switch self {
        case .post(let post): HashtagTag.hashtags(in: post.text)
        case .reel(let reel): HashtagTag.hashtags(in: reel.caption)
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .post(let post): post.media?.altText ?? post.text.map { ModulaRichText.plainText($0) } ?? "Post"
        case .reel(let reel): "Reel by \(reel.creator.displayName)"
        }
    }
}

typealias ExplorePage = DiscoverPage<ExploreItem>

/// P10 — hashtag metadata from the server timeline (`HashtagTimelineDto`).
/// `postCount` lives here, nested under `hashtag` — never top-level.
struct HashtagInfo: Sendable, Equatable {
    var tag: String
    var postCount: Int
    var followerCount: Int
    var followed: Bool
    var relatedTags: [RelatedTag]
}

struct RelatedTag: Sendable, Equatable, Hashable {
    var tag: String
    var uses: Int
}

/// P10 — hashtag timeline page: a `FeedPage` of posts plus the server's hashtag
/// metadata. `postCount` is `hashtag.postCount`, read from the nested object.
struct HashtagTimelinePage: Sendable {
    var posts: PostsPage
    var hashtag: HashtagInfo?

    var postCount: Int? { hashtag?.postCount }
}

/// P10 — one hashtag the viewer follows (`GET /v1/hashtags/following`).
struct FollowedHashtag: Sendable, Equatable, Hashable {
    var tag: String
    var followerCount: Int
    var followedAt: String?
}

/// P10 — follow state returned by POST/DELETE `/v1/hashtags/:tag/follow`.
struct HashtagFollowState: Sendable, Equatable {
    var tag: String
    var followed: Bool
    var followerCount: Int
}

struct ExploreState: Equatable {
    var items: [ExploreItem] = []
    var nextCursor: String?
    var loadState: DiscoverLoadState = .idle
    var lastError: String?
    var lastRefresh: Date?
}

/// P10 — Explore ranking.
///
/// The server ranks Explore (`GET /v1/discover/explore`, ranking-v1 adjusted by
/// the viewer's "Your Algorithm" controls) and the store uses that order verbatim.
/// `rank` is the on-device fallback for the dashboard payload only, and
/// `applyingPreferences` is an optimistic local pass applied right after the
/// viewer changes a preference — the next Explore refresh replaces it with the
/// server order, which already enforces the preference.
///
/// Score: engagement first (likes + 2× replies), recency second (newer wins ties).
/// Preferences: hidden items are removed, "more" items sort first, "less" items
/// sort last. The sort is stable, so paging appends never reshuffle what is
/// already on screen.
enum ExploreRanking {
    static func rank(_ items: [ExploreItem]) -> [ExploreItem] {
        items.enumerated().sorted { lhs, rhs in
            let lhsScore = score(lhs.element)
            let rhsScore = score(rhs.element)
            if lhsScore != rhsScore { return lhsScore > rhsScore }
            let lhsDate = lhs.element.createdAt ?? .distantPast
            let rhsDate = rhs.element.createdAt ?? .distantPast
            if lhsDate != rhsDate { return lhsDate > rhsDate }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    static func applyingPreferences(_ items: [ExploreItem], preferences: [String: TopicPreference]) -> [ExploreItem] {
        guard !preferences.isEmpty else { return items }
        let visible = items.filter { item in
            !item.hashtags.contains { preferences[HashtagTag.normalized($0)] == .hidden }
        }
        return visible.enumerated().sorted { lhs, rhs in
            let lhsBoost = boost(lhs.element, preferences: preferences)
            let rhsBoost = boost(rhs.element, preferences: preferences)
            if lhsBoost != rhsBoost { return lhsBoost > rhsBoost }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Local fallback source: reels + media posts from the dashboard payload.
    /// Reels and posts are ranked together by `rank(_:)` at the call site.
    static func localItems(reels: [Reel], posts: [DiscoverPost]) -> [ExploreItem] {
        var seen = Set<String>()
        var out: [ExploreItem] = []
        for reel in reels where reel.media?.url != nil || reel.media?.posterURL != nil {
            if seen.insert("reel.\(reel.id)").inserted { out.append(.reel(reel)) }
        }
        for post in posts where post.media?.url != nil {
            if seen.insert("post.\(post.id)").inserted { out.append(.post(post)) }
        }
        return out
    }

    private static func score(_ item: ExploreItem) -> Int {
        item.likeCount + 2 * item.replyCount
    }

    private static func boost(_ item: ExploreItem, preferences: [String: TopicPreference]) -> Int {
        var boost = 0
        for tag in item.hashtags {
            switch preferences[HashtagTag.normalized(tag)] {
            case .more: boost += 1
            case .less: boost -= 1
            default: break
            }
        }
        return boost
    }
}

struct SearchHit: Identifiable, Hashable, Sendable {
    let id: String
    let entityType: String
    let title: String
    let excerpt: String?
    let score: Double?
    let handle: String?
    let person: DiscoverPerson?
    let post: DiscoverPost?
    let moduleID: String?
    let topic: DiscoverTopic?

    var destination: AppRoute? {
        switch entityType {
        case "profile":
            let routeID = person?.routeID ?? handle ?? id
            return .profile(routeID, .overview)
        case "post":
            return .post(id, .root)
        case "module", "module-release":
            if let moduleID { return .productHub(.module(moduleID, .overview)) }
            return nil
        default:
            return nil
        }
    }

    static func from(topic: DiscoverTopic) -> SearchHit {
        SearchHit(
            id: topic.id,
            entityType: "topic",
            title: topic.label,
            excerpt: topic.postCountLabel,
            score: topic.postCount.map(Double.init),
            handle: nil,
            person: nil,
            post: nil,
            moduleID: nil,
            topic: topic
        )
    }
}

/// Find 489: one way back from a zero-results search. The count was
/// made server-side only after the same audience, block and
/// entitlement checks a returned result passes; `countIsExact` false
/// means the count is a floor. The client never counts anything
/// itself and never shows an option it cannot actually apply.
struct SearchRecoveryOption: Hashable, Sendable, Identifiable {
    let remove: String
    let value: String?
    let count: Int
    let countIsExact: Bool
    var id: String { "\(remove)|\(value ?? "")" }

    var countLabel: String {
        let noun = count == 1 && countIsExact ? "result" : "results"
        return countIsExact ? "\(count) \(noun)" : "at least \(count) \(noun)"
    }
}

struct SearchPage: Hashable, Sendable {
    var results: [SearchHit]
    var nextCursor: String?
    /// The server's acknowledgement of an ephemeral (no-history) search:
    /// true only when it honoured the request and recorded no recent.
    /// Nil means a server too old to know the field, which ignores it and
    /// records as usual — callers that promised privacy must say so.
    var ephemeral: Bool? = nil
    /// Find 489: nil on a server too old to answer, or when the search
    /// found something; an empty array is the server saying no wider
    /// search it checked would show this identity anything either.
    var recovery: [SearchRecoveryOption]? = nil
}

struct PeopleFilters: Equatable, Hashable, Sendable {
    var followingOnly = false
    var newestFirst = false

    var isActive: Bool { followingOnly || newestFirst }
}

struct PostFilters: Equatable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case all, text, media, links
        var id: Self { self }
        var title: String {
            switch self {
            case .all: "All"
            case .text: "Text"
            case .media: "Photos"
            case .links: "Links"
            }
        }
    }

    var kind: Kind = .all
    var isActive: Bool { kind != .all }
}

struct ModuleFilters: Equatable, Hashable, Sendable {
    var installedOnly = false
    var firstPartyOnly = false
    var compatibleOnly = false

    var isActive: Bool { installedOnly || firstPartyOnly || compatibleOnly }
}

struct TopicFilters: Equatable, Hashable, Sendable {
    var isActive: Bool { false }
}

enum DiscoverPayloadDecoder {
    static func dashboard(from value: JSONValue) -> DiscoverDashboard {
        let people = (value["suggestedProfiles"]?.array ?? []).compactMap(person)
        // Only worker-computed topics are trending. The server's preview
        // seeds ("Profile OS", 1,840 posts and friends) were hand-written
        // with invented counts and keep the migration default score of 0;
        // the trending pass always writes a positive decayed score and an
        // honest post count, and it leaves the seeds in place when the
        // window holds no hashtagged posts. A topic with no computed score
        // is not evidence of anything trending, so it is not shown.
        let topics = (value["trendingTopics"]?.array ?? []).compactMap { entry -> DiscoverTopic? in
            guard let score = entry["score"]?.number, score > 0 else { return nil }
            return topic(entry)
        }
        let featured = (value["featuredModules"]?.array ?? []).compactMap(featuredModule)
        let media = (value["media"]?.array ?? []).compactMap(mediaItem)
        let reels = (value["reels"]?.array ?? []).compactMap(ReelPayloadDecoder.reel)
        return DiscoverDashboard(people: people, topics: topics, posts: [], featuredModules: featured, media: media, reels: reels)
    }

    static func searchPage(from value: JSONValue) -> SearchPage {
        let results = (value["results"]?.array ?? []).compactMap(searchHit)
        let cursor = value["nextCursor"]?.string ?? value["next_cursor"]?.string
        let recovery = value["recovery"]?["options"]?.array?.compactMap { option -> SearchRecoveryOption? in
            guard let remove = option["remove"]?.string,
                  let count = option["count"]?.int, count > 0 else { return nil }
            return SearchRecoveryOption(remove: remove, value: option["value"]?.string,
                                        count: count, countIsExact: option["countIsExact"]?.bool ?? false)
        }
        return SearchPage(results: results, nextCursor: cursor, ephemeral: value["ephemeral"]?.bool, recovery: recovery)
    }

    static func postsPage(from value: JSONValue) -> PostsPage {
        let items: [JSONValue]
        if let array = value.array { items = array }
        else { items = value["items"]?.array ?? value["posts"]?.array ?? [] }
        let cursor = value["nextCursor"]?.string ?? value["next_cursor"]?.string
        return PostsPage(items: items.compactMap(post), nextCursor: cursor)
    }

    /// P10 — one `FeedPage` of posts: the shape `GET /v1/hashtags/:tag` and
    /// `GET /v1/topics/:slug/items` both return. Items are `FeedItem`s — the post
    /// lives inside `payload`, never bare. Paging is the `FeedPage` cursor
    /// (`nextCursor` / `hasMore`), same as every other feed.
    static func feedPostsPage(from value: JSONValue) -> PostsPage {
        let items: [JSONValue]
        if let array = value.array { items = array }
        else { items = value["items"]?.array ?? value["posts"]?.array ?? [] }
        let cursor = value["nextCursor"]?.string ?? value["next_cursor"]?.string
        let posts = items.compactMap { item -> DiscoverPost? in
            if let payload = item["payload"] { return post(payload) }
            return post(item)
        }
        return PostsPage(items: posts, nextCursor: cursor)
    }

    /// P10 — hashtag timeline page (server #364, canonical):
    /// `GET /v1/hashtags/:tag` → `HashtagTimelinePage` = `FeedPage` + `hashtag`.
    /// Items unwrap `FeedItem.payload` into the existing post model; the count
    /// comes from the nested `hashtag.postCount`, never a top-level `postCount`.
    /// There is no `/v1/hashtags/:tag/posts` route — it 404s.
    static func hashtagTimelinePage(from value: JSONValue) -> HashtagTimelinePage {
        let hashtagValue = value["hashtag"]
        let hashtag: HashtagInfo? = hashtagValue.map { hashtag in
            HashtagInfo(
                tag: hashtag["tag"]?.string ?? "",
                postCount: hashtag["postCount"]?.int ?? hashtag["post_count"]?.int ?? 0,
                followerCount: hashtag["followerCount"]?.int ?? hashtag["follower_count"]?.int ?? 0,
                followed: hashtag["followed"]?.bool ?? false,
                relatedTags: (hashtag["relatedTags"]?.array ?? hashtag["related_tags"]?.array ?? []).compactMap { related in
                    guard let tag = related["tag"]?.string else { return nil }
                    return RelatedTag(tag: tag, uses: related["uses"]?.int ?? 0)
                }
            )
        }
        return HashtagTimelinePage(posts: feedPostsPage(from: value), hashtag: hashtag)
    }

    /// P10 — one hashtag follow state (`POST|DELETE /v1/hashtags/:tag/follow`).
    static func hashtagFollowState(from value: JSONValue) -> HashtagFollowState? {
        guard let tag = value["tag"]?.string else { return nil }
        return HashtagFollowState(
            tag: tag,
            followed: value["followed"]?.bool ?? false,
            followerCount: value["followerCount"]?.int ?? value["follower_count"]?.int ?? 0
        )
    }

    /// P10 — followed hashtags (`GET /v1/hashtags/following` → `{ items: [...] }`).
    static func followedHashtags(from value: JSONValue) -> [FollowedHashtag] {
        let items = value["items"]?.array ?? value.array ?? []
        return items.compactMap { item in
            guard let tag = item["tag"]?.string else { return nil }
            return FollowedHashtag(
                tag: tag,
                followerCount: item["followerCount"]?.int ?? item["follower_count"]?.int ?? 0,
                followedAt: item["followedAt"]?.string ?? item["followed_at"]?.string
            )
        }
    }

    /// P10 — one curated topic feed (server `TopicFeedDto`, `GET /v1/topics` and
    /// `GET /v1/topics/:slug`): `{ slug, title, description, icon, kind, tags,
    /// requiresLocation, sortOrder }`. The slug is the id; the list carries no
    /// post count, so the detail fetches its items separately.
    static func topicFeed(_ value: JSONValue) -> DiscoverTopic? {
        let slug = value["slug"]?.string
        let title = value["title"]?.string ?? value["label"]?.string ?? value["name"]?.string
        guard let slug, let title else { return nil }
        return DiscoverTopic(
            id: slug,
            label: title,
            postCount: nil,
            summary: value["description"]?.string ?? value["summary"]?.string
        )
    }

    /// P10 — topic-feed list (`GET /v1/topics` → `{ items: [TopicFeedDto] }`).
    static func topicFeeds(from value: JSONValue) -> [DiscoverTopic] {
        (value["items"]?.array ?? value.array ?? []).compactMap(topicFeed)
    }

    /// P10 — Explore page (server #364, canonical): `GET /v1/discover/explore`
    /// returns an `ExploreGridPage` of cells (`{ kind, id, media, post }`).
    /// The live server sends the cells under `items` (the `CursorPage` shape);
    /// `cells` is accepted as a tolerance for the documented spelling.
    ///
    /// When `cell.kind == 'post'`, the post is unwrapped from `cell.post` and
    /// the tile is laid out from `cell.media` only — the `post` key is never
    /// routed into the reel decoder (that misrouting rendered image posts as
    /// broken reels). The full post is only needed on tap-through, when post
    /// detail loads it by id. `kind == 'reel'` cells decode as reels.
    static func explorePage(from value: JSONValue) -> ExplorePage {
        let raw: [JSONValue]
        if let array = value.array { raw = array }
        else { raw = value["items"]?.array ?? value["cells"]?.array ?? value["posts"]?.array ?? [] }
        let items: [ExploreItem] = raw.compactMap(exploreCell)
        let cursor = value["nextCursor"]?.string ?? value["next_cursor"]?.string
        return ExplorePage(items: items, nextCursor: cursor)
    }

    /// P10 — one Explore grid cell, decoded by its `kind` only.
    static func exploreCell(_ value: JSONValue) -> ExploreItem? {
        switch value["kind"]?.string?.lowercased() {
        case "post":
            guard let postValue = value["post"] else { return nil }
            return explorePostCell(postValue, mediaValue: value["media"])
        case "reel":
            guard let reel = ReelPayloadDecoder.reel(value) else { return nil }
            return .reel(reel)
        default:
            // Tolerant: cells without a kind, and bare post objects (pre-P10 shape).
            if let postValue = value["post"] {
                return explorePostCell(postValue, mediaValue: value["media"])
            }
            if value["creator"] != nil, let reel = ReelPayloadDecoder.reel(value) {
                return .reel(reel)
            }
            if let post = post(value) { return .post(post) }
            return nil
        }
    }

    /// P10 — a `kind == 'post'` cell: unwrap `cell.post` (a `SocialPostDto`)
    /// and lay the tile out from `cell.media` (the server's first ready media
    /// block). The media kind decides image vs video — a video post is still a
    /// post, never a reel.
    static func explorePostCell(_ postValue: JSONValue, mediaValue: JSONValue?) -> ExploreItem? {
        guard var post = post(postValue) else { return nil }
        if let mediaValue, let summary = exploreCellMedia(mediaValue) {
            post = DiscoverPost(
                id: post.id, author: post.author, createdAt: post.createdAt, text: post.text,
                kind: summary.kind, media: summary.media,
                likeCount: post.likeCount, replyCount: post.replyCount, audience: post.audience
            )
        }
        return .post(post)
    }

    /// P10 — one Explore cell media summary (server `ExploreGridMediaDto`):
    /// `{ id, kind: 'image' | 'video', url, colour, aspectRatio, altText }`.
    /// Null media means the post has no ready media block — the tile falls back
    /// to the post's own media, if any.
    static func exploreCellMedia(_ value: JSONValue) -> (kind: DiscoverPostKind, media: DiscoverPostMedia)? {
        guard let urlString = value["url"]?.string, let url = URL(string: urlString) else { return nil }
        let kind: DiscoverPostKind = value["kind"]?.string?.lowercased() == "video" ? .video : .image
        let media = DiscoverPostMedia(
            url: url,
            altText: value["altText"]?.string ?? value["alt_text"]?.string,
            colour: value["colour"]?.string ?? value["color"]?.string,
            title: value["altText"]?.string ?? value["alt_text"]?.string
        )
        return (kind: kind, media: media)
    }

    static func person(_ value: JSONValue) -> DiscoverPerson? {
        let id = value["id"]?.string ?? value["accountId"]?.string ?? value["userId"]?.string
        let handle = value["handle"]?.string ?? value["primaryHandle"]?.string
        guard let id else { return nil }
        let display = value["displayName"]?.string ?? value["name"]?.string ?? handle ?? "Member"
        let verified = !(value["identityClaims"]?.array ?? []).isEmpty
            || value["verified"]?.bool == true
        let badge = VerificationBadge.from(payload: value)
        return DiscoverPerson(
            id: id,
            handle: handle ?? id,
            displayName: display,
            kind: value["kind"]?.string,
            bio: emptyToNil(value["bio"]?.string),
            avatarURL: (value["avatarUrl"]?.string ?? value["avatar"]?.string).flatMap(URL.init(string:)),
            followerCount: value["followerCount"]?.int ?? value["follower_count"]?.int,
            followingCount: value["followingCount"]?.int ?? value["following_count"]?.int,
            postCount: value["postCount"]?.int ?? value["post_count"]?.int,
            isFollowing: value["isFollowing"]?.bool ?? false,
            followsViewer: value["followsViewer"]?.bool ?? false,
            isVerified: badge.isVerified || verified,
            verification: badge,
            joinedAt: decodeDate(value["joinedAt"]?.string ?? value["joined_at"]?.string),
            page: ProfilePageBlock.from(value["page"]),
            affiliations: AffiliationByline.decodeList(value["affiliations"])
        )
    }

    static func topic(_ value: JSONValue) -> DiscoverTopic? {
        let label = value["label"]?.string ?? value["name"]?.string ?? value["title"]?.string
        let id = value["id"]?.string ?? label
        guard let id, let label else { return nil }
        return DiscoverTopic(
            id: id,
            label: label,
            postCount: value["postCount"]?.int ?? value["post_count"]?.int,
            summary: value["description"]?.string ?? value["summary"]?.string
        )
    }

    static func post(_ value: JSONValue) -> DiscoverPost? {
        let id = value["id"]?.string ?? value["postId"]?.string
        guard let id else { return nil }
        let author = value["author"].flatMap(person)
        let mediaValue = value["media"]
        let media: DiscoverPostMedia?
        if let mediaValue {
            if let first = mediaValue.array?.first {
                media = mediaItem(first)
            } else {
                media = mediaItem(mediaValue)
            }
        } else {
            media = nil
        }
        return DiscoverPost(
            id: id,
            author: author,
            createdAt: decodeDate(value["createdAt"]?.string ?? value["created_at"]?.string),
            text: emptyToNil(value["text"]?.string ?? value["caption"]?.string),
            kind: DiscoverPostKind(parsing: value["kind"]?.string ?? value["type"]?.string),
            media: media,
            likeCount: value["likeCount"]?.int ?? value["like_count"]?.int,
            replyCount: value["replyCount"]?.int ?? value["reply_count"]?.int,
            audience: value["audience"]?.string
        )
    }

    static func featuredModule(_ value: JSONValue) -> DiscoverFeaturedModule? {
        let name = value["name"]?.string
        let rawID = value["id"]?.string ?? value["moduleId"]?.string
        guard let rawID, let name else { return nil }
        let declared = value["moduleId"]?.string
            ?? value["catalogueId"]?.string
            ?? value["canonicalModuleId"]?.string
        let catalogueID: String?
        if let declared, declared.contains(".") {
            catalogueID = declared
        } else if rawID.contains(".") {
            catalogueID = rawID
        } else {
            catalogueID = nil
        }
        return DiscoverFeaturedModule(id: rawID, name: name, status: value["status"]?.string, catalogueID: catalogueID)
    }

    /// First media reference on a search hit, if the index ever sends one:
    /// `media` (object or array) or `content` attachment blocks, at the top
    /// level or inside `metadata`. Attachment blocks use `originalURL`.
    static func searchHitMedia(_ value: JSONValue, _ meta: JSONValue?) -> DiscoverPostMedia? {
        for source in [value["media"], meta?["media"], value["content"], meta?["content"]] {
            guard let source else { continue }
            let entries = source.array ?? [source]
            for entry in entries {
                let item = entry["attachment"] ?? entry
                if let media = mediaItem(item) , media.url != nil { return media }
                let url = (item["originalURL"]?.string ?? item["originalUrl"]?.string
                           ?? item["previewURL"]?.string ?? item["thumbnailURL"]?.string)
                    .flatMap(URL.init(string:))
                if let url {
                    return DiscoverPostMedia(url: url, altText: item["altText"]?.string ?? entry["caption"]?.string,
                                             colour: nil, title: item["title"]?.string ?? item["filename"]?.string)
                }
            }
        }
        return nil
    }

    static func mediaItem(_ value: JSONValue) -> DiscoverPostMedia? {
        let url = value["url"]?.string.flatMap(URL.init(string:))
        let title = value["title"]?.string ?? value["altText"]?.string
        let colour = value["colour"]?.string ?? value["color"]?.string
        if url == nil && title == nil && colour == nil { return nil }
        return DiscoverPostMedia(url: url, altText: value["altText"]?.string, colour: colour, title: title)
    }

    static func searchHit(_ value: JSONValue) -> SearchHit? {
        let entityType = value["entityType"]?.string ?? value["type"]?.string ?? ""
        let id = value["entityId"]?.string ?? value["id"]?.string
        let title = value["title"]?.string
        guard let id, let title else { return nil }
        let meta = value["metadata"]
        let handle = meta?["handle"]?.string
        let excerpt = emptyToNil(value["excerpt"]?.string)
        let person: DiscoverPerson?
        if entityType == "profile" {
            // The search document id (entityId) is the profile ROW id, but the
            // person is the actor: actor-scoped calls (Close Friends add, and
            // anything else that POSTs this id as an actorId) need ownerId.
            // Sending the profile row id fails NOT_FOUND on the server.
            // ownerId is absent only on stale index rows; fall back to the
            // document id so the hit still decodes.
            person = DiscoverPerson(
                id: value["ownerId"]?.string ?? id,
                handle: handle ?? id,
                displayName: title,
                kind: meta?["kind"]?.string,
                bio: excerpt == handle ? nil : excerpt,
                avatarURL: nil,
                followerCount: nil,
                followingCount: nil,
                postCount: nil,
                isFollowing: false,
                followsViewer: false,
                isVerified: false,
                joinedAt: decodeDate(value["createdAt"]?.string)
            )
        } else {
            person = nil
        }
        let post: DiscoverPost?
        if entityType == "post" {
            let author = DiscoverPerson(
                id: value["ownerId"]?.string ?? handle ?? "unknown",
                handle: handle ?? "",
                displayName: meta?["authorDisplayName"]?.string ?? handle ?? "Member",
                kind: nil,
                bio: nil,
                avatarURL: nil,
                followerCount: nil,
                followingCount: nil,
                postCount: nil,
                isFollowing: false,
                followsViewer: false,
                isVerified: false,
                joinedAt: nil
            )
            post = DiscoverPost(
                id: id,
                author: author,
                createdAt: decodeDate(value["createdAt"]?.string),
                text: excerpt,
                kind: DiscoverPostKind(parsing: meta?["kind"]?.string),
                // Search index documents normally carry no media URL (only
                // metadata.kind / metadata.mediaCount), so this is nil for
                // today's payloads and the row loads the full post instead
                // (SearchPostHydration). If a hit does include media or
                // content attachments, keep the first one rather than drop it.
                media: searchHitMedia(value, meta),
                likeCount: nil,
                replyCount: nil,
                audience: meta?["audience"]?.string
            )
        } else {
            post = nil
        }
        let moduleID: String?
        switch entityType {
        case "module":
            moduleID = id
        case "module-release":
            // The release document's entityId is the RELEASE id
            // (module-release:<moduleId>:<version>), never a module id;
            // the worker puts the real one in metadata.moduleId. Absent
            // or blank fails closed to nil, so no surface links to a
            // guessed module — destination and card builders already
            // treat nil as unlinkable.
            moduleID = emptyToNil(meta?["moduleId"]?.string)
        default:
            moduleID = nil
        }
        return SearchHit(
            id: id,
            entityType: entityType,
            title: title,
            excerpt: excerpt,
            score: value["score"]?.number,
            handle: handle,
            person: person,
            post: post,
            moduleID: moduleID,
            topic: nil
        )
    }

    static func decodeDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        return ModulaISODate.parse(raw)
    }

    private static func emptyToNil(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

extension DiscoverPost {
    /// Bridges Discover preview cards into the canonical SocialPost engagement store.
    func asSocialPost() -> SocialPost {
        let author = author.map {
            SocialAuthor(id: $0.id, handle: $0.handle, displayName: $0.displayName, avatarURL: $0.avatarURL)
        }
        let media: [SocialPostMedia] = {
            // Colour-only placeholders (no URL) aren't real media; render as a text post.
            guard let media, media.url != nil else { return [] }
            return [
                SocialPostMedia(
                    id: "\(id)-media",
                    url: media.url,
                    altText: media.altText,
                    kind: "image",
                    aspectRatio: nil
                )
            ]
        }()
        let kind: SocialPostKind = {
            switch self.kind {
            case .text: return .text
            case .media, .image: return media.isEmpty ? .text : .media
            case .video: return .video
            case .link: return .link
            case .unknown: return .unknown
            }
        }()
        return SocialPost(
            id: id,
            author: author,
            createdAt: createdAt ?? Date(),
            editedAt: nil,
            feed: "discover",
            text: text,
            kind: kind,
            visibility: PostVisibility(parsing: audience),
            audience: audience,
            media: media,
            link: nil,
            module: nil,
            glowColour: nil,
            engagement: PostEngagement(
                liked: false,
                saved: false,
                reposted: false,
                viewerReaction: nil,
                likeCount: likeCount ?? 0,
                replyCount: replyCount ?? 0,
                repostCount: 0,
                quoteCount: 0,
                reactionCount: likeCount ?? 0
            )
        )
    }
}

extension CatalogueProduct {
    /// True for planned, un-published, or registry seed placeholder records
    /// that must never appear on Discover (Andrei, 2026-12-21: "wherever you
    /// find any placeholders, delete them").
    var isDiscoverPlaceholder: Bool {
        let st = status.lowercased()
        if st == "planned" || st.contains("coming") || st.contains("placeholder") {
            return true
        }
        let desc = description.lowercased()
        if desc.contains("placeholder") || desc.contains("planned first-party") {
            return true
        }
        if !installable && (latestVersion == nil || latestVersion?.isEmpty == true) {
            return true
        }
        return false
    }
}

/// Search post hits are index documents: they carry `metadata.kind` and
/// `metadata.mediaCount` but no media URL or content attachment, so a post
/// row built from the hit alone can never draw its photo, video or file.
/// ("Test", the only "With media" match for "modula", rendered as text.)
/// The row therefore loads the canonical post (`GET /v1/posts/:id`, which
/// decodes both `media` and `content` attachments) into shared post state,
/// and `SharedFeedPostCard` prefers that cached copy.
enum SearchPostHydration {
    /// Load the full post when the hit is a post and shared state has no
    /// copy yet. A cached copy came from a full payload (feed, identity,
    /// detail or an earlier hydration), so it already has the media.
    static func shouldLoadFullPost(hit: SearchHit, cached: SocialPost?) -> Bool {
        guard hit.entityType == "post", hit.post != nil else { return false }
        return cached == nil
    }
}
