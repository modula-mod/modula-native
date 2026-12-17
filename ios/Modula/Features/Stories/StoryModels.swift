import CoreGraphics
import Foundation
import Observation
import OSLog

typealias StoryID = String

enum StoryRingState: String, Hashable, Sendable {
    case unseen
    case seen
    case own
}

enum StoryKind: String, Hashable, Sendable {
    case image
    case text
    case video
    case unknown

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "image", "photo": self = .image
        case "text": self = .text
        case "video": self = .video
        default: self = .unknown
        }
    }
}

struct StoryItem: Identifiable, Hashable, Sendable {
    let id: StoryID
    let author: ConversationParticipant
    let createdAt: Date
    let expiresAt: Date?
    let kind: StoryKind
    let media: MediaResource?
    let text: String?
    let background: String?
    let seen: Bool
    let isOwn: Bool
    let viewerCount: Int?
    /// My reaction on someone else's item (`reactions` capability; `GET /v1/stories/:groupId`).
    var viewerReaction: String? = nil
    /// P8: who can see this item (`audience` / `visibility` on the payload).
    var audience: StoryAudience = .unknown
    /// P8: interactive stickers (poll/quiz/question/Add Yours) with live results.
    var stickers: [StorySticker] = []
    /// P8: item-level music reference (never a sticker).
    var music: StoryMusic? = nil
    /// P8: set when the author edited the story (within 15 min of posting).
    var editedAt: Date? = nil

    var isEdited: Bool { editedAt != nil }

    var ring: StoryRingState {
        if isOwn { return .own }
        return seen ? .seen : .unseen
    }
}

/// Additive rail preview from server PR #624 (PR-only when this was
/// written, so every field stays optional at the wire): the one real
/// live item the server chose for an expanded card. Absent or null on
/// older servers, the add-story entry, muted owners and groups with
/// nothing ready -- never a stand-in.
struct StoryRailPreview: Hashable, Sendable {
    let itemID: String
    let mediaKind: StoryKind
    let mediaURL: URL?
    let thumbnailURL: URL?
    let previewURL: URL?
    let viewed: Bool
    let createdAt: Date?
    let expiresAt: Date?

    /// The still a card may draw. An image prefers its generated
    /// preview, then thumbnail, then the original; a video may only
    /// ever show a generated poster, so an inline video with no
    /// poster keeps the neutral card instead of handing a film file
    /// to the image pipeline.
    var cardImageURL: URL? {
        switch mediaKind {
        case .image: previewURL ?? thumbnailURL ?? mediaURL
        case .video: previewURL ?? thumbnailURL
        case .text, .unknown: nil
        }
    }
}

struct StoryGroup: Identifiable, Hashable, Sendable {
    let id: String
    let author: ConversationParticipant
    var items: [StoryItem]
    var isOwn: Bool
    var reportedRing: StoryRingState? = nil
    /// Item count reported by the rail. `GET /v1/stories/rail` returns summaries only
    /// (`items` stay empty until the group is hydrated), so this is how a rail entry
    /// says "this author has live stories".
    var itemCount: Int? = nil
    /// Server-chosen rail preview (#624), when the rail carried one.
    var railPreview: StoryRailPreview? = nil

    var ring: StoryRingState {
        if let reportedRing { return reportedRing }
        if isOwn { return .own }
        return items.contains(where: { !$0.seen }) ? .unseen : .seen
    }

    var representative: StoryItem? { items.first }
    var hasStories: Bool { !items.isEmpty || (itemCount ?? 0) > 0 }
    /// P8: every item is Close Friends only — the tray draws a green ring.
    var isCloseFriends: Bool { !items.isEmpty && items.allSatisfy { $0.audience == .closeFriends } }
    /// Only the server's `add:` entry (or an own entry with nothing in it) opens the composer.
    /// An own rail summary with `itemCount > 0` is a real story even though `items` is empty.
    var isComposerPlaceholder: Bool { id.hasPrefix("add:") || (isOwn && !hasStories) }
    /// The rail summary promises more items than are loaded, so the group must be fetched.
    var needsHydration: Bool { items.isEmpty || items.count < (itemCount ?? 0) }
}

/// Copy for Story Insights. Only expiry is computed; view counts come from the item payload.
enum StoryInsightFacts {
    static func remaining(until expiresAt: Date?, now: Date = Date()) -> String? {
        guard let expiresAt else { return nil }
        let seconds = expiresAt.timeIntervalSince(now)
        if seconds <= 0 { return "This story has expired" }
        let hours = Int(seconds / 3600)
        if hours >= 1 {
            return hours == 1 ? "1 hour remaining" : "\(hours) hours remaining"
        }
        let minutes = max(1, Int(seconds / 60))
        return minutes == 1 ? "1 minute remaining" : "\(minutes) minutes remaining"
    }
}

/// The one Story audience decision (audit 2/14). An audience is never
/// substituted: Close Friends without the server capability is blocked,
/// not widened to Followers, and a missing or unrecognised audience is
/// blocked, not defaulted to Everyone. Stories have no Only Me audience,
/// so fail-closed here means no request until the person chooses.
///
/// The display audience now fails closed too (unknown stays unknown);
/// the publishable wire values are its known cases, never unknown, so
/// the two cannot drift into publishing an audience nobody chose.
enum StoryPublishAudience {
    static let known: Set<String> = Set(StoryAudience.allCases.filter { $0 != .unknown }.map(\.rawValue))
    static let unknown = "unknown"
    static let closeFriendsUnavailableMessage = "Close Friends isn’t available right now, so this story wasn’t shared. It stays in your draft — try again, or choose a different audience."
    static let unknownMessage = "Choose who can see this story before sharing it. Your draft is kept."

    enum PublishDecision: Equatable, Sendable {
        case publish(String)
        case closeFriendsUnavailable
        case unknownAudience

        var blockedMessage: String? {
            switch self {
            case .publish: nil
            case .closeFriendsUnavailable: StoryPublishAudience.closeFriendsUnavailableMessage
            case .unknownAudience: StoryPublishAudience.unknownMessage
            }
        }
    }

    static func decision(visibility: String?, closeFriendsEnabled: Bool) -> PublishDecision {
        guard let visibility, known.contains(visibility) else { return .unknownAudience }
        if visibility == "close", !closeFriendsEnabled { return .closeFriendsUnavailable }
        return .publish(visibility)
    }

    /// What a restored draft shows: its own known audience, otherwise an
    /// explicit unknown the person must replace — never Everyone.
    static func restored(_ visibility: String?) -> String {
        guard let visibility, known.contains(visibility) else { return unknown }
        return visibility
    }
}

struct StoryBackendCapabilities: Sendable, Equatable {
    var list = false
    var create = false
    var viewers = false
    var reply = false
    var react = false
    var privacy = false
    var video = false
    /// Migration 092, advertised by `GET /v1/stories/capabilities` (all off until probed).
    var highlights = false
    var archive = false
    var highlightTitleMax = 40
    var highlightMaxItems = 100

    // MARK: P8 Stories+ — advertised by `GET /v1/stories/capabilities` (version ≥ 2).
    // All off until probed; the client keeps the previous behaviour while off.
    var stickers = false
    var stickerKinds: Set<String> = []
    var stickerMaxPerItem = 4
    var closeFriends = false
    var editStories = false
    var editWindowSeconds = 900
    var music = false

    // Replies (into DMs) and deleting your own story item are live on GreenField
    // (`POST /v1/stories/:itemId/replies`, `DELETE /v1/stories/items/:itemId`).
    static let production = StoryBackendCapabilities(list: true, create: true, reply: true)

    /// Merges `/v1/stories/capabilities` (version ≥ 2) over the known-live base. Missing or
    /// malformed fields stay off.
    static func probed(_ value: JSONValue, base: StoryBackendCapabilities = .production) -> StoryBackendCapabilities {
        var caps = base
        guard (value["version"]?.int ?? 0) >= 2 else { return caps }
        caps.viewers = value["viewers"]?.bool ?? false
        caps.react = value["reactions"]?["enabled"]?.bool ?? false
        let highlights = value["highlights"]
        caps.highlights = highlights?["enabled"]?.bool ?? false
        caps.highlightTitleMax = highlights?["titleMaxLength"]?.int ?? 40
        caps.highlightMaxItems = highlights?["maxItems"]?.int ?? 100
        caps.archive = value["archive"]?.bool ?? false
        // P8 Stories+: interactive stickers, Close Friends, 15-min edit, music.
        // Server v3 sends `editing.windowMinutes` (not `edit.windowSeconds`) and
        // the allowed sticker kinds / max per item.
        let stickers = value["stickers"]
        caps.stickers = stickers?["enabled"]?.bool ?? false
        caps.stickerKinds = Set(stickers?["kinds"]?.array?.compactMap(\.string) ?? [])
        caps.stickerMaxPerItem = stickers?["maxPerItem"]?.int ?? 4
        caps.closeFriends = value["closeFriends"]?["enabled"]?.bool ?? value["privacy"]?.bool ?? false
        caps.privacy = caps.privacy || caps.closeFriends
        let editing = value["editing"]
        caps.editStories = editing?["enabled"]?.bool ?? false
        caps.editWindowSeconds = (editing?["windowMinutes"]?.int ?? 15) * 60
        caps.music = value["music"]?["enabled"]?.bool ?? false
        return caps
    }

