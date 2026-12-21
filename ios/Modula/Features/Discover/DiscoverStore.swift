import Foundation
import Observation

struct DiscoverPeopleState: Equatable {
    var items: [DiscoverPerson] = []
    var nextCursor: String?
    var loadState: DiscoverLoadState = .idle
    var lastError: String?
    var lastRefresh: Date?
    var filter = PeopleFilters()
}

struct DiscoverTopicsState: Equatable {
    var items: [DiscoverTopic] = []
    var nextCursor: String?
    var loadState: DiscoverLoadState = .idle
    var lastError: String?
    var lastRefresh: Date?
    var filter = TopicFilters()
}

struct DiscoverPostsState: Equatable {
    var items: [DiscoverPost] = []
    var nextCursor: String?
    var loadState: DiscoverLoadState = .idle
    var lastError: String?
    var lastRefresh: Date?
    var filter = PostFilters()
}

struct DiscoverModulesState: Equatable {
    var items: [CatalogueProduct] = []
    var featured: [CatalogueProduct] = []
    var nextCursor: String?
    var loadState: DiscoverLoadState = .idle
    var lastError: String?
    var lastRefresh: Date?
    var filter = ModuleFilters()
}

struct DiscoverTrendingState: Equatable {
    var dashboard: DiscoverDashboard?
    var previewPosts: [DiscoverPost] = []
    var loadState: DiscoverLoadState = .idle
    var lastError: String?
    var lastRefresh: Date?
}

struct DiscoverSearchState: Equatable {
    var query = ""
    /// The scope `results` belong to, kept beside the query so ownership is
    /// the whole request, not the words alone (audit 4): People results for
    /// "mod" are not All results for "mod".
    var section: SearchSection?
    /// Find 406: the advanced filters are part of the request's identity
    /// too, so unfiltered rows can never show as filtered ones, and a
    /// cursor only ever pages the filters that produced it.
    var filters = AdvancedSearchFilters()
    var results: [SearchHit] = []
    var nextCursor: String?
    var loadState: DiscoverLoadState = .idle
    var lastError: String?
    /// Find 489 recovery for exactly this request; see SearchPage.
    var recovery: [SearchRecoveryOption]?

    /// True only when this state is the answer to exactly that request.
    /// The screen asks before showing rows or an empty state, so a debounced
    /// keystroke or a scope tap can never present the previous request's
    /// rows (or its emptiness) as this one's.
    func matches(query: String, section: SearchSection?,
                 filters: AdvancedSearchFilters = AdvancedSearchFilters()) -> Bool {
        self.query == query.trimmingCharacters(in: .whitespacesAndNewlines)
            && self.section == section
            && self.filters == filters
    }
}

@MainActor @Observable
final class DiscoverStore {
    private let repository: any DiscoverRepository
    /// Nil only in repository-mock tests; production always holds the
    /// client so a primary-only follow can pause while acting.
    private let client: GreenfieldClient?
    private(set) var trending = DiscoverTrendingState()
    private(set) var people = DiscoverPeopleState()
    private(set) var topics = DiscoverTopicsState()
    private(set) var posts = DiscoverPostsState()
    private(set) var modules = DiscoverModulesState()
    private(set) var search = DiscoverSearchState()
    /// P10 — hashtag timelines, keyed by normalised tag.
    private(set) var hashtagTimelines: [String: HashtagTimelineState] = [:]
    /// P10 — curated topic feeds, keyed by slug.
    private(set) var topicFeeds: [String: TopicFeedState] = [:]
    /// P10 — Explore grid.
    private(set) var explore = ExploreState()
    /// P10 — hashtags the viewer follows (`GET /v1/hashtags/following`).
    private(set) var followedHashtags: [FollowedHashtag] = []
    private(set) var followedHashtagsLoaded = false
    /// P10 — "Your Algorithm" preferences, keyed by normalised hashtag.
    /// The server is the source of truth (`GET|PUT|DELETE /v1/me/algorithm/topics`);
    /// this map is seeded from the offline fallback cache below and replaced by
    /// the server on load. `topicPreferencesStale` is true while the shown
    /// preferences are the cache (fetch failed or signed out).
    private(set) var topicPreferences: [String: TopicPreference] = [:]
    private(set) var topicPreferencesStale = false
    /// P10 — trending hashtags for the "Your Algorithm" sheet (dashboard trending
    /// topics — the sheet tunes hashtags, while the Topics tab lists curated
    /// topic feeds, a different server object).
    private(set) var algorithmTopics: [DiscoverTopic] = []
    private(set) var actionError: String?
    private(set) var visitedScopes: Set<DiscoverRoute> = [.trending]
    var followBusyID: String?
    /// Search generation (speed audit #6, audit 4): incremented on every
    /// performSearch call and on account change, never reset. First pages,
    /// later pages and failures whose generation is no longer current are
    /// dropped whole, so a slow reply for an old query/scope/account can
    /// never overwrite, append to or fail fresher results.
    private var searchGeneration = 0
    /// Bumped by every scope refresh and by account change. A page
    /// requested under an older generation is dropped: pull-to-refresh
    /// while the next page was in flight used to append the stale page
    /// to the fresh list and restore its cursor, so paging walked
    /// backwards. This guard covers loadMore pages only; the refresh
    /// paths themselves still publish without a generation check
    /// (pre-existing), so the store is not race-free as a whole.
    private var scopeGenerations: [DiscoverRoute: Int] = [:]
    /// Find 891: one generation per hashtag timeline. A refresh bumps
    /// its tag, a later page holds the generation it started under,
    /// and an identity change bumps every known tag -- so a timeline
    /// requested for the previous identity (or before a fresher
    /// refresh) is dropped whole instead of writing that identity's
    /// posts, cursor, counts and follow state back into a store the
    /// reset had just emptied. Incremented, never cleared or zeroed,
    /// matching searchGeneration. The topic-feed paths beside these
    /// still publish without a generation check (pre-existing); this
    /// slice is the hashtag surface only.
    private var hashtagGenerations: [String: Int] = [:]

