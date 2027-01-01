import Foundation
import Observation

enum ChannelsLoadState: Equatable {
    case idle
    case loading
    case loaded
    case refreshing
    case loadingMore
    case failed(String)
}

struct ChannelListState: Equatable {
    var channels: [BroadcastChannel] = []
    var nextCursor: String?
    var loadState: ChannelsLoadState = .idle
    var lastError: String?
    /// False until a page has landed, and false again when a write made
    /// this list stale (a follow, a new channel) — the next visit refetches
    /// instead of showing membership the server no longer holds.
    var hasLoaded = false
}

struct ChannelPostsState: Equatable {
    var posts: [ChannelPost] = []
    var nextCursor: String?
    var loadState: ChannelsLoadState = .idle
    var lastError: String?
}

/// A poll whose message posted but whose poll attach did not. Kept so the
/// retry is the attach call alone — never a second message. The closing
/// time is recomputed from `duration` on each attempt, because "closes in
/// a day" was the owner's choice and the poll does not exist yet.
struct PendingChannelPoll: Equatable {
    let channelID: String
    let postID: String
    var draft: ChannelPollDraft
    let duration: TimeInterval
    var lastError: String
}

enum ChannelPollPostResult: Equatable {
    case posted
    /// The question is live as a text announcement; the poll is pending.
    case attachFailed
    case failed
}

enum ChannelEditResult: Equatable {
    case saved
    /// 409: somebody (another device) saved first. The latest channel has
    /// been loaded into the store; the editor decides what to do with it.
    case conflict
    case failed
}

// Broadcast channels. Follow / react / vote flip optimistically and revert
// if the server call fails; when it succeeds the server's own numbers
// replace the guess exactly. Followers can never reply — there is no reply
// path in this store at all.
//
// Every request carries the account generation and, for paged or repeated
// reads, a per-surface epoch: a refresh that started later always wins
// over a load-more still in flight, and nothing from a departed account
// can land after a reset.
@MainActor @Observable
final class ChannelsStore {
    private let repository: any ChannelsRepository
    private(set) var lists: [ChannelListFilter: ChannelListState] = [:]
    private(set) var detailChannels: [String: BroadcastChannel] = [:]
    private(set) var detailErrors: [String: String] = [:]
    private(set) var postsByChannel: [String: ChannelPostsState] = [:]
    private(set) var pendingPolls: [String: PendingChannelPoll] = [:]
    private(set) var actionError: String?
    private(set) var followBusyIDs: Set<String> = []
    private(set) var notificationBusyIDs: Set<String> = []
    private(set) var reactBusyIDs: Set<String> = []
    private(set) var voteBusyIDs: Set<String> = []
    private(set) var deleteBusyIDs: Set<String> = []
    private(set) var pinBusyIDs: Set<String> = []

    /// Announcements this session has already recorded a view for. The
    /// server dedupes views permanently; this set is about traffic —
    /// at most one view request per announcement per session.
    @ObservationIgnored private var recordedViewIDs: Set<String> = []

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var epochs: [String: Int] = [:]

    init(repository: any ChannelsRepository) {
        self.repository = repository
    }

    convenience init(client: GreenfieldClient) {
        self.init(repository: GreenfieldChannelsRepository(client: client))
    }

    // MARK: - Request ordering

    private func nextEpoch(_ key: String) -> Int {
        let epoch = (epochs[key] ?? 0) + 1
        epochs[key] = epoch
        return epoch
    }

    private func isCurrent(_ key: String, epoch: Int, generation: Int) -> Bool {
        generation == self.generation && epochs[key] == epoch
    }

    // MARK: - Lists

    func listState(for filter: ChannelListFilter) -> ChannelListState {
        lists[filter] ?? ChannelListState()
    }

    func channel(id: String) -> BroadcastChannel? {
        detailChannels[id] ?? lists.values.lazy.flatMap(\.channels).first { $0.id == id }
    }

    func loadListIfNeeded(_ filter: ChannelListFilter) async {
        let state = listState(for: filter)
        guard !state.hasLoaded, state.loadState != .loading, state.loadState != .refreshing else { return }
        await refreshList(filter)
    }

