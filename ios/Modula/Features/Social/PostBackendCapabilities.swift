import Foundation

/// Honest capability map for post interactions. Only enable what Greenfield truth supports.
struct PostBackendCapabilities: Sendable, Equatable {
    var like = true
    var save = true
    var repost = true
    var shareReceipt = false
    /// Multi-value reaction HTTP beyond like toggle.
    var multiReactions = true
    var commentsList = true
    var commentsCreate = true
    /// Supported by the authenticated comment ownership contract.
    var commentsDelete = true
    /// Root listing and the dedicated replies endpoint are separate collections.
    var commentReplies = true
    /// P13: PATCH /v1/posts/:id (server migration 151). The client enforces the
    /// 1-hour / 5-edit policy before calling (see `PostEditPolicy`); the server
    /// is authoritative. Do not merge this client before that server deploy —
    /// until then the endpoint 404s and the edit screen shows its unavailable
    /// state instead of the editor.
    var editOwnPost = true
    var deleteOwnPost = false
    var likesList = false
    var reactionsList = false
    /// GET /v1/posts/:id/reactions breakdown (counts by type, no identities). Live in greenfield.
    var reactionsSummary = true
    var sharesList = false
    var reportPost = false
    var reportComment = false
    var muteAuthor = true
    var notInterested = false
    var hideLocally = true
    /// P6: POST /v1/posts/:id/poll/vote. Live in Greenfield since migration 137 (PR #338);
    /// verified live 2026-12-04 — POST vote is auth-gated, PUT 404s (the route is POST-only).
    var pollVote = true
    /// Round 11: creating quote posts (`quotedPostId` on POST /v1/posts). Quotes the API sends
    /// always render; only the composer entry point waits on this.
    var quotePostCreate = false
    /// P12: POST /v1/posts with an article payload (kind is derived
    /// server-side). The backend shipped in server PR 363 (migration 156);
    /// the flag stays off until the production deploy carrying it lands —
    /// the editor stays usable and saves drafts locally meanwhile.
    var articlePublish = false
    /// P12: POST /v1/posts with kind "long" (10,000 chars). Same deploy
    /// gate as articlePublish.
    var longPostPublish = false
    /// P15: Community Notes. Display decodes tolerantly and lights up the moment Greenfield
    /// sends a shown note; rating + creation wait on the server
    /// (docs/server-needs/p15-community-notes.md, migration 152).
    var communityNotesRead = true
    var communityNotesRate = false
    var communityNotesCreate = false

    /// Production defaults from repository contracts (N3C/N4A docs). Live VPS re-audit may widen.
    static let production = PostBackendCapabilities()

    /// Live-verified comment collection. List GET confirmed 2026-09-16 against api.modula.digital.
    enum CommentPaths {
        static func list(postID: String) -> String {
            "/v1/posts/\(escape(postID))/comments?limit=30"
        }

        static func create(postID: String) -> String {
            "/v1/posts/\(escape(postID))/comments"
        }

        static func delete(commentID: String) -> String {
            "/v1/comments/\(escape(commentID))"
        }

        private static func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
        }
    }

    /// P15: Community Notes endpoints (docs/server-needs/p15-community-notes.md).
    enum CommunityNotePaths {
        static func list(postID: String) -> String {
            "/v1/posts/\(escape(postID))/community-notes"
        }

        static func create(postID: String) -> String {
            "/v1/posts/\(escape(postID))/community-notes"
        }

        static func rate(noteID: String) -> String {
            "/v1/community-notes/\(escape(noteID))/ratings"
        }

        static func display(postID: String) -> String {
            "/v1/posts/\(escape(postID))/community-notes/display"
        }

        static func eligibility() -> String {
            "/v1/community-notes/eligibility"
        }

        private static func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
        }
    }
}
