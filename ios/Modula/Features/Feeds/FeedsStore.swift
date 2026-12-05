import Foundation
import Observation

enum FeedsLoadState: Equatable {
    case idle
    case loading
    case loaded
    case refreshing
    case loadingMore
    case failed(String)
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
        if !myFeeds.isEmpty || myFeedsState == .loading { return }
        await refreshMyFeeds()
    }

    func refreshMyFeeds() async {
        myFeedsState = myFeeds.isEmpty ? .loading : .refreshing
        myFeedsError = nil
        do {
            myFeeds = try await repository.myFeeds()
            myFeedsState = .loaded
        } catch {
            myFeedsState = .failed((error as? APIError)?.userFacingMessage ?? "Could not load feeds.")
            myFeedsError = (error as? APIError)?.userFacingMessage ?? "Could not load feeds."
        }
    }

    func loadFeedIfNeeded(_ feedID: String) async {
        let state = detailState(for: feedID)
        if !state.items.isEmpty || state.loadState == .loading { return }
        await refreshFeed(feedID)
    }

    func refreshFeed(_ feedID: String) async {
        var state = detailState(for: feedID)
        state.loadState = state.items.isEmpty ? .loading : .refreshing
        state.lastError = nil
        details[feedID] = state
        do {
            let page = try await repository.items(feedID: feedID, cursor: nil)
            state.items = page.items
            state.nextCursor = page.nextCursor
            state.loadState = .loaded
        } catch {
            state.loadState = .failed((error as? APIError)?.userFacingMessage ?? "Could not load this feed.")
            state.lastError = (error as? APIError)?.userFacingMessage ?? "Could not load this feed."
        }
        details[feedID] = state
    }

    func loadMoreFeed(_ feedID: String) async {
        var state = detailState(for: feedID)
        guard let cursor = state.nextCursor, state.loadState == .loaded else { return }
        state.loadState = .loadingMore
        details[feedID] = state
        do {
            let page = try await repository.items(feedID: feedID, cursor: cursor)
            let existing = Set(state.items.map(\.stableID))
            state.items.append(contentsOf: page.items.filter { !existing.contains($0.stableID) })
            state.nextCursor = page.nextCursor
            state.loadState = .loaded
        } catch {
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

    func clearActionError() {
        actionError = nil
    }

    // Sign-out / account switch: drop the list and every timeline so the
    // next account is never served the previous account pins or likes.
    func resetForAccountChange() {
        myFeeds = []
        myFeedsState = .idle
        myFeedsError = nil
        details = [:]
        actionError = nil
        pinBusyID = nil
        likeBusyID = nil
        userUnpinnedFeedIDs = []
        UserDefaults.standard.removeObject(forKey: "modula.native.feeds.userUnpinned.v1")
        Task {
            if let repo = repository as? GreenfieldFeedsRepository {
                await repo.clearCaches()
            }
        }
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
