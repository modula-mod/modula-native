import Foundation

protocol DiscoverRepository: Sendable {
    func dashboard() async throws -> DiscoverDashboard
    func people(cursor: String?) async throws -> PeoplePage
    func topics(cursor: String?) async throws -> TopicsPage
    func posts(cursor: String?) async throws -> PostsPage
    func modules(cursor: String?) async throws -> ModulesPage
    func search(query: String, entityType: String?, cursor: String?) async throws -> SearchPage
    /// Find 406: the same search with advanced social filters, checked
    /// by the server against the live rows at read time.
    func search(query: String, entityType: String?, cursor: String?, filters: AdvancedSearchFilters) async throws -> SearchPage
    func follow(person: DiscoverPerson) async throws
    func unfollow(person: DiscoverPerson) async throws
    /// P10 — hashtag timeline. Falls back to post search for #tag while the server
    /// endpoint is not live yet (see `hashtagPosts`).
    func hashtagPosts(tag: String, cursor: String?) async throws -> HashtagTimelinePage
    /// P10 — Explore grid. Falls back to on-device ranking of the dashboard payload
    /// while the server endpoint is not live yet (see `explore`).
    func explore(cursor: String?) async throws -> ExplorePage
    /// P10 — curated topic feeds (server source of truth, `GET /v1/topics`).
    /// Falls back to the dashboard's trending topics while the server endpoint
    /// is not live yet.
    func topicFeeds() async throws -> [DiscoverTopic]
    /// P10 — one curated topic feed (`GET /v1/topics/:slug`).
    func topicFeed(slug: String) async throws -> DiscoverTopic
    /// P10 — one topic feed's items (`GET /v1/topics/:slug/items`, a `FeedPage`).
    func topicFeedItems(slug: String, cursor: String?) async throws -> PostsPage
    /// P10 — hashtag follow (`POST /v1/hashtags/:tag/follow`).
    func followHashtag(tag: String) async throws -> HashtagFollowState
    /// P10 — hashtag unfollow (`DELETE /v1/hashtags/:tag/follow`).
    func unfollowHashtag(tag: String) async throws -> HashtagFollowState
    /// P10 — hashtags the viewer follows (`GET /v1/hashtags/following`).
    func followedHashtags() async throws -> [FollowedHashtag]
    /// P10 — "Your Algorithm" server controls (`GET /v1/me/algorithm/topics`).
    func algorithmPreferences() async throws -> [String: TopicPreference]
    /// P10 — set one topic control (`PUT /v1/me/algorithm/topics/:tag`,
    /// body `{ preference: "more" | "less" | "muted" }`).
    func setAlgorithmPreference(_ preference: TopicPreference, for tag: String) async throws
    /// P10 — clear one topic control (`DELETE /v1/me/algorithm/topics/:tag`).
    func clearAlgorithmPreference(for tag: String) async throws
    /// Sign-out / account switch: drop every cached page.
    func clearCaches() async
}

extension DiscoverRepository {
    /// Test doubles and any repository without a server: no filters is
    /// the plain search, and filters it cannot honour are an error,
    /// never a silent unfiltered answer.
    func search(query: String, entityType: String?, cursor: String?, filters: AdvancedSearchFilters) async throws -> SearchPage {
        guard filters.isEmpty else { throw APIError.invalidResponse }
        return try await search(query: query, entityType: entityType, cursor: cursor)
    }
}

