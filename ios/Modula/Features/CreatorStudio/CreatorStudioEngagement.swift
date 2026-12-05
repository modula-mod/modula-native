import Foundation

/// Replies waiting in Creator Studio: unread comments + mentions on the
/// creator's content, from the real notifications timeline
/// (GET /v1/notifications via GreenfieldActivityRepository — the same
/// repository the Activity tab uses).
///
/// Two filtered pages are fetched (.comments and .mentions) because the
/// server has no combined filter; ActivityEventKind.isMention covers
/// comments too, so the two pages overlap and events are deduped by id.
/// Sorted unread first, then newest first; top 5. Throws on failure — the
/// caller renders the error instead of an empty state.
enum CreatorStudioEngagement {
    static func loadReplies(client: GreenfieldClient) async throws -> [ActivityEvent] {
        let repository = GreenfieldActivityRepository(client: client)
        async let commentsPage = repository.page(mode: .all, cursor: nil, filter: .comments)
        async let mentionsPage = repository.page(mode: .all, cursor: nil, filter: .mentions)
        let (comments, mentions) = try await (commentsPage, mentionsPage)
        var seen = Set<ActivityEventID>()
        let merged = (comments.events + mentions.events).filter { seen.insert($0.id).inserted }
        return Array(merged.sorted {
            if $0.isRead != $1.isRead { return !$0.isRead }
            return $0.createdAt > $1.createdAt
        }.prefix(5))
    }
}