    enum Paths {
        static let rail = "/v1/stories/rail"
        static func group(_ id: String) -> String { "/v1/stories/\(escape(id))" }
        static let create = "/v1/stories"
        static func viewed(_ id: String) -> String { "/v1/stories/items/\(escape(id))/viewed" }
        static func replies(_ id: String) -> String { "/v1/stories/\(escape(id))/replies" }
        static func item(_ id: String) -> String { "/v1/stories/items/\(escape(id))" }
        static let capabilities = "/v1/stories/capabilities"
        static func viewers(_ id: String, cursor: String?) -> String {
            var path = "/v1/stories/items/\(escape(id))/viewers?limit=50"
            if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { path += "&cursor=\(encoded)" }
            return path
        }
        static func reaction(_ id: String) -> String { "/v1/stories/items/\(escape(id))/reaction" }
        static func reactions(_ id: String) -> String { "/v1/stories/items/\(escape(id))/reactions" }
        // MARK: P8 Stories+ (server #358: single respond endpoint, no
        // vote/results/answers routes, no PUT memberIds).
        static func stickers(itemID: String) -> String {
            "/v1/stories/items/\(escape(itemID))/stickers"
        }
        static func sticker(itemID: String, stickerID: String) -> String {
            "/v1/stories/items/\(escape(itemID))/stickers/\(escape(stickerID))"
        }
        static func stickerRespond(itemID: String, stickerID: String) -> String {
            "/v1/stories/items/\(escape(itemID))/stickers/\(escape(stickerID))/respond"
        }
        static func stickerResponses(itemID: String, stickerID: String) -> String {
            "/v1/stories/items/\(escape(itemID))/stickers/\(escape(stickerID))/responses"
        }
        static func stickerChain(itemID: String, stickerID: String) -> String {
            "/v1/stories/items/\(escape(itemID))/stickers/\(escape(stickerID))/chain"
        }
        static func stickerResponse(itemID: String, stickerID: String, responseID: String) -> String {
            "/v1/stories/items/\(escape(itemID))/stickers/\(escape(stickerID))/responses/\(escape(responseID))"
        }
        static let closeFriends = "/v1/me/close-friends"
        static func closeFriend(_ actorID: String) -> String {
            "/v1/me/close-friends/\(escape(actorID))"
        }
        static func archive(cursor: String?) -> String {
            var path = "/v1/stories/archive?limit=60"
            if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { path += "&cursor=\(encoded)" }
            return path
        }
        static let highlights = "/v1/stories/highlights"
        static func highlight(_ id: String) -> String { "/v1/stories/highlights/\(escape(id))" }
        static func profileHighlights(_ handle: String) -> String { "/v1/profiles/\(escape(handle))/highlights" }

        private static func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
        }
    }
}

/// What the story composer may honestly offer for the media in front of
/// the person. This is deliberately not a capability echo: the client
/// has no video upload path today (`StoryStore.publish` takes a prepared
/// image, and a video never produces one), so a server flag alone must
/// never turn a local recording back into a disabled Share button with
/// a caption and an audience that go nowhere. Recorded video is real
/// local work — edit, captions, save to Photos — and says exactly that.
/// Music is offered only when publish will actually send it; a track
/// picked for a local video would not be in the exported file either.
struct StoryComposerAvailability: Equatable, Sendable {
    enum PrimaryAction: Equatable, Sendable { case share, saveVideoToPhotos }
    let primaryAction: PrimaryAction
    let showsCaptionAndAudience: Bool
    let showsMusic: Bool

    static func resolve(hasVideo: Bool, capabilities: StoryBackendCapabilities) -> StoryComposerAvailability {
        if hasVideo {
            return StoryComposerAvailability(primaryAction: .saveVideoToPhotos,
                                             showsCaptionAndAudience: false,
                                             showsMusic: false)
        }
        return StoryComposerAvailability(primaryAction: .share,
                                         showsCaptionAndAudience: true,
                                         showsMusic: capabilities.music)
    }
}

enum StoryPayloadDecoder {
    static func rail(from value: JSONValue) -> [StoryGroup] {
        let items = value["items"]?.array ?? value["groups"]?.array ?? []
        return items.compactMap(railEntry)
    }

    static func groups(from value: JSONValue) -> [StoryGroup] {
        if value["groupId"] != nil { return [value].compactMap(group) }
        let items = value["items"]?.array ?? value["groups"]?.array ?? value["stories"]?.array ?? []
        return items.compactMap(group)
    }

    static func railEntry(_ value: JSONValue) -> StoryGroup? {
        let groupId = value["groupId"]?.string ?? value["id"]?.string
        guard let groupId else { return nil }
        let author = author(from: value, fallbackID: groupId)
        let isOwn = value["isOwner"]?.bool ?? value["isOwn"]?.bool ?? false
        return StoryGroup(
            id: groupId,
            author: author,
            items: [],
            isOwn: isOwn,
            reportedRing: ringState(value["ringState"]?.string, isOwn: isOwn),
            itemCount: value["itemCount"]?.int,
            railPreview: railPreview(from: value["preview"])
        )
    }

    /// Optional and fail-soft: a missing, null or malformed preview
    /// (an older server, an unknown kind, no item id) simply means no
    /// preview -- the rail entry itself always survives.
    private static func railPreview(from value: JSONValue?) -> StoryRailPreview? {
        guard let value, let itemID = value["itemId"]?.string, !itemID.isEmpty else { return nil }
        let kind = StoryKind(parsing: value["mediaKind"]?.string)
        guard kind == .image || kind == .video else { return nil }
        return StoryRailPreview(
            itemID: itemID,
            mediaKind: kind,
            mediaURL: url(value["mediaUrl"]?.string),
            thumbnailURL: url(value["thumbnailUrl"]?.string),
            previewURL: url(value["previewUrl"]?.string),
            viewed: value["viewed"]?.bool ?? false,
            createdAt: MessagingPayloadDecoder.decodeDate(value["createdAt"]?.string),
            expiresAt: MessagingPayloadDecoder.decodeDate(value["expiresAt"]?.string)
        )
    }

    static func group(_ value: JSONValue) -> StoryGroup? {
        let author = value["author"].flatMap(MessagingPayloadDecoder.participant)
            ?? author(from: value, fallbackID: value["groupId"]?.string ?? value["id"]?.string ?? "unknown")
        let rawItems = value["items"]?.array
        var items = (rawItems ?? [value]).compactMap { item($0, author: author, isOwn: value["isOwner"]?.bool ?? value["isOwn"]?.bool ?? false) }
        // P8: audience lives on the GROUP (`visibility`), not on items — propagate
        // it onto each item so the Close Friends ring/badge can render. When the
        // payload is a bare item (no `items` array) the item keeps its own parse.
        if rawItems != nil {
            let audience = StoryAudience(parsing: value["visibility"]?.string)
            items = items.map { var item = $0; item.audience = audience; return item }
        }
        let groupId = value["groupId"]?.string ?? value["id"]?.string ?? items.first?.author.id
        guard let groupId, author.id != "unknown" || !items.isEmpty else { return nil }
        let isOwn = value["isOwner"]?.bool ?? items.first?.isOwn ?? false
        return StoryGroup(
            id: groupId,
            author: author,
            items: items,
            isOwn: isOwn,
            reportedRing: ringState(value["ringState"]?.string, isOwn: isOwn),
            itemCount: items.count
        )
    }

    static func item(_ value: JSONValue) -> StoryItem? {
        item(value, author: value["author"].flatMap(MessagingPayloadDecoder.participant), isOwn: value["isOwn"]?.bool ?? false)
    }

