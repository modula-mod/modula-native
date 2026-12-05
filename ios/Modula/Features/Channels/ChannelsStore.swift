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

struct ChannelPostsState: Equatable {
    var posts: [ChannelPost] = []
    var nextCursor: String?
    var loadState: ChannelsLoadState = .idle
    var lastError: String?
}

// Broadcast channels. Follow / react / vote are optimistic: the row flips
// immediately and reverts if the server call fails, so a slow network never
// leaves the toggle looking dead. Followers can never reply — there is no
// reply path in this store at all.
@MainActor @Observable
final class ChannelsStore {
    private let repository: any ChannelsRepository
    private(set) var channels: [BroadcastChannel] = []
    private(set) var channelsState: ChannelsLoadState = .idle
    private(set) var channelsError: String?
    private(set) var detailChannels: [String: BroadcastChannel] = [:]
    private(set) var postsByChannel: [String: ChannelPostsState] = [:]
    private(set) var actionError: String?
    var followBusyID: String?
    var reactBusyID: String?
    var voteBusyID: String?

    init(repository: any ChannelsRepository) {
        self.repository = repository
    }

    convenience init(client: GreenfieldClient) {
        self.init(repository: GreenfieldChannelsRepository(client: client))
    }

    func channel(id: String) -> BroadcastChannel? {
        detailChannels[id] ?? channels.first { $0.id == id }
    }

    func postsState(for channelID: String) -> ChannelPostsState {
        postsByChannel[channelID] ?? ChannelPostsState()
    }

    func loadChannelsIfNeeded() async {
        if !channels.isEmpty || channelsState == .loading { return }
        await refreshChannels()
    }

    func refreshChannels() async {
        channelsState = channels.isEmpty ? .loading : .refreshing
        channelsError = nil
        do {
            channels = try await repository.listChannels()
            channelsState = .loaded
        } catch {
            channelsState = .failed(Self.friendlyMessage(for: error))
            channelsError = Self.friendlyMessage(for: error)
        }
    }

    func loadChannelIfNeeded(_ channelID: String) async {
        if detailChannels[channelID] != nil { return }
        do {
            detailChannels[channelID] = try await repository.channel(id: channelID)
        } catch {
            actionError = Self.friendlyMessage(for: error)
        }
    }

    func loadPostsIfNeeded(_ channelID: String) async {
        let state = postsState(for: channelID)
        if !state.posts.isEmpty || state.loadState == .loading { return }
        await refreshPosts(channelID)
    }

    func refreshPosts(_ channelID: String) async {
        var state = postsState(for: channelID)
        state.loadState = state.posts.isEmpty ? .loading : .refreshing
        state.lastError = nil
        postsByChannel[channelID] = state
        do {
            let page = try await repository.posts(channelID: channelID, cursor: nil)
            state.posts = page.items
            state.nextCursor = page.nextCursor
            state.loadState = .loaded
            postsByChannel[channelID] = state
        } catch {
            state.loadState = .failed(Self.friendlyMessage(for: error))
            state.lastError = Self.friendlyMessage(for: error)
            postsByChannel[channelID] = state
        }
    }

    func loadMorePosts(_ channelID: String) async {
        var state = postsState(for: channelID)
        guard let cursor = state.nextCursor, state.loadState != .loadingMore else { return }
        state.loadState = .loadingMore
        postsByChannel[channelID] = state
        do {
            let page = try await repository.posts(channelID: channelID, cursor: cursor)
            state.posts += page.items.filter { item in !state.posts.contains(where: { $0.id == item.id }) }
            state.nextCursor = page.nextCursor
            state.loadState = .loaded
            postsByChannel[channelID] = state
        } catch {
            state.loadState = .loaded
            state.lastError = Self.friendlyMessage(for: error)
            postsByChannel[channelID] = state
        }
    }

    func toggleFollow(_ channel: BroadcastChannel) async {
        guard followBusyID == nil else { return }
        followBusyID = channel.id
        defer { followBusyID = nil }
        let wasFollowing = channel.isFollowing
        applyFollow(channelID: channel.id, following: !wasFollowing)
        do {
            let following = wasFollowing
                ? try await repository.unfollow(channelID: channel.id)
                : try await repository.follow(channelID: channel.id)
            applyFollow(channelID: channel.id, following: following)
        } catch {
            applyFollow(channelID: channel.id, following: wasFollowing)
            actionError = Self.friendlyMessage(for: error)
        }
    }

    private func applyFollow(channelID: String, following: Bool) {
        if let index = channels.firstIndex(where: { $0.id == channelID }) {
            channels[index].isFollowing = following
            channels[index].followerCount = max(0, channels[index].followerCount + (following ? 1 : -1))
        }
        if var detail = detailChannels[channelID] {
            detail.isFollowing = following
            if let index = channels.firstIndex(where: { $0.id == channelID }) {
                detail.followerCount = channels[index].followerCount
            } else {
                // The detail can be open without the channel being in the
                // list (deep link): still move its count, don't leave it stale.
                detail.followerCount = max(0, detail.followerCount + (following ? 1 : -1))
            }
            detailChannels[channelID] = detail
        }
    }

