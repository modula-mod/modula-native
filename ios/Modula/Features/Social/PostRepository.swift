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
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: path,
            body: .object(body)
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

    /// Round 11: vote on a post poll; returns the post with fresh tallies. Only called when
    /// `capabilities.pollVote` is on.
    func votePostPoll(postID: SocialPostID, optionIDs: [String]) async throws -> SocialPost {
        let value: JSONValue = try await client.authenticatedJSON(
            "PUT",
            path: "/v1/posts/\(Self.pathEscaped(postID))/poll/vote",
            body: .object(["optionIds": .array(optionIDs.map(JSONValue.string))])
        )
        guard let post = SocialPayloadDecoder.post(value["post"] ?? value) else { throw APIError.invalidResponse }
        return post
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

    func reportComment(commentID: SocialCommentID, category: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/reports",
            body: .object(["targetType": .string("comment"), "targetId": .string(commentID), "category": .string(category)])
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

    nonisolated private static func pathEscaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}

extension APIError {
    static func unavailable(_ message: String) -> APIError {
        .rejected(501, "UNAVAILABLE")
    }
}