    func refreshList(_ filter: ChannelListFilter) async {
        let key = "list-\(filter.rawValue)"
        let epoch = nextEpoch(key)
        let generation = generation
        var state = listState(for: filter)
        state.loadState = state.channels.isEmpty ? .loading : .refreshing
        state.lastError = nil
        lists[filter] = state
        do {
            let page = try await repository.listChannels(filter: filter, cursor: nil)
            guard isCurrent(key, epoch: epoch, generation: generation) else { return }
            var state = listState(for: filter)
            state.channels = Self.deduped(page.items)
            state.nextCursor = page.items.isEmpty ? nil : page.nextCursor
            state.loadState = .loaded
            state.hasLoaded = true
            state.lastError = nil
            lists[filter] = state
        } catch {
            guard isCurrent(key, epoch: epoch, generation: generation) else { return }
            var state = listState(for: filter)
            let message = Self.friendlyMessage(for: error)
            state.lastError = message
            state.loadState = state.channels.isEmpty ? .failed(message) : .loaded
            lists[filter] = state
        }
    }

    func loadMoreList(_ filter: ChannelListFilter) async {
        let key = "list-\(filter.rawValue)"
        var state = listState(for: filter)
        guard let cursor = state.nextCursor, state.loadState == .loaded else { return }
        // The current epoch, not a new one: a refresh starting now bumps it
        // and this page is dropped instead of appending to the fresh list.
        let epoch = epochs[key] ?? 0
        let generation = generation
        state.loadState = .loadingMore
        lists[filter] = state
        do {
            let page = try await repository.listChannels(filter: filter, cursor: cursor)
            guard isCurrent(key, epoch: epoch, generation: generation) else { return }
            var state = listState(for: filter)
            state.channels = Self.deduped(state.channels + page.items)
            state.nextCursor = (page.items.isEmpty || page.nextCursor == cursor) ? nil : page.nextCursor
            state.loadState = .loaded
            state.lastError = nil
            lists[filter] = state
        } catch {
            guard isCurrent(key, epoch: epoch, generation: generation) else { return }
            var state = listState(for: filter)
            state.loadState = .loaded
            state.lastError = Self.friendlyMessage(for: error)
            lists[filter] = state
        }
    }

    private static func deduped(_ channels: [BroadcastChannel]) -> [BroadcastChannel] {
        var seen = Set<String>()
        return channels.filter { seen.insert($0.id).inserted }
    }

    private static func dedupedPosts(_ posts: [ChannelPost]) -> [ChannelPost] {
        var seen = Set<String>()
        return posts.filter { seen.insert($0.id).inserted }
    }

    private func invalidate(_ filter: ChannelListFilter) {
        lists[filter]?.hasLoaded = false
    }

    /// Replaces a channel everywhere it is already shown. Never inserts:
    /// list membership and order belong to the server.
    private func replaceEverywhere(_ channel: BroadcastChannel) {
        detailChannels[channel.id] = channel
        for filter in Array(lists.keys) {
            guard let index = lists[filter]?.channels.firstIndex(where: { $0.id == channel.id }) else { continue }
            lists[filter]?.channels[index] = channel
        }
    }

    private func mutateEverywhere(_ channelID: String, _ change: (inout BroadcastChannel) -> Void) {
        if var detail = detailChannels[channelID] {
            change(&detail)
            detailChannels[channelID] = detail
        }
        for filter in Array(lists.keys) {
            guard let index = lists[filter]?.channels.firstIndex(where: { $0.id == channelID }),
                  var channel = lists[filter]?.channels[index] else { continue }
            change(&channel)
            lists[filter]?.channels[index] = channel
        }
    }

    private func evict(_ channelID: String) {
        detailChannels[channelID] = nil
        postsByChannel[channelID] = nil
        pendingPolls[channelID] = nil
        for filter in Array(lists.keys) {
            lists[filter]?.channels.removeAll { $0.id == channelID }
        }
    }

