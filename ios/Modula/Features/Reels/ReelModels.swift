import Foundation
import Observation

typealias ReelID = String

struct ReelAudio: Hashable, Sendable {
    let title: String
    let artist: String?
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

    var attachment: ModulaAttachment? {
        if let media = canonicalPost?.media.first(where: \.isVideo) { return ModulaPostMapper.attachment(media) }
        guard let media else { return nil }
        return ModulaAttachment(id: media.id, kind: .video, remoteURL: media.url, thumbnailURL: media.posterURL, duration: media.duration)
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
        static func reel(_ id: String) -> String { "/v1/reels/\(escape(id))" }
        /// Proposed P7 contract (sibling server PR, migration 145). Every call
        /// below treats a 404 as "not live yet" and falls back to on-device
        /// storage — the client never assumes these routes exist.
        static let templates = "/v1/reels/templates"
        static let series = "/v1/reels/series"
        static func remix(_ id: String) -> String { "/v1/reels/\(escape(id))/remix" }
        static func trial(_ id: String) -> String { "/v1/reels/\(escape(id))/trial" }
        static func seriesReels(_ id: String) -> String { "/v1/reels/series/\(escape(id))/reels" }
        private static func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
        }
    }
}

enum ReelPayloadDecoder {
    static func page(from value: JSONValue) -> ReelPage {
        let items = (value["items"]?.array ?? value["reels"]?.array ?? value.array ?? []).compactMap(reel)
        return ReelPage(items: items, nextCursor: value["nextCursor"]?.string)
    }