    static func item(_ value: JSONValue, author: ConversationParticipant?, isOwn: Bool) -> StoryItem? {
        let id = value["itemId"]?.string ?? value["id"]?.string
        guard let id else { return nil }
        let resolvedAuthor = author ?? value["author"].flatMap(MessagingPayloadDecoder.participant) ?? ConversationParticipant(
            id: "unknown", handle: "", displayName: "Member", avatarURL: nil
        )
        let mediaURL = url(value["mediaUrl"]?.string ?? value["url"]?.string)
        let media = value["media"].flatMap { MediaPayloadDecoder.resource(from: $0, fallbackID: id) }
            ?? mediaURL.map { MediaResource(id: id, kind: StoryKind(parsing: value["mediaKind"]?.string ?? value["kind"]?.string) == .video ? .video : .image, url: $0) }
        let kind = StoryKind(parsing: value["mediaKind"]?.string ?? value["kind"]?.string ?? value["type"]?.string)
        return StoryItem(
            id: id,
            author: resolvedAuthor,
            createdAt: MessagingPayloadDecoder.decodeDate(value["createdAt"]?.string) ?? Date(),
            expiresAt: MessagingPayloadDecoder.decodeDate(value["expiresAt"]?.string),
            kind: kind == .unknown && media != nil ? .image : kind,
            media: media,
            text: value["caption"]?.string ?? value["text"]?.string,
            background: value["background"]?.string ?? value["colour"]?.string,
            seen: value["viewed"]?.bool ?? value["seen"]?.bool ?? false,
            isOwn: value["isOwn"]?.bool ?? isOwn,
            viewerCount: value["viewerCount"]?.int,
            viewerReaction: value["viewerReaction"]?.string,
            audience: StoryAudience(parsing: value["audience"]?.string ?? value["visibility"]?.string),
            stickers: StoryStickerCodec.decodeMany(value["stickers"]),
            music: StoryMusic.decode(value["music"]),
            editedAt: editedAt(from: value)
        )
    }

    /// P8: `editedAt` when present; an `edited: true` flag without a timestamp
    /// still shows the Edited label (dated at the original post time).
    private static func editedAt(from value: JSONValue) -> Date? {
        if let raw = value["editedAt"]?.string { return MessagingPayloadDecoder.decodeDate(raw) }
        if value["edited"]?.bool == true { return MessagingPayloadDecoder.decodeDate(value["createdAt"]?.string) }
        return nil
    }

    private static func author(from value: JSONValue, fallbackID: String) -> ConversationParticipant {
        ConversationParticipant(
            id: value["ownerProfileId"]?.string ?? value["ownerActorId"]?.string ?? fallbackID,
            handle: value["handle"]?.string ?? "",
            displayName: value["displayName"]?.string ?? value["handle"]?.string ?? "Member",
            avatarURL: url(value["avatarUrl"]?.string ?? value["avatarUri"]?.string)
        )
    }

    private static func ringState(_ raw: String?, isOwn: Bool) -> StoryRingState {
        switch (raw ?? "").lowercased() {
        case "unviewed", "partial", "unseen": .unseen
        case "viewed", "seen": .seen
        case "owner", "uploading", "failed", "own": .own
        default: isOwn ? .own : .unseen
        }
    }

    private static func url(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        return URL(string: raw)
    }
}

enum StoryGrouping {
    static func groups(from items: [StoryItem]) -> [StoryGroup] {
        var order: [String] = []
        var buckets: [String: [StoryItem]] = [:]
        for item in items {
            let key = item.author.id
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(item)
        }
        return order.compactMap { key in
            guard let items = buckets[key], let first = items.first else { return nil }
            return StoryGroup(id: key, author: first.author, items: items, isOwn: first.isOwn)
        }
    }
}

@Observable
final class StoryProgressEngine {
    private(set) var durations: [TimeInterval]
    private(set) var index = 0
    private(set) var progress: Double = 0
    private(set) var isPaused = false
    var isAppActive = true
    /// Settings → Personalisation → Stories → "Auto-advance stories".
    /// When off, a finished segment holds on its last frame until the
    /// viewer taps Next.
    var autoAdvance = true

    var isHoldingAtEnd: Bool { !autoAdvance && progress >= 1 }

    init(count: Int, duration: TimeInterval = 5) {
        self.durations = Array(repeating: max(duration, 0.5), count: max(count, 1))
    }

    init(durations: [TimeInterval]) {
        self.durations = durations.isEmpty ? [5] : durations
    }

    var segmentCount: Int { durations.count }

    func tick(_ delta: TimeInterval) -> StoryProgressEvent {
        guard !isPaused, isAppActive, index < durations.count else { return .none }
        let duration = durations[index]
        progress += delta / duration
        if progress >= 1 {
            guard autoAdvance else {
                progress = 1
                return .none
            }
            progress = 0
            if index + 1 < durations.count {
                index += 1
                return .advanced
            }
            return .finished
        }
        return .none
    }

    func pause() { isPaused = true }
    func resume() { isPaused = false }

    func next() -> StoryProgressEvent {
        progress = 0
        if index + 1 < durations.count {
            index += 1
            return .advanced
        }
        return .finished
    }

    func previous() -> StoryProgressEvent {
        progress = 0
        if index > 0 {
            index -= 1
            return .advanced
        }
        return .none
    }

    func reset(to newIndex: Int = 0) {
        index = min(max(newIndex, 0), durations.count - 1)
        progress = 0
    }

    /// The group gained or lost items while the viewer is open (e.g. hydration after the
    /// viewer opened on a partial group). Keep the current item and its progress when it
    /// still exists, otherwise clamp; the segment bar then matches the real item count.
    func resize(count: Int, duration: TimeInterval = 5, keepingIndex newIndex: Int? = nil) {
        let count = max(count, 1)
        guard count != durations.count || (newIndex != nil && newIndex != index) else { return }
        let keepsProgress = newIndex == nil || newIndex == index
        durations = Array(repeating: max(duration, 0.5), count: count)
        index = min(max(newIndex ?? index, 0), count - 1)
        if !keepsProgress { progress = 0 }
    }
}

enum StoryProgressEvent: Equatable {
    case none
    case advanced
    case finished
}

/// Request-size contract for inline story media. `POST /v1/stories` only accepts the
/// photo as base64 inside JSON, so the whole body must fit the Greenfield JSON body
/// limit and the edge nginx limit (both being raised to 25 MiB on prod and N1).
/// `maximumBodyBytes` is the single tunable; everything else derives from it.
enum StoryUploadBudget {
    /// Largest JSON body we will send: 20 MB (≈14.7 MB raw JPEG), under the 25 MiB limit.
    static let maximumBodyBytes = 20_000_000
    /// Full-screen quality on Pro iPhones. Sources at least this large are sent at
    /// this long edge; resolution only drops if quality alone can't meet the budget.
    static let targetLongEdge: CGFloat = 3072
    static let minimumLongEdge: CGFloat = 3072
    static let preferredQuality: CGFloat = 0.9
    /// Large inline bodies on mobile data need far longer than the default 20s.
    static let requestTimeout: TimeInterval = 120
    /// JSON keys, numbers, visibility and punctuation.
    static let envelopeOverheadBytes = 1_024

    /// Largest raw JPEG that base64-encodes (4/3) into the remaining body budget,
    /// allowing ~2% for `JSONEncoder` escaping `/` inside the base64 text.
    static func imageByteBudget(captionByteCount: Int) -> Int {
        let available = maximumBodyBytes - envelopeOverheadBytes - captionByteCount * 2
        return max(0, Int(Double(available) * 0.75 / 1.02))
    }
}

struct StoryBackendRepository: Sendable {
    let capabilities: StoryBackendCapabilities
    private let client: GreenfieldClient

    init(client: GreenfieldClient, capabilities: StoryBackendCapabilities = .production) {
        self.client = client
        self.capabilities = capabilities
    }

    func rail() async throws -> [StoryGroup] {
        guard capabilities.list else { throw APIError.unavailable("Stories aren’t available.") }
        let value: JSONValue = try await client.json("GET", path: StoryBackendCapabilities.Paths.rail)
        return StoryPayloadDecoder.rail(from: value)
    }

    func group(id: String) async throws -> StoryGroup {
        guard capabilities.list else { throw APIError.unavailable("Stories aren’t available.") }
        let value: JSONValue = try await client.json("GET", path: StoryBackendCapabilities.Paths.group(id))
        guard let group = StoryPayloadDecoder.group(value) else { throw APIError.invalidResponse }
        return group
    }

