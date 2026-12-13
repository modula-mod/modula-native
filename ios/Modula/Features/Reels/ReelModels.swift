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
        static func feed(scope: ReelFeedTab) -> String { "/v1/reels?scope=\(scope.rawValue)" }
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
    func feed(scope: ReelFeedTab) async throws -> ReelPage {
        guard capabilities.seedList || capabilities.rankedFeed else {
            throw APIError.unavailable("Couldn't load this reel.")
        }
        let value: JSONValue = try await client.json("GET", path: ReelBackendCapabilities.Paths.feed(scope: scope))
        let page = ReelPayloadDecoder.page(from: value)
        memory = page
        memoryScope = scope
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

    init(client: GreenfieldClient, capabilities: ReelBackendCapabilities = .production) {
        self.repository = GreenfieldReelRepository(client: client, capabilities: capabilities)
        self.client = client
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
        await refresh(scope: scope)
    }

    /// Reload the feed for one scope. Following shows exactly what the
    /// server returns for it — the viewer's own just-posted reels are NOT
    /// pinned into it (that pin is a For You affordance) — and a failed
    /// load only falls back to the cache of the same scope.
    func refresh(scope: ReelFeedTab) async {
        self.scope = scope
        loadState = items.isEmpty ? .loading : .refreshing
        do {
            let page = try await repository.feed(scope: scope)
            items = scope == .following ? page.items : mergingPending(page.items)
            loadState = .loaded
            if !items.contains(where: { $0.id == activeID }) { activeID = items.first?.id }
        } catch {
            if let cached = await repository.cached(scope: scope), !cached.items.isEmpty {
                items = scope == .following ? cached.items : mergingPending(cached.items)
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
