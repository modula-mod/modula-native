import Foundation
import Observation

/// Canonical shared engagement state for a post visible across Home, Profile, Discover, and Detail.
@MainActor @Observable
final class PostStateStore {
    private(set) var posts: [SocialPostID: SocialPost] = [:]
    private(set) var deletedIDs: Set<SocialPostID> = []
    private(set) var locallyHiddenIDs: Set<SocialPostID> = []
    private(set) var revision: UInt64 = 0

    func upsert(_ post: SocialPost) {
        if upsertCore(post) { bump() }
    }

    func upsert(contentsOf batch: [SocialPost]) {
        // Speed: ingesting a 30-post page used to bump `revision` 30 times (once
        // per post), invalidating every memoised feed list 30 times before it was
        // even assigned. One bump per batch.
        var changed = false
        for post in batch { changed = upsertCore(post) || changed }
        if changed { bump() }
    }

    /// Merges one post into the store. Returns false when the post was skipped
    /// (deleted), so batch callers can bump the revision once, not once per post.
    private func upsertCore(_ post: SocialPost) -> Bool {
        guard !deletedIDs.contains(post.id) else { return false }
        if let existing = posts[post.id] {
            posts[post.id] = SocialPost(
                id: post.id,
                author: post.author ?? existing.author,
                createdAt: post.createdAt,
                editedAt: post.editedAt ?? existing.editedAt,
                feed: post.feed ?? existing.feed,
                text: post.text ?? existing.text,
                kind: post.kind == .unknown ? existing.kind : post.kind,
                // An omitted audience keeps what an earlier payload proved;
                // a present one wins even when unknown, so a future or
                // corrupt audience never keeps rendering as stale public.
                visibility: post.audience == nil ? existing.visibility : post.visibility,
                audience: post.audience ?? existing.audience,
                media: post.media.isEmpty ? existing.media : post.media,
                link: post.link ?? existing.link,
                module: post.module ?? existing.module,
                glowColour: post.glowColour ?? existing.glowColour,
                engagement: post.engagement,
                location: post.location ?? existing.location,
                // Round 11: these were dropped on every re-ingest (pin badge, poll, quote vanished
                // after a refresh merged into an existing post).
                isPinned: post.isPinned,
                poll: post.poll ?? existing.poll,
                quoted: post.quoted ?? existing.quoted,
                communityNote: post.communityNote ?? existing.communityNote
            )
        } else {
            posts[post.id] = post
        }
        return true
    }

    func post(id: SocialPostID) -> SocialPost? {
        guard !deletedIDs.contains(id) else { return nil }
        return posts[id]
    }

    func resolved(_ post: SocialPost) -> SocialPost {
        guard let cached = posts[post.id] else { return post }
        return post.mergingEngagement(from: cached)
    }

    func applyEngagement(postID: SocialPostID, _ mutate: (inout PostEngagement) -> Void) {
        guard var post = posts[postID] else { return }
        mutate(&post.engagement)
        posts[postID] = post
        bump()
    }

    func replaceEngagement(postID: SocialPostID, with engagement: PostEngagement) {
        guard var post = posts[postID] else { return }
        post.engagement = engagement
        posts[postID] = post
        bump()
    }

    /// P6: attach (or clear with nil) a post's poll. The server never sends the poll
    /// inside post payloads, so this is how a fetched or freshly created poll lands
    /// in shared state.
    func setPoll(postID: SocialPostID, poll: SocialPostPoll?) {
        guard var post = posts[postID] else { return }
        post.poll = poll
        posts[postID] = post
        bump()
    }

    /// P15: replace the shown note on a post (after rating / creating one).
    func applyCommunityNote(postID: SocialPostID, note: CommunityNote) {
        guard var post = posts[postID] else { return }
        post.communityNote = note
        posts[postID] = post
        bump()
    }

    func markDeleted(_ postID: SocialPostID) {
        deletedIDs.insert(postID)
        posts.removeValue(forKey: postID)
        bump()
    }

    /// Sign-out / account switch: drop the previous account's posts, deletions and
    /// local hides so the next account never paints them (stores outlive the session).
    func resetForAccountChange() {
        posts = [:]
        deletedIDs = []
        locallyHiddenIDs = []
        bump()
    }

    func hideLocally(_ postID: SocialPostID) {
        locallyHiddenIDs.insert(postID)
        bump()
    }

    func unhide(_ postID: SocialPostID) {
        locallyHiddenIDs.remove(postID)
        bump()
    }

    func isHidden(_ postID: SocialPostID) -> Bool {
        deletedIDs.contains(postID) || locallyHiddenIDs.contains(postID)
    }

    func adjustReplyCount(postID: SocialPostID, delta: Int) {
        applyEngagement(postID: postID) { engagement in
            engagement.replyCount = max(0, engagement.replyCount + delta)
        }
    }

    private func bump() { revision &+= 1 }
}
