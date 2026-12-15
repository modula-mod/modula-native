import CoreGraphics
import Foundation

typealias SocialPostID = String
typealias SocialCommentID = String

enum SocialPostKind: String, Hashable, Sendable {
    case text, media, link, module
    case video, carousel, poll, audio, movie
    case article, longPost
    case unknown

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "text": self = .text
        case "media", "image", "photo": self = .media
        case "link": self = .link
        case "module": self = .module
        case "video": self = .video
        case "carousel": self = .carousel
        case "poll": self = .poll
        case "audio", "music": self = .audio
        case "movie": self = .movie
        case "article": self = .article
        case "long", "long-post", "long_post", "longform", "longform-post", "snippet": self = .longPost
        default: self = .unknown
        }
    }

    /// Kinds Greenfield currently emits with truthful payloads.
    var isFullyRenderable: Bool {
        switch self {
        case .text, .media, .link, .module, .carousel, .article, .longPost: true
        case .video, .poll, .audio, .movie, .unknown: false
        }
    }
}

enum SocialReaction: String, Hashable, Sendable, CaseIterable {
    case like, love, laugh, fire, celebrate, insightful, support, curious

    init(parsing raw: String?) {
        let key = (raw ?? "").lowercased()
        self = Self(rawValue: key) ?? .like
    }

    var accessibilityName: String {
        switch self {
        case .like: "Like"
        case .love: "Love"
        case .laugh: "Laugh"
        case .fire: "Fire"
        case .celebrate: "Celebrate"
        case .insightful: "Insightful"
        case .support: "Support"
        case .curious: "Curious"
        }
    }

    var systemImage: String {
        switch self {
        case .like: "heart.fill"
        case .love: "heart.circle.fill"
        case .laugh: "face.smiling.fill"
        case .fire: "flame.fill"
        case .celebrate: "party.popper.fill"
        case .insightful: "lightbulb.fill"
        case .support: "hand.raised.fill"
        case .curious: "questionmark.circle.fill"
        }
    }

    /// Semantic values accepted by Greenfield's reaction endpoint.
    static var networkSupported: [SocialReaction] { allCases }
}

enum PostVisibility: String, Hashable, Sendable {
    case `public`, followers, `private`, unknown

    /// Display, so unknown stays unknown. Exact server spellings only:
    /// lowercasing first rendered a corrupt PUBLIC as a public post.
    init(parsing raw: String?) {
        switch raw {
        case "public": self = .public
        case "followers": self = .followers
        case "private": self = .private
        default: self = .unknown
        }
    }
}

struct SocialAuthor: Identifiable, Hashable, Sendable {
    let id: String
    let handle: String
    let displayName: String
    let avatarURL: URL?
    var isVerified = false
    var verification = VerificationBadge.unverified
    /// Profile badges (identity-transfer DESIGN §7): additive, empty on
    /// older payloads; bylines render the first badge's icon.
    var badges: [ProfileBadge] = []
    /// Company Pages affiliations (DESIGN §2.4): additive — post authors
    /// carry them via the full profile DTO, comment authors via the
    /// comment DTO's author object. Only displayable rows are ever sent
    /// (server-applied §2.3 rule); bylines render the badge only from
    /// this array.
    var affiliations: [AffiliationByline] = []
    /// Company Pages page block (DESIGN §1.3), present on post authors
    /// because the author payload is the full profile DTO: a post by a
    /// page is marked as a page only from this block.
    var page: ProfilePageBlock? = nil
    /// The actor id from the full profile DTO a post author carries,
    /// a different id space from `id` (see `ModulaProfile.actorID`).
    /// Ownership resolution matches on it first; nil on older or
    /// partial payloads, where the handle is the fallback.
    var actorID: String? = nil

    /// The badge to render. The server's `verification` object wins; a legacy
    /// `isVerified: true` author falls back to the standard blue seal.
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
}

struct SocialPostMedia: Hashable, Sendable, Identifiable {
    let id: String
    let url: URL?
    let altText: String?
    let kind: String
    let aspectRatio: CGFloat?
    let previewURL: URL?
    let thumbnailURL: URL?
    let mimeType: String?
    let filename: String?
    let byteSize: Int64?
    let width: Int?
    let height: Int?
    let duration: TimeInterval?
    let pageCount: Int?
    let title: String?
    let creator: String?
    let status: String?

