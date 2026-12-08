import Foundation

/// Year in Review / Recap ("Moments" module) — P20.
///
/// Contract: server PR 362 (merged, migration 159) —
/// `packages/api-contracts/src/recap.ts` (YearRecapDto, RecapCard) and
/// `services/greenfield-api/src/app/register-recap-routes.ts`:
///
///     GET    /v1/me/recap/:year        (authenticated, generate-or-read)
///     POST   /v1/me/recap/:year/share  (create or rotate the share token;
///                                       returns the full DTO with the token)
///     DELETE /v1/me/recap/:year/share  (revoke)
///     GET    /v1/recap/share/:token    (public read; the token is the
///                                       capability)
///
/// The DTO is structured, not presentation-shaped: each card is a per-kind
/// payload (yearInNumbers carries raw counts, topPosts carries post refs,
/// mostPlayed carries Gubic game ids + genres, and so on). The decoder
/// below maps each structured card onto the presentation card the viewer
/// renders (title / value / subtitle / stats / badge), so the view layer
/// stays dumb. Rules honoured from the contract:
///  - at most 13 cards, server order preserved; the client caps at 13 too;
///  - empty cards are omitted server-side — a card whose payload decodes
///    to nothing renderable is dropped here rather than shown blank;
///  - unknown kinds are dropped (a structured payload this build does not
///    understand cannot be rendered honestly as a generic card);
///  - "most-listened" does not exist: the Modula mapping is mostPlayed
///    (Gubic sessions), exactly as the server contract states;
///  - share links exist only once a share token has been created via the
///    POST share route; the public read URL is the share URL.
enum RecapCardKind: String, Hashable, Sendable {
    case yearInNumbers
    case topPosts
    case topMolibooMoments
    case mostPlayed
    case topReel
    case topReaction
    case biggestFans
    case firsts
    case monthlyRhythm
    case topHashtags
    case milestones
    case streaks
    case mostViewed
    /// Client-only: the profile entry card's gradient, never decoded.
    case cover
    case unknown

    init(parsing raw: String?) {
        self = RecapCardKind(rawValue: raw ?? "") ?? .unknown
    }

    /// SF Symbol for the card.
    var symbol: String {
        switch self {
        case .yearInNumbers: return "chart.bar"
        case .topPosts: return "doc.text"
        case .topMolibooMoments: return "pawprint"
        case .mostPlayed: return "gamecontroller"
        case .topReel: return "film"
        case .topReaction: return "heart"
        case .biggestFans: return "rosette"
        case .firsts: return "flag"
        case .monthlyRhythm: return "calendar"
        case .topHashtags: return "number"
        case .milestones: return "medal"
        case .streaks: return "flame"
        case .mostViewed: return "eye"
        case .cover: return "sparkles"
        case .unknown: return "rectangle.stack"
        }
    }
}

/// One label/value pair on a presentation card.
struct RecapStat: Hashable, Sendable {
    let label: String
    let value: String
}

/// One presentation recap card, mapped from a structured server card by
/// `YearRecapDecoder`. The viewer renders only what is present.
struct RecapCard: Identifiable, Hashable, Sendable {
    let id: String
    let kind: RecapCardKind
    let title: String
    let subtitle: String?
    let value: String?
    let label: String?
    let imageURL: URL?
    /// Deep link target for top-post cards (the leading post).
    let postID: String?
    /// e.g. "Top fan" on a biggest-fans card.
    let badge: String?
    let stats: [RecapStat]
}

/// A whole year recap for the signed-in user (YearRecapDto).
struct YearRecap: Hashable, Sendable {
    /// Server caps at 13 (YouTube Recap 2026 model); the decoder enforces it too.
    static let maxCards = 13

    let accountId: String?
    let year: Int
    /// False while the year is still running (the snapshot refreshes).
    let complete: Bool
    let generatedAt: String?
    let cardCount: Int
    let shareToken: String?
    let shareCreatedAt: String?
    let cards: [RecapCard]

    var title: String { "Your \(year) in Review" }

    /// The public share link, present only after a share token has been
    /// created (POST /v1/me/recap/:year/share). The URL is the server's
    /// public read route for the token.
    var shareURL: URL? {
        guard let shareToken, !shareToken.isEmpty else { return nil }
        return URL(string: "https://api.modula.digital/v1/recap/share/\(shareToken)")
    }
}

