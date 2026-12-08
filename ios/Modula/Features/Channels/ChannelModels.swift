import Foundation

// MARK: - P4 — Broadcast channels ("Channels" module, FEATURES.md §12)
//
// IG Broadcast Channels model: one-to-many creator channel. A creator posts
// announcements (text / voice notes / photos / videos / polls); followers
// react and vote but cannot reply — there is deliberately no reply composer
// anywhere in this feature.
//
// Server contract — verified against sibling server PR #360 (migration 143,
// head 4b0270ad), NOT assumed:
//   GET    /v1/channels                        list (CursorPage { items, nextCursor, hasMore })
//   POST   /v1/channels                        create { title, description? }
//   GET    /v1/channels/:id                    one channel
//   POST   /v1/channels/:id/follow            follow  -> { channelId, followed, followerCount }
//   DELETE /v1/channels/:id/follow            unfollow -> same
//   GET    /v1/channels/:id/messages?limit=&cursor=
//   POST   /v1/channels/:id/messages         { kind: text|photo|video|voice, text?, media? }
//   POST   /v1/channels/:id/messages/:messageId/react  { type: <shared set> | null }
//   POST   /v1/channels/:id/messages/:messageId/poll   { question?, options, closesAt }
//   POST   /v1/channels/:id/messages/:messageId/poll/vote  { optionId }
//   GET    /v1/channels/:id/messages/:messageId/poll
// A channel DTO carries followed/owned/ownerActorId/ownerHandle (no nested
// owner object, no isFollowing/isOwner). A message DTO carries kind voice
// (not voice_note), a single media object { kind: photo|video|voice, url,
// mimeType, durationSeconds } (not an array, not attachment ids), a poll
// (BroadcastChannelPollDto, viewerOptionId — not viewerVote), and reactions
// as a summary { total, viewerReaction, byType } over the shared reaction
// set (like, love, laugh, fire, celebrate, insightful, support, curious).
// Polls are attached to a message in a second call — never inline in the
// message body. Media is a stored HTTPS URL from the existing upload
// pipeline; the server validates it syntactically only, no SSRF surface.
// Channel polls reuse the P6 post-poll model (2–4 options, 1–25 chars each,
// closes 5 minutes to 7 days after posting) and the native SocialPostPoll
// decoder, so channel polls light up with the same rules as post polls.
// All decoding below is tolerant: unknown fields are ignored, missing counts
// read as zero, and a channel or post that cannot be identified is skipped
// rather than failing the whole list.

/// Shell gate. On in Release (flaw-hunt H11, enabled 2026-12-08): the
/// Greenfield channel routes are live in production (verified 2026-12-08
/// against api.modula.digital, production commit a230515b: GET /v1/channels
/// answers 200). Debug defaults on so the local shell can be reviewed — this
/// matches the Community shell flag.
enum ChannelFeatureFlags {
    static let storageKey = "dev.channels.shell"

    static var isEnabled: Bool { isEnabled(defaults: .standard, release: isReleaseBuild) }

    static var isReleaseBuild: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }

    static func isEnabled(defaults: UserDefaults, release: Bool) -> Bool {
        if release { return true }
        guard defaults.object(forKey: storageKey) != nil else { return true }
        return defaults.bool(forKey: storageKey)
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        guard !isReleaseBuild else { return }
        defaults.set(enabled, forKey: storageKey)
    }
}

/// Live Greenfield `/v1/channels` client. On in Release (flaw-hunt H11,
/// enabled 2026-12-08; the server routes shipped in P4 / PR 360 and are live
/// in production). Off by default in Debug (key unset or false). The list
/// screen says so honestly instead of showing placeholder channels.
enum ChannelAPIFeatureFlags {
    static let storageKey = "dev.channels.api"

    static var isEnabled: Bool { isEnabled(defaults: .standard, release: isReleaseBuild) }

    static var isReleaseBuild: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }

    static func isEnabled(defaults: UserDefaults, release: Bool) -> Bool {
        if release { return true }
        return defaults.bool(forKey: storageKey)
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        guard !isReleaseBuild else { return }
        defaults.set(enabled, forKey: storageKey)
    }
}

