import Foundation

// MARK: - P4 — Broadcast channels ("Channels" module, FEATURES.md §12)
//
// IG Broadcast Channels model: one-to-many creator channel. A creator posts
// announcements (text / voice notes / photos / videos / polls); followers
// react and vote but cannot reply — there is deliberately no reply composer
// anywhere in this feature.
//
// Server contract (assumption — the server routes are being built in parallel
// by a sibling agent against the same FEATURES.md §12 section; nothing below
// is verified against a live endpoint yet):
//   GET    /v1/channels                        list (mine + followed + public)
//   POST   /v1/channels                        create { title, description? }
//   GET    /v1/channels/:id                    one channel
//   POST   /v1/channels/:id/follow            follow
//   DELETE /v1/channels/:id/follow            unfollow
//   GET    /v1/channels/:id/posts?limit=&cursor=
//   POST   /v1/channels/:id/posts             { text?, kind, mediaIds?, poll? }
//   PUT    /v1/channels/:id/posts/:postId/reaction   { type }
//   DELETE /v1/channels/:id/posts/:postId/reaction
//   POST   /v1/channels/:id/posts/:postId/poll/vote  { optionId }
//   GET    /v1/channels/:id/posts/:postId/poll
// Channel polls reuse the P6 post-poll model (2–4 options, 1–25 chars each,
// closes 5 minutes to 7 days after posting) and the native SocialPostPoll
// decoder, so channel polls light up with the same rules as post polls.
// Media uploads reuse the existing Greenfield media upload session; the post
// body carries the returned attachment ids in `mediaIds`.
// All decoding below is tolerant: unknown fields are ignored, missing counts
// read as zero, and a channel or post that cannot be identified is skipped
// rather than failing the whole list.

/// Shell gate. Release builds are always off, including when a debug default
/// was copied onto a device. Debug defaults on so the local shell can be
/// reviewed — this matches the Community shell flag.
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
        if release { return false }
        guard defaults.object(forKey: storageKey) != nil else { return true }
        return defaults.bool(forKey: storageKey)
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        guard !isReleaseBuild else { return }
        defaults.set(enabled, forKey: storageKey)
    }
}

/// Live Greenfield `/v1/channels` client. Off by default in Debug (key unset
/// or false). Always off in Release until the server routes ship and the
/// coordinator flips the default. The list screen says so honestly instead
/// of showing placeholder channels.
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
        if release { return false }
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
        let ownerValue = value["owner"]
        let owner = ownerValue.flatMap(SocialPayloadDecoder.author)
            ?? (value["ownerId"]?.string ?? value["owner_id"]?.string).map {
                SocialAuthor(id: $0, handle: $0, displayName: $0, avatarURL: nil)
            }
        self.init(
            id: id,
            title: title,
            description: (value["description"]?.string ?? value["about"]?.string).flatMap {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
            },
            owner: owner,
            followerCount: value["followerCount"]?.int ?? value["followers"]?.int
                ?? value["subscriberCount"]?.int ?? value["subscribers"]?.int ?? 0,
            isFollowing: value["isFollowing"]?.bool ?? value["following"]?.bool ?? value["is_following"]?.bool ?? false,
            isOwner: value["isOwner"]?.bool ?? value["is_owner"]?.bool ?? value["ownedByMe"]?.bool ?? false,
            canPost: value["canPost"]?.bool ?? value["can_post"]?.bool ?? value["isOwner"]?.bool ?? false,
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

    /// The `kind` value sent to the server for a new post.
    var serverValue: String {
        switch self {
        case .text: "text"
        case .photo: "photo"
        case .video: "video"
        case .voiceNote: "voice_note"
        case .poll: "poll"
        }
    }
}

/// One reaction type on a channel post. Glyphs are reaction content (the
/// same as reactions on posts), not UI icons.
enum ChannelReaction: String, CaseIterable, Sendable {
    case heart
    case thumbsUp = "thumbs_up"
    case laugh
    case wow
    case sad
    case fire

    var glyph: String {
        switch self {
        case .heart: "❤️"
        case .thumbsUp: "👍"
        case .laugh: "😂"
        case .wow: "😮"
        case .sad: "😢"
        case .fire: "🔥"
        }
    }

    var label: String {
        switch self {
        case .heart: "Love"
        case .thumbsUp: "Like"
        case .laugh: "Laugh"
        case .wow: "Wow"
        case .sad: "Sad"
        case .fire: "Fire"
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
    let kind: ChannelPostKind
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
        let media = (value["media"]?.array ?? []).enumerated().compactMap { index, item in
            SocialPayloadDecoder.media(item, fallbackID: "\(id)-media-\(index)")
        }
        let poll = value["poll"].flatMap(SocialPostPoll.init(json:))
        let kind = Self.kind(
            raw: value["kind"]?.string ?? value["type"]?.string,
            hasPoll: poll != nil,
            media: media
        )
        let text = (value["text"]?.string ?? value["caption"]?.string ?? value["body"]?.string)
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        self.init(
            id: id,
            channelID: resolvedChannelID,
            author: value["author"].flatMap(SocialPayloadDecoder.author),
            text: text,
            kind: kind,
            media: media,
            poll: poll,
            reactions: Self.reactionCounts(from: value["reactions"], viewerReaction: value["viewerReaction"]?.string ?? value["viewer_reaction"]?.string),
            viewerReaction: value["viewerReaction"]?.string ?? value["viewer_reaction"]?.string,
            createdAt: SocialPayloadDecoder.decodeDate(value["createdAt"]?.string ?? value["created_at"]?.string)
        )
    }

    private static func kind(raw: String?, hasPoll: Bool, media: [SocialPostMedia]) -> ChannelPostKind {
        if hasPoll { return .poll }
        switch raw?.lowercased() {
        case "photo", "image": return .photo
        case "video": return .video
        case "voice_note", "voice-note", "voicenote", "audio": return .voiceNote
        case "poll": return .poll
        case "text", nil: break
        default: break
        }
        if media.contains(where: { $0.kind.lowercased().contains("audio") }) { return .voiceNote }
        if media.contains(where: { $0.kind.lowercased().contains("video") }) { return .video }
        if !media.isEmpty { return .photo }
        return .text
    }

    /// Reactions arrive either as an array of {type, count} objects (unknown
    /// types are kept by their raw key) or as an object keyed by type (the
    /// six known types are read).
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
        return ChannelReaction.allCases.compactMap { reaction in
            guard let count = value[reaction.rawValue]?.int else { return nil }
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