    func create(image: PreparedImage, caption: String?, visibility: String, stickers: [StorySticker]? = nil, music: StoryMusic? = nil) async throws -> StoryGroup {
        guard capabilities.create else { throw APIError.unavailable("Story publishing isn’t available.") }
        let body = try await Self.uploadableBody(image: image, caption: caption, visibility: visibility, stickers: stickers, music: music)
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: StoryBackendCapabilities.Paths.create,
            body: body,
            timeout: StoryUploadBudget.requestTimeout
        )
        guard let group = StoryPayloadDecoder.group(value) else { throw APIError.invalidResponse }
        return group
    }

    /// Greenfield's `POST /v1/stories` only accepts the media inline as base64 (there is
    /// no attachment/upload reference for stories). Keep full-screen quality (quality is
    /// lowered before resolution), but fit the JPEG to `StoryUploadBudget` and verify the
    /// *encoded* JSON size (base64 is 4/3 and `JSONEncoder` escapes `/`) before sending,
    /// so the request stays under the API/edge body limits instead of failing with a 413.
    static func uploadableBody(image: PreparedImage, caption: String?, visibility: String, stickers: [StorySticker]? = nil, music: StoryMusic? = nil) async throws -> JSONValue {
        let trimmedCaption = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        // P8: sticker payloads ride in the same body, so they come out of the image budget.
        let stickerBytes = (try? JSONEncoder().encode(StoryStickerCodec.encodeMany(stickers ?? [])).count) ?? 0
        var budget = max(0, StoryUploadBudget.imageByteBudget(captionByteCount: trimmedCaption?.utf8.count ?? 0) - stickerBytes)
        for _ in 0..<4 {
            let fitted: PreparedImage
            if image.data.count <= budget {
                fitted = image
            } else {
                fitted = try await MediaPreparation.jpegFitting(
                    image.data,
                    maxBytes: budget,
                    maxPixel: StoryUploadBudget.targetLongEdge,
                    minPixel: StoryUploadBudget.minimumLongEdge
                )
            }
            let body = requestBody(image: fitted, caption: trimmedCaption, visibility: visibility, stickers: stickers, music: music)
            let encodedSize = try JSONEncoder().encode(body).count
            if encodedSize <= StoryUploadBudget.maximumBodyBytes {
                if fitted.data.count != image.data.count {
                    ModulaLog.network.notice(
                        "story media fitted \(image.data.count, privacy: .public)B \(image.width, privacy: .public)x\(image.height, privacy: .public) → \(fitted.data.count, privacy: .public)B \(fitted.width, privacy: .public)x\(fitted.height, privacy: .public); body \(encodedSize, privacy: .public)B"
                    )
                }
                return body
            }
            budget = Int(Double(budget) * 0.9)
        }
        throw APIError.rejected(413, "PAYLOAD_TOO_LARGE")
    }

    static func requestBody(image: PreparedImage, caption: String?, visibility: String, stickers: [StorySticker]? = nil, music: StoryMusic? = nil) -> JSONValue {
        var body: [String: JSONValue] = [
            "mediaKind": .string("image"),
            "base64": .string(image.data.base64EncodedString()),
            "contentType": .string(image.mimeType),
            "width": .number(Double(image.width)),
            "height": .number(Double(image.height)),
            "visibility": .string(visibility)
        ]
        if let caption, !caption.isEmpty {
            body["caption"] = .string(caption)
        }
        if let stickers, !stickers.isEmpty {
            body["stickers"] = StoryStickerCodec.encodeMany(stickers)
        }
        if let music {
            body["music"] = music.wireValue
        }
        return .object(body)
    }

    func reply(itemID: StoryID, text: String) async throws {
        guard capabilities.reply else { throw APIError.unavailable("Story replies aren’t available.") }
        let key = "story-reply-\(UUID().uuidString.lowercased())"
        _ = try await client.authenticatedJSON(
            "POST",
            path: StoryBackendCapabilities.Paths.replies(itemID),
            body: .object(["text": .string(text), "idempotencyKey": .string(key)]),
            idempotencyKey: key
        )
    }

    func delete(itemID: StoryID) async throws {
        guard capabilities.create else { throw APIError.unavailable("Deleting stories isn’t available.") }
        _ = try await client.authenticatedJSON("DELETE", path: StoryBackendCapabilities.Paths.item(itemID))
    }

    // MARK: Migration 092 (callers check the probed capabilities first)

    func fetchCapabilities() async throws -> JSONValue {
        try await client.authenticatedJSON("GET", path: StoryBackendCapabilities.Paths.capabilities)
    }

    func viewers(itemID: StoryID, cursor: String?) async throws -> StoryViewerPage {
        StorySocialDecoder.viewerPage(try await client.authenticatedJSON("GET", path: StoryBackendCapabilities.Paths.viewers(itemID, cursor: cursor)))
    }

    func reactions(itemID: StoryID) async throws -> StoryReactionSummary {
        StorySocialDecoder.reactions(try await client.authenticatedJSON("GET", path: StoryBackendCapabilities.Paths.reactions(itemID)))
    }

    func setReaction(itemID: StoryID, emoji: String?) async throws {
        if let emoji {
            _ = try await client.authenticatedJSON("PUT", path: StoryBackendCapabilities.Paths.reaction(itemID), body: .object(["emoji": .string(emoji)]))
        } else {
            _ = try await client.authenticatedJSON("DELETE", path: StoryBackendCapabilities.Paths.reaction(itemID))
        }
    }

    // MARK: P8 Stories+ (callers check the probed capabilities first)

    /// PATCH the caption and music of your own story (the server enforces the
    /// 15-minute window and stamps editedAt). Stickers are NOT editable via
    /// PATCH — add/remove them through the sticker endpoints. `clearMusic`
    /// sends `music: null` to remove the track; without it, music is untouched.
    func editStory(itemID: StoryID, caption: String?, music: StoryMusic?, clearMusic: Bool = false) async throws -> StoryItem? {
        var body: [String: JSONValue] = [:]
        if let caption { body["caption"] = .string(caption) }
        if let music { body["music"] = music.wireValue } else if clearMusic { body["music"] = .null }
        let value = try await client.authenticatedJSON("PATCH", path: StoryBackendCapabilities.Paths.item(itemID), body: .object(body))
        return StoryPayloadDecoder.item(value) ?? StoryPayloadDecoder.group(value)?.items.first(where: { $0.id == itemID })
    }

    /// Add one sticker inside the 15-minute edit window (201). Same-kind
    /// already present → 409.
    func addSticker(itemID: StoryID, sticker: StorySticker) async throws -> StorySticker {
        let value = try await client.authenticatedJSON(
            "POST",
            path: StoryBackendCapabilities.Paths.stickers(itemID: itemID),
            body: StoryStickerCodec.encode(sticker)
        )
        guard let created = StoryStickerCodec.decode(value) else { throw APIError.invalidResponse }
        return created
    }

    func removeSticker(itemID: StoryID, stickerID: String) async throws -> Bool {
        let value = try await client.authenticatedJSON(
            "DELETE",
            path: StoryBackendCapabilities.Paths.sticker(itemID: itemID, stickerID: stickerID)
        )
        return value["removed"]?.bool ?? true
    }

    /// The single vote/answer endpoint. Poll/quiz: `{optionId}` (a server option
    /// id, never an index). Returns the updated viewer-aware sticker DTO — the
    /// fresh aggregates are already in it, so no second fetch is needed.
    func respondSticker(itemID: StoryID, stickerID: String, optionId: String) async throws -> StorySticker {
        let value = try await client.authenticatedJSON(
            "POST",
            path: StoryBackendCapabilities.Paths.stickerRespond(itemID: itemID, stickerID: stickerID),
            body: .object(["optionId": .string(optionId)])
        )
        guard let sticker = StoryStickerCodec.decode(value) else { throw APIError.invalidResponse }
        return sticker
    }

    /// Question/Add Yours: `{text}` (a second respond replaces the viewer's text).
    func respondSticker(itemID: StoryID, stickerID: String, text: String) async throws -> StorySticker {
        let value = try await client.authenticatedJSON(
            "POST",
            path: StoryBackendCapabilities.Paths.stickerRespond(itemID: itemID, stickerID: stickerID),
            body: .object(["text": .string(text)])
        )
        guard let sticker = StoryStickerCodec.decode(value) else { throw APIError.invalidResponse }
        return sticker
    }

    /// Owner-only responses to a question/Add Yours sticker, newest first (max 100).
    func listStickerResponses(itemID: StoryID, stickerID: String) async throws -> [StoryStickerResponse] {
        let value = try await client.authenticatedJSON("GET", path: StoryBackendCapabilities.Paths.stickerResponses(itemID: itemID, stickerID: stickerID))
        return (value["items"]?.array ?? []).compactMap(StoryStickerResponse.decode)
    }

    /// The public Add Yours chain, newest first (max 100).
    func listStickerChain(itemID: StoryID, stickerID: String) async throws -> [StoryStickerResponse] {
        let value = try await client.authenticatedJSON("GET", path: StoryBackendCapabilities.Paths.stickerChain(itemID: itemID, stickerID: stickerID))
        return (value["items"]?.array ?? []).compactMap(StoryStickerResponse.decode)
    }

    func deleteStickerResponse(itemID: StoryID, stickerID: String, responseID: String) async throws -> Bool {
        let value = try await client.authenticatedJSON(
            "DELETE",
            path: StoryBackendCapabilities.Paths.stickerResponse(itemID: itemID, stickerID: stickerID, responseID: responseID)
        )
        return value["removed"]?.bool ?? true
    }

    /// The people in my Close Friends list (server-held).
    func closeFriends() async throws -> [ConversationParticipant] {
        let value = try await client.authenticatedJSON("GET", path: StoryBackendCapabilities.Paths.closeFriends)
        return (value["items"]?.array ?? []).compactMap(StorySocialDecoder.person)
    }

    /// Add one Close Friend. Server rules: the target must follow the owner, no
    /// blocks either way, max 500 (409 when full).
    func addCloseFriend(actorID: String) async throws {
        _ = try await client.authenticatedJSON(
            "POST",
            path: StoryBackendCapabilities.Paths.closeFriends,
            body: .object(["actorId": .string(actorID)])
        )
    }

    func removeCloseFriend(actorID: String) async throws -> Bool {
        let value = try await client.authenticatedJSON(
            "DELETE",
            path: StoryBackendCapabilities.Paths.closeFriend(actorID)
        )
        return value["removed"]?.bool ?? true
    }

    func archive(cursor: String?) async throws -> (items: [StoryArchiveItem], next: String?) {
        let value = try await client.authenticatedJSON("GET", path: StoryBackendCapabilities.Paths.archive(cursor: cursor))
        let items = (value["items"]?.array ?? []).compactMap(StorySocialDecoder.archiveItem)
        return (items, (value["hasMore"]?.bool ?? false) ? value["nextCursor"]?.string : nil)
    }

    func highlights(handle: String) async throws -> [StoryHighlight] {
        let value = try await client.authenticatedJSON("GET", path: StoryBackendCapabilities.Paths.profileHighlights(handle))
        return (value["items"]?.array ?? []).compactMap(StorySocialDecoder.highlight)
    }

    func highlight(id: String) async throws -> StoryHighlight? {
        StorySocialDecoder.highlight(try await client.authenticatedJSON("GET", path: StoryBackendCapabilities.Paths.highlight(id)))
    }

    func saveHighlight(id: String?, title: String, itemIDs: [StoryID], coverItemID: StoryID?) async throws -> StoryHighlight? {
        var body: [String: JSONValue] = ["title": .string(title), "itemIds": .array(itemIDs.map(JSONValue.string))]
        if let coverItemID { body["coverItemId"] = .string(coverItemID) }
        let value: JSONValue
        if let id {
            value = try await client.authenticatedJSON("PATCH", path: StoryBackendCapabilities.Paths.highlight(id), body: .object(body))
        } else {
            value = try await client.authenticatedJSON("POST", path: StoryBackendCapabilities.Paths.highlights, body: .object(body))
        }
        return StorySocialDecoder.highlight(value)
    }

    func deleteHighlight(id: String) async throws {
        _ = try await client.authenticatedJSON("DELETE", path: StoryBackendCapabilities.Paths.highlight(id))
    }

    func markViewed(itemID: StoryID) async throws {
        guard capabilities.list else { return }
        _ = try await client.authenticatedJSON(
            "POST",
            path: StoryBackendCapabilities.Paths.viewed(itemID),
            body: .object([:])
        )
    }
}

