import Foundation

// Feeds API (design section 2, server phase 1). Reads are publicly readable
// like the home feed, so they go through client.json; pin/like mutate
// per-account state and need a Greenfield session (authenticatedJSON).
// Create/update/delete/follow are owner- or account-scoped writes, so they
// are authenticated too. Featured (server phase 2, Popular With Friends)
// and Discover (server phase 4) do not exist on the server yet — the
// repository throws the server's 404 through and the store hides those
// sections instead of inventing content.
protocol FeedsRepository: Sendable {
    func myFeeds() async throws -> [ModulaFeed]
    func items(feedID: String, cursor: String?) async throws -> FeedPage
    func pin(feedID: String) async throws -> FeedPin
    func unpin(feedID: String) async throws -> Bool
    func like(feedID: String) async throws -> FeedLikeState
    func unlike(feedID: String) async throws -> FeedLikeState
    func createFeed(draft: FeedBuilderDraft) async throws -> ModulaFeed
    func updateFeed(feedID: String, draft: FeedBuilderDraft) async throws -> ModulaFeed
    func deleteFeed(feedID: String) async throws -> Bool
    func feedDetail(feedID: String) async throws -> ModulaFeed
    func follow(feedID: String) async throws -> FeedFollowState
    func unfollow(feedID: String) async throws -> FeedFollowState
    func featuredFeeds() async throws -> [ModulaFeed]
    func discoverFeeds(query: String?) async throws -> [ModulaFeed]
    func resolveProfile(handle: String) async throws -> ResolvedFeedProfile
    // Resolve a featured-module row to a catalogue product, the same way
    // Discover does (short module slug to catalogue entry). Lazy: only
    // fetched when the user taps a featured-module row.
    func resolveModule(_ featured: DiscoverFeaturedModule) async throws -> CatalogueProduct?
}