enum YearRecapDecoder {
    static func recap(from value: JSONValue) -> YearRecap? {
        guard let year = value["year"]?.int else { return nil }
        let cards = (value["cards"]?.array ?? []).enumerated().compactMap { index, card in
            self.card(from: card, index: index)
        }.prefix(YearRecap.maxCards)
        return YearRecap(
            accountId: value["accountId"]?.string,
            year: year,
            complete: value["complete"]?.bool ?? false,
            generatedAt: value["generatedAt"]?.string,
            cardCount: value["cardCount"]?.int ?? cards.count,
            shareToken: value["shareToken"]?.string,
            shareCreatedAt: value["shareCreatedAt"]?.string,
            cards: Array(cards)
        )
    }

    /// Maps one structured server card to a presentation card. Returns nil
    /// for unknown kinds and for payloads with nothing renderable.
    static func card(from value: JSONValue, index: Int) -> RecapCard? {
        let kind = RecapCardKind(parsing: value["kind"]?.string)
        func make(
            title: String,
            subtitle: String? = nil,
            value: String? = nil,
            label: String? = nil,
            postID: String? = nil,
            badge: String? = nil,
            stats: [RecapStat] = []
        ) -> RecapCard? {
            guard !title.isEmpty else { return nil }
            return RecapCard(
                id: "\(kind.rawValue)-\(index)",
                kind: kind,
                title: title,
                subtitle: subtitle,
                value: value,
                label: label,
                imageURL: nil,
                postID: postID,
                badge: badge,
                stats: stats
            )
        }
        func num(_ key: String) -> Int { value[key]?.int ?? 0 }
        func stat(_ label: String, _ number: Int) -> RecapStat {
            RecapStat(label: label, value: format(number))
        }

        switch kind {
        case .yearInNumbers:
            return make(
                title: "Your year in numbers",
                value: format(num("posts")),
                label: "posts shared",
                stats: [
                    stat("Posts", num("posts")),
                    stat("Reactions received", num("reactionsReceived")),
                    stat("Comments received", num("commentsReceived")),
                    stat("Comments written", num("commentsWritten")),
                    stat("Followers gained", num("followersGained")),
                    stat("Games played", num("gamesPlayed")),
                ]
            )
        case .topPosts:
            let posts = value["posts"]?.array ?? []
            guard let first = posts.first else { return nil }
            var stats: [RecapStat] = [
                RecapStat(label: "Likes", value: format(first["likeCount"]?.int ?? 0)),
                RecapStat(label: "Replies", value: format(first["replyCount"]?.int ?? 0)),
                RecapStat(label: "Reposts", value: format(first["repostCount"]?.int ?? 0)),
            ]
            if posts.count > 1 {
                stats.append(RecapStat(label: "Top posts", value: "\(posts.count)"))
            }
            return make(
                title: "Your top post",
                subtitle: first["excerpt"]?.string,
                postID: first["postId"]?.string,
                stats: stats
            )
        case .topMolibooMoments:
            var stats: [RecapStat] = [stat("Longest care streak (days)", num("longestCareStreakDays"))]
            for entry in (value["careByAction"]?.array ?? []).prefix(2) {
                if let action = entry["action"]?.string {
                    stats.append(RecapStat(label: "\(action.capitalized) days", value: format(entry["days"]?.int ?? 0)))
                }
            }
            return make(
                title: "Moliboo moments",
                subtitle: value["molibooName"]?.string.map { "A year with \($0)" },
                value: num("longestCareStreakDays") > 0 ? "\(num("longestCareStreakDays"))-day care streak" : nil,
                stats: stats
            )
        case .mostPlayed:
            let games = value["games"]?.array ?? []
            guard let top = games.first else { return nil }
            return make(
                title: "Most played",
                subtitle: "Your most-played Gubic games",
                value: format(top["sessions"]?.int ?? 0),
                label: "sessions of \(top["genre"]?.string ?? "games")",
                stats: games.prefix(4).map {
                    RecapStat(label: $0["genre"]?.string ?? "Game", value: "\(format($0["sessions"]?.int ?? 0)) sessions")
                }
            )
        case .topReel:
            return make(
                title: "Your top reel",
                subtitle: value["caption"]?.string,
                stats: [
                    stat("Likes", num("likeCount")),
                    stat("Replies", num("replyCount")),
                ]
            )
        case .topReaction:
            var stats: [RecapStat] = []
            if let given = value["mostGiven"], given["reactionType"]?.string != nil {
                stats.append(RecapStat(label: "Most given: \(given["reactionType"]?.string ?? "")", value: format(given["count"]?.int ?? 0)))
            }
            if let received = value["mostReceived"], received["reactionType"]?.string != nil {
                stats.append(RecapStat(label: "Most received: \(received["reactionType"]?.string ?? "")", value: format(received["count"]?.int ?? 0)))
            }
            guard !stats.isEmpty else { return nil }
            return make(title: "Top reactions", stats: stats)
        case .biggestFans:
            let fans = value["fans"]?.array ?? []
            guard let top = fans.first else { return nil }
            return make(
                title: "Your biggest fans",
                subtitle: top["handle"]?.string.map { "@\($0)" },
                badge: (value["topFanBadge"]?.bool ?? false) ? "Top fan" : nil,
                stats: fans.prefix(4).map {
                    RecapStat(label: $0["handle"]?.string.map { "@\($0)" } ?? "A fan", value: format($0["total"]?.int ?? 0))
                }
            )
        case .firsts:
            var stats: [RecapStat] = []
            if let handle = value["firstFollowerHandle"]?.string {
                stats.append(RecapStat(label: "First follower", value: "@\(handle)"))
            }
            if let born = value["molibooBornAt"]?.string {
                stats.append(RecapStat(label: "Moliboo born", value: formatDate(born)))
            }
            return make(
                title: "Firsts",
                subtitle: value["firstPost"]?["excerpt"]?.string,
                postID: value["firstPost"]?["postId"]?.string,
                stats: stats
            )
        case .monthlyRhythm:
            let months = (value["months"]?.array ?? [])
                .filter { ($0["posts"]?.int ?? 0) > 0 }
                .sorted { ($0["posts"]?.int ?? 0) > ($1["posts"]?.int ?? 0) }
            guard !months.isEmpty else { return nil }
            return make(
                title: "Your rhythm",
                subtitle: "Your busiest months",
                stats: months.prefix(6).map {
                    RecapStat(label: monthName($0["month"]?.int ?? 0), value: format($0["posts"]?.int ?? 0))
                }
            )
        case .topHashtags:
            let tags = value["hashtags"]?.array ?? []
            guard !tags.isEmpty else { return nil }
            return make(
                title: "Top hashtags",
                stats: tags.prefix(6).map {
                    RecapStat(label: "#\($0["tag"]?.string ?? "")", value: format($0["count"]?.int ?? 0))
                }
            )
        case .milestones:
            let list = value["milestones"]?.array ?? []
            guard let top = list.last ?? list.first else { return nil }
            return make(
                title: "Milestones",
                value: format(top["followers"]?.int ?? 0),
                label: "followers",
                stats: list.prefix(4).map {
                    RecapStat(label: "Followers", value: format($0["followers"]?.int ?? 0))
                }
            )
        case .streaks:
            return make(
                title: "Streaks",
                value: num("longestPostingStreakDays") > 0 ? "\(num("longestPostingStreakDays")) days" : nil,
                label: "longest posting streak",
                stats: [
                    stat("Posting streak (days)", num("longestPostingStreakDays")),
                    stat("Care streak (days)", num("longestCareStreakDays")),
                ]
            )
        case .mostViewed:
            var label: String? = nil
            if let since = value["viewTrackingSince"]?.string {
                label = "Views tracked since \(formatDate(since))"
            }
            return make(
                title: "Most viewed",
                value: format(num("totalViews")),
                label: label ?? "total views",
                stats: [
                    stat("Views", num("totalViews")),
                    stat("Reach", num("reach")),
                ]
            )
        case .cover, .unknown:
            return nil
        }
    }

    // MARK: Formatting

    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_GB")
        return formatter
    }()

    static func format(_ number: Int) -> String {
        numberFormatter.string(from: NSNumber(value: number)) ?? "\(number)"
    }

    private static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    static func monthName(_ month: Int) -> String {
        monthNames.indices.contains(month - 1) ? monthNames[month - 1] : "Month \(month)"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.locale = Locale(identifier: "en_GB")
        return formatter
    }()

    static func formatDate(_ raw: String) -> String {
        guard let date = ModulaISODate.parse(raw) else { return raw }
        return dateFormatter.string(from: date)
    }
}