    init(
        id: String,
        url: URL?,
        altText: String?,
        kind: String,
        aspectRatio: CGFloat?,
        previewURL: URL? = nil,
        thumbnailURL: URL? = nil,
        mimeType: String? = nil,
        filename: String? = nil,
        byteSize: Int64? = nil,
        width: Int? = nil,
        height: Int? = nil,
        duration: TimeInterval? = nil,
        pageCount: Int? = nil,
        title: String? = nil,
        creator: String? = nil,
        status: String? = nil
    ) {
        self.id = id
        self.url = url
        self.altText = altText
        self.kind = kind
        self.aspectRatio = aspectRatio
        self.previewURL = previewURL
        self.thumbnailURL = thumbnailURL
        self.mimeType = mimeType
        self.filename = filename
        self.byteSize = byteSize
        self.width = width
        self.height = height
        self.duration = duration
        self.pageCount = pageCount
        self.title = title
        self.creator = creator
        self.status = status
    }

    var isImage: Bool { kind == "image" || kind.isEmpty }
    var isVideo: Bool { kind == "video" }
}

struct SocialPostLink: Hashable, Sendable {
    let url: URL?
    let title: String?
    let description: String?
    let domain: String?
    let imageURL: URL?
}

struct SocialPostModule: Hashable, Sendable {
    let id: String
    let name: String?
    let status: String?
    let publisher: String?
}

struct PostEngagement: Hashable, Sendable {
    var liked: Bool
    var saved: Bool
    var reposted: Bool
    var viewerReaction: SocialReaction?
    var likeCount: Int
    var replyCount: Int
    var repostCount: Int
    var quoteCount: Int
    var reactionCount: Int
    var reactionSummary: ReactionSummary? = nil
}

/// Find 418: the author's own declarations (server #502 `disclosures`),
/// two separate facts, never one combined badge and never a trust or
/// verification signal. Absent means the server did not say (older
/// payloads, the reply projection) -- it is never read as "both false",
/// and a half-sent object is dropped whole rather than half-believed.
struct PostDisclosures: Hashable, Sendable {
    let aiMade: Bool
    let paidPartnership: Bool

    init?(json value: JSONValue) {
        guard let aiMade = value["aiMade"]?.bool,
              let paidPartnership = value["paidPartnership"]?.bool else { return nil }
        self.aiMade = aiMade
        self.paidPartnership = paidPartnership
    }

    init(aiMade: Bool, paidPartnership: Bool) {
        self.aiMade = aiMade
        self.paidPartnership = paidPartnership
    }

    /// The labels to show, in words, each declaration on its own.
    /// Self-declared is part of the wording: Modula carries the author's
    /// declaration, it does not verify it.
    var labels: [String] {
        var out: [String] = []
        if aiMade { out.append("Made with AI") }
        if paidPartnership { out.append("Paid partnership") }
        return out
    }

    var spoken: String? {
        labels.isEmpty ? nil : "Author declares: " + labels.joined(separator: ", ")
    }
}

struct SocialPost: Identifiable, Hashable, Sendable {
    let id: SocialPostID
    let author: SocialAuthor?
    let createdAt: Date
    let editedAt: Date?
    /// P13: how many times this post has been edited, when the API sends it.
    /// Nil means unknown (older payloads) — the client treats unknown as 0 edits
    /// and lets the server enforce the limit.
    var editCount: Int? = nil
    let feed: String?
    let text: String?
    let kind: SocialPostKind
    let visibility: PostVisibility
    let audience: String?
    let media: [SocialPostMedia]
    let link: SocialPostLink?
    let module: SocialPostModule?
    let glowColour: String?
    var engagement: PostEngagement
    /// Place name when the API sends one (post `location` / `place`).
    var location: String? = nil
    /// Pinned to the author's profile — only when the API says so (`pinned` / `isPinned` / `pinnedAt`).
    var isPinned: Bool = false
    /// Round 11: a poll attached to the post, only when the API sends one (`poll`).
    var poll: SocialPostPoll? = nil
    /// Round 11: the post this one quotes, only when the API sends it (`quotedPost` / `quote`).
    var quoted: SocialQuotedPost? = nil
    /// P12: long-form payload — only when the API sends one (`article`).
    var article: SocialArticle? = nil
    /// P15: the shown community note on the post, only when the API sends one
    /// (`communityNote`). Rendered only when the server marks it shown — the
    /// bridging decision is server-side.
    var communityNote: CommunityNote? = nil
    /// Find 418: author declarations, only when the server sent both.
    var disclosures: PostDisclosures? = nil

