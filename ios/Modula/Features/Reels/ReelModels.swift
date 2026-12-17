import Foundation
import Observation

typealias ReelID = String

struct ReelAudio: Hashable, Sendable {
    let title: String
    let artist: String?
}

/// The server's own word on the video attachment. Nil on a reel means the
/// payload said nothing (a legacy shape); an unrecognised word is
/// `.unknown` and is never treated as ready.
enum ReelVideoStatus: Hashable, Sendable {
    case ready, processing, failed, unknown

    init(parsing raw: String) {
        switch raw.lowercased() {
        case "ready": self = .ready
        case "created", "uploading", "uploaded", "processing", "pending": self = .processing
        case "failed", "expired", "rejected": self = .failed
        default: self = .unknown
        }
    }
}

/// What a reel page may honestly offer.
enum ReelVideoAvailability: Hashable, Sendable {
    case playable, processing, unavailable

    static func resolve(status: ReelVideoStatus?, hasURL: Bool) -> ReelVideoAvailability {
        switch status {
        case .processing: .processing
        case .failed, .unknown: .unavailable
        case .ready: hasURL ? .playable : .unavailable
        // No status in the payload at all: the historical shape, where a
        // URL was the only signal there was.
        case nil: hasURL ? .playable : .unavailable
        }
    }
}

/// Fill only when the crop is genuinely small. A phone page is about
/// 0.46 wide for its height: a 9:16 reel (0.5625) filled it by losing
/// roughly a fifth of its width -- words at the edges of screen
/// recordings were cut off on Andrei's phone (2026-12-17). Only ratios
/// close to the page itself fill now; everything else keeps every pixel
/// over its blurred poster backdrop. Unknown ratios fit until the
/// player reports the real size.
enum ReelVideoLayout: Hashable, Sendable {
    case fill, fitWithBackdrop

    static func resolve(width: Double?, height: Double?) -> ReelVideoLayout {
        guard let width, let height, width > 0, height > 0 else { return .fitWithBackdrop }
        let ratio = width / height
        return (0.40...0.53).contains(ratio) ? .fill : .fitWithBackdrop
    }
}

/// The one status a reel page shows, pure so no state can fall through
/// to a blank coloured page. Before this, `.idle` (active page, player
/// not attached yet) and `.preparing` without playback intent matched
/// no branch in the view, so a reel with no poster was just its bright
/// poster-colour gradient with no spinner, error or retry (Andrei's
/// 2026-12-17 video). A person-paused reel shows nothing persistent:
/// the tap itself gives transient feedback, and only a reel that has
/// never played keeps the play glyph.
enum ReelPlaybackPresentation: Hashable, Sendable {
    case none, unavailable, processing, failed, buffering, loading, playGlyph

    static func resolve(
        isActive: Bool, playbackAllowed: Bool, videoPlaybackEnabled: Bool,
        availability: ReelVideoAvailability, state: MediaPlaybackState, holdPaused: Bool
    ) -> ReelPlaybackPresentation {
        guard isActive else { return .none }
        if !videoPlaybackEnabled || availability == .unavailable { return .unavailable }
        if availability == .processing { return .processing }
        switch state {
        case .failed: return .failed
        case .stalled: return playbackAllowed ? .buffering : .none
        case .idle, .preparing: return playbackAllowed ? .loading : .none
        case .ready: return playbackAllowed && !holdPaused ? .playGlyph : .none
        case .playing, .paused: return .none
        }
    }
}

/// Who the creator is to the viewer, from the server's author DTO
/// (`actorId`, `isFollowing` — verified against the Greenfield profile
/// mapper and hydrate, where `isFollowing` is computed for the viewer)
/// and the signed-in identities. Never guessed: no server word on
/// following means no follow badge, and a follow write is a primary-actor
/// action on the server, so no badge is offered while acting as another
/// identity either.
enum ReelViewerRelationship: Hashable, Sendable {
    case own, actingIdentity, following, notFollowing, unknown

    var showsFollowBadge: Bool { self == .notFollowing }

    static func resolve(
        creatorID: String, creatorActorID: String?, creatorHandle: String,
        serverIsFollowing: Bool?, isSignedIn: Bool,
        ownID: String?, ownActorID: String?, ownHandle: String?,
        actingActorID: String?, actingHandle: String?
    ) -> ReelViewerRelationship {
        func sameHandle(_ other: String?) -> Bool {
            guard let other, !other.isEmpty, !creatorHandle.isEmpty else { return false }
            return other.lowercased() == creatorHandle.lowercased()
        }
        if let actingActorID, creatorActorID == actingActorID || sameHandle(actingHandle) {
            return .actingIdentity
        }
        if creatorID == ownID || (creatorActorID != nil && creatorActorID == ownActorID) || sameHandle(ownHandle) {
            return .own
        }
        guard isSignedIn, actingActorID == nil, let serverIsFollowing else { return .unknown }
        return serverIsFollowing ? .following : .notFollowing
    }
}

/// Paging and page-merge decisions, pure so races and hides are testable.
enum ReelPaging {
    /// First copy of each id wins, order kept.
    static func deduplicated(_ reels: [Reel]) -> [Reel] {
        var seen = Set<ReelID>()
        return reels.filter { seen.insert($0.id).inserted }
    }

