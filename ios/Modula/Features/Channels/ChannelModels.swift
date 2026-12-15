import Foundation

// MARK: - Broadcast channels, real v1 (FEATURES.md §12)
//
// One-to-many public channels. The owner posts announcements and polls;
// followers react and vote but cannot reply — there is deliberately no
// reply composer anywhere in this feature.
//
// Server contract — verified 2026-12-14 against the Greenfield channels
// service and contracts (migration 143, PR #360; GET /v1/channels answers
// 200 in production), NOT assumed:
//   GET    /v1/channels?filter=all|owned|followed&limit=&cursor=
//   POST   /v1/channels                        { title, description? }
//   GET    /v1/channels/:id
//   PATCH  /v1/channels/:id                    { title?, description?, expectedVersion }
//   DELETE /v1/channels/:id
//   POST   /v1/channels/:id/follow             -> { channelId, followed, followerCount }
//   DELETE /v1/channels/:id/follow             -> same
//   GET    /v1/channels/:id/messages?limit=&cursor=
//   POST   /v1/channels/:id/messages           { kind, text?, media? }
//   DELETE /v1/channels/:id/messages/:messageId
//   POST   /v1/channels/:id/messages/:messageId/react      { type | null } -> full message
//   POST   /v1/channels/:id/messages/:messageId/poll       { question?, options, closesAt }
//   GET    /v1/channels/:id/messages/:messageId/poll
//   POST   /v1/channels/:id/messages/:messageId/poll/vote  { optionId }
//
// Truths the UI must not paper over:
// - A channel DTO carries ownerActorId + ownerHandle (nullable) and NO
//   owner name or avatar. A message DTO carries authorActorId and NO
//   nested author. Nothing here invents either.
// - Channels are always public. There is no private channel, no search,
//   no unread state, no mute and no channel notifications on the server,
//   so none is offered.
// - Reacting and voting need following the channel (the owner counts);
//   the server answers 403 otherwise. Blocks and owner mutes hide a
//   channel behind the same 404 as a deleted one.
// - The routes act as the account's primary identity only; they never
//   resolve X-Acting-Actor. The repository therefore refuses mutations
//   while a non-primary identity is acting, instead of silently writing
//   under the primary's name.
// - Uploaded media is NOT production-real: the server stores an arbitrary
//   HTTPS URL and the attachment access checker does not know channel
//   messages, so an uploaded photo/video/voice note would generally be
//   readable only by its owner. v1 creates text and polls only. A media
//   message that already exists still renders from its URL.

/// Shell gate. Real v1 is on by default in Debug and Release; a stored
/// `false` is an explicit on-device kill switch, nothing else.
enum ChannelFeatureFlags {
    static let storageKey = "dev.channels.shell"

    static var isEnabled: Bool { isEnabled(defaults: .standard) }

    static func isEnabled(defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: storageKey) != nil else { return true }
        return defaults.bool(forKey: storageKey)
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: storageKey)
    }
}

/// Live Greenfield `/v1/channels` client. On by default in Debug AND
/// Release (2026-12-14: Andrei's Debug phone build showed "Broadcast
/// channels are not available yet" with a disabled + while production was
/// already serving the routes). The key is new on purpose: the old
/// `dev.channels.api` meant "opt in to an unfinished client", so a stale
/// value from that era must not keep the real feature dark. A stored
/// `false` under this key is an explicit kill switch.
enum ChannelAPIFeatureFlags {
    static let storageKey = "dev.channels.api.v1"

    static var isEnabled: Bool { isEnabled(defaults: .standard) }

    static func isEnabled(defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: storageKey) != nil else { return true }
        return defaults.bool(forKey: storageKey)
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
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

/// The three server list filters. `all` really is all public channels,
/// including the viewer's own and followed ones — rows carry a badge
/// instead of the client pretending Discover excludes them (which would
/// also break cursor pagination).
enum ChannelListFilter: String, CaseIterable, Hashable, Sendable {
    case discover
    case owned
    case followed

    var title: String {
        switch self {
        case .discover: "Discover"
        case .owned: "Yours"
        case .followed: "Following"
        }
    }

    var serverValue: String {
        switch self {
        case .discover: "all"
        case .owned: "owned"
        case .followed: "followed"
        }
    }

