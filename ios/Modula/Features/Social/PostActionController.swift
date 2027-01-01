import Foundation
import Observation

/// Owns post engagement mutations with optimistic UI, race coalescing, and shared state sync.
@MainActor @Observable
final class PostActionController {
    private let repository: GreenfieldPostRepository
    private let client: GreenfieldClient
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
        self.client = client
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

    /// P6: vote on a post poll. Gated on `capabilities.pollVote`; returns the post with the
    /// server's fresh poll (nil when voting is unavailable or the request failed, so the card rolls back).
    func votePoll(_ post: SocialPost, optionID: String) async -> SocialPost? {
        guard capabilities.pollVote, let poll = state.resolved(post).poll, !poll.isClosed() else { return nil }
        guard !(await client.primaryOnlyEngagementIsPaused(.pollVote)) else { return nil }
        do {
            let freshPoll = try await repository.votePostPoll(postID: post.id, optionID: optionID)
            state.setPoll(postID: post.id, poll: freshPoll)
            return state.post(id: post.id) ?? state.resolved(post)
        } catch {
            lastError = "Couldn't record your vote"
            return nil
        }
    }

    /// P15: rate the shown note on a post. Gated on `capabilities.communityNotesRate`;
    /// returns the server's fresh note (nil when rating is unavailable or the request
    /// failed, so the card rolls back).
    func rateCommunityNote(_ post: SocialPost, note: CommunityNote, rating: CommunityNoteRating) async -> CommunityNote? {
        guard capabilities.communityNotesRate else { return nil }
        do {
            let fresh = try await repository.rateCommunityNote(noteID: note.id, rating: rating)
            state.applyCommunityNote(postID: post.id, note: fresh)
            return state.resolved(post).communityNote ?? fresh
        } catch {
            lastError = "Couldn't record your rating"
            return nil
        }
    }

    /// P15: write a note on a post. Gated on `capabilities.communityNotesCreate`;
    /// returns the created note (nil when unavailable or the request failed).
    func createCommunityNote(_ post: SocialPost, text: String, sources: [URL]) async -> CommunityNote? {
        guard capabilities.communityNotesCreate else { return nil }
        do {
            let note = try await repository.createCommunityNote(postID: post.id, text: text, sources: sources)
            state.applyCommunityNote(postID: post.id, note: note)
            lastError = nil
            return note
        } catch {
            lastError = (error as? APIError)?.userFacingMessage ?? "Could not post your note."
            return nil
        }
    }

    /// P15: fetch the shown note for a post (display endpoint) and put it in the
    /// store, so the detail view renders it even when the post payload carries
    /// no note. Returns the shown note, or nil when there is none / unavailable.
    func refreshCommunityNote(_ post: SocialPost) async -> CommunityNote? {
        guard capabilities.communityNotesRead else { return nil }
        do {
            guard let shown = try await repository.displayNote(postID: post.id) else { return nil }
            state.applyCommunityNote(postID: post.id, note: shown)
            return state.resolved(post).communityNote ?? shown
        } catch {
            return nil
        }
    }

    /// P15: whether this account may write notes. Nil when the check itself
    /// fails — the server still enforces the bar on submit.
    func communityNoteEligibility() async -> CommunityNoteEligibility? {
        guard capabilities.communityNotesCreate else { return nil }
        return try? await repository.communityNoteEligibility()
    }

    /// Find 210a: one Quotes page; the quoting posts join shared state so
    /// their cards behave exactly like feed cards. Errors pass through —
    /// the view tells an old server from an unavailable post.
    func loadQuotes(postID: SocialPostID, cursor: String?) async throws -> PostQuotePage {
        let page = try await repository.quotes(postID: postID, cursor: cursor)
        state.upsert(contentsOf: page.items)
        return page
    }

    /// The server copy exactly as it arrived, for a sharing decision.
    /// It still joins shared state for display, but what comes back is
    /// never the merged store copy: the merge keeps an earlier
    /// payload's visibility when a fresh one omits the audience, and a
    /// cached public must never pass a share gate. A payload with no
    /// audience therefore decides as unknown, however the post was
    /// cached. No poll fetch: a share decision does not need one.
    func loadServerPost(id: SocialPostID) async throws -> SocialPost {
        let post = try await repository.post(id: id)
        state.upsert(post)
        return post
    }