    var liked: Bool {
        get { engagement.liked }
        set { engagement.liked = newValue }
    }
    var saved: Bool {
        get { engagement.saved }
        set { engagement.saved = newValue }
    }
    var reposted: Bool {
        get { engagement.reposted }
        set { engagement.reposted = newValue }
    }
    var viewerReaction: SocialReaction? {
        get { engagement.viewerReaction }
        set { engagement.viewerReaction = newValue }
    }
    var likeCount: Int {
        get { engagement.likeCount }
        set { engagement.likeCount = newValue }
    }
    var replyCount: Int {
        get { engagement.replyCount }
        set { engagement.replyCount = newValue }
    }
    var repostCount: Int {
        get { engagement.repostCount }
        set { engagement.repostCount = newValue }
    }
    var quoteCount: Int {
        get { engagement.quoteCount }
        set { engagement.quoteCount = newValue }
    }
    var reactionCount: Int {
        get { engagement.reactionCount }
        set { engagement.reactionCount = newValue }
    }

    var hasMedia: Bool { !media.isEmpty }
    var primaryMedia: SocialPostMedia? { media.first }
    var isEdited: Bool {
        guard let editedAt else { return false }
        return abs(editedAt.timeIntervalSince(createdAt)) > 1
    }

    /// P13: the edit window closes 1 hour after the post was created.
    var editWindowEndsAt: Date {
        createdAt.addingTimeInterval(PostEditPolicy.editWindowSeconds)
    }

    /// P13: edits left under the 5-edit limit (unknown count counts as 0 used).
    var editsRemaining: Int {
        max(0, PostEditPolicy.maxEdits - (editCount ?? 0))
    }

    var shareURL: URL {
        ModulaShareLink.post(id)
    }

    var voiceOverSummary: String {
        let who = author?.displayName ?? "Someone"
        let when = ActivityRelativeTime.string(from: createdAt)
        let body = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = (body?.isEmpty == false) ? "“\(body!)”" : "\(kind.rawValue) post"
        var parts = ["\(who), \(when).", content]
        if hasMedia {
            if let alt = primaryMedia?.altText, !alt.isEmpty {
                parts.append(alt)
            } else if let name = author?.displayName {
                parts.append("Photo attached to \(name)'s post")
            } else {
                parts.append("Photo attached")
            }
        }
        var engagementBits: [String] = []
        if reactionCount > 0 || likeCount > 0 {
            engagementBits.append(String(localized: "\(max(reactionCount, likeCount)) reactions"))
        }
        if replyCount > 0 { engagementBits.append(String(localized: "\(replyCount) comments")) }
        if repostCount > 0 { engagementBits.append("\(repostCount) reposts") }
        if !engagementBits.isEmpty {
            parts.append(engagementBits.joined(separator: ", "))
        }
        return parts.joined(separator: " ")
    }

    mutating func apply(_ other: PostEngagement) {
        engagement = other
    }

    func mergingEngagement(from other: SocialPost) -> SocialPost {
        var copy = self
        copy.engagement = other.engagement
        // P15: the shown note is refreshed separately from the post payload
        // (display endpoint), so the cached copy carries it.
        copy.communityNote = other.communityNote ?? copy.communityNote
        return copy
    }
}

/// P13 — post edit rules (X Premium model, Modula free): a post can be edited
/// within 1 hour of creation, at most 5 times. The server is authoritative
/// (PATCH /v1/posts/:id enforces the same rules); this is the client-side
/// mirror so the UI never offers an edit that cannot succeed.
enum PostEditPolicy {
    /// Editing closes this long after the post was created.
    static let editWindowSeconds: TimeInterval = 3_600
    /// Maximum edits per post.
    static let maxEdits = 5

    enum Availability: Equatable {
        case available(editsRemaining: Int)
        case windowClosed
        case limitReached
    }

    static func availability(createdAt: Date, editCount: Int?, now: Date = Date()) -> Availability {
        if (editCount ?? 0) >= maxEdits { return .limitReached }
        if now.timeIntervalSince(createdAt) > editWindowSeconds { return .windowClosed }
        return .available(editsRemaining: max(0, maxEdits - (editCount ?? 0)))
    }

    static func canEdit(createdAt: Date, editCount: Int?, now: Date = Date()) -> Bool {
        if case .available = availability(createdAt: createdAt, editCount: editCount, now: now) {
            return true
        }
        return false
    }
}

