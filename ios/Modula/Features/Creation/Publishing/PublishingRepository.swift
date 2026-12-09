import Foundation

protocol PublishingRepository: Sendable {
    func publish(_ draft: CreationDraft) async throws -> SocialPost
    /// P13: creates a scheduled post on the server (`POST /v1/me/scheduled-posts`,
    /// migration 151). The draft must carry `scheduledAt` (local-only intent);
    /// the wire body carries `publishAt` plus the draft's stable idempotency key,
    /// so a retried schedule cannot double-post. The server answers with the
    /// created post in state `pending`.
    func schedule(_ draft: CreationDraft) async throws -> ScheduledPost
}

struct GreenfieldPublishingRepository: PublishingRepository {
    var client: GreenfieldClient
    var capabilities: CreationCapabilities

    func publish(_ draft: CreationDraft) async throws -> SocialPost {
        guard capabilities.canPublish(draft.kind) else {
            throw APIError.unavailable(
                capabilities.unavailableReason[draft.kind] ?? "Publishing isn’t available yet."
            )
        }
        switch draft.kind {
        // P6: a poll post is a text post — the poll itself is attached by the studio
        // after the post exists (the server takes polls on a separate endpoint).
        case .post, .photo, .video, .carousel, .audio, .poll:
            let body = CreationPayloadEncoder.postBody(from: draft)
            // Company Pages §3: post create is one of the two routes
            // that resolve `X-Acting-Actor` server-side. The draft's
            // recorded acting actor wins; a nil one falls back to the
            // client's current acting context (nil again = primary,
            // no header sent).
            let value: JSONValue = try await client.authenticatedJSON("POST", path: "/v1/posts", body: body, actingActorId: draft.actingActorId)
            let payload = value["post"] ?? value
            guard let post = SocialPayloadDecoder.post(payload) else {
                throw APIError.invalidResponse
            }
            return post
        case .story, .reel, .link, .movie:
            throw APIError.unavailable(
                capabilities.unavailableReason[draft.kind] ?? "Publishing isn’t available yet."
            )
        }
    }

    /// P13: the server contract is POST /v1/me/scheduled-posts with `publishAt`
    /// (see `CreationPayloadEncoder.scheduleBody`). The old shape — `scheduledAt`
    /// on POST /v1/posts — published immediately: the server silently ignored
    /// the field. Under the new shape the server returns `state: 'pending'`,
    /// and anything else is treated as a failure so the draft is kept.
    func schedule(_ draft: CreationDraft) async throws -> ScheduledPost {
        guard capabilities.scheduledPublish, draft.scheduledAt != nil else {
            throw APIError.unavailable("Scheduling isn’t available yet.")
        }
        guard let scheduledAt = draft.scheduledAt, capabilities.schedulePolicy.isValid(scheduledAt) else {
            throw APIError.rejected(400, "SCHEDULED_AT_INVALID")
        }
        // B1: a draft carrying a poll cannot be scheduled — the server's
        // scheduled-posts contract has no poll field (server #368), so the
        // poll would be silently dropped. Refuse with the same unavailable
        // error the .poll kind gets below, so the draft is kept and the user
        // sees the failure instead of a silent loss.
        guard draft.poll == nil else {
            throw APIError.unavailable(
                capabilities.unavailableReason[.poll] ?? "Scheduling isn't available yet."
            )
        }
        switch draft.kind {
        case .post, .photo, .video, .carousel, .audio:
            guard let body = CreationPayloadEncoder.scheduleBody(from: draft) else {
                throw APIError.unavailable("Scheduling isn’t available yet.")
            }
            let value: JSONValue = try await client.authenticatedJSON("POST", path: "/v1/me/scheduled-posts", body: body)
            guard let scheduled = ScheduledPost.decode(value), scheduled.isPending else {
                throw APIError.unavailable("Scheduling isn’t available yet.")
            }
            return scheduled
        case .story, .reel, .link, .poll, .movie:
            throw APIError.unavailable(
                capabilities.unavailableReason[draft.kind] ?? "Scheduling isn’t available yet."
            )
        }
    }
}

struct MockPublishingRepository: PublishingRepository {
    enum Behavior: Sendable {
        case success(SocialPost)
        case failure
        case rejected(Int, String)
    }

    var behavior: Behavior

    func publish(_ draft: CreationDraft) async throws -> SocialPost {
        _ = draft
        switch behavior {
        case .success(let post):
            return post
        case .failure:
            throw APIError.rejected(500, "PUBLISH_FAILED")
        case .rejected(let status, let code):
            throw APIError.rejected(status, code)
        }
    }

    func schedule(_ draft: CreationDraft) async throws -> ScheduledPost {
        switch behavior {
        case .success:
            return ScheduledPost(
                id: UUID().uuidString,
                text: draft.trimmedText,
                publishAt: draft.scheduledAt ?? Date().addingTimeInterval(3_600),
                state: .pending,
                version: 1,
                publishedPostId: nil,
                failureReason: nil,
                attempts: 0,
                feed: "following",
                audience: draft.audience.greenfieldValue,
                replyPermission: nil,
                publishToAtproto: false
            )
        case .failure:
            throw APIError.rejected(500, "PUBLISH_FAILED")
        case .rejected(let status, let code):
            throw APIError.rejected(status, code)
        }
    }
}
