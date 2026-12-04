import Foundation

/// One Week Summary news item (`GET /v1/feeds/week-summary/items`,
/// `kind: "news"`). Payload: `{title, sourceName, url, imageUrl,
/// publishedAt, summary}`. Decoded defensively: title + a valid http(s) url
/// are required; everything else is optional.
struct StudioNewsItem: Identifiable, Hashable, Sendable {
    /// Articles carry no stable id in the payload; the url is unique per item.
    var id: String { url.absoluteString }
    let title: String
    let sourceName: String?
    let url: URL
    let imageUrl: URL?
    let publishedAt: Date?
    let summary: String?

    static func decode(from value: JSONValue) -> StudioNewsItem? {
        guard let title = value["title"]?.string, !title.isEmpty,
              let urlString = value["url"]?.string,
              let url = URL(string: urlString),
              url.scheme == "http" || url.scheme == "https" else { return nil }
        return StudioNewsItem(
            title: title,
            sourceName: value["sourceName"]?.string ?? value["source_name"]?.string,
            url: url,
            imageUrl: (value["imageUrl"]?.string ?? value["image_url"]?.string).flatMap(URL.init(string:)),
            publishedAt: SettingsISODate.parse(value["publishedAt"]?.string ?? value["published_at"]?.string),
            summary: value["summary"]?.string
        )
    }
}

/// Shared loading for the Inspiration section: trending topics from the
/// Discover dashboard and Week Summary news from the feeds API. Both calls
/// are cheap idempotent GETs; the home preview and the detail screen load
/// independently. Failures return empty lists — the callers render the
/// honest empty state rather than stale data.
enum CreatorStudioInspirationData {
    static func loadTopics(client: GreenfieldClient) async -> [DiscoverTopic] {
        (try? await GreenfieldDiscoverRepository(client: client).dashboard().topics) ?? []
    }

    static func loadNews(client: GreenfieldClient, limit: Int = 5) async -> [StudioNewsItem] {
        guard let page = try? await GreenfieldFeedsRepository(client: client).items(feedID: "week-summary", cursor: nil) else {
            return []
        }
        return Array(page.items.compactMap { item in
            guard case .news(let news) = item.payload else { return nil }
            return news
        }.prefix(limit))
    }
}