struct SocialComment: Identifiable, Hashable, Sendable {
    let id: SocialCommentID
    let postID: SocialPostID
    let author: SocialAuthor?
    let createdAt: Date
    let editedAt: Date?
    let text: String
    let parentID: SocialCommentID?
    let replyCount: Int
    var liked: Bool
    var likeCount: Int
    var isPending: Bool
    /// Photos, videos, GIFs, stickers, polls, voice notes, files and locations (Greenfield comment media).
    var media: [SocialCommentMedia] = []
    var reactions: [CommentReactionCount] = []
    var viewerReaction: String? = nil
    var pinned = false
    var quoted: CommentQuote? = nil

    var isReply: Bool { parentID != nil }
    var isEdited: Bool {
        guard let editedAt else { return false }
        return abs(editedAt.timeIntervalSince(createdAt)) > 1
    }

    var voiceOverSummary: String {
        let who = author?.displayName ?? "Someone"
        let when = ActivityRelativeTime.string(from: createdAt)
        var parts = [who, when, "“\(text)”"]
        if likeCount > 0 { parts.append(String(localized: "\(likeCount) likes")) }
        return parts.joined(separator: ". ")
    }
}

struct CommentPage: Sendable, Equatable {
    var items: [SocialComment]
    var nextCursor: String?
    var hasMore: Bool
}

struct HomePage: Sendable, Equatable {
    var items: [SocialPost]
    var nextCursor: String?
    var hasMore: Bool
    var rankingVersion: String?
}

enum FeedSummarySource: Hashable, Sendable {
    case aggregate
    case agent
}

struct FeedSummary: Hashable, Sendable {
    let source: FeedSummarySource
    let postCount: Int
    let likeCount: Int
    let replyCount: Int
    let mediaCount: Int
    let moduleCount: Int
    let authorNames: [String]
    let highlights: [String]
    let rankingVersion: String?
    let generatedAt: Date

    static func aggregate(from posts: [SocialPost], rankingVersion: String?) -> FeedSummary {
        let likes = posts.reduce(0) { $0 + $1.likeCount }
        let replies = posts.reduce(0) { $0 + $1.replyCount }
        let media = posts.filter(\.hasMedia).count
        let modules = posts.filter { $0.kind == .module || $0.module != nil }.count
        var counts: [String: Int] = [:]
        for post in posts {
            if let name = post.author?.displayName {
                counts[name, default: 0] += 1
            }
        }
        let top = counts.sorted { $0.value > $1.value }.prefix(3).map(\.key)
        var highlights: [String] = []
        if !posts.isEmpty { highlights.append(posts.count == 1 ? "1 post loaded" : "\(posts.count) posts loaded") }
        if likes > 0 { highlights.append(String(localized: "\(likes) likes")) }
        if replies > 0 { highlights.append(replies == 1 ? String(localized: "1 reply") : String(localized: "\(replies) replies")) }
        if media > 0 { highlights.append(media == 1 ? "1 post with media" : "\(media) posts with media") }
        if modules > 0 { highlights.append(modules == 1 ? String(localized: "1 module update") : String(localized: "\(modules) module updates")) }
        return FeedSummary(
            source: .aggregate,
            postCount: posts.count,
            likeCount: likes,
            replyCount: replies,
            mediaCount: media,
            moduleCount: modules,
            authorNames: Array(top),
            highlights: highlights,
            rankingVersion: rankingVersion,
            generatedAt: Date()
        )
    }
}

enum SocialPayloadDecoder {
    static func homePage(from value: JSONValue) -> HomePage {
        let items: [JSONValue]
        if let array = value.array {
            items = array
        } else {
            items = value["items"]?.array ?? value["posts"]?.array ?? []
        }
        let nextCursor = value["nextCursor"]?.string ?? value["next_cursor"]?.string
        let hasMore = value["hasMore"]?.bool
            ?? value["has_more"]?.bool
            ?? (nextCursor != nil)
        let ranking = value["rankingVersion"]?.string ?? value["ranking_version"]?.string
        return HomePage(
            items: items.compactMap(post),
            nextCursor: nextCursor,
            hasMore: hasMore,
            rankingVersion: ranking
        )
    }