/// How the story composer should start, chosen by the entry point that opened
/// it (A-D1): the Stories root tiles used to all run one identical create, so
/// "Text" did not start a text story and "Photo" did not open the library.
/// The mode rides the store (same pattern as the Add Yours prompt) because
/// the route itself carries no mode.
enum StoryCreateMode: String, Sendable {
    case camera, text, photo
}

/// The composer's launch decision for a pending create mode (A-D1): the
/// mode applies only when no saved draft was restored — a restored draft's
/// own state wins, and the text path would clear its media. Kept as a pure
/// function so the routing is pinned by tests; the caller must still take
/// (consume) the pending mode unconditionally, so a mode skipped because a
/// draft was restored cannot leak into a later composer launch.
enum StoryCreateLaunch {
    static func modeToApply(pendingMode: StoryCreateMode?, draftRestored: Bool) -> StoryCreateMode? {
        guard !draftRestored else { return nil }
        return pendingMode
    }
}

@MainActor @Observable
final class StoryStore {
    private var repository: StoryBackendRepository
    private let client: GreenfieldClient
    private(set) var capabilities: StoryBackendCapabilities
    @ObservationIgnored private var probed = false
    @ObservationIgnored private var probeGeneration = 0
    /// Highlights per profile handle (lower-cased), only when `highlights` is advertised.
    private(set) var highlightsByHandle: [String: [StoryHighlight]] = [:]
    private(set) var groups: [StoryGroup] = []
    private(set) var loadState: MessagingLoadState = .idle
    private(set) var actionError: String?
    /// A `refresh()` rail fetch in flight. Home pull-to-refresh, account change
    /// and Community home refresh all call `refresh()`; without this, concurrent
    /// calls fetched the rail twice.
    private var isRefreshing = false
    /// Item IDs a "viewed" POST was already sent for this session. The viewer
    /// calls `markSeen` on every appearance while paging through stories; the
    /// server needs the POST once per item, not once per appearance.
    private var viewedItemIDs: Set<StoryID> = []
    /// Items deleted this session. A rail refresh already in
    /// flight when the delete landed, or a stale hydration, must
    /// never draw a deleted story again — its still could still
    /// sit in the image cache, so the id is refused at the store.
    private var deletedItemIDs: Set<StoryID> = []

    func setActionError(_ message: String?) { actionError = message }

    init(client: GreenfieldClient, capabilities: StoryBackendCapabilities = .production) {
        self.repository = StoryBackendRepository(client: client, capabilities: capabilities)
        self.client = client
        self.capabilities = capabilities
    }

    /// One `GET /v1/stories/capabilities` per account; viewers / reactions / highlights / archive
    /// stay hidden unless the server advertises them.
    func probeCapabilities() async {
        guard !probed else { return }
        let generation = probeGeneration
        // A failed probe is not latched: latching it left Close Friends
        // unavailable for the whole session after one transient failure.
        // Only a successful answer for this account counts.
        guard let value = try? await repository.fetchCapabilities(), generation == probeGeneration else { return }
        probed = true
        let merged = StoryBackendCapabilities.probed(value, base: capabilities)
        guard merged != capabilities else { return }
        capabilities = merged
        repository = StoryBackendRepository(client: client, capabilities: merged)
    }

    /// Signed-out / switched account: capabilities re-probe and per-account highlights drop.
    func resetForAccountChange() {
        probed = false
        probeGeneration += 1
        // Capabilities belong to the previous account's probe; carrying
        // them over could offer (or hide) Close Friends on no evidence.
        capabilities = .production
        repository = StoryBackendRepository(client: client, capabilities: .production)
        highlightsByHandle = [:]
        groups = []
        viewedItemIDs = []
        deletedItemIDs = []
        loadState = .idle
        pendingAddYoursPrompt = nil
        pendingCreateMode = nil
    }

    func viewers(itemID: StoryID, cursor: String? = nil) async -> StoryViewerPage? {
        guard capabilities.viewers else { return nil }
        return try? await repository.viewers(itemID: itemID, cursor: cursor)
    }

    func reactions(itemID: StoryID) async -> StoryReactionSummary? {
        guard capabilities.react else { return nil }
        return try? await repository.reactions(itemID: itemID)
    }

    /// PUT (emoji) / DELETE (nil) my reaction. Returns false on failure (caller rolls back).
    func setReaction(itemID: StoryID, emoji: String?) async -> Bool {
        guard capabilities.react else { return false }
        do {
            try await repository.setReaction(itemID: itemID, emoji: emoji)
            for g in groups.indices {
                if let i = groups[g].items.firstIndex(where: { $0.id == itemID }) { groups[g].items[i].viewerReaction = emoji }
            }
            return true
        } catch {
            actionError = "Couldn’t react to this story."
            return false
        }
    }

    // MARK: P8 Stories+

    /// The Add Yours prompt a viewer tapped, waiting for the composer to pick it up.
    var pendingAddYoursPrompt: String?

    func takeAddYoursPrompt() -> String? {
        defer { pendingAddYoursPrompt = nil }
        return pendingAddYoursPrompt
    }

    /// The create mode chosen at the entry point, waiting for the composer.
    var pendingCreateMode: StoryCreateMode?

    func takeCreateMode() -> StoryCreateMode? {
        defer { pendingCreateMode = nil }
        return pendingCreateMode
    }

    func canEditStory(_ item: StoryItem) -> Bool {
        guard capabilities.editStories, item.isOwn else { return false }
        return Date().timeIntervalSince(item.createdAt) < TimeInterval(capabilities.editWindowSeconds)
    }