    static func reel(_ value: JSONValue) -> Reel? {
        if let payload = value["post"], let post = SocialPayloadDecoder.post(payload),
           let author = post.author, let video = post.media.first(where: \.isVideo), video.url != nil {
            return Reel(
                id: post.id, postID: post.id, creator: author,
                media: MediaResource(id: video.id, kind: .video, url: video.url,
                                     posterURL: video.thumbnailURL ?? video.previewURL, altText: video.altText,
                                     dimensions: video.width.flatMap { w in video.height.map { MediaDimensions(width: w, height: $0) } },
                                     duration: video.duration),
                caption: post.text, audio: nil, posterColor: post.glowColour,
                engagement: post.engagement, createdAt: post.createdAt, canonicalPost: post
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
        let audio: ReelAudio?
        if let title = value["audio"]?["title"]?.string {
            audio = ReelAudio(title: title, artist: value["audio"]?["artist"]?.string)
        } else {
            audio = nil
        }
        let liked = value["liked"]?.bool ?? false
        return Reel(
            id: id,
            postID: value["postId"]?.string,
            creator: creator,
            media: media,
            caption: value["caption"]?.string ?? value["text"]?.string,
            audio: audio,
            posterColor: value["colour"]?.string ?? value["color"]?.string ?? value["source"]?.string,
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
            createdAt: MessagingPayloadDecoder.decodeDate(value["createdAt"]?.string) ?? Date()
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

    func cached() -> ReelPage? { memory }

    func feed() async throws -> ReelPage {
        guard capabilities.seedList || capabilities.rankedFeed else {
            throw APIError.unavailable("Couldn't load this reel.")
        }
        let value: JSONValue = try await client.json("GET", path: ReelBackendCapabilities.Paths.seed)
        let page = ReelPayloadDecoder.page(from: value)
        memory = page
        return page
    }

    /// P7: fetch one reel by id. The route is env-gated on the server and
    /// 404s in production while the flag is off (audit, 2026-12-04) — a 404
    /// returns nil so the caller can fall back to the list, never an error.
    func reel(id: String) async -> Reel? {
        do {
            let value: JSONValue = try await client.json("GET", path: ReelBackendCapabilities.Paths.reel(id))
            return ReelPayloadDecoder.reel(value["reel"] ?? value)
        } catch APIError.rejected(let status, _) where status == 404 {
            return nil
        } catch {
            return nil
        }
    }

    /// P7: server-published templates, when the sibling server PR lands.
    /// Nil means "not live yet" — the caller uses the built-in catalogue.
    func templates() async -> [ReelTemplate]? {
        do {
            let value: JSONValue = try await client.json("GET", path: ReelBackendCapabilities.Paths.templates)
            let items = value["items"]?.array ?? value["templates"]?.array ?? value.array ?? []
            let decoded = items.compactMap(ReelTemplate.decode(from:))
            return decoded.isEmpty ? nil : decoded
        } catch APIError.rejected(let status, _) where status == 404 {
            return nil
        } catch {
            return nil
        }
    }

    /// P7: link a published video post back to the reel it derives from.
    /// False means the server does not have the route yet — the draft stays
    /// local with `serverLinked == false`.
    func linkRemix(sourceID: String, postID: String, kind: ReelRemixKind) async -> Bool {
        do {
            let body: JSONValue = .object(["postId": .string(postID), "kind": .string(kind.rawValue)])
            _ = try await client.authenticatedJSON("POST", path: ReelBackendCapabilities.Paths.remix(sourceID), body: body)
            return true
        } catch {
            return false
        }
    }

    /// P7: ask the server to treat a reel as a Trial Reel (non-followers first).
    func requestTrial(reelID: String) async -> Bool {
        do {
            let body: JSONValue = .object(["trial": .bool(true)])
            _ = try await client.authenticatedJSON("POST", path: ReelBackendCapabilities.Paths.trial(reelID), body: body)
            return true
        } catch {
            return false
        }
    }

    /// P7: server-side series, when the sibling server PR lands.
    func series() async -> [ReelSeries]? {
        do {
            let value: JSONValue = try await client.authenticatedJSON("GET", path: ReelBackendCapabilities.Paths.series)
            let items = value["items"]?.array ?? value["series"]?.array ?? value.array ?? []
            return items.compactMap(ReelSeries.decode(from:))
        } catch APIError.rejected(let status, _) where status == 404 {
            return nil
        } catch {
            return nil
        }
    }

    func createSeries(title: String, detail: String) async -> ReelSeries? {
        do {
            let body: JSONValue = .object(["title": .string(title), "description": .string(detail)])
            let value: JSONValue = try await client.authenticatedJSON("POST", path: ReelBackendCapabilities.Paths.series, body: body)
            return ReelSeries.decode(from: value["series"] ?? value)
        } catch {
            return nil
        }
    }

    func addToSeries(seriesID: String, reelID: String) async -> Bool {
        do {
            let body: JSONValue = .object(["reelId": .string(reelID)])
            _ = try await client.authenticatedJSON("POST", path: ReelBackendCapabilities.Paths.seriesReels(seriesID), body: body)
            return true
        } catch {
            return false
        }
    }
}

@MainActor @Observable
final class ReelStore {
    private let repository: GreenfieldReelRepository
    let capabilities: ReelBackendCapabilities
    private(set) var items: [Reel] = []
    private(set) var loadState: MessagingLoadState = .idle
    private(set) var activeID: ReelID?
    var restoredID: ReelID?

    init(client: GreenfieldClient, capabilities: ReelBackendCapabilities = .production) {
        self.repository = GreenfieldReelRepository(client: client, capabilities: capabilities)
        self.capabilities = capabilities
    }

    func ingest(seed: [Reel]) {
        guard !seed.isEmpty else { return }
        items = seed
        loadState = .loaded
        if activeID == nil { activeID = seed.first?.id }
    }

    func loadIfNeeded() async {
        // Only optimistic own reels present: still fetch the server feed.
        if items.count > pendingOwn.count { return }
        await refresh()
    }

    /// Reels the viewer just posted. GET /v1/reels only lists a post once its video attachment
    /// is `ready`, so these stay pinned at the top until the server returns the same id (or 30 min).
    private var pendingOwn: [Reel] = []

    /// Optimistic insert after POST /v1/posts with a video. Reel id == post id on the server.
    func ingestPublished(_ post: SocialPost) {
        guard let creator = post.author, post.media.contains(where: \.isVideo) else { return }
        let reel = Reel(
            id: post.id, postID: post.id, creator: creator, media: nil,
            caption: post.text, audio: nil, posterColor: post.glowColour,
            engagement: post.engagement, createdAt: post.createdAt, canonicalPost: post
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
        return pendingOwn + server
    }

    func refresh() async {
        loadState = items.isEmpty ? .loading : .refreshing
        do {
            let page = try await repository.feed()
            items = mergingPending(page.items)
            loadState = .loaded
            if !items.contains(where: { $0.id == activeID }) { activeID = items.first?.id }
        } catch {
            if let cached = await repository.cached(), !cached.items.isEmpty {
                items = mergingPending(cached.items)
                loadState = .loaded
            } else {
                loadState = .failed("Couldn't load this reel.")
            }
        }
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
        if let detail = await repository.reel(id: id) {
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

    // MARK: - P7 server sync (best-effort; nil/false = not live yet)

    func fetchServerTemplates() async -> [ReelTemplate]? {
        await repository.templates()
    }

    func linkRemix(sourceID: String, postID: String, kind: ReelRemixKind) async -> Bool {
        await repository.linkRemix(sourceID: sourceID, postID: postID, kind: kind)
    }

    func requestTrial(reelID: String) async -> Bool {
        await repository.requestTrial(reelID: reelID)
    }

    func fetchServerSeries() async -> [ReelSeries]? {
        await repository.series()
    }

    func createServerSeries(title: String, detail: String) async -> ReelSeries? {
        await repository.createSeries(title: title, detail: detail)
    }

    func addToServerSeries(seriesID: String, reelID: String) async -> Bool {
        await repository.addToSeries(seriesID: seriesID, reelID: reelID)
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