enum ChannelRoute: Hashable, Codable, Identifiable {
    case list
    case channel(String)
    case create

    var id: String {
        switch self {
        case .list: "list"
        case .channel(let id): "channel-\(id)"
        case .create: "create"
        }
    }
}

struct BroadcastChannel: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let description: String?
    let owner: SocialAuthor?
    var followerCount: Int
    var isFollowing: Bool
    var isOwner: Bool
    /// The server says whether the signed-in account may post here (owner
    /// today). The composer is only offered when this is true.
    var canPost: Bool
    let createdAt: Date?

    init(
        id: String,
        title: String,
        description: String? = nil,
        owner: SocialAuthor? = nil,
        followerCount: Int = 0,
        isFollowing: Bool = false,
        isOwner: Bool = false,
        canPost: Bool = false,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.owner = owner
        self.followerCount = followerCount
        self.isFollowing = isFollowing
        self.isOwner = isOwner
        self.canPost = canPost
        self.createdAt = createdAt
    }

    init?(json value: JSONValue) {
        guard let id = value["id"]?.string ?? value["channelId"]?.string, !id.isEmpty else { return nil }
        let title = (value["title"]?.string ?? value["name"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        // Server shape (PR #360): ownerActorId + ownerHandle, no nested
        // owner object. Legacy/alternate spellings stay as fallbacks.
        let ownerValue = value["owner"]
        let owner = ownerValue.flatMap(SocialPayloadDecoder.author)
            ?? (value["ownerActorId"]?.string ?? value["owner_actor_id"]?.string).map {
                let handle = value["ownerHandle"]?.string ?? $0
                return SocialAuthor(id: $0, handle: handle, displayName: handle, avatarURL: nil)
            }
            ?? (value["ownerId"]?.string ?? value["owner_id"]?.string).map {
                SocialAuthor(id: $0, handle: $0, displayName: $0, avatarURL: nil)
            }
        let isOwner = value["owned"]?.bool ?? value["isOwner"]?.bool ?? value["is_owner"]?.bool ?? value["ownedByMe"]?.bool ?? false
        self.init(
            id: id,
            title: title,
            description: (value["description"]?.string ?? value["about"]?.string).flatMap {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
            },
            owner: owner,
            followerCount: value["followerCount"]?.int ?? value["followers"]?.int
                ?? value["subscriberCount"]?.int ?? value["subscribers"]?.int ?? 0,
            isFollowing: value["followed"]?.bool ?? value["isFollowing"]?.bool ?? value["following"]?.bool ?? value["is_following"]?.bool ?? false,
            isOwner: isOwner,
            canPost: value["canPost"]?.bool ?? value["can_post"]?.bool ?? isOwner,
            createdAt: SocialPayloadDecoder.decodeDate(value["createdAt"]?.string ?? value["created_at"]?.string)
        )
    }
}

enum ChannelPostKind: String, Hashable, Sendable {
    case text
    case photo
    case video
    case voiceNote
    case poll

    var title: String {
        switch self {
        case .text: "Text"
        case .photo: "Photo"
        case .video: "Video"
        case .voiceNote: "Voice note"
        case .poll: "Poll"
        }
    }

    var symbol: String {
        switch self {
        case .text: "text.quote"
        case .photo: "photo"
        case .video: "video"
        case .voiceNote: "waveform"
        case .poll: "chart.bar"
        }
    }

    /// The `kind` value sent to the server for a new message. A poll has no
    /// direct server kind: it rides on a text message carrying the question
    /// and is attached afterwards (POST /messages/:id/poll).
    var serverValue: String {
        switch self {
        case .text: "text"
        case .photo: "photo"
        case .video: "video"
        case .voiceNote: "voice"
        case .poll: "text"
        }
    }
}

/// One reaction type on a channel post. The shared GREENFIELD_REACTION_TYPES
/// set — the same eight types (and glyphs) as CommentReactionCount on posts.
/// Glyphs are reaction content (the same as reactions on posts), not UI icons.
enum ChannelReaction: String, CaseIterable, Sendable {
    case like
    case love
    case laugh
    case fire
    case celebrate
    case insightful
    case support
    case curious

    var glyph: String {
        switch self {
        case .like: "👍"
        case .love: "❤️"
        case .laugh: "😂"
        case .fire: "🔥"
        case .celebrate: "🎉"
        case .insightful: "💡"
        case .support: "🙌"
        case .curious: "🤔"
        }
    }

    var label: String {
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
}

struct ChannelReactionCount: Hashable, Sendable {
    let type: String
    var count: Int
    var viewerReacted: Bool
}

struct ChannelPost: Identifiable, Hashable, Sendable {
    let id: String
    let channelID: String
    let author: SocialAuthor?
    let text: String?
    /// Mutable: a message posted as text becomes kind `.poll` once its poll
    /// is attached in the second call.
    var kind: ChannelPostKind
    let media: [SocialPostMedia]
    var poll: SocialPostPoll?
    var reactions: [ChannelReactionCount]
    var viewerReaction: String?
    let createdAt: Date?

    var totalReactions: Int { reactions.reduce(0) { $0 + max($1.count, 0) } }

    func reactionCount(for type: String) -> Int {
        reactions.first { $0.type == type }?.count ?? 0
    }

    /// Optimistic local reaction toggle (only used when the server call runs).
    mutating func applyReaction(_ type: String?) {
        if let previous = viewerReaction, let i = reactions.firstIndex(where: { $0.type == previous }) {
            reactions[i].count = max(0, reactions[i].count - 1)
            reactions[i].viewerReacted = false
        }
        viewerReaction = nil
        guard let type, !type.isEmpty else { return }
        if let i = reactions.firstIndex(where: { $0.type == type }) {
            reactions[i].count += 1
            reactions[i].viewerReacted = true
        } else {
            reactions.append(ChannelReactionCount(type: type, count: 1, viewerReacted: true))
        }
        viewerReaction = type
    }

    init(
        id: String,
        channelID: String,
        author: SocialAuthor? = nil,
        text: String? = nil,
        kind: ChannelPostKind = .text,
        media: [SocialPostMedia] = [],
        poll: SocialPostPoll? = nil,
        reactions: [ChannelReactionCount] = [],
        viewerReaction: String? = nil,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.channelID = channelID
        self.author = author
        self.text = text
        self.kind = kind
        self.media = media
        self.poll = poll
        self.reactions = reactions
        self.viewerReaction = viewerReaction
        self.createdAt = createdAt
    }

    init?(json value: JSONValue, channelID: String? = nil) {
        guard let id = value["id"]?.string ?? value["postId"]?.string, !id.isEmpty else { return nil }
        let resolvedChannelID = channelID ?? value["channelId"]?.string ?? value["channel_id"]?.string ?? ""
        let media = Self.media(from: value["media"], fallbackID: id)
        let poll = value["poll"].flatMap(SocialPostPoll.init(json:))
        let kind = Self.kind(
            raw: value["kind"]?.string ?? value["type"]?.string,
            hasPoll: poll != nil,
            media: media
        )
        let text = (value["text"]?.string ?? value["caption"]?.string ?? value["body"]?.string)
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        // Server shape: the viewer reaction lives inside the reactions
        // summary ({ total, viewerReaction, byType }).
        let viewerReaction = value["reactions"]?["viewerReaction"]?.string
            ?? value["viewerReaction"]?.string ?? value["viewer_reaction"]?.string
        self.init(
            id: id,
            channelID: resolvedChannelID,
            author: value["author"].flatMap(SocialPayloadDecoder.author),
            text: text,
            kind: kind,
            media: media,
            poll: poll,
            reactions: Self.reactionCounts(from: value["reactions"], viewerReaction: viewerReaction),
            viewerReaction: viewerReaction,
            createdAt: SocialPayloadDecoder.decodeDate(value["createdAt"]?.string ?? value["created_at"]?.string)
        )
    }

    /// Server shape: a single media object { kind: photo|video|voice, url,
    /// mimeType, durationSeconds }. Array shapes (older/alternate clients)
    /// still decode through the shared decoder. Server kinds map to the
    /// native media kinds the views switch on (image / video / audio).
    private static func media(from value: JSONValue?, fallbackID: String) -> [SocialPostMedia] {
        guard let value else { return [] }
        if let array = value.array {
            return array.enumerated().compactMap { index, item in
                SocialPayloadDecoder.media(item, fallbackID: "\(fallbackID)-media-\(index)")
            }
        }
        guard value["url"]?.string != nil else { return [] }
        let kind: String
        switch value["kind"]?.string?.lowercased() {
        case "video": kind = "video"
        case "voice", "audio": kind = "audio"
        default: kind = "image"
        }
        return [SocialPostMedia(
            id: "\(fallbackID)-media",
            url: value["url"]?.string.flatMap(URL.init(string:)),
            altText: nil,
            kind: kind,
            aspectRatio: nil,
            mimeType: value["mimeType"]?.string ?? value["mime_type"]?.string,
            duration: value["durationSeconds"]?.number ?? value["duration"]?.number
        )]
    }

    private static func kind(raw: String?, hasPoll: Bool, media: [SocialPostMedia]) -> ChannelPostKind {
        if hasPoll { return .poll }
        switch raw?.lowercased() {
        case "photo", "image": return .photo
        case "video": return .video
        case "voice_note", "voice-note", "voicenote", "voice", "audio": return .voiceNote
        case "poll": return .poll
        case "text", nil: break
        default: break
        }
        if media.contains(where: { $0.kind.lowercased().contains("audio") }) { return .voiceNote }
        if media.contains(where: { $0.kind.lowercased().contains("video") }) { return .video }
        if !media.isEmpty { return .photo }
        return .text
    }

    /// Reactions arrive as the server summary { total, viewerReaction,
    /// byType: { <type>: count } }, as an array of {type, count} objects
    /// (unknown types are kept by their raw key), or as a flat object keyed
    /// by type (the eight known types are read).
    static func reactionCounts(from value: JSONValue?, viewerReaction: String?) -> [ChannelReactionCount] {
        guard let value else { return [] }
        if let array = value.array {
            return array.compactMap { item in
                guard let type = item["type"]?.string ?? item["reaction"]?.string, !type.isEmpty else { return nil }
                return ChannelReactionCount(
                    type: type,
                    count: max(0, item["count"]?.int ?? item["total"]?.int ?? 0),
                    viewerReacted: item["viewerReacted"]?.bool ?? item["mine"]?.bool ?? (viewerReaction == type)
                )
            }
        }
        let countsValue = value["byType"] ?? value
        return ChannelReaction.allCases.compactMap { reaction in
            guard let count = countsValue[reaction.rawValue]?.int else { return nil }
            return ChannelReactionCount(type: reaction.rawValue, count: max(0, count), viewerReacted: viewerReaction == reaction.rawValue)
        }
    }
}

struct ChannelPostsPage: Sendable {
    var items: [ChannelPost]
    var nextCursor: String?
}

/// Poll draft for a channel announcement. Same rules as P6 post polls:
/// 2–4 options, each 1–25 characters, closes 5 minutes to 7 days out.
struct ChannelPollDraft: Hashable, Sendable {
    var question: String
    var options: [String]
    var closesAt: Date

    var trimmedQuestion: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedOptions: [String] {
        options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    var isValid: Bool {
        let questionOK = !trimmedQuestion.isEmpty && trimmedQuestion.count <= 200
        guard questionOK else { return false }
        let options = trimmedOptions
        guard options.count >= 2, options.count <= 4 else { return false }
        guard options.allSatisfy({ $0.count >= 1 && $0.count <= 25 }) else { return false }
        guard Set(options.map { $0.lowercased() }).count == options.count else { return false }
        let earliest = Date().addingTimeInterval(5 * 60)
        let latest = Date().addingTimeInterval(7 * 24 * 60 * 60)
        return closesAt >= earliest && closesAt <= latest
    }

    static func empty() -> ChannelPollDraft {
        ChannelPollDraft(question: "", options: ["", ""], closesAt: Date().addingTimeInterval(24 * 60 * 60))
    }
}
