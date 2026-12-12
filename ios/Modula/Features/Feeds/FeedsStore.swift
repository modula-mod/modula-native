import Foundation
import Observation

enum FeedsLoadState: Equatable {
    case idle
    case loading
    case loaded
    case refreshing
    case loadingMore
    case failed(String)

    /// Only a feed that has never loaded loads itself on entry: a loaded
    /// feed may honestly be empty, and a failed one offers Try Again.
    var needsInitialLoad: Bool { self == .idle }
}

struct FeedDetailState: Equatable {
    var items: [FeedItem] = []
    var nextCursor: String?
    var loadState: FeedsLoadState = .idle
    var lastError: String?
}

// My Feeds plus one timeline per feed id. Pin and like are optimistic:
// the row flips immediately and reverts if the server call fails, so a
// slow network never leaves the toggle looking dead.
@MainActor @Observable
final class FeedsStore {
    private let repository: any FeedsRepository
    private(set) var myFeeds: [ModulaFeed] = []
    private(set) var myFeedsState: FeedsLoadState = .idle
    private(set) var myFeedsError: String?
    private(set) var details: [String: FeedDetailState] = [:]
    /// Bumped by every feed refresh. A page that was requested under an
    /// older generation is dropped on write-back — the refresh that started
    /// meanwhile owns the timeline now (same pattern as HomeStore).
    private var generations: [String: Int] = [:]
    private(set) var actionError: String?
    /// Feed ids the user has explicitly unpinned. The server seeds no pins,
    /// so the launch segments (three Home modes + Video) are client
    /// defaults: they stay segments until the user unpins them. A re-pin
    /// removes the id again. Persisted on device, per account (cleared on
    /// sign-out / account switch with the rest of the store).
    private(set) var userUnpinnedFeedIDs: Set<String> = {
        Set(UserDefaults.standard.stringArray(forKey: "modula.native.feeds.userUnpinned.v1") ?? [])
    }()
    var pinBusyID: String?
    var likeBusyID: String?
    /// Featured (server phase 2) and Discover (server phase 4) do not
    /// exist on the server yet. A 404 marks the section unavailable and
    /// the screen hides it — no error banner, no fake content. Any other
    /// failure keeps the section visible with a retryable error.
    private(set) var featuredFeeds: [ModulaFeed] = []
    private(set) var featuredState: FeedsLoadState = .idle
    private(set) var featuredUnavailable = false
    private(set) var discoverFeeds: [ModulaFeed] = []
    private(set) var discoverState: FeedsLoadState = .idle
    private(set) var discoverUnavailable = false
    var createBusy = false
    var deleteBusyID: String?
    var followBusyID: String?

    init(repository: any FeedsRepository) {
        self.repository = repository
    }

    convenience init(client: GreenfieldClient) {
        self.init(repository: GreenfieldFeedsRepository(client: client))
    }

    func feed(id: String) -> ModulaFeed? {
        myFeeds.first { $0.id == id }
    }

    func detailState(for feedID: String) -> FeedDetailState {
        details[feedID] ?? FeedDetailState()
    }

    func loadMyFeedsIfNeeded() async {
        // The list has no Try Again of its own on Home, so a failed list
        // retries on the next entry; a loaded one, empty or not, does not.
        switch myFeedsState {
        case .idle, .failed: await refreshMyFeeds()
        case .loading, .loaded, .refreshing, .loadingMore: return
        }
    }

    func refreshMyFeeds() async {
        myFeedsState = myFeeds.isEmpty ? .loading : .refreshing
        myFeedsError = nil
        do {
            myFeeds = try await repository.myFeeds()
            myFeedsState = .loaded
        } catch {
            let message = (error as? APIError)?.userFacingMessage ?? "Could not load feeds."
            // A failed refresh over a list already on screen keeps that
            // list loaded; marking it failed made every empty-state and
            // membership check read a working switcher as broken.
            myFeedsState = myFeeds.isEmpty ? .failed(message) : .loaded
            myFeedsError = message
        }
    }

    func loadFeedIfNeeded(_ feedID: String) async {
        guard detailState(for: feedID).loadState.needsInitialLoad else { return }
        await refreshFeed(feedID)
    }