    /// Vote on a poll/quiz sticker (optimistic; rolls back to server truth on
    /// failure). On 409 the vote was refused (poll does not allow vote changes,
    /// or a quiz answer is locked) — the optimistic state is rolled back and
    /// the lock is surfaced, never silently kept.
    func respondSticker(itemID: StoryID, stickerID: String, optionId: String) async {
        guard capabilities.stickers else { return }
        let kind = groups.flatMap(\.items).first(where: { $0.id == itemID })?
            .stickers.first(where: { $0.id == stickerID })?.kind
        guard let optionIndex = groups.flatMap(\.items).first(where: { $0.id == itemID })?
            .stickers.first(where: { $0.id == stickerID })?
            .options.firstIndex(where: { $0.id == optionId }) else { return }
        applyStickerVote(itemID: itemID, stickerID: stickerID, optionIndex: optionIndex)
        do {
            let updated = try await repository.respondSticker(itemID: itemID, stickerID: stickerID, optionId: optionId)
            replaceSticker(itemID: itemID, sticker: updated)
        } catch {
            if case APIError.rejected(409, _) = error {
                actionError = kind == .quiz
                    ? "Quiz answers cannot be changed."
                    : "This poll does not allow vote changes."
            } else {
                actionError = "Couldn’t save your vote."
            }
            await refreshStickerResults(itemID: itemID, stickerID: stickerID)
        }
    }

    /// Send an answer to a question/Add Yours sticker (a second respond
    /// replaces the viewer's text). Returns false on failure.
    func respondSticker(itemID: StoryID, stickerID: String, text: String) async -> Bool {
        guard capabilities.stickers else { return false }
        do {
            let updated = try await repository.respondSticker(itemID: itemID, stickerID: stickerID, text: text)
            replaceSticker(itemID: itemID, sticker: updated)
            applyStickerAnswered(itemID: itemID, stickerID: stickerID)
            return true
        } catch {
            actionError = "Couldn’t send your answer."
            return false
        }
    }

    /// Refresh one sticker by re-fetching its story group and re-decoding the
    /// stickers from the item DTO. There is no GET .../results endpoint.
    func refreshStickerResults(itemID: StoryID, stickerID: String) async {
        guard capabilities.stickers else { return }
        guard let item = groups.flatMap(\.items).first(where: { $0.id == itemID }) else { return }
        await refreshStickerResults(for: item)
    }

    /// Refresh every sticker on an item by re-fetching its group (viewer appear).
    /// Local `viewerAnswered` flags survive the refresh (the server has no such flag).
    func refreshStickerResults(for item: StoryItem) async {
        guard capabilities.stickers, !item.stickers.isEmpty else { return }
        guard let groupID = groups.first(where: { $0.items.contains(where: { $0.id == item.id }) })?.id,
              let group = try? await repository.group(id: groupID),
              let fresh = group.items.first(where: { $0.id == item.id }) else { return }
        var stickers = fresh.stickers
        for index in stickers.indices {
            if let old = item.stickers.first(where: { $0.id == stickers[index].id }) {
                stickers[index].viewerAnswered = old.viewerAnswered
            }
        }
        replaceItemStickers(itemID: item.id, stickers: stickers)
    }

    /// Owner-only responses to a question/Add Yours sticker, newest first.
    func listStickerResponses(itemID: StoryID, stickerID: String) async -> [StoryStickerResponse] {
        guard capabilities.stickers else { return [] }
        return (try? await repository.listStickerResponses(itemID: itemID, stickerID: stickerID)) ?? []
    }

    /// The public Add Yours chain, newest first.
    func listStickerChain(itemID: StoryID, stickerID: String) async -> [StoryStickerResponse] {
        guard capabilities.stickers else { return [] }
        return (try? await repository.listStickerChain(itemID: itemID, stickerID: stickerID)) ?? []
    }

    func deleteStickerResponse(itemID: StoryID, stickerID: String, responseID: String) async -> Bool {
        guard capabilities.stickers else { return false }
        do {
            _ = try await repository.deleteStickerResponse(itemID: itemID, stickerID: stickerID, responseID: responseID)
            return true
        } catch {
            actionError = "Couldn’t delete that answer."
            return false
        }
    }

    /// Add one sticker inside the 15-minute edit window. Returns the created
    /// server sticker, or nil (with `actionError` set) on failure.
    func addSticker(itemID: StoryID, sticker: StorySticker) async -> StorySticker? {
        guard capabilities.stickers else { return nil }
        do {
            let created = try await repository.addSticker(itemID: itemID, sticker: sticker)
            replaceSticker(itemID: itemID, sticker: created)
            return created
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Couldn’t add that sticker."
            return nil
        }
    }

    func removeSticker(itemID: StoryID, stickerID: String) async -> Bool {
        guard capabilities.stickers else { return false }
        do {
            _ = try await repository.removeSticker(itemID: itemID, stickerID: stickerID)
            for groupIndex in groups.indices {
                guard let itemIndex = groups[groupIndex].items.firstIndex(where: { $0.id == itemID }) else { continue }
                groups[groupIndex].items[itemIndex].stickers.removeAll { $0.id == stickerID }
                return true
            }
            return true
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Couldn’t remove that sticker."
            return false
        }
    }

    /// Edit your own story's caption and music (within the 15-min window).
    func editStory(itemID: StoryID, caption: String?, music: StoryMusic?, clearMusic: Bool = false) async -> Bool {
        guard capabilities.editStories else { return false }
        do {
            if var updated = try await repository.editStory(itemID: itemID, caption: caption, music: music, clearMusic: clearMusic) {
                updated.editedAt = updated.editedAt ?? Date()
                replaceItem(updated)
            }
            actionError = nil
            return true
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Couldn’t save your changes."
            return false
        }
    }

    /// Nil means the list could not be read (or Close Friends is not on
    /// this server) — never an empty list, which the sheet would present
    /// as "No Close Friends yet" and let someone save over.
    func closeFriends() async -> [ConversationParticipant]? {
        guard capabilities.closeFriends else { return nil }
        return try? await repository.closeFriends()
    }

    /// Diff-based save: one POST per added member, one DELETE per removed member.
    /// Returns per-member errors keyed by member id (not-a-follower, blocked,
    /// limit reached) so the sheet can show them next to that member instead of
    /// failing the whole save.
    func saveCloseFriends(added: [ConversationParticipant], removed: [ConversationParticipant]) async -> [String: String] {
        guard capabilities.closeFriends else { return [:] }
        var errors: [String: String] = [:]
        for person in added {
            do {
                try await repository.addCloseFriend(actorID: person.id)
            } catch let api as APIError {
                errors[person.id] = api.userFacingMessage
            } catch {
                errors[person.id] = "Couldn’t add \(person.displayName)."
            }
        }
        for person in removed {
            do {
                _ = try await repository.removeCloseFriend(actorID: person.id)
            } catch {
                errors[person.id] = "Couldn’t remove \(person.displayName)."
            }
        }
        if errors.isEmpty { actionError = nil }
        return errors
    }

    func searchProfiles(query: String) async -> [ConversationParticipant] {
        let escaped = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        guard let value = try? await client.json("GET", path: "/v1/search?q=\(escaped)&entityType=profile&limit=6") else { return [] }
        return DiscoverPayloadDecoder.searchPage(from: value).results.compactMap(\.person).map {
            ConversationParticipant(id: $0.id, handle: $0.handle, displayName: $0.displayName, avatarURL: $0.avatarURL)
        }
    }

    /// Patch one sticker on one item in the rail, in place (no rail reload).
    private func updateSticker(itemID: StoryID, stickerID: String, _ mutate: (inout StorySticker) -> Void) {
        for groupIndex in groups.indices {
            guard let itemIndex = groups[groupIndex].items.firstIndex(where: { $0.id == itemID }) else { continue }
            guard let stickerIndex = groups[groupIndex].items[itemIndex].stickers.firstIndex(where: { $0.id == stickerID }) else { return }
            var group = groups[groupIndex]
            var item = group.items[itemIndex]
            var sticker = item.stickers[stickerIndex]
            mutate(&sticker)
            item.stickers[stickerIndex] = sticker
            group.items[itemIndex] = item
            groups[groupIndex] = group
            return
        }
    }

    private func applyStickerVote(itemID: StoryID, stickerID: String, optionIndex: Int) {
        updateSticker(itemID: itemID, stickerID: stickerID) { sticker in
            guard sticker.options.indices.contains(optionIndex) else { return }
            if let previous = sticker.viewerChoiceIndex, previous != optionIndex {
                // Vote change: move the vote, total stays the same.
                if sticker.options.indices.contains(previous), let count = sticker.options[previous].voteCount {
                    sticker.options[previous].voteCount = max(0, count - 1)
                }
            } else if sticker.viewerChoiceIndex == nil {
                sticker.totalVotes = (sticker.totalVotes ?? 0) + 1
            }
            sticker.options[optionIndex].voteCount = (sticker.options[optionIndex].voteCount ?? 0) + 1
            sticker.viewerOptionId = sticker.options[optionIndex].id
        }
    }