    static func commentPage(from value: JSONValue, postID: SocialPostID) -> CommentPage {
        let payload = value["data"] ?? value
        let items: [JSONValue]
        if let array = payload.array {
            items = array
        } else {
            items = payload["items"]?.array ?? payload["comments"]?.array ?? []
        }
        let nextCursor = payload["nextCursor"]?.string ?? payload["next_cursor"]?.string
            ?? value["nextCursor"]?.string ?? value["next_cursor"]?.string
        let hasMore = payload["hasMore"]?.bool
            ?? payload["has_more"]?.bool
            ?? value["hasMore"]?.bool
            ?? value["has_more"]?.bool
            ?? (nextCursor != nil)
        return CommentPage(
            items: items.compactMap { comment($0, fallbackPostID: postID) },
            nextCursor: nextCursor,
            hasMore: hasMore
        )
    }

    static func post(_ value: JSONValue) -> SocialPost? {
        let id = value["id"]?.string ?? value["postId"]?.string
        guard let id else { return nil }
        let author = value["author"].flatMap(author)
        let contentValues = (value["content"]?.array ?? []).sorted {
            ($0["order"]?.int ?? 0) < ($1["order"]?.int ?? 0)
        }.compactMap { entry -> JSONValue? in
            guard case .object(var attachment)? = entry["attachment"] else { return nil }
            if attachment["kind"] == nil, let type = entry["type"] { attachment["kind"] = type }
            if attachment["altText"] == nil, let caption = entry["caption"] { attachment["altText"] = caption }
            return .object(attachment)
        }
        let mediaValues = contentValues.isEmpty ? (value["media"]?.array ?? []) : contentValues
        let media = mediaValues.enumerated().compactMap { index, item in media(item, fallbackID: "\(id)-\(index)") }
        let linkValue = value["link"]
        let link: SocialPostLink? = linkValue.map {
            SocialPostLink(
                url: $0["url"]?.string.flatMap(URL.init(string:)),
                title: emptyToNil($0["title"]?.string),
                description: emptyToNil($0["description"]?.string ?? $0["summary"]?.string),
                domain: emptyToNil($0["domain"]?.string ?? $0["host"]?.string),
                imageURL: ($0["imageUrl"]?.string ?? $0["image"]?.string ?? $0["thumbnail"]?.string)
                    .flatMap(URL.init(string:))
            )
        }
        let moduleValue = value["module"]
        let module: SocialPostModule? = {
            guard let moduleValue else { return nil }
            let name = moduleValue["name"]?.string
            let moduleID = moduleValue["id"]?.string
                ?? moduleValue["moduleId"]?.string
                ?? moduleValue["catalogueId"]?.string
                ?? name
            guard let moduleID else { return nil }
            return SocialPostModule(
                id: moduleID,
                name: name,
                status: moduleValue["status"]?.string,
                publisher: moduleValue["publisher"]?.string ?? moduleValue["publisherName"]?.string
            )
        }()
        let reactionRaw = value["viewerReaction"]?.string ?? value["viewer_reaction"]?.string
        let createdAt = decodeDate(value["createdAt"]?.string ?? value["created_at"]?.string) ?? Date()
        let editedAt = decodeDate(value["editedAt"]?.string ?? value["edited_at"]?.string ?? value["updatedAt"]?.string)
        let editCount = value["editCount"]?.int ?? value["edit_count"]?.int
        let audience = value["audience"]?.string
        let kind = SocialPostKind(parsing: value["kind"]?.string ?? value["type"]?.string)
        let resolvedKind: SocialPostKind = {
            if kind == .media, media.count > 1 { return .carousel }
            return kind
        }()
        // P12: article payload ("article" / "articleContent") — on feed and
        // profile payloads this is the SUMMARY only; the reader fetches the
        // full body. Long posts (kind "long") deliberately get NO article:
        // they render as long text with the existing collapse + reading-time
        // label. Only an article kind missing its object falls back to a
        // single-paragraph article so the reader still works.
        let article: SocialArticle? = {
            if let value = value["article"] ?? value["articleContent"],
               let decoded = SocialArticle(json: value) { return decoded }
            guard resolvedKind == .article else { return nil }
            guard let text = emptyToNil(value["text"]?.string ?? value["caption"]?.string) else { return nil }
            return SocialArticle(longPostText: text)
        }()
        return SocialPost(
            id: id,
            author: author,
            createdAt: createdAt,
            editedAt: editedAt,
            editCount: editCount,
            feed: value["feed"]?.string,
            text: emptyToNil(value["text"]?.string ?? value["caption"]?.string),
            kind: resolvedKind,
            visibility: PostVisibility(parsing: audience),
            audience: audience,
            media: media,
            link: link,
            module: module,
            glowColour: value["glowColour"]?.string ?? value["glow_colour"]?.string,
            engagement: PostEngagement(
                liked: value["liked"]?.bool ?? false,
                saved: value["saved"]?.bool ?? false,
                reposted: value["reposted"]?.bool ?? false,
                viewerReaction: reactionRaw.map { SocialReaction(parsing: $0) },
                likeCount: value["likeCount"]?.int ?? value["like_count"]?.int ?? 0,
                replyCount: value["replyCount"]?.int ?? value["reply_count"]?.int ?? 0,
                repostCount: value["repostCount"]?.int ?? value["repost_count"]?.int ?? 0,
                quoteCount: value["quoteCount"]?.int ?? value["quote_count"]?.int ?? 0,
                reactionCount: value["reactionCount"]?.int ?? value["reaction_count"]?.int ?? 0,
                reactionSummary: ReactionSummary.decode(from: value["reactionSummary"] ?? value["reactions"] ?? value["reactionBreakdown"] ?? value["byType"])
            ),
            location: emptyToNil(value["location"]?.string ?? value["location"]?["name"]?.string ?? value["place"]?["name"]?.string ?? value["place"]?.string),
            isPinned: value["pinned"]?.bool ?? value["isPinned"]?.bool ?? (value["pinnedAt"]?.string != nil),
            poll: value["poll"].flatMap(SocialPostPoll.init(json:)),
            quoted: (value["quotedPost"] ?? value["quoted_post"] ?? value["quote"]).flatMap(SocialQuotedPost.init(json:)),
            article: article,
            communityNote: (value["communityNote"] ?? value["community_note"]).flatMap(CommunityNote.init(json:)),
            disclosures: value["disclosures"].flatMap(PostDisclosures.init(json:))
        )
    }