    // MARK: - One channel

    /// Always refetches. The old cached early-return meant pull-to-refresh
    /// on a channel page refreshed the announcements and left the title,
    /// counts and follow state exactly as stale as they were.
    func refreshChannel(_ channelID: String) async {
        let key = "channel-\(channelID)"
        let epoch = nextEpoch(key)
        let generation = generation
        do {
            let channel = try await repository.channel(id: channelID)
            guard isCurrent(key, epoch: epoch, generation: generation) else { return }
            detailErrors[channelID] = nil
            replaceEverywhere(channel)
        } catch {
            guard isCurrent(key, epoch: epoch, generation: generation) else { return }
            if case .rejected(404, _) = error as? APIError {
                // Deleted, or hidden by a block or an owner mute — the
                // server answers the same 404 for all three, on purpose.
                evict(channelID)
            }
            detailErrors[channelID] = Self.friendlyMessage(for: error, notFound: Self.channelUnavailable)
        }
    }

    func postsState(for channelID: String) -> ChannelPostsState {
        postsByChannel[channelID] ?? ChannelPostsState()
    }

    func refreshPosts(_ channelID: String) async {
        let key = "posts-\(channelID)"
        let epoch = nextEpoch(key)
        let generation = generation
        var state = postsState(for: channelID)
        state.loadState = state.posts.isEmpty ? .loading : .refreshing
        state.lastError = nil
        postsByChannel[channelID] = state
        do {
            let page = try await repository.posts(channelID: channelID, cursor: nil)
            guard isCurrent(key, epoch: epoch, generation: generation) else { return }
            var state = postsState(for: channelID)
            state.posts = Self.dedupedPosts(page.items)
            state.nextCursor = page.items.isEmpty ? nil : page.nextCursor
            state.loadState = .loaded
            state.lastError = nil
            postsByChannel[channelID] = state
        } catch {
            guard isCurrent(key, epoch: epoch, generation: generation) else { return }
            var state = postsState(for: channelID)
            let message = Self.friendlyMessage(for: error, notFound: Self.channelUnavailable)
            state.lastError = message
            state.loadState = state.posts.isEmpty ? .failed(message) : .loaded
            postsByChannel[channelID] = state
        }
    }

    func loadMorePosts(_ channelID: String) async {
        let key = "posts-\(channelID)"
        var state = postsState(for: channelID)
        guard let cursor = state.nextCursor, state.loadState == .loaded else { return }
        let epoch = epochs[key] ?? 0
        let generation = generation
        state.loadState = .loadingMore
        postsByChannel[channelID] = state
        do {
            let page = try await repository.posts(channelID: channelID, cursor: cursor)
            guard isCurrent(key, epoch: epoch, generation: generation) else { return }
            var state = postsState(for: channelID)
            state.posts = Self.dedupedPosts(state.posts + page.items)
            state.nextCursor = (page.items.isEmpty || page.nextCursor == cursor) ? nil : page.nextCursor
            state.loadState = .loaded
            state.lastError = nil
            postsByChannel[channelID] = state
        } catch {
            guard isCurrent(key, epoch: epoch, generation: generation) else { return }
            var state = postsState(for: channelID)
            state.loadState = .loaded
            state.lastError = Self.friendlyMessage(for: error, notFound: Self.channelUnavailable)
            postsByChannel[channelID] = state
        }
    }

    // MARK: - Follow