    private func applyStickerAnswered(itemID: StoryID, stickerID: String) {
        updateSticker(itemID: itemID, stickerID: stickerID) { sticker in
            sticker.viewerAnswered = true
        }
    }

    /// Replace one sticker in place with a fresh server DTO (respond/add).
    private func replaceSticker(itemID: StoryID, sticker: StorySticker) {
        updateSticker(itemID: itemID, stickerID: sticker.id) { current in
            var fresh = sticker
            fresh.viewerAnswered = current.viewerAnswered
            current = fresh
        }
    }

    private func replaceItemStickers(itemID: StoryID, stickers: [StorySticker]) {
        for groupIndex in groups.indices {
            guard let itemIndex = groups[groupIndex].items.firstIndex(where: { $0.id == itemID }) else { continue }
            groups[groupIndex].items[itemIndex].stickers = stickers
            return
        }
    }

    private func replaceItem(_ updated: StoryItem) {
        for groupIndex in groups.indices {
            guard let itemIndex = groups[groupIndex].items.firstIndex(where: { $0.id == updated.id }) else { continue }
            groups[groupIndex].items[itemIndex] = updated
            return
        }
    }

    func highlights(for handle: String) -> [StoryHighlight] {
        highlightsByHandle[handle.lowercased()] ?? []
    }

    func loadHighlights(handle: String) async {
        await probeCapabilities()
        guard capabilities.highlights, !handle.isEmpty,
              let items = try? await repository.highlights(handle: handle) else { return }
        if highlightsByHandle[handle.lowercased()] != items { highlightsByHandle[handle.lowercased()] = items }
    }

    func archive(cursor: String? = nil) async -> (items: [StoryArchiveItem], next: String?)? {
        guard capabilities.archive else { return nil }
        return try? await repository.archive(cursor: cursor)
    }

    func highlight(id: String) async -> StoryHighlight? {
        guard capabilities.highlights else { return nil }
        return try? await repository.highlight(id: id)
    }

    func saveHighlight(id: String?, title: String, itemIDs: [StoryID], coverItemID: StoryID?, ownerHandle: String) async -> Bool {
        guard capabilities.highlights else { return false }
        do {
            _ = try await repository.saveHighlight(id: id, title: title, itemIDs: itemIDs, coverItemID: coverItemID)
            await loadHighlights(handle: ownerHandle)
            return true
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Couldn’t save this highlight."
            return false
        }
    }

    func deleteHighlight(id: String, ownerHandle: String) async -> Bool {
        guard capabilities.highlights else { return false }
        do {
            try await repository.deleteHighlight(id: id)
            highlightsByHandle[ownerHandle.lowercased()]?.removeAll { $0.id == id }
            return true
        } catch {
            actionError = "Couldn’t delete this highlight."
            return false
        }
    }

    var trayGroups: [StoryGroup] { groups }

    /// Home already has one "Create story" control in the Stories header, so its tray
    /// shows only real stories — no client composer tile and no server `add:` placeholder.
    nonisolated static func homeTrayGroups(_ groups: [StoryGroup]) -> [StoryGroup] {
        groups.filter { !$0.isComposerPlaceholder }
    }

    func loadIfNeeded() async {
        guard capabilities.list else {
            loadState = .loaded
            return
        }
        guard loadState == .idle else { return }
        await refresh()
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await probeCapabilities()
        guard capabilities.list else {
            loadState = .loaded
            return
        }
        loadState = groups.isEmpty ? .loading : .refreshing
        do {
            let merged = Self.merge(rail: try await repository.rail(), previous: groups)
            // Read after the fetch, so a delete that landed while
            // this refresh was in flight still wins over the rail
            // it was fetched from.
            groups = Self.removing(itemIDs: deletedItemIDs, from: merged)
            // Keep the coalescing set bounded to the current rail: the server
            // reports `seen` on the refreshed items, so the seen-flag check in
            // `markSeen` still skips a repeat POST for them.
            viewedItemIDs.formIntersection(groups.flatMap { $0.items.map(\.id) })
            loadState = .loaded
            actionError = nil
        } catch {
            loadState = groups.isEmpty ? .failed("Stories aren’t available.") : .loaded
            actionError = "Stories aren’t available."
        }
    }

    /// The rail carries summaries only. Keep items we already hydrated (e.g. the group
    /// returned by a successful publish) when the rail still reports the same count, so a
    /// refresh right after Share doesn't turn "Your story" back into an empty composer tile.
    static func merge(rail: [StoryGroup], previous: [StoryGroup]) -> [StoryGroup] {
        let loaded = Dictionary(previous.filter { !$0.items.isEmpty }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rail.map { entry in
            guard entry.items.isEmpty, let known = loaded[entry.id],
                  entry.itemCount == nil || entry.itemCount == known.items.count else { return entry }
            var merged = entry
            merged.items = known.items
            return merged
        }
    }

    /// Sends a story reply into the author's DMs. Returns false (and sets `actionError`) on failure.
    func reply(to itemID: StoryID, text: String) async -> Bool {
        do {
            try await repository.reply(itemID: itemID, text: text)
            return true
        } catch {
            actionError = "Couldn’t send your reply."
            return false
        }
    }

    /// One authoritative local removal: the item itself, a rail
    /// preview that pointed at it (the card prefers the preview
    /// over hydrated items, so leaving it drew the deleted still
    /// from cache), and the reported count. A group the removal
    /// empties reads as having nothing, never as a live summary.
    nonisolated static func removing(itemIDs: Set<StoryID>, from groups: [StoryGroup]) -> [StoryGroup] {
        guard !itemIDs.isEmpty else { return groups }
        return groups.map { group in
            let removed = itemIDs.filter { id in
                group.items.contains { $0.id == id } || group.railPreview?.itemID == id
            }
            guard !removed.isEmpty else { return group }
            var updated = group
            updated.items.removeAll { itemIDs.contains($0.id) }
            if let preview = updated.railPreview, itemIDs.contains(preview.itemID) {
                updated.railPreview = nil
            }
            if let count = updated.itemCount {
                updated.itemCount = max(updated.items.count, count - removed.count)
            }
            return updated
        }
    }

    /// Deletes one of your own story items, drops it locally at
    /// once (item, rail preview and count), then refreshes the
    /// rail so the server's own next preview takes its place. A
    /// failed refresh keeps the local removal; it never restores
    /// the deleted story.
    func delete(itemID: StoryID) async -> Bool {
        do {
            try await repository.delete(itemID: itemID)
            deletedItemIDs.insert(itemID)
            viewedItemIDs.remove(itemID)
            groups = Self.removing(itemIDs: [itemID], from: groups)
            await refresh()
            return true
        } catch {
            actionError = "Couldn’t delete this story."
            return false
        }
    }

    func group(containing storyID: StoryID) -> StoryGroup? {
        groups.first { group in group.items.contains { $0.id == storyID } || group.id == storyID }
    }

    func hydrate(groupID: String) async -> StoryGroup? {
        guard !groupID.hasPrefix("add:") else { return groups.first(where: { $0.id == groupID }) }
        do {
            let loaded = try await repository.group(id: groupID)
            upsert(loaded)
            return loaded
        } catch {
            actionError = "This story isn’t available."
            return groups.first(where: { $0.id == groupID })
        }
    }

    func destination(for group: StoryGroup) async -> AppRoute? {
        if group.isComposerPlaceholder {
            return capabilities.create ? .stories(.create) : nil
        }
        let loaded = group.needsHydration ? await hydrate(groupID: group.id) : group
        guard let loaded else { return nil }
        let item = loaded.items.first(where: { !$0.seen }) ?? loaded.items.first
        return item.map { .stories(.story($0.id)) }
    }

    func publish(image: PreparedImage, caption: String?, visibility: String, stickers: [StorySticker]? = nil, music: StoryMusic? = nil) async -> Bool {
        guard capabilities.create else { return false }
        // Defence in depth behind the composer's own gate: no request is
        // made for a blocked audience, and the chosen audience is always
        // sent explicitly (the server defaults an omitted one).
        let audience: String
        switch StoryPublishAudience.decision(visibility: visibility, closeFriendsEnabled: capabilities.closeFriends) {
        case .publish(let value): audience = value
        case let blocked:
            actionError = blocked.blockedMessage
            return false
        }
        do {
            let group = try await repository.create(image: image, caption: caption, visibility: audience, stickers: stickers, music: music)
            upsert(group)
            actionError = nil
            return true
        } catch let api as APIError {
            ModulaLog.network.error("story publish failed: \(api.diagnosticDescription, privacy: .public)")
            actionError = api.userFacingMessage
            return false
        } catch MediaPreparationError.exceedsByteBudget {
            ModulaLog.network.error("story publish failed: media could not meet the upload budget")
            actionError = "This photo is too detailed to share as a story. Try a different photo."
            return false
        } catch let url as URLError {
            ModulaLog.network.error("story publish failed: URLError \(url.code.rawValue, privacy: .public)")
            actionError = url.code == .timedOut
                ? "Sharing took too long. Check your connection and try again."
                : "Couldn’t reach Modula. Check your connection and try again."
            return false
        } catch {
            ModulaLog.network.error("story publish failed: \(String(describing: type(of: error)), privacy: .public)")
            actionError = "Couldn’t share your story. Try again."
            return false
        }
    }

    func markSeen(storyID: StoryID) {
        // Coalesce: send the "viewed" POST once per item, and skip it entirely
        // when the item is already seen. The viewer calls this on every
        // appearance while paging, so without this each flip fired a POST.
        guard !viewedItemIDs.contains(storyID) else { return }
        if let item = groups.flatMap(\.items).first(where: { $0.id == storyID }), item.seen {
            viewedItemIDs.insert(storyID)
            return
        }
        viewedItemIDs.insert(storyID)
        applySeen(storyID: storyID)
        Task {
            try? await repository.markViewed(itemID: storyID)
        }
    }

    /// Marks one item seen by patching that item in its group, instead of
    /// re-mapping every group × item and reassigning `groups` (which churned
    /// the tray and the viewer on every story flip).
    private func applySeen(storyID: StoryID) {
        for groupIndex in groups.indices {
            guard let itemIndex = groups[groupIndex].items.firstIndex(where: { $0.id == storyID }) else { continue }
            guard !groups[groupIndex].items[itemIndex].seen else { return }
            var group = groups[groupIndex]
            let item = group.items[itemIndex]
            group.items[itemIndex] = StoryItem(
                id: item.id,
                author: item.author,
                createdAt: item.createdAt,
                expiresAt: item.expiresAt,
                kind: item.kind,
                media: item.media,
                text: item.text,
                background: item.background,
                seen: true,
                isOwn: item.isOwn,
                viewerCount: item.viewerCount,
                viewerReaction: item.viewerReaction,
                audience: item.audience,
                stickers: item.stickers,
                music: item.music,
                editedAt: item.editedAt
            )
            if !group.isOwn {
                group.reportedRing = group.items.contains(where: { !$0.seen }) ? .unseen : .seen
            }
            groups[groupIndex] = group
            return
        }
    }

    private func upsert(_ incoming: StoryGroup) {
        // A hydration fetched before a delete landed must not
        // bring the deleted item back with it.
        let group = Self.removing(itemIDs: deletedItemIDs, from: [incoming]).first ?? incoming
        if let index = groups.firstIndex(where: { $0.id == group.id || ($0.isOwn && group.isOwn) }) {
            groups[index] = group
        } else if group.isOwn {
            groups.insert(group, at: 0)
        } else {
            groups.append(group)
        }
    }

    #if DEBUG
    func installDebugGroups(_ items: [StoryGroup]) {
        groups = items
        loadState = .loaded
    }
    #endif
}

enum StoryFixtures {
    static let now = Date(timeIntervalSince1970: 1_784_000_000)