    static func comment(_ value: JSONValue, fallbackPostID: SocialPostID) -> SocialComment? {
        let id = value["id"]?.string
            ?? value["commentId"]?.string
            ?? value["comment_id"]?.string
        guard let id else { return nil }
        let deleted = value["deleted"]?.bool == true
            || value["deleted_at"]?.string != nil
            || value["deletedAt"]?.string != nil
        let text = emptyToNil(value["text"]?.string ?? value["body"]?.string) ?? ""
        let media = (value["media"]?.array ?? []).compactMap(SocialCommentMedia.init(json:))
        guard !text.isEmpty || deleted || !media.isEmpty else { return nil }
        var comment = SocialComment(
            id: id,
            postID: value["postId"]?.string ?? value["post_id"]?.string ?? fallbackPostID,
            author: value["author"].flatMap(author) ?? authorFromActorID(
                value["author_actor_id"]?.string ?? value["authorActorId"]?.string
            ),
            createdAt: decodeDate(value["createdAt"]?.string ?? value["created_at"]?.string) ?? Date(),
            editedAt: decodeDate(value["editedAt"]?.string ?? value["edited_at"]?.string ?? value["updated_at"]?.string),
            text: text,
            parentID: value["parentId"]?.string
                ?? value["parent_id"]?.string
                ?? value["parent_comment_id"]?.string
                ?? value["parentCommentId"]?.string,
            replyCount: value["replyCount"]?.int ?? value["reply_count"]?.int ?? 0,
            liked: value["liked"]?.bool ?? false,
            likeCount: value["likeCount"]?.int ?? value["like_count"]?.int ?? 0,
            isPending: false
        )
        comment.media = deleted ? [] : media
        comment.reactions = (value["reactions"]?.array ?? []).compactMap { item in
            guard let type = item["type"]?.string, let count = item["count"]?.int, count > 0 else { return nil }
            return CommentReactionCount(type: type, count: count)
        }
        comment.viewerReaction = value["viewerReaction"]?.string
        comment.pinned = value["pinned"]?.bool ?? false
        if let quoted = value["quotedComment"], let qid = quoted["id"]?.string {
            comment.quoted = CommentQuote(id: qid, authorName: quoted["author"]?["displayName"]?.string ?? quoted["author"]?["handle"]?.string, text: quoted["text"]?.string ?? "", deleted: quoted["deleted"]?.bool ?? false)
        }
        if comment.likeCount == 0, let likes = comment.reactions.first(where: { $0.type == "like" }) { comment.likeCount = likes.count }
        if comment.viewerReaction == "like" { comment.liked = true }
        return comment
    }