    func toggleFollow(_ channel: BroadcastChannel) async {
        guard !followBusyIDs.contains(channel.id) else { return }
        let current = self.channel(id: channel.id) ?? channel
        guard !current.isOwner else { return }
        followBusyIDs.insert(channel.id)
        defer { followBusyIDs.remove(channel.id) }
        let generation = generation
        let wasFollowing = current.isFollowing
        let previousCount = current.followerCount
        let previousPreference = current.notificationPreference
        mutateEverywhere(channel.id) {
            $0.isFollowing = !wasFollowing
            $0.followerCount = max(0, previousCount + (wasFollowing ? -1 : 1))
            // Unfollowing ends the preference with the follow; the
            // control disappears with it and a rollback restores both.
            if wasFollowing { $0.notificationPreference = nil }
        }
        // A deep-linked channel may be in no list and not yet in detail.
        if self.channel(id: channel.id) == nil {
            var optimistic = current
            optimistic.isFollowing = !wasFollowing
            optimistic.followerCount = max(0, previousCount + (wasFollowing ? -1 : 1))
            if wasFollowing { optimistic.notificationPreference = nil }
            detailChannels[channel.id] = optimistic
        }
        do {
            let state = wasFollowing
                ? try await repository.unfollow(channelID: channel.id)
                : try await repository.follow(channelID: channel.id)
            guard generation == self.generation else { return }
            // The server's count, exactly. Applying another local delta on
            // top of the optimistic one was the old double-count.
            mutateEverywhere(channel.id) {
                $0.isFollowing = state.followed
                $0.followerCount = state.followerCount
                if state.followed {
                    // The server restates the preference on follow; when
                    // it does, its version wins over the local copy.
                    if let preference = state.notificationPreference {
                        $0.notificationPreference = preference
                    }
                } else {
                    $0.notificationPreference = nil
                }
            }
            invalidate(.followed)
        } catch {
            guard generation == self.generation else { return }
            mutateEverywhere(channel.id) {
                $0.isFollowing = wasFollowing
                $0.followerCount = previousCount
                $0.notificationPreference = previousPreference
            }
            actionError = Self.friendlyMessage(for: error, notFound: Self.channelUnavailable)
        }
    }

    // MARK: - Notification preference

    /// Optimistic, like follow and reactions: the new level or mute state
    /// shows at once, the server's returned preference replaces it exactly
    /// on success, and a failure rolls back to the preference that was
    /// there before. Followers only — the server 403s everyone else, and
    /// a channel whose preference the server never stated has nothing
    /// honest to update, so this is a no-op until one arrives.
    func updateNotificationPreference(channelID: String, level: ChannelNotificationLevel? = nil, muted: Bool? = nil) async {
        guard level != nil || muted != nil else { return }
        guard !notificationBusyIDs.contains(channelID) else { return }
        guard let current = self.channel(id: channelID),
              current.isFollowing, !current.isOwner,
              let previous = current.notificationPreference else { return }
        var optimistic = previous
        if let level { optimistic.level = level }
        if let muted { optimistic.muted = muted }
        guard optimistic != previous else { return }
        notificationBusyIDs.insert(channelID)
        defer { notificationBusyIDs.remove(channelID) }
        let generation = generation
        mutateEverywhere(channelID) { $0.notificationPreference = optimistic }
        do {
            let saved = try await repository.updateNotificationPreference(
                channelID: channelID, level: level, muted: muted
            )
            guard generation == self.generation else { return }
            mutateEverywhere(channelID) { $0.notificationPreference = saved }
        } catch {
            guard generation == self.generation else { return }
            mutateEverywhere(channelID) { $0.notificationPreference = previous }
            actionError = Self.friendlyMessage(
                for: error,
                notFound: Self.channelUnavailable,
                forbidden: "Only followers can set notifications for this channel."
            )
        }
    }

    // MARK: - Create / edit / delete a channel

    @discardableResult
    func createChannel(title: String, description: String) async -> BroadcastChannel? {
        let generation = generation
        do {
            let created = try await repository.createChannel(title: title, description: description)
            guard generation == self.generation else { return nil }
            detailChannels[created.id] = created
            detailErrors[created.id] = nil
            if lists[.owned]?.hasLoaded == true {
                lists[.owned]?.channels = Self.deduped([created] + (lists[.owned]?.channels ?? []))
            }
            // Discover is ordered by followers on the server; a brand-new
            // channel does not belong at the front of the client's copy.
            invalidate(.discover)
            return created
        } catch {
            guard generation == self.generation else { return nil }
            actionError = Self.friendlyMessage(for: error)
            return nil
        }
    }