    /// The cursor to ask for next, or nil when asking again could only
    /// repeat: no cursor, an empty page, or the same cursor back.
    static func nextCursor(requested: String?, returned: String?, pageIsEmpty: Bool) -> String? {
        guard !pageIsEmpty, let returned, !returned.isEmpty, returned != requested else { return nil }
        return returned
    }

    /// After a hide or a refresh, the page to land on: the current one if
    /// it is still visible, otherwise the nearest visible reel after its
    /// old position, then before it, then the first.
    static func reconciledActiveID(current: ReelID?, allIDs: [ReelID], visibleIDs: [ReelID]) -> ReelID? {
        guard !visibleIDs.isEmpty else { return nil }
        guard let current else { return visibleIDs.first }
        if visibleIDs.contains(current) { return current }
        guard let index = allIDs.firstIndex(of: current) else { return visibleIDs.first }
        let visible = Set(visibleIDs)
        if let after = allIDs[(index + 1)...].first(where: { visible.contains($0) }) { return after }
        if let before = allIDs[..<index].last(where: { visible.contains($0) }) { return before }
        return visibleIDs.first
    }

    /// Whether paging to `activeID` should ask for the next page.
    static func shouldLoadMore(activeID: ReelID?, visibleIDs: [ReelID], hasCursor: Bool, isLoading: Bool) -> Bool {
        guard hasCursor, !isLoading, let activeID,
              let index = visibleIDs.firstIndex(of: activeID) else { return false }
        return index >= visibleIDs.count - 3
    }
}

struct Reel: Identifiable, Hashable, Sendable {
    let id: ReelID
    let postID: SocialPostID?
    let creator: SocialAuthor
    let media: MediaResource?
    let caption: String?
    let audio: ReelAudio?
    let posterColor: String?
    let engagement: PostEngagement
    let createdAt: Date
    var canonicalPost: SocialPost? = nil
    /// The author's actor id from the server DTO (a different id space
    /// from `creator.id`, the profile id). Nil on older payloads.
    var creatorActorID: String? = nil
    /// The server's viewer-true `isFollowing`. Nil means it did not say.
    var creatorIsFollowing: Bool? = nil
    var videoStatus: ReelVideoStatus? = nil
    /// Server-stated link to an original reel (finds 427/428). Nil when
    /// the payload says nothing — including after the source is withdrawn.
    var provenance: ReelProvenance? = nil

    /// The selected media alone decides. The canonical post keeps the
    /// payload's unresolved spelling and may hold a different video
    /// first (a processing one ahead of the ready one the decoder
    /// picked), so counting its URL here made a refused HTTP or unsafe
    /// URL read as playable with nothing to play.
    var availability: ReelVideoAvailability {
        ReelVideoAvailability.resolve(status: videoStatus, hasURL: media?.url != nil)
    }

    /// Built from the selected, resolved media only: every URL comes
    /// from `media`, never from the canonical post, whose preview and
    /// thumbnail are unresolved payload spellings that must not reach
    /// an image loader. Canonical metadata (mime, name, size, title)
    /// is borrowed only from the entry whose id is the selected one.
    var attachment: ModulaAttachment? {
        guard let media else { return nil }
        let canonical = canonicalPost?.media.first { $0.id == media.id && $0.isVideo }
        return ModulaAttachment(
            id: media.id, kind: .video, remoteURL: media.url,
            previewURL: nil, thumbnailURL: media.posterURL,
            localFileURL: nil, mimeType: canonical?.mimeType, filename: canonical?.filename,
            byteSize: canonical?.byteSize,
            dimensions: media.dimensions.map { CGSize(width: $0.width, height: $0.height) },
            duration: media.duration ?? canonical?.duration,
            accessibilityDescription: media.altText,
            metadata: AttachmentMetadata(
                title: canonical?.title, creator: canonical?.creator,
                pageCount: canonical?.pageCount
            ),
            remoteState: canonical.map { AttachmentRemoteState(parsing: $0.status) }
        )
    }

    /// The same reel with its media, poster and avatar URLs resolved
    /// against the API origin (see `GreenfieldMediaURLResolver`).
    func resolvingURLs(_ resolve: (URL?) -> URL?) -> Reel {
        Reel(
            id: id, postID: postID,
            creator: SocialAuthor(
                id: creator.id, handle: creator.handle, displayName: creator.displayName,
                avatarURL: resolve(creator.avatarURL), isVerified: creator.isVerified,
                verification: creator.verification, badges: creator.badges,
                affiliations: creator.affiliations, page: creator.page
            ),
            media: media.map {
                MediaResource(id: $0.id, kind: $0.kind, url: resolve($0.url), posterURL: resolve($0.posterURL),
                              altText: $0.altText, dimensions: $0.dimensions, duration: $0.duration)
            },
            caption: caption, audio: audio, posterColor: posterColor,
            engagement: engagement, createdAt: createdAt, canonicalPost: canonicalPost,
            creatorActorID: creatorActorID, creatorIsFollowing: creatorIsFollowing,
            videoStatus: videoStatus, provenance: provenance
        )
    }

    var durationLabel: String? {
        guard let duration = media?.duration else { return nil }
        return "\(Int(duration.rounded())) seconds"
    }

