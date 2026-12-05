import Foundation
import Observation

/// Owns post engagement mutations with optimistic UI, race coalescing, and shared state sync.
@MainActor @Observable
final class PostActionController {
    private let repository: GreenfieldPostRepository
    private let state: PostStateStore
    private var likeGeneration: [SocialPostID: UInt64] = [:]
    private var saveGeneration: [SocialPostID: UInt64] = [:]
    private var savesInFlight: Set<SocialPostID> = []
    private var reactionsInFlight: Set<SocialPostID> = []
    private var repostGeneration: [SocialPostID: UInt64] = [:]
    private(set) var lastError: String?
    let capabilities: PostBackendCapabilities

    init(client: GreenfieldClient, state: PostStateStore, capabilities: PostBackendCapabilities = .production) {
        self.repository = GreenfieldPostRepository(client: client, capabilities: capabilities)
        self.state = state
        self.capabilities = capabilities
    }

    func ingest(_ post: SocialPost) {
        state.upsert(post)
    }

    func ingest(_ posts: [SocialPost]) {
        state.upsert(contentsOf: posts)
    }

    func resolved(_ post: SocialPost) -> SocialPost {
        state.resolved(post)
    }

    func cachedPost(id: SocialPostID) -> SocialPost? { state.post(id: id) }

    /// Fresh breakdown for the reactions summary; also updates the shared engagement.
    func refreshReactionSummary(postID: SocialPostID) async -> ReactionSummary? {
        guard ReactionBackendCapabilities.breakdownHTTP else { return nil }
        guard let value = try? await repository.reactionSummary(postID: postID),
              let summary = ReactionSummary.decode(from: value) else { return nil }
        state.applyEngagement(postID: postID) {
            $0.reactionSummary = summary
            $0.reactionCount = summary.total
        }
        return summary
    }

    /// Round 11: vote on a post poll. Gated on `capabilities.pollVote`; returns the server's
    /// fresh post (nil when voting is unavailable or the request failed, so the card rolls back).
    func votePoll(_ post: SocialPost, optionIDs: [String]) async -> SocialPost? {
        guard capabilities.pollVote, let poll = state.resolved(post).poll, !poll.isClosed() else { return nil }
        do {
            let fresh = try await repository.votePostPoll(postID: post.id, optionIDs: optionIDs)
            state.upsert(fresh)
            return state.resolved(fresh)
        } catch {
            lastError = "Couldn't record your vote"
            return nil
        }
    }

    func loadPost(id: SocialPostID) async throws -> SocialPost {
        let post = try await repository.post(id: id)
        state.upsert(post)
        return state.resolved(post)
    }

    func toggleLike(_ post: SocialPost) async {
        guard capabilities.like else { return }
        if capabilities.multiReactions {
            let current = state.resolved(post)
            await setReaction(current, reaction: current.viewerReaction == nil && !current.liked ? .like : nil)
            return
        }
        let current = state.resolved(post)
        let nextLiked = !current.liked
        let snapshot = current.engagement
        let generation = (likeGeneration[current.id] ?? 0) + 1
        likeGeneration[current.id] = generation

        state.applyEngagement(postID: current.id) { engagement in
            engagement.liked = nextLiked
            engagement.likeCount = max(0, engagement.likeCount + (nextLiked ? 1 : -1))
            if nextLiked {
                engagement.viewerReaction = .like
                engagement.reactionCount = max(engagement.reactionCount, engagement.likeCount)
            } else if engagement.viewerReaction == .like {
                engagement.viewerReaction = nil
                engagement.reactionCount = max(0, engagement.reactionCount - 1)
            }
        }
        // Instant, optimistic texture (the network round-trip used to delay the tap).
        if nextLiked { ModulaHapticTexture.play(.like) }

        do {
            if nextLiked {
                try await repository.like(postID: current.id)
            } else {
                try await repository.unlike(postID: current.id)
            }
            guard likeGeneration[current.id] == generation else { return }
            lastError = nil
        } catch {
            guard likeGeneration[current.id] == generation else { return }
            state.replaceEngagement(postID: current.id, with: snapshot)
            lastError = (error as? APIError)?.userFacingMessage ?? "Could not update like."
            HapticEngine.shared.play(.failure)
        }
    }

    /// Commits a reaction. With like-only HTTP, non-like values are rejected unless multiReactions is enabled.
    func setReaction(_ post: SocialPost, reaction: SocialReaction?) async {
        let current = state.resolved(post)
        if capabilities.multiReactions {
            guard reactionsInFlight.insert(post.id).inserted else { return }
            defer { reactionsInFlight.remove(post.id) }
            // The server toggles repeated values; selecting the current value is a no-op.
            guard (current.viewerReaction ?? (current.liked ? .like : nil)) != reaction else { return }
            state.upsert(current)
            do {
                let response = try await repository.setReaction(postID: post.id, reaction: reaction)
                state.applyEngagement(postID: post.id) {
                    $0.viewerReaction = response["viewerReaction"]?.string.flatMap(SocialReaction.init(rawValue:))
                    $0.liked = $0.viewerReaction == .like
                    $0.likeCount = response["byType"]?["like"]?.int ?? 0
                    $0.reactionCount = response["total"]?.int ?? 0
                    $0.reactionSummary = ReactionSummary.decode(from: response)
                }
                lastError = nil
                HapticEngine.shared.play(.confirmation)
            } catch {
                lastError = (error as? APIError)?.userFacingMessage ?? "Couldn’t save reaction."
                HapticEngine.shared.play(.failure)
            }
            return
        }
        if let reaction, !capabilities.multiReactions, reaction != .like {
            lastError = "That reaction is not available yet."
            HapticEngine.shared.play(.warning)
            return
        }
        if reaction == nil || reaction == .like {
            if current.liked && reaction == nil {
                await toggleLike(current)
            } else if !current.liked && reaction == .like {
                await toggleLike(current)
            } else if current.liked && reaction == .like {
                // Already liked — treat as confirmation.
                HapticEngine.shared.play(.confirmation)
            } else {
                await toggleLike(current)
            }
            return
        }
        // Reserved for future multi-reaction HTTP.
        lastError = "That reaction is not available yet."
        HapticEngine.shared.play(.warning)
    }