    func updateChannel(id: String, title: String, description: String, expectedVersion: Int) async -> ChannelEditResult {
        let generation = generation
        do {
            let updated = try await repository.updateChannel(
                id: id, title: title, description: description, expectedVersion: expectedVersion
            )
            guard generation == self.generation else { return .failed }
            detailErrors[id] = nil
            replaceEverywhere(updated)
            return .saved
        } catch {
            guard generation == self.generation else { return .failed }
            if case .rejected(409, _) = error as? APIError {
                // Load the version that won, so the editor can show it and
                // a second save carries the right expectedVersion.
                if let latest = try? await repository.channel(id: id), generation == self.generation {
                    replaceEverywhere(latest)
                }
                return .conflict
            }
            actionError = Self.friendlyMessage(for: error, notFound: Self.channelUnavailable)
            return .failed
        }
    }

    func deleteChannel(id: String) async -> Bool {
        guard !deleteBusyIDs.contains(id) else { return false }
        deleteBusyIDs.insert(id)
        defer { deleteBusyIDs.remove(id) }
        let generation = generation
        do {
            try await repository.deleteChannel(id: id)
            guard generation == self.generation else { return false }
            evict(id)
            detailErrors[id] = nil
            return true
        } catch {
            guard generation == self.generation else { return false }
            actionError = Self.friendlyMessage(for: error, notFound: Self.channelUnavailable)
            return false
        }
    }

    // MARK: - Announcements

    private func insertPost(_ post: ChannelPost, channelID: String) {
        var state = postsState(for: channelID)
        state.posts = Self.dedupedPosts([post] + state.posts)
        if state.loadState == .idle { state.loadState = .loaded }
        postsByChannel[channelID] = state
        mutateEverywhere(channelID) { $0.messageCount += 1 }
    }

    func postText(channelID: String, text: String) async -> Bool {
        let generation = generation
        do {
            let post = try await repository.postText(channelID: channelID, text: text)
            guard generation == self.generation else { return false }
            insertPost(post, channelID: channelID)
            return true
        } catch {
            guard generation == self.generation else { return false }
            actionError = Self.friendlyMessage(for: error, notFound: Self.channelUnavailable)
            return false
        }
    }

    /// Uploads one picked/recorded media item. Nil on failure, with the
    /// reason in `actionError`: nothing is posted, and the caller keeps
    /// the local item and the caption so the owner can retry — the draft
    /// is never lost to an upload failure.
    func uploadMedia(_ prepared: PreparedMedia, kind: ChannelMediaKind) async -> ChannelMediaAttachment? {
        let generation = generation
        do {
            let attachment = try await repository.uploadMedia(prepared, kind: kind)
            guard generation == self.generation else { return nil }
            return attachment
        } catch {
            guard generation == self.generation else { return nil }
            actionError = Self.friendlyMessage(for: error, notFound: Self.channelUnavailable)
            return nil
        }
    }

    func postMedia(channelID: String, caption: String, media: ChannelMediaAttachment) async -> Bool {
        let generation = generation
        do {
            let post = try await repository.postMedia(channelID: channelID, caption: caption, media: media)
            guard generation == self.generation else { return false }
            insertPost(post, channelID: channelID)
            return true
        } catch {
            guard generation == self.generation else { return false }
            actionError = Self.friendlyMessage(for: error, notFound: Self.channelUnavailable)
            return false
        }
    }

    /// Two server calls, one announcement. If the message lands and the
    /// poll does not, the poll stays pending against that exact message —
    /// retrying attaches, it never posts the question again.
    func postPoll(channelID: String, draft: ChannelPollDraft, duration: TimeInterval) async -> ChannelPollPostResult {
        // One pending poll per channel: a second poll must not silently
        // replace the recovery state of the first.
        guard pendingPolls[channelID] == nil else {
            actionError = "A poll in this channel is still waiting to attach. Retry it or keep it as text first."
            return .failed
        }
        let generation = generation
        let post: ChannelPost
        do {
            post = try await repository.postText(channelID: channelID, text: draft.trimmedQuestion)
        } catch {
            guard generation == self.generation else { return .failed }
            actionError = Self.friendlyMessage(for: error, notFound: Self.channelUnavailable)
            return .failed
        }
        guard generation == self.generation else { return .failed }
        insertPost(post, channelID: channelID)
        pendingPolls[channelID] = PendingChannelPoll(
            channelID: channelID, postID: post.id, draft: draft, duration: duration, lastError: ""
        )
        return await attachPendingPoll(channelID: channelID) ? .posted : .attachFailed
    }

