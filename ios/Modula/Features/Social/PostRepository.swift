import Foundation

protocol PostRepository: Sendable {
    func post(id: SocialPostID) async throws -> SocialPost
    func like(postID: SocialPostID) async throws
    func unlike(postID: SocialPostID) async throws
    func save(postID: SocialPostID) async throws
    func unsave(postID: SocialPostID) async throws
    func repost(postID: SocialPostID) async throws
    func unrepost(postID: SocialPostID) async throws
    func recordShare(postID: SocialPostID) async throws
    func comments(postID: SocialPostID, cursor: String?) async throws -> CommentPage
    func createComment(postID: SocialPostID, text: String, parentID: SocialCommentID?) async throws -> SocialComment
    func createComment(postID: SocialPostID, text: String, parentID: SocialCommentID?, media: [JSONValue]) async throws -> SocialComment
    func deleteComment(commentID: SocialCommentID) async throws
    func editPost(postID: SocialPostID, text: String) async throws -> SocialPost
    func deletePost(postID: SocialPostID) async throws
    func communityNotes(postID: SocialPostID) async throws -> [CommunityNote]
    func displayNote(postID: SocialPostID) async throws -> CommunityNote?
    func communityNoteEligibility() async throws -> CommunityNoteEligibility
    func rateCommunityNote(noteID: String, rating: CommunityNoteRating) async throws -> CommunityNote
    func createCommunityNote(postID: SocialPostID, text: String, sources: [URL]) async throws -> CommunityNote
}