    /// Owned/followed are per-account; signed out the server can only
    /// answer an empty page, so the UI says "sign in" instead of "none".
    var needsSession: Bool { self != .discover }
}

struct BroadcastChannel: Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var description: String?
    let ownerActorId: String?
    /// The only owner identity the server sends. Nil stays nil — no
    /// invented name, no actor id dressed up as a handle.
    let ownerHandle: String?
    var followerCount: Int
    var messageCount: Int
    var isFollowing: Bool
    var isOwner: Bool
    /// Server row version, required as `expectedVersion` on edit.
    var version: Int
    let createdAt: Date?

    init(
        id: String,
        title: String,
        description: String? = nil,
        ownerActorId: String? = nil,
        ownerHandle: String? = nil,
        followerCount: Int = 0,
        messageCount: Int = 0,
        isFollowing: Bool = false,
        isOwner: Bool = false,
        version: Int = 0,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.ownerActorId = ownerActorId
        self.ownerHandle = ownerHandle
        self.followerCount = followerCount
        self.messageCount = messageCount
        self.isFollowing = isFollowing
        self.isOwner = isOwner
        self.version = version
        self.createdAt = createdAt
    }

    init?(json value: JSONValue) {
        guard let id = value["id"]?.string, !id.isEmpty else { return nil }
        let title = (value["title"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        self.init(
            id: id,
            title: title,
            description: value["description"]?.string.flatMap {
                let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            },
            ownerActorId: value["ownerActorId"]?.string,
            ownerHandle: value["ownerHandle"]?.string.flatMap { $0.isEmpty ? nil : $0 },
            followerCount: max(0, value["followerCount"]?.int ?? 0),
            messageCount: max(0, value["messageCount"]?.int ?? 0),
            isFollowing: value["followed"]?.bool ?? false,
            isOwner: value["owned"]?.bool ?? false,
            version: value["version"]?.int ?? 0,
            createdAt: SocialPayloadDecoder.decodeDate(value["createdAt"]?.string)
        )
    }
}

struct ChannelPage: Sendable {
    var items: [BroadcastChannel]
    var nextCursor: String?
}

/// The server's follow answer. `followerCount` is the truth after the
/// write — the store applies it exactly and never re-derives it with a
/// local +1/-1 on top of an optimistic guess (the old double-count).
struct ChannelFollowState: Hashable, Sendable {
    let channelId: String
    let followed: Bool
    let followerCount: Int
}

enum ChannelPostKind: String, Hashable, Sendable {
    case text
    case photo
    case video
    case voiceNote
    case poll

    var title: String {
        switch self {
        case .text: "Announcement"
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
}

/// One reaction type on a channel post. The shared GREENFIELD_REACTION_TYPES
/// set — the same eight types (and glyphs) as reactions on posts.
/// Glyphs are reaction content, not UI icons.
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

/// A poll plus whether its tallies are visible to this viewer. The server
/// sends `voteCount`/`totalVotes` as null while results are hidden
/// (afterVote / afterClose); the shared SocialPostPoll decoder reads null
/// as zero, so visibility travels alongside and the UI never presents
/// hidden results as 0%.
struct ChannelPollUpdate: Hashable, Sendable {
    var poll: SocialPostPoll
    var resultsVisible: Bool

    init?(json value: JSONValue) {
        guard let poll = SocialPostPoll(json: value) else { return nil }
        self.poll = poll
        // totalVotes is a number exactly when the server shows results.
        self.resultsVisible = value["totalVotes"]?.int != nil
    }

    init(poll: SocialPostPoll, resultsVisible: Bool) {
        self.poll = poll
        self.resultsVisible = resultsVisible
    }
}

struct ChannelPost: Identifiable, Hashable, Sendable {
    let id: String
    let channelID: String
    /// The only author field the server sends. The channel owner posts
    /// every announcement, so the byline is the channel's, not a guessed
    /// person.
    let authorActorId: String?
    let text: String?
    /// Mutable: a message posted as text becomes kind `.poll` once its poll
    /// is attached in the second call.
    var kind: ChannelPostKind
    let media: [SocialPostMedia]
    var poll: SocialPostPoll?
    var pollResultsVisible: Bool
    var reactions: [ChannelReactionCount]
    var viewerReaction: String?
    let version: Int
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
        authorActorId: String? = nil,
        text: String? = nil,
        kind: ChannelPostKind = .text,
        media: [SocialPostMedia] = [],
        poll: SocialPostPoll? = nil,
        pollResultsVisible: Bool = true,
        reactions: [ChannelReactionCount] = [],
        viewerReaction: String? = nil,
        version: Int = 0,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.channelID = channelID
        self.authorActorId = authorActorId
        self.text = text
        self.kind = kind
        self.media = media
        self.poll = poll
        self.pollResultsVisible = pollResultsVisible
        self.reactions = reactions
        self.viewerReaction = viewerReaction
        self.version = version
        self.createdAt = createdAt
    }

    init?(json value: JSONValue, channelID: String? = nil) {
        guard let id = value["id"]?.string, !id.isEmpty else { return nil }
        let resolvedChannelID = channelID ?? value["channelId"]?.string ?? ""
        let media = Self.media(from: value["media"], fallbackID: id)
        let pollUpdate = value["poll"].flatMap(ChannelPollUpdate.init(json:))
        let kind = Self.kind(
            raw: value["kind"]?.string,
            hasPoll: pollUpdate != nil,
            media: media
        )
        let text = value["text"]?.string
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let viewerReaction = value["reactions"]?["viewerReaction"]?.string
        self.init(
            id: id,
            channelID: resolvedChannelID,
            authorActorId: value["authorActorId"]?.string,
            text: text,
            kind: kind,
            media: media,
            poll: pollUpdate?.poll,
            pollResultsVisible: pollUpdate?.resultsVisible ?? true,
            reactions: Self.reactionCounts(from: value["reactions"], viewerReaction: viewerReaction),
            viewerReaction: viewerReaction,
            version: value["version"]?.int ?? 0,
            createdAt: SocialPayloadDecoder.decodeDate(value["createdAt"]?.string)
        )
    }

    /// Server shape: a single media object { kind: photo|video|voice, url,
    /// mimeType, durationSeconds }, or null. Render-only in v1 — see the
    /// media note at the top of this file.
    private static func media(from value: JSONValue?, fallbackID: String) -> [SocialPostMedia] {
        guard let value, let urlString = value["url"]?.string, let url = URL(string: urlString) else { return [] }
        let kind: String
        switch value["kind"]?.string?.lowercased() {
        case "video": kind = "video"
        case "voice", "audio": kind = "audio"
        default: kind = "image"
        }
        return [SocialPostMedia(
            id: "\(fallbackID)-media",
            url: url,
            altText: nil,
            kind: kind,
            aspectRatio: nil,
            mimeType: value["mimeType"]?.string,
            duration: value["durationSeconds"]?.number
        )]
    }

    private static func kind(raw: String?, hasPoll: Bool, media: [SocialPostMedia]) -> ChannelPostKind {
        if hasPoll { return .poll }
        switch raw?.lowercased() {
        case "photo", "image": return .photo
        case "video": return .video
        case "voice", "audio": return .voiceNote
        case "poll": return .poll
        default: break
        }
        if media.contains(where: { $0.kind.lowercased().contains("audio") }) { return .voiceNote }
        if media.contains(where: { $0.kind.lowercased().contains("video") }) { return .video }
        if !media.isEmpty { return .photo }
        return .text
    }

    /// Reactions arrive as the server summary { total, viewerReaction,
    /// byType: { <type>: count } }.
    static func reactionCounts(from value: JSONValue?, viewerReaction: String?) -> [ChannelReactionCount] {
        guard let value else { return [] }
        let countsValue = value["byType"] ?? value
        return ChannelReaction.allCases.compactMap { reaction in
            guard let count = countsValue[reaction.rawValue]?.int, count > 0 else { return nil }
            return ChannelReactionCount(type: reaction.rawValue, count: count, viewerReacted: viewerReaction == reaction.rawValue)
        }
    }
}

struct ChannelPostsPage: Sendable {
    var items: [ChannelPost]
    var nextCursor: String?
}

/// Poll draft for a channel announcement. Same rules as the server's post
/// polls: 2–4 options, each 1–25 characters, question at most 200,
/// closes 5 minutes to 7 days out.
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

/// Client-side refusals, before any request is sent.
enum ChannelsClientError: Error, Equatable, Sendable {
    case signedOut
    /// The channel routes write as the primary identity only, and a
    /// non-primary identity is acting right now.
    case actingAsNonPrimary

    var message: String {
        switch self {
        case .signedOut:
            "Sign in to Modula to do that."
        case .actingAsNonPrimary:
            "Channels currently act as your primary identity, so this is paused while you are acting as another identity. Switch back to your primary identity to continue."
        }
    }
}