    convenience init(client: GreenfieldClient) {
        self.init(repository: GreenfieldDiscoverRepository(client: client), client: client)
    }

    init(repository: any DiscoverRepository, client: GreenfieldClient? = nil) {
        self.repository = repository
        self.client = client
        // P10 — seed from the offline fallback cache only; the server load
        // (`loadAlgorithmPreferencesIfNeeded`, from the "Your Algorithm" sheet)
        // replaces these with the server's preferences when it succeeds.
        self.topicPreferences = TopicPreferences.decode(
            UserDefaults.standard.string(forKey: TopicPreferences.storageKey) ?? ""
        )
    }

    func markVisited(_ scope: DiscoverRoute) {
        visitedScopes.insert(scope)
    }

    func loadIfNeeded(_ scope: DiscoverRoute) async {
        // By state, not by emptiness: every honestly empty scope used to
        // refetch on every visit — and flash its skeleton, because a
        // refresh with no items is `.loading`. People also re-fetched the
        // whole dashboard the trending load had just filled it from.
        let state: DiscoverLoadState = switch scope {
        case .trending: trending.loadState
        case .explore: explore.loadState
        case .people: people.loadState
        case .topics: topics.loadState
        case .posts: posts.loadState
        case .modules: modules.loadState
        }
        guard state.needsInitialLoad else { return }
        await refresh(scope)
    }

    func refresh(_ scope: DiscoverRoute) async {
        scopeGenerations[scope, default: 0] += 1
        switch scope {
        case .trending: await refreshTrending()
        case .explore: await refreshExplore()
        case .people: await refreshPeople()
        case .topics: await refreshTopics()
        case .posts: await refreshPosts()
        case .modules: await refreshModules()
        }
    }

    func loadMore(_ scope: DiscoverRoute) async {
        switch scope {
        case .explore:
            guard let cursor = explore.nextCursor, explore.loadState == .loaded else { return }
            explore.loadState = .loadingMore
            let generation = scopeGenerations[.explore, default: 0]
            do {
                let page = try await repository.explore(cursor: cursor)
                guard generation == scopeGenerations[.explore, default: 0] else { return }
                let existing = Set(explore.items.map(\.id))
                // P10 — server order verbatim: the server already enforces the
                // viewer's "Your Algorithm" controls in Explore ranking.
                explore.items.append(contentsOf: page.items.filter { !existing.contains($0.id) })
                explore.nextCursor = page.nextCursor
                explore.loadState = .loaded
            } catch {
                guard generation == scopeGenerations[.explore, default: 0] else { return }
                explore.loadState = .loaded
                actionError = (error as? APIError)?.userFacingMessage ?? "Could not load more."
            }
        case .posts:
            guard let cursor = posts.nextCursor, posts.loadState == .loaded else { return }
            posts.loadState = .loadingMore
            let generation = scopeGenerations[.posts, default: 0]
            do {
                let page = try await repository.posts(cursor: cursor)
                guard generation == scopeGenerations[.posts, default: 0] else { return }
                let existing = Set(posts.items.map(\.id))
                posts.items.append(contentsOf: page.items.filter { !existing.contains($0.id) })
                posts.nextCursor = page.nextCursor
                posts.loadState = .loaded
            } catch {
                guard generation == scopeGenerations[.posts, default: 0] else { return }
                posts.loadState = .loaded
                actionError = (error as? APIError)?.userFacingMessage ?? "Could not load more posts."
            }
        case .modules:
            guard let cursor = modules.nextCursor, modules.loadState == .loaded else { return }
            modules.loadState = .loadingMore
            let generation = scopeGenerations[.modules, default: 0]
            do {
                let page = try await repository.modules(cursor: cursor)
                guard generation == scopeGenerations[.modules, default: 0] else { return }
                let existing = Set(modules.items.map(\.id))
                modules.items.append(contentsOf: page.items.filter { !$0.isDiscoverPlaceholder && !existing.contains($0.id) })
                modules.nextCursor = page.nextCursor
                modules.loadState = .loaded
            } catch {
                guard generation == scopeGenerations[.modules, default: 0] else { return }
                modules.loadState = .loaded
                actionError = (error as? APIError)?.userFacingMessage ?? "Could not load more modules."
            }
        default:
            break
        }
    }