    static let unseen = StoryItem(
        id: "story-sophia",
        author: MessagingFixtures.sophia,
        createdAt: now.addingTimeInterval(-3_600),
        expiresAt: now.addingTimeInterval(82_800),
        kind: .text,
        media: nil,
        text: "Shipping native messaging.",
        background: "#369CAA",
        seen: false,
        isOwn: false,
        viewerCount: nil
    )

    static let seen = StoryItem(
        id: "story-marcus",
        author: MessagingFixtures.marcus,
        createdAt: now.addingTimeInterval(-7_200),
        expiresAt: now.addingTimeInterval(79_200),
        kind: .image,
        media: MediaResource(id: "media-marcus", kind: .image, url: nil, altText: "Studio light"),
        text: nil,
        background: "#7656D6",
        seen: true,
        isOwn: false,
        viewerCount: nil
    )

    static let own = StoryItem(
        id: "story-me",
        author: MessagingFixtures.me,
        createdAt: now.addingTimeInterval(-1_200),
        expiresAt: now.addingTimeInterval(85_200),
        kind: .text,
        media: nil,
        text: "Your story",
        background: "#4E8B67",
        seen: true,
        isOwn: true,
        viewerCount: 27
    )

    static var groups: [StoryGroup] {
        StoryGrouping.groups(from: [own, unseen, seen])
    }
}

// MARK: - Story social (migration 092): viewers, reactions, highlights

/// One person who viewed/reacted to a story (renamed from `StoryViewer`, which clashed with the viewer View).
struct StoryViewerEntry: Identifiable, Hashable, Sendable {
    let person: ConversationParticipant
    let viewedAt: Date?
    let reaction: String?
    var id: String { person.id }
}

struct StoryViewerPage: Hashable, Sendable {
    var items: [StoryViewerEntry]
    var viewerCount: Int
    var nextCursor: String?
    var hasMore: Bool
}

struct StoryEmojiCount: Hashable, Sendable {
    let emoji: String
    let count: Int
}

struct StoryReactionSummary: Hashable, Sendable {
    var items: [StoryViewerEntry]
    var summary: [StoryEmojiCount]
}

struct StoryArchiveItem: Identifiable, Hashable, Sendable {
    let id: StoryID
    let groupID: String
    let isVideo: Bool
    let mediaURL: URL?
    let caption: String?
    let createdAt: Date?
}

struct StoryHighlight: Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var coverItemID: String?
    var coverURL: URL?
    var itemCount: Int
    var isOwner: Bool
    var items: [StoryArchiveItem] = []
}

enum StorySocialDecoder {
    static func person(_ value: JSONValue) -> ConversationParticipant? {
        guard let id = value["actorId"]?.string ?? value["profileId"]?.string else { return nil }
        return ConversationParticipant(
            id: id,
            handle: value["handle"]?.string ?? "",
            displayName: value["displayName"]?.string ?? value["handle"]?.string ?? "Member",
            avatarURL: (value["avatarUrl"]?.string).flatMap(URL.init(string:))
        )
    }

    static func viewer(_ value: JSONValue) -> StoryViewerEntry? {
        guard let person = person(value) else { return nil }
        let at = MessagingPayloadDecoder.decodeDate(value["viewedAt"]?.string ?? value["reactedAt"]?.string)
        return StoryViewerEntry(person: person, viewedAt: at, reaction: value["reaction"]?.string ?? value["emoji"]?.string)
    }

    static func viewerPage(_ value: JSONValue) -> StoryViewerPage {
        let items = (value["items"]?.array ?? []).compactMap(viewer)
        let next = value["nextCursor"]?.string
        return StoryViewerPage(items: items, viewerCount: value["viewerCount"]?.int ?? items.count,
                               nextCursor: next, hasMore: value["hasMore"]?.bool ?? (next != nil))
    }

    static func reactions(_ value: JSONValue) -> StoryReactionSummary {
        let items = (value["items"]?.array ?? []).compactMap(viewer)
        let summary = (value["summary"]?.array ?? []).compactMap { entry -> StoryEmojiCount? in
            guard let emoji = entry["emoji"]?.string else { return nil }
            return StoryEmojiCount(emoji: emoji, count: entry["count"]?.int ?? 0)
        }
        return StoryReactionSummary(items: items, summary: summary)
    }

    static func archiveItem(_ value: JSONValue) -> StoryArchiveItem? {
        guard let id = value["itemId"]?.string else { return nil }
        return StoryArchiveItem(
            id: id,
            groupID: value["groupId"]?.string ?? "",
            isVideo: value["mediaKind"]?.string == "video",
            mediaURL: (value["mediaUrl"]?.string).flatMap(URL.init(string:)),
            caption: value["caption"]?.string,
            createdAt: MessagingPayloadDecoder.decodeDate(value["createdAt"]?.string)
        )
    }

    static func highlight(_ value: JSONValue) -> StoryHighlight? {
        guard let id = value["highlightId"]?.string else { return nil }
        return StoryHighlight(
            id: id,
            title: value["title"]?.string ?? "",
            coverItemID: value["coverItemId"]?.string,
            coverURL: (value["coverMediaUrl"]?.string).flatMap(URL.init(string:)),
            itemCount: value["itemCount"]?.int ?? 0,
            isOwner: value["isOwner"]?.bool ?? false,
            items: (value["items"]?.array ?? []).compactMap(archiveItem)
        )
    }
}
