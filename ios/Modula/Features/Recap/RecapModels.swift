import Foundation

/// Year in Review / Recap ("Moments" module) — P20.
///
/// Contract (FEATURES.md §12 P20, YouTube Recap 2026 model: up to 13 cards,
/// 6-year scrapbook, top-fan badge). The server side is built in parallel by
/// the sibling server agent (migration 155, branch `server/p20-recap`):
///
///     GET /v1/recap/{year}   (authenticated)
///
///     {
///       "year": 2026,
///       "generatedAt": "2026-12-01T00:00:00.000Z",
///       "available": true,
///       "shareUrl": "https://modula.digital/recap/2026/<handle>",
///       "cards": [
///         {
///           "id": "cover",
///           "kind": "cover",
///           "title": "Your 2026 in Review",
///           "subtitle": "A year of you, on Modula",
///           "value": "2026",
///           "label": "Your year",
///           "imageUrl": "https://…",
///           "postId": "<post id, top-post cards only>",
///           "badge": "Top 5,000 fan",
///           "stats": [{ "label": "Posts", "value": "128" }]
///         }
///       ]
///     }
///
/// Assumptions (flagged for the coordinator — the server PR is still in
/// flight, so these are the client's reading of the §12 contract):
///  - the route is `GET /v1/recap/{year}` and it is authenticated;
///  - a 404 means "no recap for this year yet" (route not yet deployed, or
///    generation has not run) — the client shows an honest "being prepared"
///    state, never invented numbers;
///  - `available: false` is honoured the same way as a 404;
///  - cards are capped at 13 server-side; the client also caps at 13 and
///    drops any card that fails to decode rather than rendering a blank;
///  - unknown card kinds render as a generic title/value card, so a new
///    server kind never breaks the viewer;
///  - "most-listened" is the audio/listening card from the §12 scope
///    (top posts, top Moliboo moments, most-listened, year in numbers).
enum RecapCardKind: String, Hashable, Sendable {
    case cover
    case topPost = "top-post"
    case molibooMoment = "moliboo-moment"
    case yearInNumbers = "year-in-numbers"
    case mostListened = "most-listened"
    case topFan = "top-fan"
    case scrapbook
    case unknown

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "cover": self = .cover
        case "top-post": self = .topPost
        case "moliboo-moment": self = .molibooMoment
        case "year-in-numbers": self = .yearInNumbers
        case "most-listened": self = .mostListened
        case "top-fan": self = .topFan
        case "scrapbook": self = .scrapbook
        default: self = .unknown
        }
    }

    /// SF Symbol for the card, used when the server sends no image.
    var symbol: String {
        switch self {
        case .cover: return "sparkles"
        case .topPost: return "doc.text"
        case .molibooMoment: return "pawprint"
        case .yearInNumbers: return "chart.bar"
        case .mostListened: return "headphones"
        case .topFan: return "rosette"
        case .scrapbook: return "photo.on.rectangle.angled"
        case .unknown: return "rectangle.stack"
        }
    }
}

/// One label/value pair on a year-in-numbers card.
struct RecapStat: Hashable, Sendable {
    let label: String
    let value: String
}

/// One recap card. Every field except `id`, `kind` and `title` is optional:
/// the server decides per kind what a card carries, and the viewer renders
/// only what is present.
struct RecapCard: Identifiable, Hashable, Sendable {
    let id: String
    let kind: RecapCardKind
    let title: String
    let subtitle: String?
    let value: String?
    let label: String?
    let imageURL: URL?
    /// Deep link target for top-post cards.
    let postID: String?
    /// e.g. "Top 5,000 fan" on a top-fan card.
    let badge: String?
    let stats: [RecapStat]
}

/// A whole year recap for the signed-in user.
struct YearRecap: Hashable, Sendable {
    /// Server caps at 13 (YouTube Recap 2026 model); the decoder enforces it too.
    static let maxCards = 13

    let year: Int
    let generatedAt: String?
    let available: Bool
    let shareURL: URL?
    let cards: [RecapCard]

    var title: String { "Your \(year) in Review" }
}

enum YearRecapDecoder {
    static func recap(from value: JSONValue) -> YearRecap? {
        guard let year = value["year"]?.int else { return nil }
        let available = value["available"]?.bool ?? true
        let cards = (value["cards"]?.array ?? []).compactMap(card(from:)).prefix(YearRecap.maxCards)
        return YearRecap(
            year: year,
            generatedAt: value["generatedAt"]?.string,
            available: available,
            shareURL: value["shareUrl"]?.string.flatMap(URL.init(string:)),
            cards: Array(cards)
        )
    }

    static func card(from value: JSONValue) -> RecapCard? {
        guard let id = value["id"]?.string, !id.isEmpty,
              let title = value["title"]?.string, !title.isEmpty else { return nil }
        let stats = (value["stats"]?.array ?? []).compactMap { item -> RecapStat? in
            guard let label = item["label"]?.string, !label.isEmpty,
                  let statValue = item["value"]?.string, !statValue.isEmpty else { return nil }
            return RecapStat(label: label, value: statValue)
        }
        return RecapCard(
            id: id,
            kind: RecapCardKind(parsing: value["kind"]?.string),
            title: title,
            subtitle: value["subtitle"]?.string,
            value: value["value"]?.string,
            label: value["label"]?.string,
            imageURL: value["imageUrl"]?.string.flatMap(URL.init(string:)),
            postID: value["postId"]?.string,
            badge: value["badge"]?.string,
            stats: stats
        )
    }
}