    // MARK: - P10 — hashtag timelines

    func hashtagTimeline(for tag: String) -> HashtagTimelineState {
        hashtagTimelines[HashtagTag.normalized(tag)]
            ?? HashtagTimelineState(tag: HashtagTag.normalized(tag))
    }

    func loadHashtagIfNeeded(_ tag: String) async {
        let normalized = HashtagTag.normalized(tag)
        guard (hashtagTimelines[normalized]?.loadState ?? .idle).needsInitialLoad else { return }
        await refreshHashtag(normalized)
    }

    func refreshHashtag(_ tag: String) async {
        let normalized = HashtagTag.normalized(tag)
        let generation = hashtagGenerations[normalized, default: 0] + 1
        hashtagGenerations[normalized] = generation
        var state = hashtagTimelines[normalized] ?? HashtagTimelineState(tag: normalized)
        let hasContent = !state.items.isEmpty
        state.loadState = hasContent ? .refreshing : .loading
        state.lastError = nil
        hashtagTimelines[normalized] = state
        do {
            let page = try await repository.hashtagPosts(tag: normalized, cursor: nil)
            guard hashtagGenerations[normalized] == generation else { return }
            state.items = page.posts.items
            state.nextCursor = page.posts.nextCursor
            state.postCount = page.postCount
            // P10 — follow state comes from the server timeline (`hashtag.followed`),
            // never inferred locally. The search fallback carries no hashtag object,
            // so a previous follow state survives a fallback refresh.
            if let hashtag = page.hashtag {
                state.followed = hashtag.followed
                state.followerCount = hashtag.followerCount
            }
            state.loadState = .loaded
            state.lastRefresh = Date()
            hashtagTimelines[normalized] = state
            actionError = nil
        } catch let api as APIError {
            guard hashtagGenerations[normalized] == generation else { return }
            state.loadState = hasContent ? .loaded : .failed(api.userFacingMessage)
            state.lastError = api.userFacingMessage
            hashtagTimelines[normalized] = state
            if !hasContent { actionError = api.userFacingMessage }
        } catch {
            guard hashtagGenerations[normalized] == generation else { return }
            state.loadState = hasContent ? .loaded : .failed("Unable to load this hashtag.")
            state.lastError = "Unable to load this hashtag."
            hashtagTimelines[normalized] = state
        }
    }

    func loadMoreHashtag(_ tag: String) async {
        let normalized = HashtagTag.normalized(tag)
        guard var state = hashtagTimelines[normalized],
              let cursor = state.nextCursor, state.loadState == .loaded else { return }
        let generation = hashtagGenerations[normalized, default: 0]
        state.loadState = .loadingMore
        hashtagTimelines[normalized] = state
        do {
            let page = try await repository.hashtagPosts(tag: normalized, cursor: cursor)
            guard hashtagGenerations[normalized, default: 0] == generation else { return }
            let existing = Set(state.items.map(\.id))
            state.items.append(contentsOf: page.posts.items.filter { !existing.contains($0.id) })
            state.nextCursor = page.posts.nextCursor
            state.postCount = page.postCount ?? state.postCount
            if let hashtag = page.hashtag {
                state.followed = hashtag.followed
                state.followerCount = hashtag.followerCount
            }
            state.loadState = .loaded
            hashtagTimelines[normalized] = state
        } catch {
            guard hashtagGenerations[normalized, default: 0] == generation else { return }
            state.loadState = .loaded
            hashtagTimelines[normalized] = state
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not load more posts."
        }
    }

    // MARK: - P10 — curated topic feeds

    func topicFeed(for slug: String) -> TopicFeedState {
        topicFeeds[slug] ?? TopicFeedState(slug: slug)
    }

    func loadTopicFeedIfNeeded(_ slug: String) async {
        guard (topicFeeds[slug]?.loadState ?? .idle).needsInitialLoad else { return }
        await refreshTopicFeed(slug)
    }