actor GreenfieldPostRepository: PostRepository {
    private let client: GreenfieldClient
    let capabilities: PostBackendCapabilities

    init(client: GreenfieldClient, capabilities: PostBackendCapabilities = .production) {
        self.client = client
        self.capabilities = capabilities
    }

    func post(id: SocialPostID) async throws -> SocialPost {
        let value = try await client.json("GET", path: "/v1/posts/\(Self.pathEscaped(id))")
        let payload = value["post"] ?? value
        guard let post = SocialPayloadDecoder.post(payload) else {
            throw APIError.invalidResponse
        }
        return post
    }

    func like(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/posts/\(Self.pathEscaped(postID))/like",
            body: .object([:])
        )
    }

    func unlike(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/posts/\(Self.pathEscaped(postID))/like",
            body: nil
        )
    }

    func setReaction(postID: SocialPostID, reaction: SocialReaction?) async throws -> JSONValue {
        try await client.authenticatedJSON(
            reaction == nil ? "DELETE" : "PUT",
            path: "/v1/posts/\(Self.pathEscaped(postID))/reaction",
            body: reaction.map { .object(["type": .string($0.rawValue)]) }
        )
    }

    /// GET /v1/posts/:postId/reactions → `{viewerReaction, total, byType}` (greenfield ReactionService).
    func reactionSummary(postID: SocialPostID) async throws -> JSONValue {
        try await client.json("GET", path: "/v1/posts/\(Self.pathEscaped(postID))/reactions")
    }

    func replies(commentID: SocialCommentID, postID: SocialPostID) async throws -> [SocialComment] {
        let value = try await client.json("GET", path: "/v1/comments/\(Self.pathEscaped(commentID))/replies")
        return SocialPayloadDecoder.commentPage(from: value, postID: postID).items
    }

    func save(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/posts/\(Self.pathEscaped(postID))/save",
            body: .object([:])
        )
    }

    func unsave(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/posts/\(Self.pathEscaped(postID))/save",
            body: nil
        )
    }

    func repost(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/posts/\(Self.pathEscaped(postID))/repost",
            body: .object([:])
        )
    }

    func unrepost(postID: SocialPostID) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/posts/\(Self.pathEscaped(postID))/repost",
            body: nil
        )
    }

    func recordShare(postID: SocialPostID) async throws {
        guard capabilities.shareReceipt else { return }
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/posts/\(Self.pathEscaped(postID))/share",
            body: .object([:])
        )
    }

    func comments(postID: SocialPostID, cursor: String?) async throws -> CommentPage {
        guard capabilities.commentsList else {
            throw APIError.unavailable("Comments are not available yet.")
        }
        var path = PostBackendCapabilities.CommentPaths.list(postID: postID)
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        let value: JSONValue = try await client.json("GET", path: path)
        return SocialPayloadDecoder.commentPage(from: value, postID: postID)
    }

    func createComment(postID: SocialPostID, text: String, parentID: SocialCommentID?) async throws -> SocialComment {
        try await createComment(postID: postID, text: text, parentID: parentID, media: [])
    }

    /// `media` items: `{type: "attachment", attachmentId}` (uploaded via /v1/attachments) or `{type: "gif", …}`.
    func createComment(postID: SocialPostID, text: String, parentID: SocialCommentID?, media: [JSONValue]) async throws -> SocialComment {
        try await createComment(postID: postID, text: text, parentID: parentID, media: media, quotedCommentID: nil)
    }

    func createComment(postID: SocialPostID, text: String, parentID: SocialCommentID?, media: [JSONValue], quotedCommentID: SocialCommentID?) async throws -> SocialComment {
        guard capabilities.commentsCreate else {
            throw APIError.unavailable("Commenting is not available yet.")
        }
        var body: [String: JSONValue] = ["text": .string(text)]
        if !media.isEmpty { body["media"] = .array(media) }
        if let quotedCommentID, parentID == nil { body["quotedCommentId"] = .string(quotedCommentID) }
        let path = parentID.map { "/v1/comments/\(Self.pathEscaped($0))/replies" }
            ?? PostBackendCapabilities.CommentPaths.create(postID: postID)
        // Company Pages §3: comment create and reply are the other two
        // routes that resolve `X-Acting-Actor` server-side; the header
        // carries the client's current acting actor (none = primary).
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: path,
            body: .object(body),
            actingActorId: nil
        )
        let payload = value["comment"] ?? value
        if let decoded = SocialPayloadDecoder.comment(payload, fallbackPostID: postID) {
            return decoded
        }
        // Optimistic identity if envelope is acknowledgment-only.
        return SocialComment(
            id: value["id"]?.string ?? UUID().uuidString,
            postID: postID,
            author: nil,
            createdAt: Date(),
            editedAt: nil,
            text: text,
            parentID: parentID,
            replyCount: 0,
            liked: false,
            likeCount: 0,
            isPending: false
        )
    }

    /// P6: vote on a post poll; returns the poll with fresh tallies. Only called when
    /// `capabilities.pollVote` is on. Live contract (migration 137, verified 2026-12-04):
    /// POST /v1/posts/:id/poll/vote with a single `optionId` — the old PUT + `optionIds`
    /// shape 404s, the route never existed that way. The endpoint returns the poll DTO,
    /// not a post.
    func votePostPoll(postID: SocialPostID, optionID: String) async throws -> SocialPostPoll {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/posts/\(Self.pathEscaped(postID))/poll/vote",
            body: .object(["optionId": .string(optionID)])
        )
        guard let poll = SocialPostPoll(json: value) else { throw APIError.invalidResponse }
        return poll
    }

    /// P6: read a post's poll (GET /v1/posts/:id/poll). Returns nil when the post has no
    /// poll. The server never embeds the poll in post payloads, so feed posts only gain
    /// their poll through this fetch (post detail) or at creation time (composer).
    func fetchPostPoll(postID: SocialPostID) async throws -> SocialPostPoll? {
        do {
            let value: JSONValue = try await client.json("GET", path: "/v1/posts/\(Self.pathEscaped(postID))/poll")
            return SocialPostPoll(json: value)
        } catch let error as APIError {
            // No poll on this post (or the post is gone): not an error for the caller.
            if case .rejected(_, "NOT_FOUND") = error { return nil }
            throw error
        }
    }

    /// P6: attach a poll to an already-created post (POST /v1/posts/:id/poll). X model:
    /// 2-4 options of at most 25 characters, open 5 minutes to 7 days, one vote per
    /// person with no changes, results after voting. A 409 CONFLICT means the poll is
    /// already there (a retried publish whose first attempt landed): read it back
    /// instead of failing.
    func createPostPoll(postID: SocialPostID, poll: PollDraft) async throws -> SocialPostPoll {
        let options = poll.options
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let question = poll.question.trimmingCharacters(in: .whitespacesAndNewlines)
        // Cap at 167h, not 168h: the server rejects closesAt more than 7 days out,
        // and a Mac clock even slightly ahead of the server would trip it at exactly 7 days.
        let hours = min(max(poll.durationHours, 1), 167)
        let closesAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(TimeInterval(hours * 3600)))
        var body: [String: JSONValue] = [
            "options": .array(options.map(JSONValue.string)),
            "closesAt": .string(closesAt),
            "allowVoteChanges": .bool(false),
            "resultsVisibility": .string("afterVote"),
        ]
        if !question.isEmpty { body["question"] = .string(question) }
        do {
            let value: JSONValue = try await client.authenticatedJSON(
                "POST",
                path: "/v1/posts/\(Self.pathEscaped(postID))/poll",
                body: .object(body)
            )
            guard let created = SocialPostPoll(json: value) else { throw APIError.invalidResponse }
            return created
        } catch let error as APIError {
            if case .rejected(409, "CONFLICT") = error, let existing = try? await fetchPostPoll(postID: postID) {
                return existing
            }
            throw error
        }
    }

    /// P15: notes on a post (all statuses; the card renders only the shown one).
    /// The list endpoint returns `{ data: [Note] }`.
    func communityNotes(postID: SocialPostID) async throws -> [CommunityNote] {
        let value: JSONValue = try await client.json("GET", path: PostBackendCapabilities.CommunityNotePaths.list(postID: postID))
        let root = value["data"] ?? value
        if let items = root.array {
            return items.compactMap(CommunityNote.init(json:))
        }
        // Display shape `{ note: {...} }` is also accepted.
        if let single = root["note"].flatMap(CommunityNote.init(json:)) {
            return [single]
        }
        let items = root["notes"]?.array ?? root["items"]?.array ?? []
        return items.compactMap(CommunityNote.init(json:))
    }

    /// P15: the single shown note for a post (`{ data: { note, summary } }`),
    /// or nil when no note is shown yet.
    func displayNote(postID: SocialPostID) async throws -> CommunityNote? {
        let value: JSONValue = try await client.json("GET", path: PostBackendCapabilities.CommunityNotePaths.display(postID: postID))
        let root = value["data"] ?? value
        return root["note"].flatMap(CommunityNote.init(json:))
    }

    /// P15: whether this account may write notes (`{ data: {...} }`).
    func communityNoteEligibility() async throws -> CommunityNoteEligibility {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: PostBackendCapabilities.CommunityNotePaths.eligibility())
        let root = value["data"] ?? value
        guard let eligibility = CommunityNoteEligibility(json: root) else { throw APIError.invalidResponse }
        return eligibility
    }

    /// P15: rate a note; returns the note with fresh counts and `viewerRating`.
    /// Only called when `capabilities.communityNotesRate` is on.
    func rateCommunityNote(noteID: String, rating: CommunityNoteRating) async throws -> CommunityNote {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: PostBackendCapabilities.CommunityNotePaths.rate(noteID: noteID),
            body: .object(["rating": .string(rating.wireValue)])
        )
        let payload = value["data"] ?? value["note"] ?? value
        guard let note = CommunityNote(json: payload) else { throw APIError.invalidResponse }
        return note
    }

    /// P15: write a note on a post; returns the created note (usually not shown
    /// yet — it needs more ratings first). Only called when
    /// `capabilities.communityNotesCreate` is on.
    func createCommunityNote(postID: SocialPostID, text: String, sources: [URL]) async throws -> CommunityNote {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: PostBackendCapabilities.CommunityNotePaths.create(postID: postID),
            body: .object([
                "body": .string(text),
                "sources": .array(sources.map { .string($0.absoluteString) }),
            ])
        )
        let payload = value["data"] ?? value["note"] ?? value
        guard let note = CommunityNote(json: payload) else { throw APIError.invalidResponse }
        return note
    }

    /// Vote (or clear with nil) on a comment poll; returns the comment with fresh tallies.
    func voteCommentPoll(commentID: SocialCommentID, postID: SocialPostID, option: Int?) async throws -> SocialComment? {
        let value: JSONValue = try await client.authenticatedJSON(
            "PUT",
            path: CommentPollVote.path(commentID: commentID),
            body: CommentPollVote.body(optionIndex: option)
        )
        return SocialPayloadDecoder.comment(value["comment"] ?? value, fallbackPostID: postID)
    }

    /// Post authors pin one top-level comment.
    func setCommentPinned(commentID: SocialCommentID, postID: SocialPostID, pinned: Bool) async throws -> SocialComment? {
        let value: JSONValue = try await client.authenticatedJSON(
            pinned ? "PUT" : "DELETE",
            path: "/v1/comments/\(Self.pathEscaped(commentID))/pin",
            body: pinned ? .object([:]) : nil
        )
        return SocialPayloadDecoder.comment(value["comment"] ?? value, fallbackPostID: postID)
    }

    func setCommentReaction(commentID: SocialCommentID, type: String?) async throws {
        let path = "/v1/comments/\(Self.pathEscaped(commentID))/reaction"
        if let type {
            let _: JSONValue = try await client.authenticatedJSON("PUT", path: path, body: .object(["type": .string(type)]))
        } else {
            let _: JSONValue = try await client.authenticatedJSON("DELETE", path: path, body: nil)
        }
    }

    func reportPost(postID: SocialPostID, category: ModulaReportCategory) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/reports",
            body: ModulaReportCategory.body(targetType: "post", targetID: postID, category: category)
        )
    }

    func reportComment(commentID: SocialCommentID, category: ModulaReportCategory) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/reports",
            body: ModulaReportCategory.body(targetType: "comment", targetID: commentID, category: category)
        )
    }

    func deleteComment(commentID: SocialCommentID) async throws {
        guard capabilities.commentsDelete else {
            throw APIError.unavailable("Deleting comments is not available yet.")
        }
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: PostBackendCapabilities.CommentPaths.delete(commentID: commentID),
            body: nil
        )
    }

    func editPost(postID: SocialPostID, text: String) async throws -> SocialPost {
        guard capabilities.editOwnPost else {
            throw APIError.unavailable("Editing posts is not available yet.")
        }
        let value: JSONValue = try await client.authenticatedJSON(
            "PATCH",
            path: "/v1/posts/\(Self.pathEscaped(postID))",
            body: .object(["text": .string(text)])
        )
        let payload = value["post"] ?? value
        guard let post = SocialPayloadDecoder.post(payload) else {
            throw APIError.invalidResponse
        }
        return post
    }

    func deletePost(postID: SocialPostID) async throws {
        guard capabilities.deleteOwnPost else {
            throw APIError.unavailable("Deleting posts is not available yet.")
        }
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/posts/\(Self.pathEscaped(postID))",
            body: nil
        )
    }

    /// Find 210a: GET /v1/posts/:postId/quotes. Authenticated only on the
    /// server (social:read), so this goes through authenticatedJSON, never
    /// the anonymous path. A server without the route throws
    /// APIError.routeNotFound; a live route 404s identically for a missing,
    /// private, blocked or hidden original. Callers keep those apart.
    func quotes(postID: SocialPostID, cursor: String?) async throws -> PostQuotePage {
        var path = "/v1/posts/\(Self.pathEscaped(postID))/quotes?limit=20"
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        let value: JSONValue = try await client.authenticatedJSON("GET", path: path)
        return PostQuotePage.decode(from: value)
    }

    nonisolated private static func pathEscaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}

extension APIError {
    static func unavailable(_ message: String) -> APIError {
        .rejected(501, "UNAVAILABLE")
    }
}
