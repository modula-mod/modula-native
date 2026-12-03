import Foundation

// Feeds API (design section 2, server phase 1). Reads are publicly readable
// like the home feed, so they go through client.json; pin/like mutate
// per-account state and need a Greenfield session (authenticatedJSON).
protocol FeedsRepository: Sendable {
    func myFeeds() async throws -> [ModulaFeed]
    func items(feedID: String, cursor: String?) async throws -> FeedPage
    func pin(feedID: String) async throws -> FeedPin
    func unpin(feedID: String) async throws -> Bool
    func like(feedID: String) async throws -> FeedLikeState
    func unlike(feedID: String) async throws -> FeedLikeState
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
