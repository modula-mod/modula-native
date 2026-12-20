import Foundation

protocol HomeRepository: Sendable {
    func page(mode: HomeMode, cursor: String?) async throws -> HomePage
    func refresh(mode: HomeMode) async throws -> HomePage
    func like(postID: SocialPostID) async throws
    func unlike(postID: SocialPostID) async throws
    func save(postID: SocialPostID) async throws
    func unsave(postID: SocialPostID) async throws
    func repost(postID: SocialPostID) async throws
    func unrepost(postID: SocialPostID) async throws
    func post(id: SocialPostID) async throws -> SocialPost
    func warmPage(mode: HomeMode) async -> HomePage?
    func cachedPage(mode: HomeMode) async -> HomePage?
}

extension HomeRepository {
    func warmPage(mode: HomeMode) async -> HomePage? { nil }
    func cachedPage(mode: HomeMode) async -> HomePage? { nil }
}

actor GreenfieldHomeRepository: HomeRepository {
    private let client: GreenfieldClient
    /// In-memory first pages, keyed by account + mode. Keyed by mode only, the feed
    /// could paint instantly with the previous account's posts after a switch
    /// (speed-audit §0.2 masking bug); the disk warm cache was already per-account.
    private struct CacheKey: Hashable {
        let accountID: String?
        let mode: HomeMode
    }
    private var cache: [CacheKey: HomePage] = [:]

    init(client: GreenfieldClient) {
        self.client = client
    }

    private func key(for mode: HomeMode) async -> CacheKey {
        CacheKey(accountID: await client.currentAccountID(), mode: mode)
    }

    func cachedPage(mode: HomeMode) async -> HomePage? { cache[await key(for: mode)] }

    func page(mode: HomeMode, cursor: String?) async throws -> HomePage {
        var path = "/v1/feed/home?mode=\(mode.apiQueryValue)&limit=30"
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        let value: JSONValue
        if mode.requiresAuth {
            value = try await client.authenticatedJSON("GET", path: path)
        } else {
            value = try await client.json("GET", path: path)
        }
        let page = SocialPayloadDecoder.homePage(from: value)
        if cursor == nil {
            cache[await key(for: mode)] = page
            ModulaWarmCache.store(value, name: "home-\(mode.apiQueryValue)", account: await client.currentAccountID())
        }
        return page
    }

    /// First page saved by the previous launch (this account only).
    func warmPage(mode: HomeMode) async -> HomePage? {
        if let cached = cache[await key(for: mode)] { return cached }
        guard let value = await ModulaWarmCache.load(name: "home-\(mode.apiQueryValue)", account: await client.currentAccountID()) else { return nil }
        let page = SocialPayloadDecoder.homePage(from: value)
        return page.items.isEmpty ? nil : page
    }

    func refresh(mode: HomeMode) async throws -> HomePage {
        try await page(mode: mode, cursor: nil)
    }

    func like(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/posts/\(Self.pathEscaped(postID))/like",
            body: .object([:])
        )
    }

    func unlike(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/posts/\(Self.pathEscaped(postID))/like",
            body: nil
        )
    }

    func save(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/posts/\(Self.pathEscaped(postID))/save",
            body: .object([:])
        )
    }

    func unsave(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/posts/\(Self.pathEscaped(postID))/save",
            body: nil
        )
    }

    func repost(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/posts/\(Self.pathEscaped(postID))/repost",
            body: .object([:])
        )
    }

    func unrepost(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/posts/\(Self.pathEscaped(postID))/repost",
            body: nil
        )
    }

    func post(id: SocialPostID) async throws -> SocialPost {
        let value = try await client.json("GET", path: "/v1/posts/\(Self.pathEscaped(id))")
        let payload = value["post"] ?? value
        guard let post = SocialPayloadDecoder.post(payload) else {
            throw APIError.invalidResponse
        }
        return post
    }

    nonisolated private static func pathEscaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}
