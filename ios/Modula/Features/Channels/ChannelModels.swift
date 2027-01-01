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
//   POST   /v1/channels/:id/follow             -> { channelId, followed, followerCount, notificationPreference }
//   DELETE /v1/channels/:id/follow             -> same (notificationPreference null)
//   GET    /v1/channels/:id/notification-preference -> { channelId, level, muted } (followers only)
//   PUT    /v1/channels/:id/notification-preference { level?, muted? } -> same (partial update)
//   GET    /v1/channels/:id/messages?limit=&cursor=
//   POST   /v1/channels/:id/messages           { kind, text?, media? }
//   DELETE /v1/channels/:id/messages/:messageId
//   POST   /v1/channels/:id/messages/:messageId/react      { type | null } -> full message
//   POST   /v1/channels/:id/messages/:messageId/poll       { question?, options, closesAt }
//   GET    /v1/channels/:id/messages/:messageId/poll
//   POST   /v1/channels/:id/messages/:messageId/poll/vote  { optionId }
//   POST   /v1/channels/:id/messages/:messageId/pin        -> full message, pinnedAt set
//   DELETE /v1/channels/:id/messages/:messageId/pin        -> full message, pinnedAt null
//   POST   /v1/channels/:id/messages/:messageId/view       -> { channelId, messageId, viewed, counted, viewCount }
//
// Pin and view contracts come from server PRs modula-latest #665 (pin,
// migration 191) and #663 (view counts, migration 192), built against
// their stated contracts: one pin per channel (pinning another
// announcement replaces it), the message list returns the pinned
// announcement first, and `viewCount` is populated only for the message
// author (the channel owner) — it is null for everyone else, and the UI
// shows a count only where the server sent one.
//
// Truths the UI must not paper over:
// - A channel DTO carries ownerActorId + ownerHandle (nullable) and NO
//   owner name or avatar. A message DTO carries authorActorId and NO
//   nested author. Nothing here invents either.
// - `icon` is an opaque string of 1-200 characters (migration 143; the
//   service validates it with the same limits as custom feeds and never
//   fetches it). It has NO defined symbol, URL or emoji meaning in
//   production (API f6b3c33e), so this client does not render it, fetch
//   it or invent a picker convention for it; edits omit the field, which
//   preserves whatever the server holds.
//   Channel art is generated on device from the stable channel id; it is
//   not an uploaded cover and no cover field exists.
// - Channels are always public. There is no private channel, no search
//   and no unread state, so none is offered.
// - Per-channel notification preferences are the server contract of
//   modula-latest PR #669 (migration 193): a follower picks a level
//   (all / highlights / none) and can mute the channel, which silences
//   it without changing the level. Owners and non-followers have no
//   preference — the server answers 403 — so the UI offers the control
//   to followers only. Notifications are in-app only at this stage;
//   nothing here promises push notifications.
// - Reacting and voting need following the channel (the owner counts);
//   the server answers 403 otherwise. Blocks and owner mutes hide a
//   channel behind the same 404 as a deleted one.
// - The routes act as the account's primary identity only; they never
//   resolve X-Acting-Actor. The repository therefore refuses mutations
//   while a non-primary identity is acting, instead of silently writing
//   under the primary's name.
// - Media announcements (photo / video / voice) are created through the
//   generic attachments pipeline — the same one posts and web use:
//   POST /v1/attachments/uploads, then PUT …/:uploadId/content. The
//   pipeline's `originalURL` is an HTTPS …/v1/attachments/:id/content URL;
//   that URL is what a media message stores, and followers render it with
//   the same renderers that have always handled existing media messages.
//   One media item per message (server rule); the composer text is the
//   caption. A poll attaches to a text message only, so media and poll
//   are mutually exclusive in the composer.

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
    /// Raw server icon string, trimmed and kept only so the DTO is not
    /// silently lossy. It has no defined semantics, so it is never
    /// rendered, fetched or written back.
    var icon: String?
    let ownerActorId: String?
    /// The only owner identity the server sends. Nil stays nil — no
    /// invented name, no actor id dressed up as a handle.
    let ownerHandle: String?
    var followerCount: Int
    var messageCount: Int
    var isFollowing: Bool
    var isOwner: Bool
    /// The viewer's per-channel notification preference, as the server
    /// states it. Nil when the viewer is not following (the owner and
    /// non-followers have no preference) — never invented locally.
    var notificationPreference: ChannelNotificationPreference?
    /// Server row version, required as `expectedVersion` on edit.
    var version: Int
    let createdAt: Date?

    init(
        id: String,
        title: String,
        description: String? = nil,
        icon: String? = nil,
        ownerActorId: String? = nil,
        ownerHandle: String? = nil,
        followerCount: Int = 0,
        messageCount: Int = 0,
        isFollowing: Bool = false,
        isOwner: Bool = false,
        notificationPreference: ChannelNotificationPreference? = nil,
        version: Int = 0,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.icon = icon
        self.ownerActorId = ownerActorId
        self.ownerHandle = ownerHandle
        self.followerCount = followerCount
        self.messageCount = messageCount
        self.isFollowing = isFollowing
        self.isOwner = isOwner
        self.notificationPreference = notificationPreference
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
            icon: value["icon"]?.string.flatMap {
                let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty || trimmed.count > 200 ? nil : trimmed
            },
            ownerActorId: value["ownerActorId"]?.string,
            ownerHandle: value["ownerHandle"]?.string.flatMap { $0.isEmpty ? nil : $0 },
            followerCount: max(0, value["followerCount"]?.int ?? 0),
            messageCount: max(0, value["messageCount"]?.int ?? 0),
            isFollowing: value["followed"]?.bool ?? false,
            isOwner: value["owned"]?.bool ?? false,
            notificationPreference: value["notificationPreference"].flatMap {
                ChannelNotificationPreference(json: $0, fallbackChannelID: id)
            },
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
    /// The viewer's notification preference after the follow change, as
    /// the server states it (null when not following).
    var notificationPreference: ChannelNotificationPreference? = nil
}