    func asSocialPost() -> SocialPost {
        if let canonicalPost { return canonicalPost }
        return SocialPost(
            id: postID ?? id,
            author: creator,
            createdAt: createdAt,
            editedAt: nil,
            feed: "reels",
            text: caption,
            kind: media?.kind == .video ? .video : .media,
            visibility: .public,
            audience: "public",
            media: media.map {
                [SocialPostMedia(id: $0.id, url: $0.url, altText: $0.altText, kind: $0.kind.rawValue, aspectRatio: $0.dimensions?.aspectRatio)]
            } ?? [],
            link: nil,
            module: nil,
            glowColour: posterColor,
            engagement: engagement
        )
    }
}

struct ReelPage: Sendable, Equatable {
    var items: [Reel]
    var nextCursor: String?
}

struct ReelBackendCapabilities: Sendable, Equatable {
    var seedList = true
    var rankedFeed = false
    var videoPlayback = true
    var audioAttribution = false
    var captions = true
    var commentsViaPost = true
    var create = false

    static let production = ReelBackendCapabilities()

    enum Paths {
        static let seed = "/v1/reels"
        static func feed(scope: ReelFeedTab, cursor: String? = nil) -> String {
            // The cursor is opaque and only ever one the server itself
            // returned; the historical /v1/reels sends none, so no cursor
            // is ever invented here.
            guard let cursor, !cursor.isEmpty else { return "/v1/reels?scope=\(scope.rawValue)" }
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            let encoded = cursor.addingPercentEncoding(withAllowedCharacters: allowed) ?? cursor
            return "/v1/reels?scope=\(scope.rawValue)&cursor=\(encoded)"
        }
        static func reel(_ id: String) -> String { "/v1/reels/\(escape(id))" }
        /// P7 contract. A missing route is typed unavailable; only a
        /// never-sent series create may become device-only, and refusals,
        /// unknown outcomes and 5xx never silently fall back.
        static let templates = "/v1/reels/templates"
        static let series = "/v1/reels/series"
        static func remix(_ id: String) -> String { "/v1/reels/\(escape(id))/remixes" }
        static func remixSettings(_ id: String) -> String { "/v1/reels/\(escape(id))/remix-settings" }
        static func trial(_ id: String) -> String { "/v1/reels/\(escape(id))/trial" }
        static func seriesItems(_ id: String) -> String { "/v1/reels/series/\(escape(id))/items" }
        static func seriesItem(_ id: String, reelID: String) -> String { "/v1/reels/series/\(escape(id))/items/\(escape(reelID))" }
        static func views(_ id: String) -> String { "/v1/reels/\(escape(id))/views" }
        private static func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
        }
    }
}

enum ReelPayloadDecoder {
    static func page(from value: JSONValue) -> ReelPage {
        let items = (value["items"]?.array ?? value["reels"]?.array ?? value.array ?? []).compactMap(reel)
        return ReelPage(items: ReelPaging.deduplicated(items), nextCursor: value["nextCursor"]?.string ?? value["next_cursor"]?.string)
    }