    func refreshTopicFeed(_ slug: String) async {
        var state = topicFeeds[slug] ?? TopicFeedState(slug: slug)
        let hasContent = !state.items.isEmpty
        state.loadState = hasContent ? .refreshing : .loading
        state.lastError = nil
        topicFeeds[slug] = state
        do {
            async let topic = repository.topicFeed(slug: slug)
            async let page = repository.topicFeedItems(slug: slug, cursor: nil)
            state.topic = try await topic
            let items = try await page
            state.items = items.items
            state.nextCursor = items.nextCursor
            state.loadState = .loaded
            state.lastRefresh = Date()
            topicFeeds[slug] = state
            actionError = nil
        } catch let api as APIError {
            state.loadState = hasContent ? .loaded : .failed(api.userFacingMessage)
            state.lastError = api.userFacingMessage
            topicFeeds[slug] = state
            if !hasContent { actionError = api.userFacingMessage }
        } catch {
            state.loadState = hasContent ? .loaded : .failed("Unable to load this topic.")
            state.lastError = "Unable to load this topic."
            topicFeeds[slug] = state
        }
    }

    func loadMoreTopicFeed(_ slug: String) async {
        guard var state = topicFeeds[slug],
              let cursor = state.nextCursor, state.loadState == .loaded else { return }
        state.loadState = .loadingMore
        topicFeeds[slug] = state
        do {
            let page = try await repository.topicFeedItems(slug: slug, cursor: cursor)
            let existing = Set(state.items.map(\.id))
            state.items.append(contentsOf: page.items.filter { !existing.contains($0.id) })
            state.nextCursor = page.nextCursor
            state.loadState = .loaded
            topicFeeds[slug] = state
        } catch {
            state.loadState = .loaded
            topicFeeds[slug] = state
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not load more posts."
        }
    }

    // MARK: - P10 — hashtag follow

    /// Follow state for a tag, from the server timeline or the followed list —
    /// never inferred locally.
    func isFollowingHashtag(_ tag: String) -> Bool {
        let normalized = HashtagTag.normalized(tag)
        if let followed = hashtagTimelines[normalized]?.followed { return followed }
        return followedHashtags.contains { $0.tag == normalized }
    }

    func loadFollowedHashtagsIfNeeded() async {
        guard !followedHashtagsLoaded else { return }
        await refreshFollowedHashtags()
    }

    func refreshFollowedHashtags() async {
        do {
            followedHashtags = try await repository.followedHashtags()
            followedHashtagsLoaded = true
        } catch {
            followedHashtagsLoaded = false
        }
    }

    /// Optimistic follow/unfollow with rollback on failure; the follow state
    /// and follower count come from the follow call's response.
    func setHashtagFollow(_ follow: Bool, for tag: String) async {
        let normalized = HashtagTag.normalized(tag)
        guard var state = hashtagTimelines[normalized] else { return }
        let previousFollowed = state.followed
        let previousCount = state.followerCount
        state.followed = follow
        if let count = state.followerCount {
            state.followerCount = max(0, count + (follow ? 1 : -1))
        }
        hashtagTimelines[normalized] = state
        HapticEngine.shared.play(.selection)
        do {
            let result = follow
                ? try await repository.followHashtag(tag: normalized)
                : try await repository.unfollowHashtag(tag: normalized)
            state.followed = result.followed
            state.followerCount = result.followerCount
            hashtagTimelines[normalized] = state
            if follow {
                if !followedHashtags.contains(where: { $0.tag == normalized }) {
                    followedHashtags.append(FollowedHashtag(tag: normalized, followerCount: result.followerCount, followedAt: nil))
                }
            } else {
                followedHashtags.removeAll { $0.tag == normalized }
            }
        } catch {
            state.followed = previousFollowed
            state.followerCount = previousCount
            hashtagTimelines[normalized] = state
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not update follow."
            HapticEngine.shared.play(.failure)
        }
    }

    // MARK: - P10 — "Your Algorithm" topic controls

    func topicPreference(for key: String) -> TopicPreference? {
        TopicPreferences.preference(for: key, in: topicPreferences)
    }

    /// Loads the server preferences once per store lifetime. On success the
    /// server wins and the local cache is refreshed; on failure the cached
    /// preferences stay on screen, marked stale.
    func loadAlgorithmPreferencesIfNeeded() async {
        guard !algorithmPreferencesLoaded else { return }
        await refreshAlgorithmPreferences()
    }

    func refreshAlgorithmPreferences() async {
        do {
            topicPreferences = try await repository.algorithmPreferences()
            topicPreferencesStale = false
            algorithmPreferencesLoaded = true
            persistTopicPreferences()
        } catch {
            // Offline or signed out: keep the cached preferences, marked stale.
            // The loaded flag stays false so a later visit retries the server.
            topicPreferencesStale = true
        }
    }