    @discardableResult
    func createChannel(title: String, description: String?) async -> BroadcastChannel? {
        do {
            let created = try await repository.createChannel(title: title, description: description)
            channels.insert(created, at: 0)
            detailChannels[created.id] = created
            return created
        } catch {
            actionError = Self.friendlyMessage(for: error)
            return nil
        }
    }

    @discardableResult
    func postAnnouncement(
        channelID: String,
        text: String?,
        kind: ChannelPostKind,
        media: ChannelMediaUpload?,
        poll: ChannelPollDraft?
    ) async -> ChannelPost? {
        do {
            let post = try await repository.postAnnouncement(
                channelID: channelID, text: text, kind: kind, media: media, poll: poll
            )
            var state = postsState(for: channelID)
            state.posts.insert(post, at: 0)
            postsByChannel[channelID] = state
            return post
        } catch {
            actionError = Self.friendlyMessage(for: error)
            return nil
        }
    }

    func toggleReaction(channelID: String, postID: String, type: String) async {
        guard reactBusyID == nil else { return }
        reactBusyID = postID
        defer { reactBusyID = nil }
        var state = postsState(for: channelID)
        guard let index = state.posts.firstIndex(where: { $0.id == postID }) else { return }
        let previous = state.posts[index]
        var optimistic = previous
        let newType = previous.viewerReaction == type ? nil : type
        optimistic.applyReaction(newType)
        state.posts[index] = optimistic
        postsByChannel[channelID] = state
        do {
            // The server is the source of truth: it toggles the same type
            // off and returns the full updated message — apply its counts
            // even when they are empty (zero reactions is a real state, not
            // a reason to keep the optimistic guess).
            let updated = try await repository.setReaction(channelID: channelID, postID: postID, type: newType)
            var state = postsState(for: channelID)
            guard let index = state.posts.firstIndex(where: { $0.id == postID }) else { return }
            state.posts[index].reactions = updated.reactions
            state.posts[index].viewerReaction = updated.viewerReaction
            postsByChannel[channelID] = state
        } catch {
            var state = postsState(for: channelID)
            if let index = state.posts.firstIndex(where: { $0.id == postID }) {
                state.posts[index] = previous
            }
            postsByChannel[channelID] = state
            actionError = Self.friendlyMessage(for: error)
        }
    }

    func vote(channelID: String, postID: String, optionID: String) async {
        guard voteBusyID == nil else { return }
        voteBusyID = postID
        defer { voteBusyID = nil }
        var state = postsState(for: channelID)
        guard let index = state.posts.firstIndex(where: { $0.id == postID }),
              var poll = state.posts[index].poll else { return }
        let previous = poll
        poll.applyVote(optionID)
        state.posts[index].poll = poll
        postsByChannel[channelID] = state
        do {
            let updated = try await repository.vote(channelID: channelID, postID: postID, optionID: optionID)
            var state = postsState(for: channelID)
            if let index = state.posts.firstIndex(where: { $0.id == postID }) {
                state.posts[index].poll = updated
            }
            postsByChannel[channelID] = state
        } catch {
            var state = postsState(for: channelID)
            if let index = state.posts.firstIndex(where: { $0.id == postID }) {
                state.posts[index].poll = previous
            }
            postsByChannel[channelID] = state
            actionError = Self.friendlyMessage(for: error)
        }
    }

    func uploadMediaURL(data: Data, kind: CreationMedia.Kind, mimeType: String, filename: String) async throws -> String {
        try await repository.uploadMediaURL(data: data, kind: kind, mimeType: mimeType, filename: filename)
    }

    func uploadMediaFileURL(url: URL, kind: CreationMedia.Kind, mimeType: String, filename: String, byteCount: Int, duration: TimeInterval?) async throws -> String {
        try await repository.uploadMediaFileURL(url: url, kind: kind, mimeType: mimeType, filename: filename, byteCount: byteCount, duration: duration)
    }

    func clearActionError() {
        actionError = nil
    }

    func resetForAccountChange() {
        channels = []
        channelsState = .idle
        channelsError = nil
        detailChannels = [:]
        postsByChannel = [:]
        actionError = nil
        followBusyID = nil
        reactBusyID = nil
        voteBusyID = nil
    }

    /// A 404 here means the sibling server routes have not landed yet — say
    /// that plainly instead of a generic failure.
    static func friendlyMessage(for error: Error) -> String {
        if case .rejected(let status, _) = error as? APIError, status == 404 {
            return "Broadcast channels are not on the server yet. Try again once the server update lands."
        }
        return (error as? APIError)?.userFacingMessage ?? "Could not load channels."
    }
}