    func loadPost(id: SocialPostID) async throws -> SocialPost {
        let post = try await repository.post(id: id)
        state.upsert(post)
        // P6: the server never embeds the poll in post payloads, so a post's poll only
        // arrives through this fetch (or at creation time, from the composer). A missing
        // poll is the common case and is not an error.
        if let poll = try? await repository.fetchPostPoll(postID: id) {
            state.setPoll(postID: id, poll: poll)
        }
        return state.post(id: id) ?? state.resolved(post)
    }

    func toggleLike(_ post: SocialPost) async {
        guard capabilities.like else { return }
        guard !(await client.primaryOnlyEngagementIsPaused(.like)) else { return }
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
    /// Returns whether the write stands, so a caller that committed a
    /// local glyph first can put the old glyph back on failure. The
    /// current value again is a standing no-op (a sad glyph on an
    /// existing Like is still a Like), never a failure.
    @discardableResult
    func setReaction(_ post: SocialPost, reaction: SocialReaction?) async -> Bool {
        guard !(await client.primaryOnlyEngagementIsPaused(.reaction)) else { return false }
        let current = state.resolved(post)
        if capabilities.multiReactions {
            guard reactionsInFlight.insert(post.id).inserted else { return false }
            defer { reactionsInFlight.remove(post.id) }
            let previous = current.viewerReaction ?? (current.liked ? .like : nil)
            // The server toggles repeated values; selecting the current value is a no-op.
            guard previous != reaction else { return true }
            state.upsert(current)
            // Optimistic, in the same frame as the tap and its burst:
            // waiting for the round trip left the button grey under a
            // heart already bursting on the media (2026-12-15 video).
            // The server response replaces this; failure restores the
            // exact snapshot.
            let snapshot = current.engagement
            let delta = (reaction == nil ? 0 : 1) - (previous == nil ? 0 : 1)
            let newTotal = max(0, max(current.reactionCount, current.likeCount) + delta)
            state.applyEngagement(postID: post.id) { engagement in
                engagement.viewerReaction = reaction
                engagement.liked = reaction == .like
                engagement.reactionCount = newTotal
                engagement.likeCount = max(0, engagement.likeCount
                    + (reaction == .like ? 1 : 0) - (previous == .like ? 1 : 0))
                engagement.reactionSummary = ReactionSummary.predicted(
                    existing: snapshot.reactionSummary,
                    previous: previous, next: reaction, newTotal: newTotal)
            }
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
                return true
            } catch {
                state.replaceEngagement(postID: post.id, with: snapshot)
                lastError = (error as? APIError)?.userFacingMessage ?? "Couldn’t save reaction."
                HapticEngine.shared.play(.failure)
                return false
            }
        }
        if let reaction, !capabilities.multiReactions, reaction != .like {
            lastError = "That reaction is not available yet."
            HapticEngine.shared.play(.warning)
            return false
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
            return true
        }
        // Reserved for future multi-reaction HTTP.
        lastError = "That reaction is not available yet."
        HapticEngine.shared.play(.warning)
        return false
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
        guard !(await client.primaryOnlyEngagementIsPaused(.repost)) else { return }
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
            AdaptiveTabVideoStore.shared.postDeleted(post.id)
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

    /// A post report against the post itself (POST /v1/reports,
    /// targetType "post"). False -- and `lastError` set -- when the
    /// capability is off or the server refused, so no caller can
    /// dress a failure up as a sent report.
    @discardableResult
    func reportPost(_ post: SocialPost, category: ModulaReportCategory) async -> Bool {
        guard capabilities.reportPost else { return false }
        do {
            try await repository.reportPost(postID: post.id, category: category)
            lastError = nil
            HapticEngine.shared.play(.confirmation)
            return true
        } catch {
            lastError = (error as? APIError)?.userFacingMessage ?? "Could not submit report."
            HapticEngine.shared.play(.failure)
            return false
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