    /// Applies the preference locally at once (optimistic, so the effect is
    /// visible immediately) and sends it to the server. Hidden topics leave the
    /// loaded Explore list now and stay hidden until the viewer changes them —
    /// the server enforces the preference in Explore ranking, so a refresh alone
    /// never brings them back. If the server call fails, the local change stays
    /// as the offline cache, marked stale; the next successful load lets the
    /// server win.
    func setTopicPreference(_ preference: TopicPreference?, for key: String) async {
        let normalized = HashtagTag.normalized(key)
        guard !normalized.isEmpty else { return }
        topicPreferences = TopicPreferences.setting(preference, for: normalized, in: topicPreferences)
        persistTopicPreferences()
        explore.items = ExploreRanking.applyingPreferences(explore.items, preferences: topicPreferences)
        HapticEngine.shared.play(.selection)
        do {
            if let preference {
                try await repository.setAlgorithmPreference(preference, for: normalized)
            } else {
                try await repository.clearAlgorithmPreference(for: normalized)
            }
            topicPreferencesStale = false
        } catch {
            topicPreferencesStale = true
        }
    }

    /// Clears every preference: one server DELETE per topic, best-effort.
    func resetTopicPreferences() async {
        let keys = Array(topicPreferences.keys)
        topicPreferences = [:]
        persistTopicPreferences()
        HapticEngine.shared.play(.selection)
        // Independent deletes go out together; twenty tuned topics used
        // to be twenty round trips in series behind one tap.
        let repository = repository
        let failures = await withTaskGroup(of: Bool.self) { group in
            for key in keys {
                group.addTask {
                    do {
                        try await repository.clearAlgorithmPreference(for: key)
                        return false
                    } catch {
                        return true
                    }
                }
            }
            var count = 0
            for await failed in group where failed { count += 1 }
            return count
        }
        topicPreferencesStale = failures > 0
    }

    /// Topics after "Your Algorithm": the Topics tab lists curated server feeds,
    /// which algorithm controls never hide (the server applies controls to
    /// Explore ranking only) — so every feed shows.
    func visibleTopics() -> [DiscoverTopic] {
        topics.items
    }

    /// Trending hashtags for the "Your Algorithm" sheet (dashboard trending
    /// topics — the sheet tunes hashtags, not curated feeds).
    func topicsForAlgorithm() -> [DiscoverTopic] { algorithmTopics }

    private var algorithmPreferencesLoaded = false

    private func persistTopicPreferences() {
        UserDefaults.standard.set(TopicPreferences.encode(topicPreferences), forKey: TopicPreferences.storageKey)
    }

    func setPeopleFilter(_ filter: PeopleFilters) {
        people.filter = filter
    }

    func setPostFilter(_ filter: PostFilters) {
        posts.filter = filter
    }

    func setModuleFilter(_ filter: ModuleFilters) {
        modules.filter = filter
    }

    func visiblePeople() -> [DiscoverPerson] {
        var items = people.items
        if people.filter.followingOnly { items = items.filter(\.isFollowing) }
        if people.filter.newestFirst {
            items.sort { ($0.joinedAt ?? .distantPast) > ($1.joinedAt ?? .distantPast) }
        }
        return items
    }

    func visiblePosts() -> [DiscoverPost] {
        posts.items.filter { post in
            switch posts.filter.kind {
            case .all: true
            case .text: post.kind == .text
            case .media: post.kind == .media || post.kind == .image || post.kind == .video
            case .links: post.kind == .link
            }
        }
    }

    func visibleModules(installedIDs: Set<String>) -> [CatalogueProduct] {
        modules.items.filter { product in
            if product.isDiscoverPlaceholder { return false }
            if modules.filter.installedOnly && !installedIDs.contains(product.id) { return false }
            if modules.filter.compatibleOnly && !product.installable { return false }
            if modules.filter.firstPartyOnly && !Self.isFirstParty(product) { return false }
            return true
        }
    }

