import Foundation

/// Feed Builder (P3, native side of migration 136). A custom feed is a
/// stored definition over public posts, sent to `POST /v1/feeds` as
/// `{title, description?, icon?, definition}`. Rules are OR-ed: a post
/// enters the feed when ANY rule matches. Ranking is `chrono` (newest
/// first) or `ranking-v1` (the for-you algorithmic score). `ranking-v2`
/// is a server phase-2 item and is NOT accepted by the server yet, so the
/// builder never sends it — the UI shows it as coming soon instead of
/// promising behaviour the server would reject.
///
/// Limits mirror the server exactly (`custom-feeds.ts`): 20 feeds per
/// account, 20 rules, 20 entries per rule, title 1–80 chars, description
/// 0–280 chars. A topic IS a hashtag in Modula (no separate topic store),
/// so topic and hashtag rules both match `#<tag>` in post text.
enum CustomFeedRanking: String, Hashable, Sendable, CaseIterable {
    case chrono
    case rankingV1 = "ranking-v1"

    var title: String {
        switch self {
        case .chrono: "Newest first"
        case .rankingV1: "Top posts"
        }
    }

    var blurb: String {
        switch self {
        case .chrono: "Posts appear in the order they were published."
        case .rankingV1: "Posts are ranked like For You, by engagement and recency."
        }
    }
}

enum CustomFeedRule: Hashable, Sendable {
    case profiles([FeedProfileRuleEntry])
    case following
    case hashtags([String])
    case topics([String])
    case keywords([String])

    var title: String {
        switch self {
        case .profiles: "Identities"
        case .following: "People you follow"
        case .hashtags: "Hashtags"
        case .topics: "Topics"
        case .keywords: "Keywords"
        }
    }

    var summary: String {
        switch self {
        case .profiles(let entries):
            entries.map { "@\($0.handle)" }.joined(separator: ", ")
        case .following:
            "Posts from accounts you follow"
        case .hashtags(let tags):
            tags.map { "#\($0)" }.joined(separator: " ")
        case .topics(let topics):
            topics.joined(separator: ", ")
        case .keywords(let terms):
            terms.joined(separator: ", ")
        }
    }

    var jsonValue: JSONValue {
        switch self {
        case .profiles(let entries):
            .object(["type": .string("profiles"), "actorIds": .array(entries.map { .string($0.actorID) })])
        case .following:
            .object(["type": .string("following")])
        case .hashtags(let tags):
            .object(["type": .string("hashtags"), "tags": .array(tags.map(JSONValue.string))])
        case .topics(let topics):
            .object(["type": .string("topics"), "topics": .array(topics.map(JSONValue.string))])
        case .keywords(let terms):
            .object(["type": .string("keywords"), "terms": .array(terms.map(JSONValue.string))])
        }
    }

    static func decode(from value: JSONValue) -> CustomFeedRule? {
        guard let type = value["type"]?.string else { return nil }
        switch type {
        case "profiles":
            let ids = value["actorIds"]?.array?.compactMap(\.string) ?? []
            guard !ids.isEmpty else { return nil }
            return .profiles(ids.map { FeedProfileRuleEntry(actorID: $0, handle: $0, displayName: nil) })
        case "following":
            return .following
        case "hashtags":
            let tags = value["tags"]?.array?.compactMap(\.string) ?? []
            guard !tags.isEmpty else { return nil }
            return .hashtags(tags)
        case "topics":
            let topics = value["topics"]?.array?.compactMap(\.string) ?? []
            guard !topics.isEmpty else { return nil }
            return .topics(topics)
        case "keywords":
            let terms = value["terms"]?.array?.compactMap(\.string) ?? []
            guard !terms.isEmpty else { return nil }
            return .keywords(terms)
        default:
            return nil
        }
    }
}

/// One entry of a `profiles` rule: the actor id the server matches on,
/// plus the handle shown in the builder (a stored rule only carries ids,
/// so a re-opened rule shows the id as the handle until it is resolved).
struct FeedProfileRuleEntry: Hashable, Sendable {
    let actorID: String
    let handle: String
    let displayName: String?
}

struct CustomFeedFilters: Hashable, Sendable {
    var mediaOnly = false
    var minLikeCount: Int?
    var maxAgeHours: Int?
    var excludeAuthors: [String] = []

    var isEmpty: Bool {
        !mediaOnly && minLikeCount == nil && maxAgeHours == nil && excludeAuthors.isEmpty
    }

    var jsonValue: JSONValue? {
        guard !isEmpty else { return nil }
        var fields: [String: JSONValue] = [:]
        if mediaOnly { fields["mediaOnly"] = .bool(true) }
        if let minLikeCount { fields["minLikeCount"] = .number(Double(minLikeCount)) }
        if let maxAgeHours { fields["maxAgeHours"] = .number(Double(maxAgeHours)) }
        if !excludeAuthors.isEmpty { fields["excludeAuthors"] = .array(excludeAuthors.map(JSONValue.string)) }
        return .object(fields)
    }

    static func decode(from value: JSONValue?) -> CustomFeedFilters {
        guard let value else { return CustomFeedFilters() }
        return CustomFeedFilters(
            mediaOnly: value["mediaOnly"]?.bool ?? false,
            minLikeCount: value["minLikeCount"]?.int,
            maxAgeHours: value["maxAgeHours"]?.int,
            excludeAuthors: value["excludeAuthors"]?.array?.compactMap(\.string) ?? []
        )
    }
}