    /// Only a title the server actually sent. No audio object means no
    /// sound pill and no disc — never a synthesised "Original audio".
    private static func audio(_ value: JSONValue) -> ReelAudio? {
        guard let title = value["audio"]?["title"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { return nil }
        let artist = value["audio"]?["artist"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ReelAudio(title: title, artist: (artist?.isEmpty ?? true) ? nil : artist)
    }

    private static func dimensions(_ video: SocialPostMedia) -> MediaDimensions? {
        if let w = video.width, let h = video.height, w > 0, h > 0 {
            return MediaDimensions(width: w, height: h)
        }
        guard let ratio = video.aspectRatio, ratio > 0 else { return nil }
        return MediaDimensions(width: max(1, Int((ratio * 1_000).rounded())), height: 1_000)
    }

    static func reel(_ value: JSONValue) -> Reel? {
        if let payload = value["post"], let post = SocialPayloadDecoder.post(payload),
           let author = post.author,
           // A ready video first, but a processing one is still a reel:
           // dropping it (or requiring a URL) hid the honest state.
           let video = post.media.first(where: { $0.isVideo && $0.status == "ready" })
               ?? post.media.first(where: \.isVideo) {
            let authorValue = payload["author"] ?? value["author"]
            return Reel(
                id: post.id, postID: post.id, creator: author,
                media: MediaResource(id: video.id, kind: .video, url: video.url,
                                     posterURL: video.thumbnailURL ?? video.previewURL, altText: video.altText,
                                     dimensions: dimensions(video),
                                     duration: video.duration),
                caption: post.text, audio: audio(value),
                posterColor: value["colour"]?.string ?? value["color"]?.string ?? post.glowColour,
                engagement: post.engagement, createdAt: post.createdAt, canonicalPost: post,
                creatorActorID: authorValue?["actorId"]?.string ?? authorValue?["actor_id"]?.string,
                creatorIsFollowing: authorValue?["isFollowing"]?.bool ?? authorValue?["is_following"]?.bool,
                videoStatus: video.status.map(ReelVideoStatus.init(parsing:)),
                provenance: ReelProvenance.decode(from: value["remixOf"], ownReelID: post.id)
            )
        }
        let id = value["id"]?.string
        guard let id else { return nil }
        let authorValue = value["author"]
        let creator: SocialAuthor
        if let authorValue, let person = MessagingPayloadDecoder.participant(authorValue) {
            creator = person.asAuthor
        } else if let name = authorValue?.string {
            creator = SocialAuthor(id: name, handle: name, displayName: name, avatarURL: nil)
        } else {
            creator = SocialAuthor(id: "unknown", handle: "", displayName: "Creator", avatarURL: nil)
        }
        let media = value["media"].flatMap { MediaPayloadDecoder.resource(from: $0, fallbackID: id) }
        let liked = value["liked"]?.bool ?? false
        return Reel(
            id: id,
            postID: value["postId"]?.string ?? value["post_id"]?.string,
            creator: creator,
            media: media,
            caption: value["caption"]?.string ?? value["text"]?.string,
            audio: audio(value),
            posterColor: value["colour"]?.string ?? value["color"]?.string,
            engagement: PostEngagement(
                liked: liked,
                saved: value["saved"]?.bool ?? false,
                reposted: false,
                viewerReaction: liked ? .like : nil,
                likeCount: value["likeCount"]?.int ?? 0,
                replyCount: value["replyCount"]?.int ?? 0,
                repostCount: 0,
                quoteCount: 0,
                reactionCount: value["likeCount"]?.int ?? 0
            ),
            createdAt: MessagingPayloadDecoder.decodeDate(value["createdAt"]?.string) ?? Date(),
            creatorActorID: authorValue?["actorId"]?.string ?? authorValue?["actor_id"]?.string,
            creatorIsFollowing: authorValue?["isFollowing"]?.bool ?? authorValue?["is_following"]?.bool,
            videoStatus: (value["media"]?["status"]?.string ?? value["status"]?.string).map(ReelVideoStatus.init(parsing:)),
            provenance: ReelProvenance.decode(from: value["remixOf"], ownReelID: id)
        )
    }
}

actor GreenfieldReelRepository {
    private let client: GreenfieldClient
    let capabilities: ReelBackendCapabilities
    private var memory: ReelPage?

    init(client: GreenfieldClient, capabilities: ReelBackendCapabilities = .production) {
        self.client = client
        self.capabilities = capabilities
    }

    /// The scope the in-memory page was fetched for, so a failed refresh
    /// never falls back to another scope's reels.
    private var memoryScope: ReelFeedTab = .forYou

    func cached(scope: ReelFeedTab) -> ReelPage? { memoryScope == scope ? memory : nil }

    /// Account change: the cached page belongs to the previous account. It is
    /// scope-keyed but not account-keyed, so without this a failed first
    /// refresh in the same scope after a switch would serve the previous
    /// account's page as the new account's feed.
    func clearMemory() {
        memory = nil
    }

    /// `scope=following` returns only reels from accounts the viewer
    /// follows (empty when the viewer is signed out). `client.json` sends
    /// the bearer when a session exists and falls back to a public fetch
    /// otherwise, so For You keeps working signed out.
    func feed(scope: ReelFeedTab, cursor: String? = nil) async throws -> ReelPage {
        guard capabilities.seedList || capabilities.rankedFeed else {
            throw APIError.unavailable("Couldn't load this reel.")
        }
        let value: JSONValue = try await client.json("GET", path: ReelBackendCapabilities.Paths.feed(scope: scope, cursor: cursor))
        let resolve = await client.mediaURLResolver()
        let decoded = ReelPayloadDecoder.page(from: value)
        let page = ReelPage(items: decoded.items.map { $0.resolvingURLs(resolve) }, nextCursor: decoded.nextCursor)
        // Only a first page is the offline fallback; a later page cached
        // as the feed would reopen Reels in the middle of nowhere.
        if cursor == nil {
            memory = page
            memoryScope = scope
        }
        return page
    }

    /// P7: fetch one reel by id. The route is env-gated on the server and
    /// 404s in production while the flag is off (audit, 2026-12-04) — a 404
    /// returns nil so the caller can fall back to the list, never an error.
    func reel(id: String) async -> Reel? {
        do {
            let value: JSONValue = try await client.json("GET", path: ReelBackendCapabilities.Paths.reel(id))
            let resolve = await client.mediaURLResolver()
            return ReelPayloadDecoder.reel(value["reel"] ?? value)?.resolvingURLs(resolve)
        } catch APIError.rejected(let status, _) where status == 404 {
            return nil
        } catch {
            return nil
        }
    }

    /// CM2: every remix / trial / series call returns a typed outcome.
    /// Flattening to false/nil hid the difference between a creator's "no",
    /// a conflict, rejected details, a missing route and being offline.

    /// The source creator's per-kind permission, checked before editing.
    /// A response without all three flags is not permission.
    func remixSettings(reelID: String) async -> ReelValueOutcome<ReelRemixSettings> {
        do {
            let value: JSONValue = try await client.json("GET", path: ReelBackendCapabilities.Paths.remixSettings(reelID))
            guard let settings = ReelRemixSettings.decode(from: value, expectedReelID: reelID) else {
                return .failed(.invalidResponse)
            }
            return .success(settings)
        } catch {
            return .failed(ReelServerFailure.from(error))
        }
    }

    /// Server-published templates. An empty success is a real empty
    /// catalogue; a failure is reported, not masked as built-ins.
    func templates() async -> ReelValueOutcome<[ReelTemplate]> {
        do {
            let value: JSONValue = try await client.json("GET", path: ReelBackendCapabilities.Paths.templates)
            guard let templates = ReelTemplate.decodeList(from: value) else { return .failed(.invalidResponse) }
            return .success(templates)
        } catch {
            return .failed(ReelServerFailure.from(error))
        }
    }

    /// Link a published standalone video back to the reel it derives from.
    /// This is a metadata link only: no original media is composed into the
    /// published video, and no clip window is invented for a stitch (the
    /// editor blocks that handoff until real composition exists).
    func linkRemix(sourceID: String, remixReelID: String, kind: ReelRemixKind) async -> ReelActionOutcome {
        do {
            let body: JSONValue = .object(["reelId": .string(remixReelID), "kind": .string(kind.rawValue)])
            _ = try await client.authenticatedJSON("POST", path: ReelBackendCapabilities.Paths.remix(sourceID), body: body)
            return .success
        } catch {
            return .failed(ReelServerFailure.from(error))
        }
    }

    /// Ask the server to treat a reel as a Trial Reel (non-followers first).
    func requestTrial(reelID: String, durationHours: Int = 24) async -> ReelActionOutcome {
        do {
            let body: JSONValue = .object(["durationHours": .number(Double(durationHours))])
            _ = try await client.authenticatedJSON("POST", path: ReelBackendCapabilities.Paths.trial(reelID), body: body)
            return .success
        } catch {
            return .failed(ReelServerFailure.from(error))
        }
    }

    func series() async -> ReelValueOutcome<[ReelSeries]> {
        do {
            let value: JSONValue = try await client.authenticatedJSON("GET", path: ReelBackendCapabilities.Paths.series)
            guard let series = ReelSeries.decodeList(from: value) else { return .failed(.invalidResponse) }
            return .success(series)
        } catch {
            return .failed(ReelServerFailure.from(error))
        }
    }

    func createSeries(title: String, detail: String) async -> ReelValueOutcome<ReelSeries> {
        do {
            let body: JSONValue = .object(["title": .string(title), "description": .string(detail)])
            let value: JSONValue = try await client.authenticatedJSON("POST", path: ReelBackendCapabilities.Paths.series, body: body)
            guard let series = ReelSeries.decode(from: value) else {
                return .failed(.invalidResponse)
            }
            return .success(series)
        } catch {
            return .failed(ReelServerFailure.from(error))
        }
    }

    func addToSeries(seriesID: String, reelID: String) async -> ReelActionOutcome {
        do {
            let body: JSONValue = .object(["reelId": .string(reelID)])
            _ = try await client.authenticatedJSON("POST", path: ReelBackendCapabilities.Paths.seriesItems(seriesID), body: body)
            return .success
        } catch {
            return .failed(ReelServerFailure.from(error))
        }
    }

    func removeFromSeries(seriesID: String, reelID: String) async -> ReelActionOutcome {
        do {
            _ = try await client.authenticatedJSON("DELETE", path: ReelBackendCapabilities.Paths.seriesItem(seriesID, reelID: reelID))
            return .success
        } catch {
            return .failed(ReelServerFailure.from(error))
        }
    }

    /// P7: report one finished watch to the server's retention aggregate
    /// (POST /v1/reels/:id/views). Best-effort — the local snapshot is the
    /// source of truth on this device and already recorded the watch.
    func recordView(reelID: String, watchMs: Int, durationMs: Int) async -> Bool {
        do {
            let body: JSONValue = .object([
                "watchMs": .number(Double(watchMs)),
                "durationMs": .number(Double(durationMs)),
            ])
            _ = try await client.authenticatedJSON("POST", path: ReelBackendCapabilities.Paths.views(reelID), body: body)
            return true
        } catch {
            return false
        }
    }
}

@MainActor @Observable
final class ReelStore {
    private let repository: GreenfieldReelRepository
    private let client: GreenfieldClient
    private(set) var accountGeneration = 0
    let capabilities: ReelBackendCapabilities
    private(set) var items: [Reel] = []
    private(set) var loadState: MessagingLoadState = .idle
    /// The feed scope the items on screen were loaded for (Following / For You).
    private(set) var scope: ReelFeedTab = .forYou
    private(set) var activeID: ReelID?
    var restoredID: ReelID?
    /// The server's own next-page cursor, when it sent one. The
    /// historical /v1/reels is one page and sends none, so this stays
    /// nil there and no extra request is ever made.
    private(set) var nextCursor: String?
    private(set) var isLoadingMore = false
    /// Bumped by every refresh, seed and account change. A response that
    /// lands after a newer request started is dropped whole, so a slow
    /// Following page can never overwrite For You (or the reverse).
    private var requestGeneration = 0

    init(client: GreenfieldClient, capabilities: ReelBackendCapabilities = .production) {
        self.repository = GreenfieldReelRepository(client: client, capabilities: capabilities)
        self.client = client
        self.capabilities = capabilities
    }

    func ingest(seed: [Reel]) {
        guard !seed.isEmpty else { return }
        requestGeneration += 1
        let generation = requestGeneration
        let account = accountGeneration
        items = ReelPaging.deduplicated(seed)
        nextCursor = nil
        isLoadingMore = false
        loadState = .loaded
        if activeID == nil { activeID = items.first?.id }
        // A seed from Discover or a feed card may carry relative API
        // URLs; resolve them against the origin before they are played.
        let client = client
        Task { @MainActor [weak self] in
            let resolve = await client.mediaURLResolver()
            guard let self, generation == self.requestGeneration, account == self.accountGeneration else { return }
            self.items = self.items.map { $0.resolvingURLs(resolve) }
        }
    }

    func loadIfNeeded() async {
        // Only optimistic own reels present: still fetch the server feed.
        if items.count > pendingOwn.count { return }
        await refresh()
    }

    /// Sign-out / account switch: drop the previous account's in-memory data so the next
    /// account never sees it while its own first page loads (stores outlive the session).
    /// `pendingOwn` must go too: it holds the previous account's own just-posted reels,
    /// and `loadIfNeeded()` counts it when deciding the feed still needs fetching.
    /// The pending remix handoff must go too: left in place, the next account's
    /// first reel publish inside the 4-hour window would consume it and mark the
    /// previous account's remix draft published with the new account's post id.
    func resetForAccountChange() {
        accountGeneration += 1
        items = []
        loadState = .idle
        activeID = nil
        restoredID = nil
        pendingOwn = []
        nextCursor = nil
        isLoadingMore = false
        requestGeneration += 1
        pendingRemixDraftID = nil
        pendingRemixHandoffAt = nil
        // The repository's cached page is the previous account's too: clear it
        // or a failed first refresh for the new account serves it (seed a).
        let repository = self.repository
        Task { await repository.clearMemory() }
    }

    /// Reels the viewer just posted. GET /v1/reels only lists a post once its video attachment
    /// is `ready`, so these stay pinned at the top until the server returns the same id (or 30 min).
    private var pendingOwn: [Reel] = []

    /// Optimistic insert after POST /v1/posts with a video. Reel id == post id on the server.
    func ingestPublished(_ post: SocialPost) {
        guard let creator = post.author, let video = post.media.first(where: \.isVideo) else { return }
        // The post's own video and status, so a just-posted reel reads
        // "processing" honestly instead of a blank unavailable page.
        let reel = Reel(
            id: post.id, postID: post.id, creator: creator,
            media: MediaResource(id: video.id, kind: .video, url: video.url,
                                 posterURL: video.thumbnailURL ?? video.previewURL, altText: video.altText,
                                 dimensions: video.width.flatMap { w in video.height.map { MediaDimensions(width: w, height: $0) } },
                                 duration: video.duration),
            caption: post.text, audio: nil, posterColor: post.glowColour,
            engagement: post.engagement, createdAt: post.createdAt, canonicalPost: post,
            videoStatus: video.status.map(ReelVideoStatus.init(parsing:))
        )
        pendingOwn.removeAll { $0.id == reel.id }
        pendingOwn.insert(reel, at: 0)
        items.removeAll { $0.id == reel.id }
        items.insert(reel, at: 0)
        if loadState == .idle { loadState = .loaded }
        activeID = reel.id
        restoredID = reel.id
    }

    private func mergingPending(_ server: [Reel]) -> [Reel] {
        let cutoff = Date().addingTimeInterval(-30 * 60)
        let serverIDs = Set(server.map(\.id))
        pendingOwn.removeAll { serverIDs.contains($0.id) || $0.createdAt < cutoff }
        return ReelPaging.deduplicated(pendingOwn + server)
    }

    func refresh() async {
        await refresh(scope: scope)
    }

    /// Reload the feed for one scope. Following shows exactly what the
    /// server returns for it — the viewer's own just-posted reels are NOT
    /// pinned into it (that pin is a For You affordance) — and a failed
    /// load only falls back to the cache of the same scope.
    func refresh(scope: ReelFeedTab) async {
        self.scope = scope
        requestGeneration += 1
        let generation = requestGeneration
        let account = accountGeneration
        isLoadingMore = false
        loadState = items.isEmpty ? .loading : .refreshing
        func isCurrent() -> Bool {
            generation == requestGeneration && account == accountGeneration && self.scope == scope
        }
        do {
            let page = try await repository.feed(scope: scope)
            guard isCurrent() else { return }
            items = scope == .following ? page.items : mergingPending(page.items)
            nextCursor = ReelPaging.nextCursor(requested: nil, returned: page.nextCursor, pageIsEmpty: page.items.isEmpty)
            loadState = .loaded
            if !items.contains(where: { $0.id == activeID }) { activeID = items.first?.id }
        } catch {
            guard isCurrent() else { return }
            if let cached = await repository.cached(scope: scope), !cached.items.isEmpty {
                guard isCurrent() else { return }
                items = scope == .following ? cached.items : mergingPending(cached.items)
                nextCursor = nil
                loadState = .loaded
            } else {
                loadState = .failed((error as? APIError)?.userFacingMessage ?? "Couldn't load Reels. Check your connection and try again.")
            }
        }
    }

    /// The next page, only when the server gave a cursor. A failure
    /// keeps the cursor and the reels on screen; paging near the end
    /// again retries it. A refresh in the meantime wins whole.
    func loadMore() async {
        guard let cursor = nextCursor, !isLoadingMore else { return }
        let generation = requestGeneration
        let account = accountGeneration
        let scope = scope
        isLoadingMore = true
        defer { if generation == requestGeneration { isLoadingMore = false } }
        guard let page = try? await repository.feed(scope: scope, cursor: cursor),
              generation == requestGeneration, account == accountGeneration, self.scope == scope
        else { return }
        items = ReelPaging.deduplicated(items + page.items)
        nextCursor = ReelPaging.nextCursor(requested: cursor, returned: page.nextCursor, pageIsEmpty: page.items.isEmpty)
    }

    /// Re-read one reel from the server (a playback retry, a processing
    /// check) and put the fresh copy in place. Nil when the server has
    /// no such reel for this viewer — the caller keeps what it had and
    /// says so, rather than retrying a dead address blind.
    func refreshReel(id: ReelID) async -> Reel? {
        let account = accountGeneration
        guard let detail = await repository.reel(id: id), account == accountGeneration else { return nil }
        if let index = items.firstIndex(where: { $0.id == detail.id }) {
            items[index] = detail
        }
        pendingOwn.removeAll { $0.id == detail.id }
        return detail
    }

    func activate(_ id: ReelID) {
        activeID = id
        restoredID = id
    }

    func reel(id: ReelID) -> Reel? { items.first { $0.id == id } }

    /// P7: make sure a deep-linked reel is in the feed. The list is tried
    /// first; then GET /v1/reels/:id (nil while the server flag is off, so it
    /// falls back to a list refresh); only then is the reel declared missing.
    /// Returns true when the reel is present and active afterwards.
    func ensureDetail(id: ReelID) async -> Bool {
        if reel(id: id) != nil {
            activate(id)
            return true
        }
        let account = accountGeneration
        if let detail = await repository.reel(id: id), account == accountGeneration {
            items.removeAll { $0.id == detail.id }
            items.insert(detail, at: 0)
            loadState = .loaded
            activate(id)
            return true
        }
        await refresh()
        if reel(id: id) != nil {
            activate(id)
            return true
        }
        return false
    }

    // MARK: - Remix / trial / series (typed outcomes, CM2)

    func captureAccountScope() async -> ReelAccountScope {
        ReelAccountScope(generation: accountGeneration, binding: await client.currentAccountBinding())
    }

    /// Re-check after every await, immediately before a synchronous local
    /// write. Generation is checked again after the client await.
    func isCurrent(_ scope: ReelAccountScope) async -> Bool {
        let binding = await client.currentAccountBinding()
        return scope.matches(generation: accountGeneration, binding: binding)
    }

    func fetchRemixSettings(reelID: String) async -> ReelValueOutcome<ReelRemixSettings> {
        await repository.remixSettings(reelID: reelID)
    }

    func fetchServerTemplates() async -> ReelValueOutcome<[ReelTemplate]> {
        await repository.templates()
    }

    func linkRemix(sourceID: String, remixReelID: String, kind: ReelRemixKind) async -> ReelActionOutcome {
        await repository.linkRemix(sourceID: sourceID, remixReelID: remixReelID, kind: kind)
    }

    func requestTrial(reelID: String, durationHours: Int = 24) async -> ReelActionOutcome {
        await repository.requestTrial(reelID: reelID, durationHours: durationHours)
    }

    func recordServerView(reelID: String, watchMs: Int, durationMs: Int) async -> Bool {
        await repository.recordView(reelID: reelID, watchMs: watchMs, durationMs: durationMs)
    }

    func fetchServerSeries() async -> ReelValueOutcome<[ReelSeries]> {
        await repository.series()
    }

    func createServerSeries(title: String, detail: String) async -> ReelValueOutcome<ReelSeries> {
        await repository.createSeries(title: title, detail: detail)
    }

    func addToServerSeries(seriesID: String, reelID: String) async -> ReelActionOutcome {
        await repository.addToSeries(seriesID: seriesID, reelID: reelID)
    }

    func removeFromServerSeries(seriesID: String, reelID: String) async -> ReelActionOutcome {
        await repository.removeFromSeries(seriesID: seriesID, reelID: reelID)
    }

    /// The remix draft waiting to be linked once its published reel lands.
    /// Set by the remix editor when it hands off to the composer; consumed
    /// (cleared) by the first reel publish afterwards, and only honoured
    /// within 4 hours so an abandoned composer cannot link a stale draft
    /// to an unrelated later publish.
    var pendingRemixDraftID: String?
    private var pendingRemixHandoffAt: Date?

    func noteRemixHandoff(draftID: String) {
        pendingRemixDraftID = draftID
        pendingRemixHandoffAt = Date()
    }

    /// Record a public publish as a link *candidate* only. The owned
    /// composer reports public videos only, so a private/scheduled
    /// publish leaves the handoff in place and the next public video may
    /// be unrelated — it must never auto-link. The composer ingests the
    /// published post immediately before this call, so the candidate is
    /// snapshotted from that reel (caption, publish time, thumbnail and
    /// duration when present); if the published reel is not here, nothing
    /// is recorded, because an unidentified video must never be offered
    /// for confirmation. Always returns false because nothing has linked:
    /// the sole caller discards the result and flashes only that the post
    /// was posted, never a link failure.
    @discardableResult
    func linkPublishedRemix(postID: String) async -> Bool {
        guard let draftID = pendingRemixDraftID else { return false }
        pendingRemixDraftID = nil
        let handoffAt = pendingRemixHandoffAt
        pendingRemixHandoffAt = nil
        // Snapshot before any await, while the just-ingested reel is here.
        let published = items.first { $0.id == postID } ?? pendingOwn.first { $0.id == postID }
        let scope = await captureAccountScope()
        guard await isCurrent(scope), let handoffAt, let published,
              Date().timeIntervalSince(handoffAt) < 4 * 60 * 60,
              var draft = ReelRemixDraftStore.shared.draft(id: draftID),
              !draft.isImmutable else { return false }
        draft.linkCandidate = ReelLinkCandidate(reel: published)
        ReelRemixDraftStore.shared.upsert(draft)
        return false
    }

    func rejectRemixLinkCandidate(draftID: String) {
        guard var draft = ReelRemixDraftStore.shared.draft(id: draftID),
              draft.status == .draft else { return }
        draft.linkCandidate = nil
        ReelRemixDraftStore.shared.upsert(draft)
    }

    /// Link only after explicit confirmation of the identified candidate
    /// video, and only inside its 24-hour window. An expired candidate is
    /// refused locally and left visible until the person dismisses it.
    /// Every post-await write re-checks account scope and that the exact
    /// draft still exists, so a switch/purge/delete cannot resurrect it.
    @discardableResult
    func confirmRemixLink(draftID: String) async -> ReelServerFailure? {
        let scope = await captureAccountScope()
        guard scope.binding != nil else { return .unauthenticated }
        guard let original = ReelRemixDraftStore.shared.draft(id: draftID),
              original.status == .draft, let candidate = original.linkCandidate
        else { return .notFound }
        guard !candidate.isExpired() else { return .candidateExpired }
        let postID = candidate.postID
        let outcome = await linkRemix(sourceID: original.sourceReelID, remixReelID: postID, kind: original.kind)
        guard await isCurrent(scope),
              ReelRemixDraftStore.shared.draft(id: draftID) == original
        else { return .accountChanged }
        if outcome.failure == .accountChanged { return .accountChanged }
        var draft = original
        draft.linkCandidate = nil
        draft.publishedPostID = postID
        draft.serverLinked = outcome.succeeded
        draft.linkFailure = outcome.failure
        draft.status = outcome.succeeded ? .published : .serverPending
        if draft.trial {
            if outcome.succeeded {
                let trial = await requestTrial(reelID: postID)
                guard await isCurrent(scope),
                      ReelRemixDraftStore.shared.draft(id: draftID) == original
                else { return .accountChanged }
                if trial.failure == .accountChanged { return .accountChanged }
                draft.trialState = trial.succeeded ? .started : .notStarted
                draft.trialFailure = trial.failure
                draft.trialStartedAt = trial.succeeded ? Date() : nil
            } else {
                draft.trialState = .notAttempted
                draft.trialFailure = nil
            }
        }
        ReelRemixDraftStore.shared.upsert(draft)
        return outcome.failure
    }

    /// Pull the server's complete series list and reconcile it. Pull only.
    /// If a local mutation lands while fetching, the stale answer is
    /// discarded and refetched rather than erasing a quick add.
    @discardableResult
    func syncServerSeries() async -> ReelServerFailure? {
        let scope = await captureAccountScope()
        guard scope.binding != nil else { return .unauthenticated }
        for _ in 0..<3 {
            let generation = ReelSeriesStore.shared.mutationGeneration
            switch await fetchServerSeries() {
            case .success(let server):
                guard await isCurrent(scope) else { return .accountChanged }
                guard ReelSeriesStore.shared.mutationGeneration == generation else { continue }
                ReelSeriesStore.shared.replaceAll(
                    ReelSeries.reconciled(local: ReelSeriesStore.shared.series, server: server))
                return nil
            case .failed(let failure):
                return await isCurrent(scope) ? failure : .accountChanged
            }
        }
        return .outcomeUnknown
    }

    func index(of id: ReelID) -> Int? { items.firstIndex { $0.id == id } }

    #if DEBUG
    func installDebugReels(_ reels: [Reel]) {
        items = reels
        loadState = .loaded
        activeID = reels.first?.id
    }
    #endif
}

enum ReelFixtures {
    static let preview = Reel(
        id: "reel-preview",
        postID: nil,
        creator: SocialAuthor(id: "sophia", handle: "sophia.chen", displayName: "Sophia Chen", avatarURL: nil),
        media: nil,
        caption: "Preview-only reel. Not production data.",
        audio: nil,
        posterColor: "#369CAA",
        engagement: PostEngagement(
            liked: false, saved: false, reposted: false, viewerReaction: nil,
            likeCount: 12, replyCount: 3, repostCount: 0, quoteCount: 0, reactionCount: 12
        ),
        createdAt: Date(timeIntervalSince1970: 1_784_000_000)
    )
}