    /// Live Greenfield comments currently emit `author_actor_id` without a nested profile object.
    private static func authorFromActorID(_ raw: String?) -> SocialAuthor? {
        guard let raw, !raw.isEmpty else { return nil }
        return SocialAuthor(id: raw, handle: raw, displayName: raw, avatarURL: nil)
    }

    static func author(_ value: JSONValue) -> SocialAuthor? {
        let id = value["id"]?.string ?? value["accountId"]?.string ?? value["userId"]?.string
        guard let id else { return nil }
        let handle = value["handle"]?.string ?? value["primaryHandle"]?.string ?? id
        let display = value["displayName"]?.string ?? value["name"]?.string ?? handle
        let badge = VerificationBadge.from(payload: value)
        return SocialAuthor(
            id: id,
            handle: handle,
            displayName: display,
            avatarURL: (value["avatarUri"]?.string ?? value["avatarUrl"]?.string ?? value["avatar"]?.string).flatMap(URL.init(string:)),
            isVerified: badge.isVerified,
            verification: badge,
            badges: ProfileBadge.decodeList(value["badges"]),
            affiliations: AffiliationByline.decodeList(value["affiliations"]),
            page: ProfilePageBlock.from(value["page"]),
            actorID: value["actorId"]?.string ?? value["actor_id"]?.string
        )
    }

    static func media(_ value: JSONValue, fallbackID: String) -> SocialPostMedia? {
        let url = (value["url"]?.string ?? value["originalURL"]?.string ?? value["originalUrl"]?.string)
            .flatMap(URL.init(string:))
        let alt = emptyToNil(value["altText"]?.string ?? value["alt_text"]?.string)
        let kind = value["kind"]?.string ?? value["type"]?.string ?? "image"
        let status = emptyToNil(value["status"]?.string)
        if url == nil && alt == nil && status == nil && value["filename"]?.string == nil { return nil }
        let ratio: CGFloat?
        if let w = value["width"]?.number, let h = value["height"]?.number, h != 0 {
            ratio = CGFloat(w / h)
        } else if let aspect = value["aspectRatio"]?.number ?? value["aspect_ratio"]?.number {
            ratio = CGFloat(aspect)
        } else {
            ratio = nil
        }
        return SocialPostMedia(
            id: value["id"]?.string ?? fallbackID,
            url: url,
            altText: alt,
            kind: kind,
            aspectRatio: ratio,
            previewURL: (value["previewURL"]?.string ?? value["previewUrl"]?.string ?? value["preview_url"]?.string).flatMap(URL.init(string:)),
            thumbnailURL: (value["thumbnailURL"]?.string ?? value["thumbnailUrl"]?.string ?? value["thumbnail_url"]?.string ?? value["posterUrl"]?.string).flatMap(URL.init(string:)),
            mimeType: emptyToNil(value["mimeType"]?.string ?? value["mime_type"]?.string ?? value["contentType"]?.string),
            filename: emptyToNil(value["filename"]?.string ?? value["fileName"]?.string ?? value["name"]?.string),
            byteSize: (value["byteSize"]?.int ?? value["byte_size"]?.int ?? value["size"]?.int).map(Int64.init),
            width: value["width"]?.int ?? value["dimensions"]?["width"]?.int,
            height: value["height"]?.int ?? value["dimensions"]?["height"]?.int,
            duration: value["duration"]?.number ?? value["durationMs"]?.number.map { $0 / 1_000 },
            pageCount: value["pageCount"]?.int ?? value["page_count"]?.int ?? value["pages"]?.int,
            title: emptyToNil(value["title"]?.string),
            creator: emptyToNil(value["creator"]?.string ?? value["artist"]?.string),
            status: status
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


struct CommentReactionCount: Hashable, Sendable {
    let type: String
    let count: Int
    var emoji: String {
        switch type {
        case "like": "👍"
        case "love": "❤️"
        case "laugh": "😂"
        case "fire": "🔥"
        case "celebrate": "🎉"
        case "insightful": "💡"
        case "support": "🙌"
        case "curious": "🤔"
        default: "👍"
        }
    }
    static let allTypes = ["like", "love", "laugh", "fire", "celebrate", "insightful", "support", "curious"]
}

struct CommentQuote: Hashable, Sendable {
    let id: String
    let authorName: String?
    let text: String
    let deleted: Bool
}

struct CommentPoll: Hashable, Sendable {
    var question: String
    var options: [String]
    var counts: [Int]
    var totalVotes: Int
    var viewerVote: Int?
    var closed: Bool
    var closesAt: Date?
}

/// One media item on a comment.
struct SocialCommentMedia: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case image, video, gif, sticker, poll, location, voice, file }
    let id: String
    let kind: Kind
    let url: URL
    let previewURL: URL?
    let width: Int?
    let height: Int?
    var emoji: String? = nil
    var label: String? = nil
    var poll: CommentPoll? = nil
    var latitude: Double? = nil
    var longitude: Double? = nil
    var durationMs: Int? = nil
    var waveform: [Int] = []
    var fileName: String? = nil
    var byteSize: Int? = nil
    var mimeType: String? = nil

    static let placeholderURL = URL(string: "modula://comment-media")!

    var isVisualMedia: Bool { kind == .image || kind == .video || kind == .gif }

    var aspectRatio: CGFloat? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return CGFloat(width) / CGFloat(height)
    }