actor GreenfieldFeedsRepository: FeedsRepository {
    private let client: GreenfieldClient
    private var productsCache: [CatalogueProduct]?

    init(client: GreenfieldClient) {
        self.client = client
    }

    // Sign-out / account switch: drop the cached catalogue so the next
    // account never resolves a featured module against a stale list.
    // Called from FeedsStore.resetForAccountChange().
    func clearCaches() {
        productsCache = nil
    }

    func myFeeds() async throws -> [ModulaFeed] {
        let value = try await client.json("GET", path: "/v1/feeds")
        return FeedsPayloadDecoder.myFeeds(from: value)
    }

    func items(feedID: String, cursor: String?) async throws -> FeedPage {
        var path = "/v1/feeds/\(Self.pathEscaped(feedID))/items?limit=20"
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        let value = try await client.json("GET", path: path)
        return FeedsPayloadDecoder.feedPage(from: value)
    }

    func pin(feedID: String) async throws -> FeedPin {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/feeds/\(Self.pathEscaped(feedID))/pin",
            body: .object([:])
        )
        guard let pin = FeedsPayloadDecoder.pin(from: value) else {
            throw APIError.invalidResponse
        }
        return pin
    }

    func unpin(feedID: String) async throws -> Bool {
        let value: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/feeds/\(Self.pathEscaped(feedID))/pin",
            body: nil
        )
        return value["unpinned"]?.bool ?? true
    }

    func like(feedID: String) async throws -> FeedLikeState {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/feeds/\(Self.pathEscaped(feedID))/like",
            body: .object([:])
        )
        guard let state = FeedsPayloadDecoder.likeState(from: value) else {
            throw APIError.invalidResponse
        }
        return state
    }

    func unlike(feedID: String) async throws -> FeedLikeState {
        let value: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/feeds/\(Self.pathEscaped(feedID))/like",
            body: nil
        )
        guard let state = FeedsPayloadDecoder.likeState(from: value) else {
            throw APIError.invalidResponse
        }
        return state
    }

    /// `POST /v1/feeds` (201). The body is exactly the four fields the
    /// server accepts — the draft builds it, nothing else is ever sent.
    func createFeed(draft: FeedBuilderDraft) async throws -> ModulaFeed {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/feeds",
            body: draft.requestBody
        )
        guard let feed = FeedsPayloadDecoder.feed(value) else {
            throw APIError.invalidResponse
        }
        return feed
    }

    /// `PATCH /v1/feeds/:feedId` (owner-only; built-ins are rejected by the
    /// server). Any subset may change; the builder always sends the whole
    /// draft, which the server accepts as a full update.
    func updateFeed(feedID: String, draft: FeedBuilderDraft) async throws -> ModulaFeed {
        let value: JSONValue = try await client.authenticatedJSON(
            "PATCH",
            path: "/v1/feeds/\(Self.pathEscaped(feedID))",
            body: draft.requestBody
        )
        guard let feed = FeedsPayloadDecoder.feed(value) else {
            throw APIError.invalidResponse
        }
        return feed
    }

    /// `DELETE /v1/feeds/:feedId` (owner-only). Pins/likes/follows on the
    /// feed are removed server-side; the store drops the row locally.
    func deleteFeed(feedID: String) async throws -> Bool {
        let value: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/feeds/\(Self.pathEscaped(feedID))",
            body: nil
        )
        return value["deleted"]?.bool ?? true
    }

    /// `GET /v1/feeds/:feedId` — the shared-link target. Built-ins resolve
    /// to their manifest definition; custom feeds to the stored one. This
    /// is how a feed opened from a shared link loads when it is not in
    /// My Feeds yet.
    func feedDetail(feedID: String) async throws -> ModulaFeed {
        let value = try await client.json("GET", path: "/v1/feeds/\(Self.pathEscaped(feedID))")
        guard let feed = FeedsPayloadDecoder.feed(value) else {
            throw APIError.invalidResponse
        }
        return feed
    }

    /// `POST /v1/feeds/:feedId/follow` — idempotent; built-ins are
    /// rejected by the server, so this only ever runs for custom feeds.
    func follow(feedID: String) async throws -> FeedFollowState {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/feeds/\(Self.pathEscaped(feedID))/follow",
            body: .object([:])
        )
        guard let state = FeedsPayloadDecoder.followState(from: value) else {
            throw APIError.invalidResponse
        }
        return state
    }

    func unfollow(feedID: String) async throws -> FeedFollowState {
        let value: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/feeds/\(Self.pathEscaped(feedID))/follow",
            body: nil
        )
        guard let state = FeedsPayloadDecoder.followState(from: value) else {
            throw APIError.invalidResponse
        }
        return state
    }

    /// `GET /v1/feeds/featured` (server phase 2, Popular With Friends).
    /// Does not exist yet — the 404 passes through and the store hides
    /// the section. Never fall back to a static list.
    func featuredFeeds() async throws -> [ModulaFeed] {
        let value = try await client.json("GET", path: "/v1/feeds/featured")
        return FeedsPayloadDecoder.myFeeds(from: value)
    }

    /// `GET /v1/feeds/discover` (server phase 4, community feed modules).
    /// Does not exist yet — the 404 passes through and the store hides
    /// the section. Never fall back to a static list.
    func discoverFeeds(query: String?) async throws -> [ModulaFeed] {
        var path = "/v1/feeds/discover"
        if let query, !query.isEmpty,
           let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "?q=\(encoded)"
        }
        let value = try await client.json("GET", path: path)
        return FeedsPayloadDecoder.myFeeds(from: value)
    }

    /// Resolve a `@handle` to the actor id a `profiles` rule needs, via
    /// `GET /v1/profiles/:handle`. The handle is never sent as the rule
    /// value — only the resolved id is. The payload's `actorId` is that
    /// actor id; its `id` is the PROFILE id (a different id space) and is
    /// only a fallback for servers too old to emit `actorId`.
    func resolveProfile(handle: String) async throws -> ResolvedFeedProfile {
        let trimmed = handle.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let value = try await client.json("GET", path: "/v1/profiles/\(Self.pathEscaped(trimmed))")
        guard let profile = ProfilePayloadDecoder.profile(from: value) else {
            throw APIError.invalidResponse
        }
        return ResolvedFeedProfile(actorID: profile.actorID ?? profile.id, handle: profile.handle, displayName: profile.displayName)
    }

    func resolveModule(_ featured: DiscoverFeaturedModule) async throws -> CatalogueProduct? {
        if productsCache == nil {
            let value = try await client.json("GET", path: "/v1/registry/products?limit=50")
            productsCache = (value["items"]?.array ?? value.array ?? []).compactMap(GreenfieldDiscoverRepository.decodeProduct)
        }
        guard let products = productsCache else { return nil }
        return GreenfieldDiscoverRepository.resolve(featured, in: products)
    }

    nonisolated private static func pathEscaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}