    func refreshFeed(_ feedID: String) async {
        generations[feedID, default: 0] += 1
        let generation = generations[feedID, default: 0]
        var state = detailState(for: feedID)
        state.loadState = state.items.isEmpty ? .loading : .refreshing
        state.lastError = nil
        details[feedID] = state
        do {
            let page = try await repository.items(feedID: feedID, cursor: nil)
            guard generation == generations[feedID, default: 0] else { return }
            state = detailState(for: feedID)
            state.items = page.items
            state.nextCursor = page.nextCursor
            state.loadState = .loaded
        } catch {
            guard generation == generations[feedID, default: 0] else { return }
            state = detailState(for: feedID)
            let message = (error as? APIError)?.userFacingMessage ?? "Could not load this feed."
            // Content on screen stays loaded: `.failed` here also stopped
            // `loadMoreFeed` (which requires `.loaded`) for good, so one
            // dropped refresh ended paging in a feed full of posts.
            state.loadState = state.items.isEmpty ? .failed(message) : .loaded
            state.lastError = message
            if !state.items.isEmpty { actionError = message }
        }
        details[feedID] = state
    }

    func loadMoreFeed(_ feedID: String) async {
        var state = detailState(for: feedID)
        guard let cursor = state.nextCursor, state.loadState == .loaded else { return }
        state.loadState = .loadingMore
        details[feedID] = state
        let generation = generations[feedID, default: 0]
        do {
            let page = try await repository.items(feedID: feedID, cursor: cursor)
            // A refresh started meanwhile owns the timeline now; drop this stale page.
            guard generation == generations[feedID, default: 0] else { return }
            state = detailState(for: feedID)
            let existing = Set(state.items.map(\.stableID))
            state.items.append(contentsOf: page.items.filter { !existing.contains($0.stableID) })
            state.nextCursor = page.nextCursor
            state.loadState = .loaded
        } catch {
            guard generation == generations[feedID, default: 0] else { return }
            state = detailState(for: feedID)
            state.loadState = .loaded
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not load more."
        }
        details[feedID] = state
    }

    func togglePin(_ feed: ModulaFeed) async {
        guard pinBusyID == nil else { return }
        pinBusyID = feed.id
        defer { pinBusyID = nil }
        let wasPinned = feed.pinned
        applyPin(feed.id, pinned: !wasPinned)
        do {
            if wasPinned {
                _ = try await repository.unpin(feedID: feed.id)
                userUnpinnedFeedIDs.insert(feed.id)
            } else {
                _ = try await repository.pin(feedID: feed.id)
                userUnpinnedFeedIDs.remove(feed.id)
            }
            persistUnpinnedFeedIDs()
            // Pin order is the My Feeds order (design section 2.3): a newly
            // pinned feed joins the pinned block; an unpinned one drops back
            // to canonical order. Re-sort to match the server list.
            sortMyFeedsByPinOrder()
        } catch {
            applyPin(feed.id, pinned: wasPinned)
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not change the pin."
        }
    }

    /// Whether this feed is in the Home segments — the launch default or a
    /// pin — by the same derivation as the switcher, without the For You
    /// fallback. The pin controls reflect this, not the server pin.
    func isSegmentMember(_ feed: ModulaFeed) -> Bool {
        HomeFeedSegment.isMember(feed, in: myFeeds, userUnpinned: userUnpinnedFeedIDs)
    }

    /// Toggle whether a feed is in the Home segments, in one tap. The
    /// server seeds no pins, so a launch feed is a segment while unpinned
    /// server-side: unpinning it only records the id locally (no server
    /// call — there is nothing to unpin), and pinning a feed the server
    /// does not know as pinned also pins it server-side. The local record
    /// flips immediately so the bar follows the tap; a failed server call
    /// reverts both the pin flip and the record.
    func toggleSegmentMembership(_ feed: ModulaFeed) async {
        guard pinBusyID == nil else { return }
        pinBusyID = feed.id
        defer { pinBusyID = nil }
        let wasMember = isSegmentMember(feed)
        let wasUnpinned = userUnpinnedFeedIDs.contains(feed.id)
        let wasPinned = feed.pinned
        if wasMember {
            userUnpinnedFeedIDs.insert(feed.id)
            persistUnpinnedFeedIDs()
            guard wasPinned else { return }
            applyPin(feed.id, pinned: false)
            do {
                _ = try await repository.unpin(feedID: feed.id)
                sortMyFeedsByPinOrder()
            } catch {
                applyPin(feed.id, pinned: true)
                restoreUnpinned(wasUnpinned, for: feed.id)
                actionError = (error as? APIError)?.userFacingMessage ?? "Could not change the pin."
            }
        } else {
            userUnpinnedFeedIDs.remove(feed.id)
            persistUnpinnedFeedIDs()
            guard !wasPinned else { return }
            applyPin(feed.id, pinned: true)
            do {
                _ = try await repository.pin(feedID: feed.id)
                sortMyFeedsByPinOrder()
            } catch {
                applyPin(feed.id, pinned: false)
                restoreUnpinned(wasUnpinned, for: feed.id)
                actionError = (error as? APIError)?.userFacingMessage ?? "Could not change the pin."
            }
        }
    }

