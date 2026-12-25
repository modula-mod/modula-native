import Foundation

/// The report categories Greenfield accepts, and no others
/// (moderation repository REPORT_CATEGORIES, deployed fd79f336:
/// spam, harassment, impersonation, illegal-content, privacy, other).
/// Anything else is refused with VALIDATION_FAILED -- Home's dialog
/// used to send its display strings ("Harassment or bullying") and
/// the retired glass panel offered hate / misinformation / violence,
/// so every one of those reports failed. One vocabulary for posts,
/// comments and lives, so a surface cannot invent a category again.
enum ModulaReportCategory: String, CaseIterable, Identifiable, Sendable {
    case spam, harassment, impersonation, illegalContent = "illegal-content", privacy, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .spam: "Spam or scam"
        case .harassment: "Harassment or bullying"
        case .impersonation: "Impersonation"
        case .illegalContent: "Illegal content"
        case .privacy: "Privacy concern"
        case .other: "Something else"
        }
    }

    /// A post-menu action id as a category, or nil when the id is not
    /// a report at all. "report" is the uncategorised row the live
    /// menu has always sent as other; "report:<raw>" only resolves
    /// for a category the server really accepts.
    static func postAction(_ id: String) -> ModulaReportCategory? {
        switch id {
        case "report": .other
        case "spam": .spam
        default:
            id.hasPrefix("report:")
                ? ModulaReportCategory(rawValue: String(id.dropFirst("report:".count)))
                : nil
        }
    }

    /// The POST /v1/reports body. The target is the content itself,
    /// so moderation can remove it; details stay optional.
    static func body(targetType: String, targetID: String, category: ModulaReportCategory, details: String? = nil) -> JSONValue {
        var body: [String: JSONValue] = [
            "targetType": .string(targetType),
            "targetId": .string(targetID),
            "category": .string(category.rawValue),
        ]
        if let details, !details.isEmpty { body["details"] = .string(details) }
        return .object(body)
    }
}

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
    /// POST /v1/reports, verified in the deployed Greenfield source
    /// (fd79f336, moderation repository): targetType "post" and
    /// "comment" are both accepted and the target row must exist, so a
    /// post report names the post itself -- not its author with the id
    /// buried in details, which moderation could not act on as content.
    /// Categories are exactly `ModulaReportCategory`; Settings lists
    /// /v1/reports/me. Every surface that draws these rows routes them
    /// through `PostMenuExecutor.reportAction` (posts) or the comments
    /// store, and a refused report says so, never a fake success.
    var reportPost = true
    var reportComment = true
    var muteAuthor = true
    /// Find 164: no server feed-feedback exists (Home For You is the same
    /// public ranking for everyone bar blocks/mutes), so this stays off
    /// until a durable, honoured feedback contract lands. Every menu
    /// gates its row on it through `PostFeedbackTruth` — a local hide
    /// must never be dressed up as the feed learning anything.
    var notInterested = false
    var hideLocally = true
    /// P6: POST /v1/posts/:id/poll/vote. Live in Greenfield since migration 137 (PR #338);
    /// verified live 2026-12-04 — POST vote is auth-gated, PUT 404s (the route is POST-only).
    var pollVote = true
    /// Round 11: creating quote posts (`quotedPostId` on POST /v1/posts). Quotes the API sends
    /// always render; only the composer entry point waits on this.
    var quotePostCreate = false
    /// P12: POST /v1/posts with an article payload (kind is derived
    /// server-side). The backend shipped in server PR 363 (migration 156).
    /// Step 0 verification (2026-12-25): the P12 merge baa807303 (PR 363)
    /// is an ancestor of the production deploy commit fd79f336
    /// (2026-12-15), and a live probe of GET /v1/posts/<unknown>/article
    /// returned the P12 route's own structured "Post article not found"
    /// error, distinct from the framework's generic route-404 — the
    /// routes are live in production, so publishing is on.
    var articlePublish = true
    /// P12: POST /v1/posts with kind "long" (10,000 chars). Same Step 0
    /// verification as articlePublish.
    var longPostPublish = true
    /// P12: PATCH /v1/posts/:postId/article — author-only, with
    /// expectedVersion optimistic locking. Part of the same P12 service
    /// (server PR 363) whose read route the Step 0 probe confirmed live
    /// in production.
    var articleEdit = true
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

/// Find 164A: the one place that decides which feed-feedback rows any
/// post menu may show, and the only copy a local hide may use.
///
/// The hide behind these rows is an in-memory set
/// (`PostStateStore.locallyHiddenIDs`): gone on relaunch or account
/// change, never sent to the server, and it teaches ranking nothing.
/// So "Not interested" appears only when the backend capability is
/// really on, and until a server contract honours feedback the
/// handler for either id is the same honest local hide — "hidden for
/// now", never a claim about seeing fewer posts like it.
enum PostFeedbackTruth {
    static let postHiddenForNow = "Post hidden for now"
    static let reelHiddenForNow = "Reel hidden for now"

    /// Feedback action ids, in menu order, for a post. Own posts get
    /// none. The data menu, the native Options menu and the glass
    /// overlay all read this, so they cannot drift apart again (the
    /// bug was two of the three showing "Not interested" ungated).
    static func actionIDs(isOwn: Bool, capabilities: PostBackendCapabilities) -> [String] {
        guard !isOwn else { return [] }
        var ids: [String] = []
        if capabilities.notInterested { ids.append("not-interested") }
        if capabilities.hideLocally { ids.append("hide") }
        return ids
    }
}
