import Foundation

/// Replies waiting in Creator Studio: unread comments + mentions on the
/// creator's content, from the real notifications timeline
/// (GET /v1/notifications via GreenfieldActivityRepository — the same
/// repository the Activity tab uses).
///
/// Two filtered pages are fetched (.comments and .mentions) because the
/// server has no combined filter; ActivityEventKind.isMention covers
/// comments too, so the two pages overlap and events are deduped by id.
/// Only unread events are returned, oldest first — the oldest waiting
/// reply is the most urgent; top 5. waiting counts unread across both
/// fetched pages; hasMore means a further page exists, so the count is
/// a lower bound ("N+ waiting"). Throws on failure — the caller renders
/// the error instead of an empty state.
enum CreatorStudioEngagement {
    struct LoadedReplies {
        let items: [ActivityEvent]
        let waiting: Int
        let hasMore: Bool
    }

    static func loadReplies(client: GreenfieldClient) async throws -> LoadedReplies {
        let repository = GreenfieldActivityRepository(client: client)
        async let commentsPage = repository.page(mode: .all, cursor: nil, filter: .comments)
        async let mentionsPage = repository.page(mode: .all, cursor: nil, filter: .mentions)
        let (comments, mentions) = try await (commentsPage, mentionsPage)
        var seen = Set<ActivityEventID>()
        let merged = (comments.events + mentions.events).filter { seen.insert($0.id).inserted }
        let unread = merged.filter { !$0.isRead }
        let items = Array(unread.sorted { $0.createdAt < $1.createdAt }.prefix(5))
        return LoadedReplies(
            items: items,
            waiting: unread.count,
            hasMore: comments.nextCursor != nil || mentions.nextCursor != nil
        )
    }
}