    private func persistUnpinnedFeedIDs() {
        UserDefaults.standard.set(Array(userUnpinnedFeedIDs), forKey: "modula.native.feeds.userUnpinned.v1")
    }

    private func restoreUnpinned(_ wasUnpinned: Bool, for feedID: String) {
        if wasUnpinned { userUnpinnedFeedIDs.insert(feedID) } else { userUnpinnedFeedIDs.remove(feedID) }
        persistUnpinnedFeedIDs()
    }

    func toggleLike(_ feed: ModulaFeed) async {
        guard likeBusyID == nil else { return }
        likeBusyID = feed.id
        defer { likeBusyID = nil }
        let wasLiked = feed.liked
        let wasCount = feed.likeCount
        applyLike(feed.id, liked: !wasLiked, likeCount: max(0, wasCount + (wasLiked ? -1 : 1)))
        do {
            let state = try await wasLiked ? repository.unlike(feedID: feed.id) : repository.like(feedID: feed.id)
            applyLike(feed.id, liked: state.liked, likeCount: state.likeCount)
        } catch {
            applyLike(feed.id, liked: wasLiked, likeCount: wasCount)
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not change the like."
        }
    }

    func resolveModule(_ featured: DiscoverFeaturedModule) async -> CatalogueProduct? {
        do {
            return try await repository.resolveModule(featured)
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not open this module."
            return nil
        }
    }

    /// Create a custom feed from a builder draft. Returns the created feed
    /// (with its server id) so the builder can open it; nil + actionError
    /// when the server refuses (e.g. the 20-feeds-per-account cap).
    func createFeed(draft: FeedBuilderDraft) async -> ModulaFeed? {
        guard !createBusy else { return nil }
        createBusy = true
        defer { createBusy = false }
        do {
            let created = try await repository.createFeed(draft: draft)
            myFeeds.append(created)
            sortMyFeedsByPinOrder()
            return created
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not create this feed."
            return nil
        }
    }

    /// Update an owned custom feed. Returns true on success; the list row
    /// is replaced with the server's updated feed.
    func updateFeed(_ feed: ModulaFeed, draft: FeedBuilderDraft) async -> Bool {
        guard !createBusy else { return false }
        createBusy = true
        defer { createBusy = false }
        do {
            let updated = try await repository.updateFeed(feedID: feed.id, draft: draft)
            if let index = myFeeds.firstIndex(where: { $0.id == feed.id }) {
                myFeeds[index] = updated
            }
            return true
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not save this feed."
            return false
        }
    }

    /// Delete an owned custom feed. The row and its cached timeline are
    /// dropped locally on success.
    func deleteFeed(_ feed: ModulaFeed) async -> Bool {
        guard deleteBusyID == nil else { return false }
        deleteBusyID = feed.id
        defer { deleteBusyID = nil }
        do {
            _ = try await repository.deleteFeed(feedID: feed.id)
            myFeeds.removeAll { $0.id == feed.id }
            details.removeValue(forKey: feed.id)
            return true
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not delete this feed."
            return false
        }
    }

    /// Load one feed's detail (the shared-link target) when it is not in
    /// My Feeds yet, so a followed feed renders without a refresh.
    func loadFeedDetailIfNeeded(_ feedID: String) async {
        guard feed(id: feedID) == nil else { return }
        do {
            let feed = try await repository.feedDetail(feedID: feedID)
            myFeeds.append(feed)
            sortMyFeedsByPinOrder()
        } catch {
            // Missing or unreachable: the detail view shows its own
            // "does not exist" / error state from the items load.
        }
    }

    /// Follow/unfollow a custom feed (shared-link flow). Optimistic like
    /// pin/like: the row flips immediately and reverts on failure.
    /// Built-ins cannot be followed — the server rejects it, and the
    /// detail view never shows the button for them.
    func toggleFollow(_ feed: ModulaFeed) async {
        guard followBusyID == nil else { return }
        followBusyID = feed.id
        defer { followBusyID = nil }
        let wasFollowed = feed.followed
        let wasCount = feed.followerCount ?? 0
        applyFollow(feed.id, followed: !wasFollowed, followerCount: max(0, wasCount + (wasFollowed ? -1 : 1)))
        do {
            let state = try await wasFollowed ? repository.unfollow(feedID: feed.id) : repository.follow(feedID: feed.id)
            applyFollow(feed.id, followed: state.followed, followerCount: state.followerCount)
        } catch {
            applyFollow(feed.id, followed: wasFollowed, followerCount: wasCount)
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not change the follow."
        }
    }