    init(id: String, kind: Kind, url: URL, previewURL: URL? = nil, width: Int? = nil, height: Int? = nil) {
        self.id = id; self.kind = kind; self.url = url; self.previewURL = previewURL; self.width = width; self.height = height
    }

    init?(json value: JSONValue) {
        switch value["type"]?.string {
        case "attachment":
            guard let id = value["attachmentId"]?.string, let url = value["url"]?.string.flatMap(URL.init(string:)) else { return nil }
            let rawKind = value["kind"]?.string
            let kind: Kind = switch rawKind {
            case "video": .video
            case "audio": value["voice"] != nil ? .voice : .file
            case "pdf", "document": .file
            default: .image
            }
            self.init(id: id, kind: kind, url: url, width: value["width"]?.int, height: value["height"]?.int)
            fileName = value["fileName"]?.string
            byteSize = value["byteSize"]?.int
            mimeType = value["mimeType"]?.string
            durationMs = value["voice"]?["durationMs"]?.int
            waveform = value["voice"]?["waveform"]?.array?.compactMap(\.int) ?? []
        case "gif":
            guard let id = value["id"]?.string, let url = value["url"]?.string.flatMap(URL.init(string:)) else { return nil }
            self.init(id: "gif:\(id)", kind: .gif, url: url,
                      previewURL: value["previewUrl"]?.string.flatMap(URL.init(string:)),
                      width: value["width"]?.int, height: value["height"]?.int)
        case "sticker":
            guard let id = value["stickerId"]?.string, let emoji = value["emoji"]?.string else { return nil }
            self.init(id: "sticker:\(id)", kind: .sticker, url: Self.placeholderURL)
            self.emoji = emoji
            label = value["label"]?.string
        case "poll":
            guard let question = value["question"]?.string, let options = value["options"]?.array?.compactMap(\.string), options.count >= 2 else { return nil }
            self.init(id: "poll:\(question.hashValue)", kind: .poll, url: Self.placeholderURL)
            let counts = value["counts"]?.array?.compactMap(\.int) ?? Array(repeating: 0, count: options.count)
            poll = CommentPoll(
                question: question, options: options,
                counts: counts.count == options.count ? counts : Array(repeating: 0, count: options.count),
                totalVotes: value["totalVotes"]?.int ?? 0,
                viewerVote: value["viewerVote"]?.int,
                closed: value["closed"]?.bool ?? false,
                closesAt: value["closesAt"]?.string.flatMap { ModulaISODate.parse($0) }
            )
        case "location":
            guard let lat = value["latitude"]?.number, let lng = value["longitude"]?.number else { return nil }
            self.init(id: "location:\(lat),\(lng)", kind: .location, url: Self.placeholderURL)
            latitude = lat
            longitude = lng
            label = value["name"]?.string
        default:
            return nil
        }
    }
}


/// Shared ISO-8601 parsing. Allocating two `ISO8601DateFormatter`s per field was the
/// most expensive part of decoding a feed/message page; these are reused (thread-safe).
enum ModulaISODate {
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain = ISO8601DateFormatter()

    nonisolated static func parse(_ raw: String) -> Date? {
        fractional.date(from: raw) ?? plain.date(from: raw)
    }

    /// Internet date-time without fractional seconds (request bodies / query strings).
    nonisolated static func string(_ date: Date) -> String {
        plain.string(from: date)
    }
}
