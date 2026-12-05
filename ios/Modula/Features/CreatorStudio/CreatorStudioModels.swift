import Foundation

/// Shared loading for the Inspiration section: trending topics from the
/// Discover dashboard and Week Summary news from the feeds API. Both calls
/// are cheap idempotent GETs; the home preview and the detail screen load
/// independently. Failures return empty lists — the callers render the
/// honest empty state rather than stale data.
enum CreatorStudioInspirationData {
    static func loadTopics(client: GreenfieldClient) async -> [DiscoverTopic] {
        (try? await GreenfieldDiscoverRepository(client: client).dashboard().topics) ?? []
    }

    static func loadNews(client: GreenfieldClient, limit: Int = 5) async -> [NewsItem] {
        guard let page = try? await GreenfieldFeedsRepository(client: client).items(feedID: "week-summary", cursor: nil) else {
            return []
        }
        return Array(page.items.compactMap { item in
            guard case .news(let news) = item.payload else { return nil }
            return news
        }.prefix(limit))
    }
}