struct CustomFeedDefinition: Hashable, Sendable {
    var rules: [CustomFeedRule]
    var ranking: CustomFeedRanking
    var filters: CustomFeedFilters

    var jsonValue: JSONValue {
        var fields: [String: JSONValue] = [
            "rules": .array(rules.map(\.jsonValue)),
            "ranking": .string(ranking.rawValue)
        ]
        if let filtersValue = filters.jsonValue { fields["filters"] = filtersValue }
        return .object(fields)
    }

    static func decode(from value: JSONValue?) -> CustomFeedDefinition? {
        guard let value else { return nil }
        let rules = value["rules"]?.array?.compactMap(CustomFeedRule.decode) ?? []
        guard !rules.isEmpty else { return nil }
        let ranking = CustomFeedRanking(rawValue: value["ranking"]?.string ?? "chrono") ?? .chrono
        return CustomFeedDefinition(rules: rules, ranking: ranking, filters: .decode(from: value["filters"]))
    }
}

/// A profile handle resolved to the actor id the `profiles` rule needs.
/// Resolution goes through `GET /v1/profiles/:handle`, whose `actorId` is
/// the actor id — its `id` is the profile id, a different id space.
/// Handles alone are never sent to the server.
struct ResolvedFeedProfile: Hashable, Sendable {
    let actorID: String
    let handle: String
    let displayName: String
}

/// The builder draft: everything `POST /v1/feeds` needs, plus the
/// validation the server enforces, so a bad feed is caught in the sheet
/// instead of coming back as a server error.
struct FeedBuilderDraft: Hashable, Sendable {
    static let maxTitleLength = 80
    static let maxDescriptionLength = 280
    static let maxRules = 20
    static let maxEntriesPerRule = 20

    var title = ""
    var description = ""
    var icon: String?
    var rules: [CustomFeedRule] = []
    var ranking: CustomFeedRanking = .chrono
    var filters = CustomFeedFilters()

    init() {}

    /// Editing: start from the stored feed. A `profiles` rule re-opens
    /// with actor ids as handles (the stored definition carries ids only);
    /// resolving them again is a tap on the entry in the builder.
    init(feed: ModulaFeed) {
        title = feed.title
        description = feed.description
        icon = feed.icon
        if let definition = feed.definition {
            rules = definition.rules
            ranking = definition.ranking
            filters = definition.filters
        }
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedDescription: String { description.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Client-side mirror of the server validation. Empty means the draft
    /// is sendable; the server still validates, and its message wins on a
    /// race (e.g. the 20-feeds-per-account cap, which only the server knows).
    var validationErrors: [String] {
        var errors: [String] = []
        if trimmedTitle.isEmpty {
            errors.append("Give your feed a name.")
        } else if trimmedTitle.count > Self.maxTitleLength {
            errors.append("The name must be at most 80 characters.")
        }
        if trimmedDescription.count > Self.maxDescriptionLength {
            errors.append("The description must be at most 280 characters.")
        }
        if rules.isEmpty {
            errors.append("Add at least one rule — a hashtag, topic, keyword, identity, or people you follow.")
        } else if rules.count > Self.maxRules {
            errors.append("A feed can have at most 20 rules.")
        }
        return errors
    }

    var isValid: Bool { validationErrors.isEmpty }

    /// The request body. Only the four fields the server accepts — unknown
    /// top-level fields are rejected, so nothing else is ever sent.
    var requestBody: JSONValue {
        var fields: [String: JSONValue] = [
            "title": .string(trimmedTitle),
            "definition": CustomFeedDefinition(rules: rules, ranking: ranking, filters: filters).jsonValue
        ]
        if !trimmedDescription.isEmpty { fields["description"] = .string(trimmedDescription) }
        if let icon, !icon.isEmpty { fields["icon"] = .string(icon) }
        return .object(fields)
    }

    /// Tag validation, mirroring the server: 1–80 letters, numbers,
    /// underscores or hyphens (without the leading `#`).
    static func isValidTag(_ raw: String) -> Bool {
        let tag = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        guard !tag.isEmpty, tag.count <= 80 else { return false }
        return tag.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
        }
    }

    static func normalizeTag(_ raw: String) -> String {
        let tag = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        return tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Icon choices for a custom feed. The server stores the icon as an SF
/// Symbol name (max 200 chars); the builder offers a curated set so a
/// feed never ships with a symbol that renders blank.
enum FeedBuilderIcon {
    static let choices: [(symbol: String, label: String)] = [
        ("tag", "Tag"),
        ("sparkles", "Sparkles"),
        ("person.2", "People"),
        ("gamecontroller", "Games"),
        ("music.note", "Music"),
        ("film", "Film"),
        ("book", "Books"),
        ("sportscourt", "Sport"),
        ("fork.knife", "Food"),
        ("airplane", "Travel"),
        ("briefcase", "Work"),
        ("leaf", "Nature"),
        ("star", "Star"),
        ("flame", "Trending"),
        ("camera", "Photos"),
        ("play.rectangle", "Video")
    ]
}
