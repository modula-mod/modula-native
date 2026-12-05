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
    var editOwnPost = false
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
    /// Round 11: PUT /v1/posts/:id/poll/vote. Off until Greenfield ships it — polls show results
    /// read-only meanwhile (docs/server-needs/round-11.md).
    var pollVote = false
    /// Round 11: creating quote posts (`quotedPostId` on POST /v1/posts). Quotes the API sends
    /// always render; only the composer entry point waits on this.
    var quotePostCreate = false
    /// P12: POST /v1/posts with kind "article" + article payload. Off until
    /// Greenfield ships the article type (migration 150) — the editor stays
    /// usable and saves drafts locally meanwhile.
    var articlePublish = false
    /// P12: POST /v1/posts with kind "long-post" (10,000 chars). Off until
    /// Greenfield ships it — same honest-gate pattern as articlePublish.
    var longPostPublish = false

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
}