actor GreenfieldDiscoverRepository: DiscoverRepository {
    private let client: GreenfieldClient
    private var dashboardCache: DiscoverDashboard?
    private var peopleCache: PeoplePage?
    private var topicsCache: TopicsPage?
    private var postsCache: PostsPage?
    private var modulesCache: ModulesPage?
    private var searchCache: [String: SearchPage] = [:]

    init(client: GreenfieldClient) {
        self.client = client
    }

    func cachedDashboard() -> DiscoverDashboard? { dashboardCache }
    func cachedPeople() -> PeoplePage? { peopleCache }
    func cachedTopics() -> TopicsPage? { topicsCache }
    func cachedPosts() -> PostsPage? { postsCache }
    func cachedModules() -> ModulesPage? { modulesCache }

    /// Sign-out / account switch: drop cached pages so the next account is never
    /// served the previous account's dashboard or search results. Called from
    /// `DiscoverStore.resetForAccountChange()`.
    func clearCaches() {
        dashboardCache = nil
        peopleCache = nil
        topicsCache = nil
        postsCache = nil
        modulesCache = nil
        searchCache = [:]
    }

    func dashboard() async throws -> DiscoverDashboard {
        let value = try await client.json("GET", path: "/v1/discover")
        let page = DiscoverPayloadDecoder.dashboard(from: value)
        dashboardCache = page
        if peopleCache == nil {
            peopleCache = PeoplePage(items: ranked(page.people), nextCursor: nil)
        }
        if topicsCache == nil {
            topicsCache = TopicsPage(items: page.topics, nextCursor: nil)
        }
        return page
    }

    func people(cursor _: String?) async throws -> PeoplePage {
        // Stopgap (speed audit #4): serve from the already-fetched dashboard instead of
        // re-fetching /v1/discover on every tab visit. Falls back to a fetch when
        // nothing is cached yet (e.g. People opened before Trending).
        let dash: DiscoverDashboard
        if let cached = dashboardCache { dash = cached } else { dash = try await dashboard() }
        let page = PeoplePage(items: ranked(dash.people), nextCursor: nil)
        peopleCache = page
        return page
    }

    func topics(cursor _: String?) async throws -> TopicsPage {
        // P10 (server #364, canonical): the Topics tab lists the server's curated
        // topic feeds (`GET /v1/topics`), not the dashboard's trending topics.
        // While that route is not registered (404), fall back to the dashboard
        // cache so the tab still works against an older server build.
        do {
            return try await topicFeedsPage()
        } catch let error as APIError where error.isRouteNotFound {
            let dash: DiscoverDashboard
            if let cached = dashboardCache { dash = cached } else { dash = try await dashboard() }
            let page = TopicsPage(items: dash.topics, nextCursor: nil)
            topicsCache = page
            return page
        }
    }

    /// P10 — curated topic feeds from the server (`GET /v1/topics`).
    func topicFeeds() async throws -> [DiscoverTopic] {
        try await topicFeedsPage().items
    }

    private func topicFeedsPage() async throws -> TopicsPage {
        let value = try await client.json("GET", path: "/v1/topics")
        let page = TopicsPage(items: DiscoverPayloadDecoder.topicFeeds(from: value), nextCursor: nil)
        topicsCache = page
        return page
    }

    /// P10 — one curated topic feed (`GET /v1/topics/:slug`).
    func topicFeed(slug: String) async throws -> DiscoverTopic {
        let value = try await client.json("GET", path: "/v1/topics/\(Self.pathEscaped(slug))")
        guard let topic = DiscoverPayloadDecoder.topicFeed(value) else { throw APIError.invalidResponse }
        return topic
    }

    /// P10 — one topic feed's items (`GET /v1/topics/:slug/items`): a `FeedPage`,
    /// decoded exactly like the hashtag timeline — `FeedItem.payload` unwrapped.
    func topicFeedItems(slug: String, cursor: String?) async throws -> PostsPage {
        var path = "/v1/topics/\(Self.pathEscaped(slug))/items?limit=20"
        if let cursor, let encoded = Self.queryEscaped(cursor) {
            path += "&cursor=\(encoded)"
        }
        let value = try await client.json("GET", path: path)
        return DiscoverPayloadDecoder.feedPostsPage(from: value)
    }

    /// P10 — hashtag follow (`POST /v1/hashtags/:tag/follow`).
    func followHashtag(tag: String) async throws -> HashtagFollowState {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/hashtags/\(Self.pathEscaped(HashtagTag.normalized(tag)))/follow",
            body: .object([:])
        )
        guard let state = DiscoverPayloadDecoder.hashtagFollowState(from: value) else {
            throw APIError.invalidResponse
        }
        return state
    }

    /// P10 — hashtag unfollow (`DELETE /v1/hashtags/:tag/follow`).
    func unfollowHashtag(tag: String) async throws -> HashtagFollowState {
        let value: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/hashtags/\(Self.pathEscaped(HashtagTag.normalized(tag)))/follow"
        )
        guard let state = DiscoverPayloadDecoder.hashtagFollowState(from: value) else {
            throw APIError.invalidResponse
        }
        return state
    }

    /// P10 — hashtags the viewer follows (`GET /v1/hashtags/following`).
    func followedHashtags() async throws -> [FollowedHashtag] {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: "/v1/hashtags/following")
        return DiscoverPayloadDecoder.followedHashtags(from: value)
    }

    /// P10 — "Your Algorithm" server controls (`GET /v1/me/algorithm/topics`
    /// → `{ items: [{ tag, preference: "more" | "less" | "muted", updatedAt }] }`).
    func algorithmPreferences() async throws -> [String: TopicPreference] {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: "/v1/me/algorithm/topics")
        var out: [String: TopicPreference] = [:]
        for item in value["items"]?.array ?? [] {
            guard let tag = item["tag"]?.string,
                  let preference = TopicPreference.fromServerValue(item["preference"]?.string) else { continue }
            out[HashtagTag.normalized(tag)] = preference
        }
        return out
    }

    /// P10 — set one topic control (`PUT /v1/me/algorithm/topics/:tag`).
    func setAlgorithmPreference(_ preference: TopicPreference, for tag: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "PUT",
            path: "/v1/me/algorithm/topics/\(Self.pathEscaped(HashtagTag.normalized(tag)))",
            body: .object(["preference": .string(preference.serverValue)])
        )
    }

    /// P10 — clear one topic control (`DELETE /v1/me/algorithm/topics/:tag`).
    func clearAlgorithmPreference(for tag: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/me/algorithm/topics/\(Self.pathEscaped(HashtagTag.normalized(tag)))"
        )
    }

    func posts(cursor: String?) async throws -> PostsPage {
        if let cursor {
            let parts = cursor.split(separator: "\u{1e}", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                let more = try await profilePosts(handle: parts[0], cursor: parts[1].isEmpty ? nil : parts[1])
                var merged = postsCache ?? PostsPage(items: [], nextCursor: nil)
                let existing = Set(merged.items.map(\.id))
                merged.items.append(contentsOf: more.items.filter { !existing.contains($0.id) })
                let composed = more.nextCursor.map { "\(parts[0])\u{1e}\($0)" } ?? nextAuthorCursor(after: parts[0])
                merged.nextCursor = composed
                postsCache = merged
                return PostsPage(items: more.items, nextCursor: composed)
            }
        }

        let dash = try await dashboard()
        let authors = ranked(dash.people).filter { ($0.postCount ?? 0) > 0 }
        let batch = Array(authors.prefix(6))
        // Stopgap (speed audit #4): fetch all per-author pages concurrently instead of
        // awaiting GET /v1/profiles/:handle/posts one at a time (up to 6 sequential
        // round trips to show 8 posts). Results merge back in ranked-author order, so
        // the collected posts and the composed cursor match the old sequential order.
        // The real fix is a single server endpoint for discover posts (see linked issue).
        // Trade-off: every author in the batch is fetched even when the first author
        // alone already supplies 8 posts — more requests, but all in parallel, so the
        // wall-clock cost is ~1 round trip instead of up to 6 sequential ones.
        let pages = try await withThrowingTaskGroup(of: (Int, PostsPage).self) { group in
            for (index, author) in batch.enumerated() {
                group.addTask { (index, try await self.profilePosts(handle: author.handle, cursor: nil)) }
            }
            var collected: [Int: PostsPage] = [:]
            for try await (index, page) in group {
                collected[index] = page
            }
            return collected
        }
        var collected: [DiscoverPost] = []
        var next: String?
        for (index, author) in batch.enumerated() {
            guard let page = pages[index] else { continue }
            collected.append(contentsOf: page.items)
            if collected.count >= 8 {
                if let more = page.nextCursor {
                    next = "\(author.handle)\u{1e}\(more)"
                } else if index + 1 < authors.count {
                    next = "\(authors[index + 1].handle)\u{1e}"
                }
                break
            }
            if index == batch.count - 1, index + 1 < authors.count {
                next = "\(authors[index + 1].handle)\u{1e}"
            }
        }
        let page = PostsPage(items: collected, nextCursor: next)
        postsCache = page
        return page
    }

    func modules(cursor: String?) async throws -> ModulesPage {
        var path = "/v1/registry/products?limit=50"
        if let cursor, let encoded = Self.queryEscaped(cursor) {
            path += "&cursor=\(encoded)"
        }
        let value = try await client.json("GET", path: path)
        let items = (value["items"]?.array ?? value.array ?? []).compactMap(Self.decodeProduct)
        let next = value["nextCursor"]?.string ?? value["next_cursor"]?.string
        let page = ModulesPage(items: items, nextCursor: next)
        if cursor == nil { modulesCache = page }
        return page
    }

    /// P10 — hashtag timeline.
    /// Canonical server contract (server #364): `GET /v1/hashtags/:tag?limit=20&cursor=`
    /// → `HashtagTimelinePage` (a `FeedPage` plus `hashtag`, with the count nested
    /// under `hashtag.postCount`). There is no `/posts` suffix — that route 404s.
    /// While the route is not registered (404), fall back to the live post search
    /// for `#tag` so the timeline works today against an older server build.
    /// The fallback is still the right content if the server ever 404s an unknown
    /// tag instead: search returns the posts that carry it.
    func hashtagPosts(tag: String, cursor: String?) async throws -> HashtagTimelinePage {
        let normalized = HashtagTag.normalized(tag)
        var path = "/v1/hashtags/\(Self.pathEscaped(normalized))?limit=20"
        if let cursor, let encoded = Self.queryEscaped(cursor) {
            path += "&cursor=\(encoded)"
        }
        do {
            let value = try await client.json("GET", path: path)
            return DiscoverPayloadDecoder.hashtagTimelinePage(from: value)
        } catch let error as APIError where error.isRouteNotFound {
            let page = try await search(query: "#\(normalized)", entityType: "post", cursor: cursor)
            let posts = PostsPage(items: page.results.compactMap(\.post), nextCursor: page.nextCursor)
            return HashtagTimelinePage(posts: posts, hashtag: nil)
        }
    }

    /// P10 — Explore grid.
    /// Canonical server contract (server #364): `GET /v1/discover/explore?limit=24&cursor=`
    /// → `ExploreGridPage` of cells, server-ranked (ranking-v1 adjusted by the
    /// viewer's "Your Algorithm" controls). While that route is not registered (404),
    /// rank the dashboard payload on device (reels + media posts, engagement then
    /// recency). The store applies no client-side preference pass on top of the
    /// server order — the server already enforces it.
    func explore(cursor: String?) async throws -> ExplorePage {
        var path = "/v1/discover/explore?limit=24"
        if let cursor, let encoded = Self.queryEscaped(cursor) {
            path += "&cursor=\(encoded)"
        }
        do {
            let value = try await client.json("GET", path: path)
            return DiscoverPayloadDecoder.explorePage(from: value)
        } catch let error as APIError where error.isRouteNotFound {
            // First page only for the fallback: the dashboard payload has no cursor,
            // and the ranked local list is finite. Later pages report no more.
            guard cursor == nil else { return ExplorePage(items: [], nextCursor: nil) }
            let dash = try await dashboard()
            let postsPage = try await posts(cursor: nil)
            let items = ExploreRanking.rank(ExploreRanking.localItems(reels: dash.reels, posts: postsPage.items))
            return ExplorePage(items: items, nextCursor: nil)
        }
    }

    func search(query: String, entityType: String?, cursor: String?) async throws -> SearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return SearchPage(results: [], nextCursor: nil) }
        // Speed audit #6: the cache was write-only — repeat queries (back-navigation,
        // scope flip-flopping) re-fetched every time. Serve the cached first page.
        // Only first pages are cached; paged (cursor) requests always hit the network.
        if cursor == nil, let cached = searchCache[cacheKey(query: trimmed, entityType: entityType)] {
            return cached
        }
        let page = try await fetchSearch(trimmed: trimmed,
                                         typeParam: entityType.flatMap { $0.isEmpty ? nil : ("entityType", $0) },
                                         cursor: cursor, ephemeral: false)
        if cursor == nil { searchCache[cacheKey(query: trimmed, entityType: entityType)] = page }
        return page
    }

    func search(query: String, entityType: String?, cursor: String?, filters: AdvancedSearchFilters) async throws -> SearchPage {
        guard !filters.isEmpty else {
            return try await search(query: query, entityType: entityType, cursor: cursor)
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return SearchPage(results: [], nextCursor: nil) }
        // Never cached: the whole point of these filters is read-time
        // truth, so a block, a private audience or a dropped count takes
        // effect on the next search instead of waiting out a session.
        return try await fetchSearch(trimmed: trimmed,
                                     typeParam: entityType.flatMap { $0.isEmpty ? nil : ("entityType", $0) },
                                     cursor: cursor, ephemeral: false,
                                     extra: filters.queryParameters)
    }

    /// One scoped, no-history search for surfaces whose words must not
    /// become the account's search history (the chat composer's Moliboo
    /// sheet). The server parser takes comma-separated `entityTypes`, so
    /// this is one call asking for exactly the kinds the caller can use —
    /// never the unscoped index, where private kinds crowd out the
    /// linkable ones and module records take an audit path for nothing.
    /// `ephemeral=true` asks the server to record no recent; the page
    /// carries its acknowledgement (nil on a server too old to know the
    /// field). Never cached, here or anywhere.
    func searchEphemeral(query: String, entityTypes: [String]) async throws -> SearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !entityTypes.isEmpty else { return SearchPage(results: [], nextCursor: nil) }
        return try await fetchSearch(trimmed: trimmed,
                                     typeParam: ("entityTypes", entityTypes.joined(separator: ",")),
                                     cursor: nil, ephemeral: true)
    }

    private func fetchSearch(trimmed: String, typeParam: (String, String)?,
                             cursor: String?, ephemeral: Bool,
                             extra: [(String, String)] = []) async throws -> SearchPage {
        var params = "q=\(Self.queryEscaped(trimmed) ?? trimmed)&limit=20"
        if let typeParam, let encoded = Self.queryEscaped(typeParam.1) {
            params += "&\(typeParam.0)=\(encoded)"
        }
        if let cursor, let encoded = Self.queryEscaped(cursor) {
            params += "&cursor=\(encoded)"
        }
        if ephemeral { params += "&ephemeral=true" }
        for (key, value) in extra {
            if let encoded = Self.queryEscaped(value) { params += "&\(key)=\(encoded)" }
        }
        let value = try await client.json("GET", path: "/v1/search?\(params)")
        return DiscoverPayloadDecoder.searchPage(from: value)
    }

    func follow(person: DiscoverPerson) async throws {
        try await mutateFollow(person: person, method: "POST")
    }

    func unfollow(person: DiscoverPerson) async throws {
        try await mutateFollow(person: person, method: "DELETE")
    }

    // MARK: - Private

    private func profilePosts(handle: String, cursor: String?) async throws -> PostsPage {
        var path = "/v1/profiles/\(Self.pathEscaped(handle))/posts?limit=8"
        if let cursor, let encoded = Self.queryEscaped(cursor) {
            path += "&cursor=\(encoded)"
        }
        let value = try await client.json("GET", path: path)
        return DiscoverPayloadDecoder.postsPage(from: value)
    }

    private func mutateFollow(person: DiscoverPerson, method: String) async throws {
        do {
            let _: JSONValue = try await client.authenticatedJSON(
                method,
                path: "/v1/profiles/\(Self.pathEscaped(person.id))/follow",
                body: method == "DELETE" ? nil : .object([:])
            )
        } catch {
            guard person.handle != person.id else { throw error }
            let _: JSONValue = try await client.authenticatedJSON(
                method,
                path: "/v1/profiles/\(Self.pathEscaped(person.handle))/follow",
                body: method == "DELETE" ? nil : .object([:])
            )
        }
    }

    private func ranked(_ people: [DiscoverPerson]) -> [DiscoverPerson] {
        people.sorted { lhs, rhs in
            if lhs.usefulness != rhs.usefulness { return lhs.usefulness > rhs.usefulness }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    private func nextAuthorCursor(after handle: String) -> String? {
        guard let people = dashboardCache?.people else { return nil }
        let authors = ranked(people).filter { ($0.postCount ?? 0) > 0 }
        guard let index = authors.firstIndex(where: { $0.handle == handle }), index + 1 < authors.count else { return nil }
        return "\(authors[index + 1].handle)\u{1e}"
    }

    private func cacheKey(query: String, entityType: String?) -> String {
        "\(entityType ?? "*")|\(query.lowercased())"
    }

    nonisolated static func pathEscaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? value
    }

    nonisolated static func queryEscaped(_ value: String) -> String? {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~")))
    }

    nonisolated static func resolve(_ featured: DiscoverFeaturedModule, in products: [CatalogueProduct]) -> CatalogueProduct? {
        if let exact = products.first(where: { $0.moduleId == featured.id || $0.moduleId == featured.catalogueID }) {
            return exact
        }
        if let named = products.first(where: { $0.name.caseInsensitiveCompare(featured.name) == .orderedSame }) {
            return named
        }
        let slug = featured.id.replacingOccurrences(of: "module-", with: "")
        return products.first(where: { $0.moduleId.contains(slug) })
    }

    nonisolated static func decodeProduct(_ value: JSONValue) -> CatalogueProduct? {
        guard let moduleId = value["moduleId"]?.string ?? value["module_id"]?.string else { return nil }
        let installability: CatalogueProduct.Installability?
        if let nested = value["installability"] {
            installability = CatalogueProduct.Installability(
                status: nested["status"]?.string ?? "",
                reasonCode: nested["reasonCode"]?.string,
                reason: nested["reason"]?.string
            )
        } else {
            installability = nil
        }
        return CatalogueProduct(
            moduleId: moduleId,
            productKind: value["productKind"]?.string ?? value["product_kind"]?.string ?? "module",
            name: value["name"]?.string ?? moduleId,
            description: value["description"]?.string ?? "",
            publisherId: value["publisherId"]?.string ?? value["publisher_id"]?.string ?? "",
            publisherName: value["publisherName"]?.string ?? value["publisher_name"]?.string ?? "",
            latestVersion: value["latestVersion"]?.string ?? value["latest_version"]?.string,
            status: value["status"]?.string ?? "",
            installable: value["installable"]?.bool ?? false,
            platforms: (value["platforms"]?.array ?? []).compactMap(\.string),
            betaClassification: value["betaClassification"]?.string,
            installability: installability,
            presentation: CataloguePresentation.from(value["presentation"])
        )
    }
}

