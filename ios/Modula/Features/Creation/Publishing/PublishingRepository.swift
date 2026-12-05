import Foundation

protocol PublishingRepository: Sendable {
    func publish(_ draft: CreationDraft) async throws -> SocialPost
    /// P13: creates a scheduled post instead of publishing immediately. The draft
    /// must carry `scheduledAt`; the same body (plus `scheduledAt`) goes to
    /// `POST /v1/posts` and the server publishes it at that time.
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
        case .post, .photo, .video, .carousel, .audio:
            let body = CreationPayloadEncoder.postBody(from: draft)
            let value: JSONValue = try await client.authenticatedJSON("POST", path: "/v1/posts", body: body)
            let payload = value["post"] ?? value
            guard let post = SocialPayloadDecoder.post(payload) else {
                throw APIError.invalidResponse
            }
            return post
        case .story, .reel, .link, .poll, .movie:
            throw APIError.unavailable(
                capabilities.unavailableReason[draft.kind] ?? "Publishing isn’t available yet."
            )
        }
    }

    /// P13: same endpoint as publish, with `scheduledAt` in the body (see
    /// `CreationPayloadEncoder.postBody`). The guard is deliberately strict: if the
    /// server answers without a scheduled post — e.g. a build that does not know
    /// `scheduledAt` yet — this throws instead of returning, so the caller keeps the
    /// draft and the user sees "Scheduling isn’t available yet" rather than a post
    /// that went out immediately by accident.
    func schedule(_ draft: CreationDraft) async throws -> ScheduledPost {
        guard capabilities.scheduledPublish, let scheduledAt = draft.scheduledAt else {
            throw APIError.unavailable("Scheduling isn’t available yet.")
        }
        guard PostSchedulePolicy.isValid(scheduledAt) else {
            throw APIError.rejected(400, "SCHEDULED_AT_INVALID")
        }
        switch draft.kind {
        case .post, .photo, .video, .carousel, .audio:
            let body = CreationPayloadEncoder.postBody(from: draft)
            let value: JSONValue = try await client.authenticatedJSON("POST", path: "/v1/posts", body: body)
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
                scheduledAt: draft.scheduledAt ?? Date().addingTimeInterval(3_600),
                status: "scheduled",
                audience: draft.audience.greenfieldValue
            )
        case .failure:
            throw APIError.rejected(500, "PUBLISH_FAILED")
        case .rejected(let status, let code):
            throw APIError.rejected(status, code)
        }
    }
}
