import Foundation

protocol PublishingRepository: Sendable {
    func publish(_ draft: CreationDraft) async throws -> SocialPost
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
            let value: JSONValue = try await client.authenticatedJSON("POST", path: "/v1/posts", body: body)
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
}