    func toggleSave(_ post: SocialPost) async {
        guard capabilities.save else { return }
        // Generation checks protect local state, but cannot order server writes.
        // Ignore repeated taps until this save/unsave has completed.
        guard savesInFlight.insert(post.id).inserted else { return }
        defer { savesInFlight.remove(post.id) }
        let current = state.resolved(post)
        state.upsert(current)
        let nextSaved = !current.saved
        let snapshot = current.engagement
        let generation = (saveGeneration[current.id] ?? 0) + 1
        saveGeneration[current.id] = generation

        state.applyEngagement(postID: current.id) { $0.saved = nextSaved }
        if nextSaved { ModulaHapticTexture.play(.save) } else { HapticEngine.shared.play(.selection) }

        do {
            if nextSaved {
                try await repository.save(postID: current.id)
            } else {
                try await repository.unsave(postID: current.id)
            }
            guard saveGeneration[current.id] == generation else { return }
            lastError = nil
        } catch {
            guard saveGeneration[current.id] == generation else { return }
            state.replaceEngagement(postID: current.id, with: snapshot)
            lastError = (error as? APIError)?.userFacingMessage ?? "Could not update save."
            HapticEngine.shared.play(.failure)
        }
    }

    func toggleRepost(_ post: SocialPost) async {
        guard capabilities.repost else { return }
        let current = state.resolved(post)
        let next = !current.reposted
        let snapshot = current.engagement
        let generation = (repostGeneration[current.id] ?? 0) + 1
        repostGeneration[current.id] = generation

        state.applyEngagement(postID: current.id) { engagement in
            engagement.reposted = next
            engagement.repostCount = max(0, engagement.repostCount + (next ? 1 : -1))
        }
        if next { ModulaHapticTexture.play(.repost) } else { HapticEngine.shared.play(.selection) }

        do {
            if next {
                try await repository.repost(postID: current.id)
            } else {
                try await repository.unrepost(postID: current.id)
            }
            guard repostGeneration[current.id] == generation else { return }
            lastError = nil
        } catch {
            guard repostGeneration[current.id] == generation else { return }
            state.replaceEngagement(postID: current.id, with: snapshot)
            lastError = (error as? APIError)?.userFacingMessage ?? "Could not update repost."
            HapticEngine.shared.play(.failure)
        }
    }

    func recordShare(_ post: SocialPost) async {
        do {
            try await repository.recordShare(postID: post.id)
        } catch {
            // Share sheet already succeeded locally; receipt is best-effort.
        }
    }

    func deletePost(_ post: SocialPost) async -> Bool {
        do {
            try await repository.deletePost(postID: post.id)
            state.markDeleted(post.id)
            HapticEngine.shared.play(.success)
            lastError = nil
            return true
        } catch {
            lastError = (error as? APIError)?.userFacingMessage ?? "Could not delete post."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    func editPost(_ post: SocialPost, text: String) async -> SocialPost? {
        // P13: never send an edit the server must reject. The editor already
        // disables Save; this is the backstop for stale state (e.g. the window
        // closed while the editor was open).
        switch PostEditPolicy.availability(createdAt: post.createdAt, editCount: post.editCount) {
        case .windowClosed:
            lastError = "You can no longer edit this post. Posts can be edited for 1 hour."
            HapticEngine.shared.play(.failure)
            return nil
        case .limitReached:
            lastError = "This post has already been edited 5 times."
            HapticEngine.shared.play(.failure)
            return nil
        case .available:
            break
        }
        do {
            let updated = try await repository.editPost(postID: post.id, text: text)
            state.upsert(updated)
            HapticEngine.shared.play(.success)
            lastError = nil
            return state.resolved(updated)
        } catch {
            lastError = (error as? APIError)?.userFacingMessage ?? "Could not edit post."
            HapticEngine.shared.play(.failure)
            return nil
        }
    }

    func hideLocally(_ post: SocialPost) {
        state.hideLocally(post.id)
        HapticEngine.shared.play(.confirmation)
    }

    /// Round 58: Undo for Hide / Not Interested (local only, like the hide itself).
    func unhideLocally(_ post: SocialPost) {
        state.unhide(post.id)
        HapticEngine.shared.play(.selection)
    }

    func clearError() { lastError = nil }

    /// Sign-out / account switch: drop in-flight generations and errors from the
    /// previous account. Any toggle still in flight after this no longer touches
    /// state: its generation guard fails and it returns without applying.
    func resetForAccountChange() {
        likeGeneration = [:]
        saveGeneration = [:]
        repostGeneration = [:]
        savesInFlight = []
        reactionsInFlight = []
        lastError = nil
    }
}