    /// Resolve a `@handle` to the actor id a `profiles` rule needs.
    /// Returns nil + actionError when the profile cannot be found.
    func resolveProfile(handle: String) async -> ResolvedFeedProfile? {
        do {
            return try await repository.resolveProfile(handle: handle)
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Could not find that identity."
            return nil
        }
    }

    func loadFeaturedIfNeeded() async {
        if !featuredFeeds.isEmpty || featuredUnavailable || featuredState == .loading { return }
        featuredState = .loading
        do {
            featuredFeeds = try await repository.featuredFeeds()
            featuredState = .loaded
        } catch {
            if Self.isNotFound(error) {
                featuredUnavailable = true
                featuredState = .loaded
            } else {
                featuredState = .failed((error as? APIError)?.userFacingMessage ?? "Could not load featured feeds.")
            }
        }
    }

    func loadDiscoverIfNeeded(query: String? = nil) async {
        if !discoverFeeds.isEmpty || discoverUnavailable || discoverState == .loading { return }
        discoverState = .loading
        do {
            discoverFeeds = try await repository.discoverFeeds(query: query)
            discoverState = .loaded
        } catch {
            if Self.isNotFound(error) {
                discoverUnavailable = true
                discoverState = .loaded
            } else {
                discoverState = .failed((error as? APIError)?.userFacingMessage ?? "Could not load new feeds.")
            }
        }
    }

    func refreshDiscover(query: String? = nil) async {
        discoverState = .loading
        do {
            discoverFeeds = try await repository.discoverFeeds(query: query)
            discoverState = .loaded
            discoverUnavailable = false
        } catch {
            if Self.isNotFound(error) {
                discoverUnavailable = true
                discoverState = .loaded
            } else {
                discoverState = .failed((error as? APIError)?.userFacingMessage ?? "Could not load new feeds.")
            }
        }
    }

    /// The server answers a route 404 as `APIError.rejected(404, ...)`
    /// (or NOT_FOUND) when the phase-2/phase-4 endpoint does not exist
    /// yet. That is "not shipped", not a failure to show.
    private static func isNotFound(_ error: any Error) -> Bool {
        guard let api = error as? APIError else { return false }
        if case .rejected(let status, let code) = api {
            return status == 404 || code == "NOT_FOUND" || code == "ROUTE_NOT_FOUND"
        }
        return false
    }

    func clearActionError() {
        actionError = nil
    }

    // Sign-out / account switch: drop the list and every timeline so the
    // next account is never served the previous account pins or likes.
    func resetForAccountChange() {
        // Invalidate in-flight pages so a stale write-back cannot resurrect
        // the previous account's timelines after the reset.
        for feedID in Array(generations.keys) { generations[feedID, default: 0] += 1 }
        myFeeds = []
        myFeedsState = .idle
        myFeedsError = nil
        details = [:]
        actionError = nil
        pinBusyID = nil
        likeBusyID = nil
        featuredFeeds = []
        featuredState = .idle
        featuredUnavailable = false
        discoverFeeds = []
        discoverState = .idle
        discoverUnavailable = false
        createBusy = false
        deleteBusyID = nil
        followBusyID = nil
        userUnpinnedFeedIDs = []
        UserDefaults.standard.removeObject(forKey: "modula.native.feeds.userUnpinned.v1")
        Task {
            if let repo = repository as? GreenfieldFeedsRepository {
                await repo.clearCaches()
            }
        }
    }

    private func applyFollow(_ feedID: String, followed: Bool, followerCount: Int) {
        guard let index = myFeeds.firstIndex(where: { $0.id == feedID }) else { return }
        myFeeds[index].followed = followed
        myFeeds[index].followerCount = followerCount
    }

    private func applyPin(_ feedID: String, pinned: Bool) {
        guard let index = myFeeds.firstIndex(where: { $0.id == feedID }) else { return }
        myFeeds[index].pinned = pinned
    }

    private func applyLike(_ feedID: String, liked: Bool, likeCount: Int) {
        guard let index = myFeeds.firstIndex(where: { $0.id == feedID }) else { return }
        myFeeds[index].liked = liked
        myFeeds[index].likeCount = likeCount
    }

    private func sortMyFeedsByPinOrder() {
        // Pinned first, keeping their relative order (pin time); the rest
        // keep the server canonical order. The server is the source of
        // truth on the next refresh.
        let pinned = myFeeds.filter(\.pinned)
        let rest = myFeeds.filter { !$0.pinned }
        myFeeds = pinned + rest
    }
}