    @discardableResult
    func retryPendingPoll(channelID: String) async -> Bool {
        await attachPendingPoll(channelID: channelID)
    }

    /// The owner is happy with the question as a plain announcement.
    func keepPendingPollAsText(channelID: String) {
        pendingPolls[channelID] = nil
    }

    private func attachPendingPoll(channelID: String) async -> Bool {
        guard var pending = pendingPolls[channelID] else { return false }
        let generation = generation
        pending.draft.closesAt = Date().addingTimeInterval(pending.duration)
        do {
            let update = try await repository.attachPoll(
                channelID: channelID, postID: pending.postID, draft: pending.draft
            )
            guard generation == self.generation else { return false }
            pendingPolls[channelID] = nil
            var state = postsState(for: channelID)
            if let index = state.posts.firstIndex(where: { $0.id == pending.postID }) {
                state.posts[index].applyPoll(update)
                postsByChannel[channelID] = state
            }
            return true
        } catch {
            guard generation == self.generation else { return false }
            pending.lastError = Self.friendlyMessage(for: error, notFound: Self.channelUnavailable)
            pendingPolls[channelID] = pending
            return false
        }
    }

    func deleteMessage(channelID: String, postID: String) async -> Bool {
        guard !deleteBusyIDs.contains(postID) else { return false }
        deleteBusyIDs.insert(postID)
        defer { deleteBusyIDs.remove(postID) }
        let generation = generation
        do {
            try await repository.deleteMessage(channelID: channelID, postID: postID)
            guard generation == self.generation else { return false }
            var state = postsState(for: channelID)
            let existed = state.posts.contains { $0.id == postID }
            state.posts.removeAll { $0.id == postID }
            postsByChannel[channelID] = state
            if existed {
                mutateEverywhere(channelID) { $0.messageCount = max(0, $0.messageCount - 1) }
            }
            if pendingPolls[channelID]?.postID == postID { pendingPolls[channelID] = nil }
            return true
        } catch {
            guard generation == self.generation else { return false }
            actionError = Self.friendlyMessage(for: error, notFound: "That announcement is not available any more.")
            return false
        }
    }

    // MARK: - Pin and views

    /// Optimistic pin / unpin, following the reaction pattern: flip
    /// locally, let the server's returned message win, restore the whole
    /// snapshot on failure. Pinning is single-pin per channel, so the
    /// optimistic flip clears any other announcement's pin and moves
    /// the newly pinned one to the top — the order the server's list
    /// returns. Unpinning clears the pin and refetches the list on
    /// success, because the announcement's place in newest-first order
    /// is the server's to state, not the client's to guess.
    func setPinned(channelID: String, postID: String, pinned: Bool) async {
        guard !pinBusyIDs.contains(postID) else { return }
        var state = postsState(for: channelID)
        guard let index = state.posts.firstIndex(where: { $0.id == postID }) else { return }
        guard state.posts[index].isPinned != pinned else { return }
        pinBusyIDs.insert(postID)
        defer { pinBusyIDs.remove(postID) }
        let generation = generation
        let previous = state.posts
        if pinned {
            for i in state.posts.indices { state.posts[i].pinnedAt = nil }
            state.posts[index].pinnedAt = Date()
            state.posts = Self.pinnedFirst(state.posts)
        } else {
            state.posts[index].pinnedAt = nil
        }
        postsByChannel[channelID] = state
        do {
            let updated = pinned
                ? try await repository.pinMessage(channelID: channelID, postID: postID)
                : try await repository.unpinMessage(channelID: channelID, postID: postID)
            guard generation == self.generation else { return }
            var state = postsState(for: channelID)
            if let index = state.posts.firstIndex(where: { $0.id == postID }) {
                state.posts[index].pinnedAt = updated.pinnedAt
                state.posts[index].viewCount = updated.viewCount
            }
            if pinned {
                // The returned message is the only pin now; no other row
                // may keep a stale pin from before the replacement.
                for i in state.posts.indices where state.posts[i].id != postID {
                    state.posts[i].pinnedAt = nil
                }
                state.posts = Self.pinnedFirst(state.posts)
            }
            postsByChannel[channelID] = state
            if !pinned {
                await refreshPosts(channelID)
            }
        } catch {
            guard generation == self.generation else { return }
            var state = postsState(for: channelID)
            state.posts = previous
            postsByChannel[channelID] = state
            actionError = Self.friendlyMessage(
                for: error,
                notFound: "That announcement is not available any more.",
                forbidden: pinned
                    ? "Only the channel owner can pin an announcement."
                    : "Only the channel owner can unpin an announcement."
            )
        }
    }