/// How much of a channel's activity notifies a follower, in the app.
/// `all` = every announcement; `highlights` = pinned, poll and media
/// announcements only; `none` = never. Server values, exactly.
enum ChannelNotificationLevel: String, CaseIterable, Hashable, Sendable {
    case all
    case highlights
    case none

    var title: String {
        switch self {
        case .all: "All announcements"
        case .highlights: "Highlights only"
        case .none: "None"
        }
    }

    /// One line so the choice is informed, in the menu itself.
    var detail: String {
        switch self {
        case .all: "Every announcement in the app"
        case .highlights: "Pinned, polls and media only"
        case .none: "No notifications from this channel"
        }
    }
}

/// A follower's per-channel notification preference (server PR #669).
/// `muted` is separate from `level` on purpose: muting silences the
/// channel, and unmuting restores whatever level was chosen.
struct ChannelNotificationPreference: Hashable, Sendable {
    let channelId: String
    var level: ChannelNotificationLevel
    var muted: Bool

    init(channelId: String, level: ChannelNotificationLevel, muted: Bool) {
        self.channelId = channelId
        self.level = level
        self.muted = muted
    }

    /// Decodes the preference object. A missing channel id falls back to
    /// the channel the preference arrived on; an unknown level or a
    /// non-boolean `muted` makes the whole value nil rather than a guess.
    init?(json value: JSONValue, fallbackChannelID: String? = nil) {
        guard let level = value["level"]?.string.flatMap(ChannelNotificationLevel.init(rawValue:)),
              let muted = value["muted"]?.bool else { return nil }
        let channelId = value["channelId"]?.string ?? fallbackChannelID
        guard let channelId, !channelId.isEmpty else { return nil }
        self.init(channelId: channelId, level: level, muted: muted)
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
enum ChannelReaction: String, CaseIterable, Hashable, Sendable {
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
/// The server's three results rules, exactly as stored. Visibility of the
/// tallies themselves is still read from whether `totalVotes` arrived —
/// this only explains why, it never overrides the server.
enum ChannelPollResultsVisibility: String, CaseIterable, Hashable, Sendable {
    case always
    case afterVote
    case afterClose

    var title: String {
        switch self {
        case .always: "Always"
        case .afterVote: "After voting"
        case .afterClose: "When it closes"
        }
    }
}

struct ChannelPollUpdate: Hashable, Sendable {
    var poll: SocialPostPoll
    var resultsVisible: Bool
    /// Fields the shared SocialPostPoll decoder drops, carried here so a
    /// poll can really be cancelled (expectedVersion) and its rules can
    /// be stated rather than guessed.
    var version: Int?
    var status: String?
    var resultsVisibility: ChannelPollResultsVisibility?
    var allowsVoteChanges: Bool

    init?(json value: JSONValue) {
        guard let poll = SocialPostPoll(json: value) else { return nil }
        self.poll = poll
        // totalVotes is a number exactly when the server shows results.
        self.resultsVisible = value["totalVotes"]?.int != nil
        self.version = value["version"]?.int
        self.status = value["status"]?.string
        self.resultsVisibility = value["resultsVisibility"]?.string.flatMap(ChannelPollResultsVisibility.init(rawValue:))
        self.allowsVoteChanges = value["allowVoteChanges"]?.bool ?? true
    }

    init(
        poll: SocialPostPoll,
        resultsVisible: Bool,
        version: Int? = nil,
        status: String? = nil,
        resultsVisibility: ChannelPollResultsVisibility? = nil,
        allowsVoteChanges: Bool = true
    ) {
        self.poll = poll
        self.resultsVisible = resultsVisible
        self.version = version
        self.status = status
        self.resultsVisibility = resultsVisibility
        self.allowsVoteChanges = allowsVoteChanges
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
    var pollVersion: Int?
    var pollStatus: String?
    var pollResultsVisibility: ChannelPollResultsVisibility?
    var pollAllowsVoteChanges: Bool
    var reactions: [ChannelReactionCount]
    var viewerReaction: String?
    /// When this announcement was pinned, or nil. One pin per channel:
    /// the server replaces the previous pin when another announcement is
    /// pinned, and its list returns the pinned announcement first.
    var pinnedAt: Date?
    /// How many people have viewed this announcement. The server sends
    /// this only to the message author (the channel owner); it is nil
    /// for every other reader and the UI renders nothing then.
    var viewCount: Int?
    let version: Int
    let createdAt: Date?

    var isPinned: Bool { pinnedAt != nil }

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

    /// One place a server poll answer lands, so attach, vote and cancel
    /// can never update the tallies and forget the version.
    mutating func applyPoll(_ update: ChannelPollUpdate) {
        poll = update.poll
        pollResultsVisible = update.resultsVisible
        pollVersion = update.version
        pollStatus = update.status
        pollResultsVisibility = update.resultsVisibility
        pollAllowsVoteChanges = update.allowsVoteChanges
        kind = .poll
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
        pollVersion: Int? = nil,
        pollStatus: String? = nil,
        pollResultsVisibility: ChannelPollResultsVisibility? = nil,
        pollAllowsVoteChanges: Bool = true,
        reactions: [ChannelReactionCount] = [],
        viewerReaction: String? = nil,
        pinnedAt: Date? = nil,
        viewCount: Int? = nil,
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
        self.pollVersion = pollVersion
        self.pollStatus = pollStatus
        self.pollResultsVisibility = pollResultsVisibility
        self.pollAllowsVoteChanges = pollAllowsVoteChanges
        self.reactions = reactions
        self.viewerReaction = viewerReaction
        self.pinnedAt = pinnedAt
        self.viewCount = viewCount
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
            pollVersion: pollUpdate?.version,
            pollStatus: pollUpdate?.status,
            pollResultsVisibility: pollUpdate?.resultsVisibility,
            pollAllowsVoteChanges: pollUpdate?.allowsVoteChanges ?? true,
            reactions: Self.reactionCounts(from: value["reactions"], viewerReaction: viewerReaction),
            viewerReaction: viewerReaction,
            pinnedAt: SocialPayloadDecoder.decodeDate(value["pinnedAt"]?.string),
            viewCount: value["viewCount"]?.int.map { max(0, $0) },
            version: value["version"]?.int ?? 0,
            createdAt: SocialPayloadDecoder.decodeDate(value["createdAt"]?.string)
        )
    }

    /// Server shape: a single media object { kind: photo|video|voice, url,
    /// mimeType, durationSeconds }, or null. This is the exact shape
    /// `ChannelMessagePayload.mediaBody` writes, so a media announcement
    /// posted natively decodes back into the media the renderers play.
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

/// The server's answer to recording a view (server PR #663). `counted`
/// is true only on the viewer's first view of the announcement.
/// `viewCount` follows the same rule as the message DTO: a number only
/// for the message author (the channel owner), null for everyone else.
struct ChannelMessageViewResult: Hashable, Sendable {
    let channelId: String
    let messageId: String
    let viewed: Bool
    let counted: Bool
    let viewCount: Int?
}

/// How an owner-facing view count reads. Pure, so the wording is pinned
/// in tests; a count is only ever formatted from a number the server
/// actually sent — nil never reaches this.
enum ChannelViewCountPresentation {
    static func label(for viewCount: Int) -> String {
        let count = max(0, viewCount)
        return "\(count.formatted(.number)) \(count == 1 ? "view" : "views")"
    }
}

// MARK: - Media announcements

/// The server's three media kinds for a channel message. The raw value is
/// the exact string the server expects both as the message `kind` and as
/// `media.kind` — they must match or the server refuses the post.
enum ChannelMediaKind: String, Hashable, Sendable, CaseIterable {
    case photo
    case video
    case voice

    var serverValue: String { rawValue }

    /// The server checks `media.mimeType` starts with this prefix.
    var mimePrefix: String {
        switch self {
        case .photo: "image/"
        case .video: "video/"
        case .voice: "audio/"
        }
    }

    var postKind: ChannelPostKind {
        switch self {
        case .photo: .photo
        case .video: .video
        case .voice: .voiceNote
        }
    }

    var title: String {
        switch self {
        case .photo: "Photo"
        case .video: "Video"
        case .voice: "Voice note"
        }
    }
}

/// One uploaded media item, ready to post. Built only from a finished
/// attachments-pipeline upload, and validated against the server's own
/// message rules before any request is sent, so a bad item fails here
/// with a reason instead of as an opaque server refusal.
struct ChannelMediaAttachment: Hashable, Sendable {
    let kind: ChannelMediaKind
    let url: URL
    let mimeType: String?
    /// Whole seconds. Photos never carry one; voice notes must.
    let durationSeconds: Int?

    var validationError: String? {
        guard url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil else {
            return "The uploaded media does not have a secure link followers can open."
        }
        if let mimeType, !mimeType.hasPrefix(kind.mimePrefix) {
            return "That file is not a \(kind.title.lowercased()) the channel can post."
        }
        switch kind {
        case .photo:
            if durationSeconds != nil { return "A photo cannot carry a duration." }
        case .video:
            if let durationSeconds, !(1...3600).contains(durationSeconds) {
                return "That video is longer than a channel announcement can carry."
            }
        case .voice:
            guard let durationSeconds else { return "A voice note needs its duration before it can post." }
            guard (1...3600).contains(durationSeconds) else {
                return "That voice note is longer than a channel announcement can carry."
            }
        }
        return nil
    }

    var isValid: Bool { validationError == nil }

    /// The server stores whole seconds, 1...3600. A sub-second clip rounds
    /// up to 1 rather than down to an invalid 0.
    static func durationSeconds(from duration: TimeInterval?) -> Int? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        return max(1, Int(duration.rounded()))
    }
}

/// The exact JSON bodies for posting to a channel, in one place so the
/// repository and the tests can never drift apart.
enum ChannelMessagePayload {
    static func textBody(text: String) -> [String: JSONValue] {
        ["kind": .string("text"), "text": .string(text)]
    }

    /// Nil when the media fails the server's own rules. The caption is
    /// optional: an empty caption omits `text` entirely, because the
    /// server treats an empty string as no caption but a present string
    /// must be 1...5000 characters after trimming.
    static func mediaBody(caption: String, media: ChannelMediaAttachment) -> [String: JSONValue]? {
        guard media.isValid else { return nil }
        var mediaObject: [String: JSONValue] = [
            "kind": .string(media.kind.serverValue),
            "url": .string(media.url.absoluteString),
        ]
        if let mimeType = media.mimeType { mediaObject["mimeType"] = .string(mimeType) }
        if let duration = media.durationSeconds { mediaObject["durationSeconds"] = .number(Double(duration)) }
        var body: [String: JSONValue] = [
            "kind": .string(media.kind.serverValue),
            "media": .object(mediaObject),
        ]
        let caption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if !caption.isEmpty { body["text"] = .string(caption) }
        return body
    }
}

/// Poll draft for a channel announcement. Same rules as the server's post
/// polls: 2–4 options, each 1–25 characters, question at most 200,
/// closes 5 minutes to 7 days out.
struct ChannelPollDraft: Hashable, Sendable {
    var question: String
    var options: [String]
    var closesAt: Date
    /// The server's own defaults, now a real choice in the composer.
    var resultsVisibility: ChannelPollResultsVisibility = .afterVote
    var allowsVoteChanges: Bool = true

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

// MARK: - Generated channel art

/// The deterministic identity behind a channel's generated art. Seeded
/// from the stable server id alone, so renaming a channel never repaints
/// it and every device draws the same art without storing or fetching an
/// image. FNV-1a, never `Hasher`: Swift's hasher is seeded per launch.
/// A channel that does not exist yet (the create preview) has no id, so
/// its preview seeds from the name being typed and the editor says the
/// final pattern settles when the channel is created.
struct ChannelArtIdentity: Hashable, Sendable {
    static let paletteCount = 8
    static let patternCount = 4

    let paletteIndex: Int
    let patternIndex: Int
    /// 0..<1 placements for the pattern's two main shapes.
    let phase: Double
    let secondaryPhase: Double
    /// One or two letters from the title; empty when the title has no
    /// letters or digits at all, in which case the art draws a megaphone.
    let initials: String

    static func make(id: String, title: String) -> ChannelArtIdentity {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = trimmedID.isEmpty
            ? "preview:" + title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            : "channel:" + trimmedID
        let hash = fnv1a(key)
        return ChannelArtIdentity(
            paletteIndex: Int(hash % UInt64(paletteCount)),
            patternIndex: Int((hash >> 8) % UInt64(patternCount)),
            phase: Double((hash >> 16) % 1_000) / 1_000,
            secondaryPhase: Double((hash >> 32) % 1_000) / 1_000,
            initials: initials(for: title)
        )
    }

    static func fnv1a(_ value: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    static func initials(for title: String) -> String {
        let words = title.split { !$0.isLetter && !$0.isNumber }
        let letters = words.prefix(2).compactMap { $0.first }
        if letters.count == 2 { return String(letters).uppercased() }
        if let word = words.first {
            return String(word.prefix(1)).uppercased()
        }
        return ""
    }
}

// MARK: - Filtering what is already loaded

/// There is no channel search endpoint. This filters only the pages the
/// list has already loaded, in their server order, and the UI labels it
/// as exactly that. It never touches the cursor: loading more appends
/// the next server page and the same filter simply applies to more rows.
enum ChannelLoadedFilter {
    static func isActive(_ query: String) -> Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func apply(_ channels: [BroadcastChannel], query: String) -> [BroadcastChannel] {
        let needle = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return channels }
        let terms = needle.split(separator: " ").map(String.init)
        return channels.filter { channel in
            let haystack = fold([
                channel.title,
                channel.ownerHandle.map { "@" + $0 } ?? "",
                channel.description ?? "",
            ].joined(separator: " "))
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

// MARK: - Reaction presentation

/// Which reaction chips an announcement shows: the ones that exist.
/// Eight empty circles said nothing and cost a row on every post; the
/// picker carries the full set, the timeline carries the truth. The
/// viewer's own reaction always shows, even if a stale count reads zero,
/// so it can always be taken back.
enum ChannelReactionPresentation {
    struct Chip: Hashable, Sendable, Identifiable {
        let reaction: ChannelReaction
        let count: Int
        let selected: Bool
        var id: String { reaction.rawValue }
    }

    static func chips(for post: ChannelPost) -> [Chip] {
        ChannelReaction.allCases.compactMap { reaction in
            let count = max(0, post.reactionCount(for: reaction.rawValue))
            let selected = post.viewerReaction == reaction.rawValue
            guard count > 0 || selected else { return nil }
            return Chip(reaction: reaction, count: count, selected: selected)
        }
    }
}

/// Client-side refusals, before any request is sent.
enum ChannelsClientError: Error, Equatable, Sendable {
    case signedOut
    /// The channel routes write as the primary identity only, and a
    /// non-primary identity is acting right now.
    case actingAsNonPrimary
    /// A media item that fails the server's own message rules, refused
    /// locally with the reason instead of as an opaque server error.
    case invalidMedia(String)

    var message: String {
        switch self {
        case .signedOut:
            "Sign in to modula to do that."
        case .actingAsNonPrimary:
            "Channels currently act as your primary identity, so this is paused while you are acting as another identity. Switch back to your primary identity to continue."
        case .invalidMedia(let reason):
            reason
        }
    }
}