    func follow(_ person: DiscoverPerson, signedIn: Bool) async -> Bool {
        guard signedIn else { return false }
        if let client, await client.primaryOnlyEngagementIsPaused(.follow) { return false }
        applyFollow(id: person.id, handle: person.handle, following: true)
        followBusyID = person.id
        defer { followBusyID = nil }
        do {
            try await repository.follow(person: person)
            HapticEngine.shared.play(.success)
            return true
        } catch {
            applyFollow(id: person.id, handle: person.handle, following: false)
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not follow."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    func unfollow(_ person: DiscoverPerson) async {
        if let client, await client.primaryOnlyEngagementIsPaused(.follow) { return }
        applyFollow(id: person.id, handle: person.handle, following: false)
        followBusyID = person.id
        defer { followBusyID = nil }
        do {
            try await repository.unfollow(person: person)
            HapticEngine.shared.play(.confirmation)
        } catch {
            applyFollow(id: person.id, handle: person.handle, following: true)
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not unfollow."
            HapticEngine.shared.play(.failure)
        }
    }

    func performSearch(query: String, section: SearchSection?, filters: AdvancedSearchFilters = AdvancedSearchFilters()) async {
        searchGeneration += 1
        let generation = searchGeneration
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // A different request owns nothing yet (audit 4): the previous
        // query/scope rows and cursor go before the load starts, so they
        // cannot show as this request's rows, page this request, or turn a
        // failure into "loaded" over somebody else's results. Re-running
        // the same request keeps its rows while it refreshes.
        if !search.matches(query: trimmed, section: section, filters: filters) {
            search.results = []
            search.nextCursor = nil
            search.lastError = nil
            search.recovery = nil
        }
        search.query = trimmed
        search.section = section
        search.filters = filters
        if section == .topics {
            search.loadState = search.results.isEmpty ? .loading : .refreshing
            await searchTopics(query: trimmed, generation: generation)
            return
        }
        guard !trimmed.isEmpty else {
            search.results = []
            search.nextCursor = nil
            search.loadState = .idle
            search.lastError = nil
            return
        }
        let hasContent = !search.results.isEmpty
        search.loadState = hasContent ? .refreshing : .loading
        search.lastError = nil
        // Instruments: "Search" interval (query typed → results in the store).
        ModulaSignpost.begin("Search", "search")
        defer { ModulaSignpost.end("Search", "search") }
        do {
            let page = try await repository.search(query: trimmed, entityType: Self.entityType(section), cursor: nil, filters: filters)
            // A newer search has started since this one was issued — drop the stale reply
            // instead of letting it overwrite the fresher results.
            guard generation == searchGeneration else { return }
            search.results = page.results
            search.nextCursor = page.nextCursor
            search.recovery = page.recovery
            search.loadState = .loaded
        } catch let api as APIError {
            guard generation == searchGeneration else { return }
            if hasContent {
                search.loadState = .loaded
                search.lastError = api.userFacingMessage
                actionError = api.userFacingMessage
            } else {
                search.loadState = .failed(api.userFacingMessage)
                search.lastError = api.userFacingMessage
            }
        } catch {
            guard generation == searchGeneration else { return }
            let message = "Unable to search."
            search.loadState = hasContent ? .loaded : .failed(message)
            if !hasContent { search.lastError = message }
        }
    }

    func loadMoreSearch(section: SearchSection?) async {
        // The cursor belongs to one request (audit 4): refuse a page for a
        // scope the state is not showing, capture the query and generation
        // before the await, and publish neither rows, cursor, state nor
        // error if a newer search or an account change took ownership
        // while the page was in flight. A stale completion must not even
        // reset loadState; that now belongs to the newer request.
        guard let cursor = search.nextCursor, search.loadState == .loaded,
              !search.query.isEmpty, search.section == section else { return }
        let generation = searchGeneration
        let query = search.query
        let filters = search.filters
        search.loadState = .loadingMore
        do {
            let page = try await repository.search(query: query, entityType: Self.entityType(section), cursor: cursor, filters: filters)
            guard generation == searchGeneration else { return }
            let existing = Set(search.results.map(\.id))
            search.results.append(contentsOf: page.results.filter { !existing.contains($0.id) })
            search.nextCursor = page.nextCursor
            search.loadState = .loaded
        } catch {
            guard generation == searchGeneration else { return }
            search.loadState = .loaded
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not load more results."
        }
    }

    /// Sign-out / account switch: drop the previous account's in-memory data so the next
    /// account never sees it while its own first page loads (stores outlive the session).
    func resetForAccountChange() {
        trending = DiscoverTrendingState()
        people = DiscoverPeopleState()
        topics = DiscoverTopicsState()
        posts = DiscoverPostsState()
        modules = DiscoverModulesState()
        search = DiscoverSearchState()
        hashtagTimelines = [:]
        topicFeeds = [:]
        explore = ExploreState()
        followedHashtags = []
        followedHashtagsLoaded = false
        // P10 — algorithm preferences belong to the account (server source of
        // truth), so they are cleared with it, including the offline cache —
        // the next account must never be served the previous account's prefs.
        topicPreferences = [:]
        topicPreferencesStale = false
        algorithmPreferencesLoaded = false
        algorithmTopics = []
        visitedScopes = [.trending]
        followBusyID = nil
        actionError = nil
        // Increment, never zero (audit 4): zeroing let the next account's
        // first search reuse a generation an in-flight request from the
        // previous account still held, so its late reply passed the guard.
        searchGeneration += 1
        // The same rule for scope pages: a loadMore page in flight for
        // the previous account must not pass its guard after the reset
        // and append that account's items, cursor and loaded state into
        // the next account's empty store. Increment every scope, never
        // zero or clear, matching searchGeneration.
        for scope in DiscoverRoute.allCases {
            scopeGenerations[scope, default: 0] += 1
        }
        // Find 891, the same rule for hashtag timelines: a refresh or
        // page in flight for the previous identity must not pass its
        // guard after the reset. Every tag that ever loaded is known
        // here; increment each, never clear.
        for tag in Array(hashtagGenerations.keys) {
            hashtagGenerations[tag, default: 0] += 1
        }
        UserDefaults.standard.removeObject(forKey: TopicPreferences.storageKey)
        // Drop the repository's cached pages (dashboard, search) so the next account is
        // never served the previous account's data. Unstructured Task matches the
        // AppEnvironment pattern for async work from this sync reset path; it runs
        // before any post-sign-in Discover load can start.
        Task { await repository.clearCaches() }
    }

    func clearActionError() { actionError = nil }

    static func isFirstParty(_ product: CatalogueProduct) -> Bool {
        product.publisherId.lowercased().contains("modula")
            || product.publisherName.lowercased().contains("modula")
            || product.moduleId.hasPrefix("digital.modula.")
    }

    // MARK: - Private

    private func refreshTrending() async {
        let hasContent = trending.dashboard != nil
        trending.loadState = hasContent ? .refreshing : .loading
        trending.lastError = nil
        do {
            let dash = try await repository.dashboard()
            trending.dashboard = dash
            trending.loadState = .loaded
            trending.lastRefresh = Date()
            people.items = dash.people.sorted { $0.usefulness > $1.usefulness }
            people.loadState = .loaded
            people.lastRefresh = Date()
            // P10 — the dashboard's trending topics feed the "Your Algorithm" sheet
            // (hashtags to tune). The Topics tab no longer reads them: it lists the
            // server's curated topic feeds (`GET /v1/topics`, see refreshTopics).
            algorithmTopics = dash.topics
            if posts.items.isEmpty {
                await hydratePreviewPosts()
            } else {
                trending.previewPosts = Array(posts.items.prefix(2))
            }
            actionError = nil
        } catch let api as APIError {
            failTrending(api.userFacingMessage, keep: hasContent)
        } catch {
            failTrending("Unable to load Discover.", keep: hasContent)
        }
    }

    private func hydratePreviewPosts() async {
        do {
            let page = try await repository.posts(cursor: nil)
            posts.items = page.items
            posts.nextCursor = page.nextCursor
            posts.loadState = .loaded
            posts.lastRefresh = Date()
            trending.previewPosts = Array(page.items.prefix(2))
        } catch {
            trending.previewPosts = []
        }
    }

    private func refreshExplore() async {
        let hasContent = !explore.items.isEmpty
        explore.loadState = hasContent ? .refreshing : .loading
        explore.lastError = nil
        do {
            let page = try await repository.explore(cursor: nil)
            // P10 — server order verbatim: the server already enforces the viewer's
            // "Your Algorithm" controls in Explore ranking.
            explore.items = page.items
            explore.nextCursor = page.nextCursor
            explore.loadState = .loaded
            explore.lastRefresh = Date()
            actionError = nil
        } catch let api as APIError {
            failExplore(api.userFacingMessage, keep: hasContent)
        } catch {
            failExplore("Unable to load Explore.", keep: hasContent)
        }
    }

    private func refreshPeople() async {
        let hasContent = !people.items.isEmpty
        people.loadState = hasContent ? .refreshing : .loading
        people.lastError = nil
        do {
            // Refresh stays fresh: re-fetch the dashboard once, then serve People from
            // that fresh cache (repository.people() reads dashboardCache instead of
            // re-fetching /v1/discover). One network fetch either way.
            _ = try await repository.dashboard()
            let page = try await repository.people(cursor: nil)
            people.items = page.items
            people.nextCursor = page.nextCursor
            people.loadState = .loaded
            people.lastRefresh = Date()
            actionError = nil
        } catch let api as APIError {
            failPeople(api.userFacingMessage, keep: hasContent)
        } catch {
            failPeople("Unable to load people.", keep: hasContent)
        }
    }

    private func refreshTopics() async {
        let hasContent = !topics.items.isEmpty
        topics.loadState = hasContent ? .refreshing : .loading
        topics.lastError = nil
        do {
            // P10 — the Topics tab lists the server's curated topic feeds
            // (`GET /v1/topics`); no dashboard fetch — the repository falls back
            // to trending topics itself while the route is not registered.
            let page = try await repository.topics(cursor: nil)
            topics.items = page.items
            topics.nextCursor = page.nextCursor
            topics.loadState = .loaded
            topics.lastRefresh = Date()
            actionError = nil
        } catch let api as APIError {
            failTopics(api.userFacingMessage, keep: hasContent)
        } catch {
            failTopics("Unable to load topics.", keep: hasContent)
        }
    }

    private func refreshPosts() async {
        let hasContent = !posts.items.isEmpty
        posts.loadState = hasContent ? .refreshing : .loading
        posts.lastError = nil
        do {
            let page = try await repository.posts(cursor: nil)
            posts.items = page.items
            posts.nextCursor = page.nextCursor
            posts.loadState = .loaded
            posts.lastRefresh = Date()
            trending.previewPosts = Array(page.items.prefix(2))
            actionError = nil
        } catch let api as APIError {
            failPosts(api.userFacingMessage, keep: hasContent)
        } catch {
            failPosts("Unable to load posts.", keep: hasContent)
        }
    }

    private func refreshModules() async {
        let hasContent = !modules.items.isEmpty
        modules.loadState = hasContent ? .refreshing : .loading
        modules.lastError = nil
        do {
            // Speed audit #4: fetch the modules page and the dashboard (needed only for
            // featured modules) concurrently instead of one after the other.
            async let modulesPage = repository.modules(cursor: nil)
            async let dashboard = repository.dashboard()
            let page = try await modulesPage
            let featured = (try? await dashboard)?.featuredModules ?? []
            let liveItems = page.items.filter { !$0.isDiscoverPlaceholder }
            modules.items = liveItems
            modules.nextCursor = page.nextCursor
            modules.featured = featured
                .compactMap { GreenfieldDiscoverRepository.resolve($0, in: liveItems) }
                .filter { !$0.isDiscoverPlaceholder }
            modules.loadState = .loaded
            modules.lastRefresh = Date()
            actionError = nil
        } catch let api as APIError {
            failModules(api.userFacingMessage, keep: hasContent)
        } catch {
            failModules("Unable to load modules.", keep: hasContent)
        }
    }

    private func applyFollow(id: String, handle: String, following: Bool) {
        func update(_ person: DiscoverPerson) -> DiscoverPerson {
            guard person.id == id || person.handle == handle else { return person }
            return DiscoverPerson(
                id: person.id, handle: person.handle, displayName: person.displayName, kind: person.kind,
                bio: person.bio, avatarURL: person.avatarURL, followerCount: person.followerCount,
                followingCount: person.followingCount, postCount: person.postCount,
                isFollowing: following, followsViewer: person.followsViewer, isVerified: person.isVerified,
                verification: person.verification,
                joinedAt: person.joinedAt
            )
        }
        people.items = people.items.map(update)
        if var dash = trending.dashboard {
            dash.people = dash.people.map(update)
            trending.dashboard = dash
        }
    }

    private func failTrending(_ message: String, keep: Bool) {
        if keep {
            trending.loadState = .loaded
            trending.lastError = message
            actionError = message
        } else {
            trending.loadState = .failed(message)
            trending.lastError = message
        }
    }

    private func failExplore(_ message: String, keep: Bool) {
        if keep { explore.loadState = .loaded; explore.lastError = message; actionError = message }
        else { explore.loadState = .failed(message); explore.lastError = message }
    }

    private func failPeople(_ message: String, keep: Bool) {
        if keep { people.loadState = .loaded; people.lastError = message; actionError = message }
        else { people.loadState = .failed(message); people.lastError = message }
    }

    private func failTopics(_ message: String, keep: Bool) {
        if keep { topics.loadState = .loaded; topics.lastError = message; actionError = message }
        else { topics.loadState = .failed(message); topics.lastError = message }
    }

    private func failPosts(_ message: String, keep: Bool) {
        if keep { posts.loadState = .loaded; posts.lastError = message; actionError = message }
        else { posts.loadState = .failed(message); posts.lastError = message }
    }

    private func failModules(_ message: String, keep: Bool) {
        if keep { modules.loadState = .loaded; modules.lastError = message; actionError = message }
        else { modules.loadState = .failed(message); modules.lastError = message }
    }

    private static func entityType(_ section: SearchSection?) -> String? {
        switch section {
        case .people: "profile"
        case .posts: "post"
        case .modules: "module"
        case .topics: nil
        case nil: nil
        }
    }

    private func searchTopics(query: String, generation: Int) async {
        await loadIfNeeded(.topics)
        guard generation == searchGeneration else { return }
        let matches: [DiscoverTopic]
        if query.isEmpty {
            matches = topics.items
        } else {
            matches = topics.items.filter {
                $0.label.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)
            }
        }
        search.results = matches.map(SearchHit.from(topic:))
        search.nextCursor = nil
        search.loadState = .loaded
        search.lastError = nil
    }
}