    /// Stable partition: pinned announcements first, everything else in
    /// its existing (server) order.
    private static func pinnedFirst(_ posts: [ChannelPost]) -> [ChannelPost] {
        posts.filter { $0.isPinned } + posts.filter { !$0.isPinned }
    }

    /// Fire-and-forget view recording, in the spirit of the reels view
    /// caller: once per announcement per session, every failure silent,
    /// and reading never waits on it. When the server counts this view
    /// and sends the owner their updated count, that number replaces
    /// the one on screen — it is only ever sent to the author, so a
    /// follower's row gains no count from this.
    func recordView(channelID: String, postID: String) async {
        let key = "\(channelID)|\(postID)"
        guard !recordedViewIDs.contains(key) else { return }
        recordedViewIDs.insert(key)
        let generation = generation
        guard let result = try? await repository.recordView(channelID: channelID, postID: postID) else { return }
        guard generation == self.generation, result.counted, let viewCount = result.viewCount else { return }
        var state = postsState(for: channelID)
        guard let index = state.posts.firstIndex(where: { $0.id == postID }) else { return }
        state.posts[index].viewCount = viewCount
        postsByChannel[channelID] = state
    }

    // MARK: - React and vote

    func toggleReaction(channelID: String, postID: String, type: String) async {
        guard !reactBusyIDs.contains(postID) else { return }
        var state = postsState(for: channelID)
        guard let index = state.posts.firstIndex(where: { $0.id == postID }) else { return }
        reactBusyIDs.insert(postID)
        defer { reactBusyIDs.remove(postID) }
        let generation = generation
        let previous = state.posts[index]
        var optimistic = previous
        let newType = previous.viewerReaction == type ? nil : type
        optimistic.applyReaction(newType)
        state.posts[index] = optimistic
        postsByChannel[channelID] = state
        do {
            // The server returns the full updated message — its counts win,
            // empty included (zero reactions is a real state).
            let updated = try await repository.setReaction(channelID: channelID, postID: postID, type: newType)
            guard generation == self.generation else { return }
            var state = postsState(for: channelID)
            guard let index = state.posts.firstIndex(where: { $0.id == postID }) else { return }
            state.posts[index].reactions = updated.reactions
            state.posts[index].viewerReaction = updated.viewerReaction
            postsByChannel[channelID] = state
        } catch {
            guard generation == self.generation else { return }
            var state = postsState(for: channelID)
            if let index = state.posts.firstIndex(where: { $0.id == postID }) {
                state.posts[index] = previous
            }
            postsByChannel[channelID] = state
            actionError = Self.friendlyMessage(
                for: error,
                notFound: "That announcement is not available any more.",
                forbidden: "Follow this channel to react to its announcements."
            )
        }
    }

