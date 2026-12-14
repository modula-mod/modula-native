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
            // recorded identity decides, nil included: nil is the
            // primary actor explicitly, never whoever the client is
            // acting as when this runs — a primary post queued offline
            // must not go out under a company or page switched to
            // before the retry. The draft's account binds it too.
            let value: JSONValue = try await client.authenticatedJSON(
                "POST", path: "/v1/posts", body: body,
                boundActingActorId: draft.actingActorId,
                expectedAccountID: draft.accountID
            )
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
        // B1/I11: a draft carrying a poll cannot be scheduled — the
        // server's scheduled-posts contract has no poll field and rejects
        // unknown fields, so the poll would be silently dropped. The
        // validator refuses this in the composer, with copy that names the
        // poll, before any media uploads; this guard is defence in depth
        // for a caller that skipped it. APIError.unavailable carries no
        // copy of its own, which is why the honest sentence must live in
        // validation rather than only here.
        // The scheduled-posts route sends no acting header and the
        // server does not resolve one there, so a non-primary draft
        // would silently schedule as the primary identity. Fail
        // closed here as well as in the composer guard.
        guard draft.actingActorId?.isEmpty != false else {
            throw APIError.unavailable(ComposerIdentityGuard.Problem.scheduledAsNonPrimary.message)
        }
        guard draft.poll == nil, draft.kind != .poll else {
            throw APIError.unavailable(CreationValidation.pollCannotBeScheduled.accessibilityHint)
        }
        switch draft.kind {
        case .post, .photo, .video, .carousel, .audio:
            guard let body = CreationPayloadEncoder.scheduleBody(from: draft) else {
                throw APIError.unavailable("Scheduling isn’t available yet.")
            }
            let value: JSONValue = try await client.authenticatedJSON("POST", path: "/v1/me/scheduled-posts", body: body)
            guard let scheduled = ScheduledPost.decode(value), scheduled.isPending else {
                // The request reached the server and the answer is unusable,
                // so the outcome is unknown, not a known refusal.
                throw APIError.invalidResponse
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