    func vote(channelID: String, postID: String, optionID: String) async {
        guard !voteBusyIDs.contains(postID) else { return }
        var state = postsState(for: channelID)
        guard let index = state.posts.firstIndex(where: { $0.id == postID }),
              var poll = state.posts[index].poll else { return }
        // The server refuses a change on a locked poll with 409; do not
        // flash a vote it will never keep. Re-tapping the same option is
        // a server no-op, so it needs no request either.
        if poll.viewerVotes.contains(optionID) { return }
        if !poll.viewerVotes.isEmpty && !state.posts[index].pollAllowsVoteChanges { return }
        voteBusyIDs.insert(postID)
        defer { voteBusyIDs.remove(postID) }
        let generation = generation
        let previous = state.posts[index]
        if previous.pollResultsVisible {
            poll.applyVote(optionID)
        } else {
            // Tallies are hidden: mark the choice, invent no numbers.
            poll.viewerVotes = [optionID]
        }
        state.posts[index].poll = poll
        postsByChannel[channelID] = state
        do {
            let update = try await repository.vote(channelID: channelID, postID: postID, optionID: optionID)
            guard generation == self.generation else { return }
            var state = postsState(for: channelID)
            if let index = state.posts.firstIndex(where: { $0.id == postID }) {
                state.posts[index].applyPoll(update)
            }
            postsByChannel[channelID] = state
        } catch {
            guard generation == self.generation else { return }
            var state = postsState(for: channelID)
            if let index = state.posts.firstIndex(where: { $0.id == postID }) {
                state.posts[index] = previous
            }
            postsByChannel[channelID] = state
            actionError = Self.friendlyMessage(
                for: error,
                notFound: "That poll is not available any more.",
                forbidden: "Follow this channel to vote in its polls."
            )
        }
    }

    /// Owner only on the server; the UI offers it only there, and the
    /// repository's primary-identity refusal still stands behind it.
    /// No optimistic flip: a version conflict must leave the poll exactly
    /// as it was, with the error said out loud.
    @discardableResult
    func cancelPoll(channelID: String, postID: String) async -> Bool {
        guard !voteBusyIDs.contains(postID) else { return false }
        guard let post = postsState(for: channelID).posts.first(where: { $0.id == postID }),
              post.poll != nil, let version = post.pollVersion else { return false }
        voteBusyIDs.insert(postID)
        defer { voteBusyIDs.remove(postID) }
        let generation = generation
        do {
            let update = try await repository.cancelPoll(
                channelID: channelID, postID: postID, expectedVersion: version
            )
            guard generation == self.generation else { return false }
            var state = postsState(for: channelID)
            if let index = state.posts.firstIndex(where: { $0.id == postID }) {
                state.posts[index].applyPoll(update)
            }
            postsByChannel[channelID] = state
            return true
        } catch {
            guard generation == self.generation else { return false }
            actionError = Self.friendlyMessage(
                for: error,
                notFound: "That poll is not available any more.",
                forbidden: "Only the channel owner can end this poll."
            )
            return false
        }
    }

    // MARK: - Housekeeping

    func clearActionError() {
        actionError = nil
    }

    func resetForAccountChange() {
        generation += 1
        epochs = [:]
        lists = [:]
        detailChannels = [:]
        detailErrors = [:]
        postsByChannel = [:]
        pendingPolls = [:]
        actionError = nil
        followBusyIDs = []
        notificationBusyIDs = []
        reactBusyIDs = []
        voteBusyIDs = []
        deleteBusyIDs = []
        pinBusyIDs = []
        recordedViewIDs = []
    }

    static let channelUnavailable =
        "This channel is not available. It may have been deleted, or it may be hidden by a block or a mute."

    static func friendlyMessage(for error: Error, notFound: String? = nil, forbidden: String? = nil) -> String {
        if let clientError = error as? ChannelsClientError { return clientError.message }
        if case .rejected(404, _) = error as? APIError, let notFound { return notFound }
        if case .rejected(403, _) = error as? APIError, let forbidden { return forbidden }
        if case .rejected(409, _) = error as? APIError {
            return "That changed while you were looking at it. Refresh and try again."
        }
        return (error as? APIError)?.userFacingMessage ?? "Could not reach Channels. Check your connection and try again."
    }
}
