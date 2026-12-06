import Foundation

// MARK: - P15: Community Notes ("Context" module)
//
// X Community Notes model: crowdsourced context on misleading posts. A note is
// shown on a post only when raters across viewpoints agree it is helpful — that
// bridging decision is made on the server; the client renders what the server
// sends and never promotes a note on its own.
// Server contract (endpoints, payloads, limits): docs/server-needs/p15-community-notes.md
// (server migration 152). Rating + creation are gated on
// `PostBackendCapabilities.communityNotesRate` / `.communityNotesCreate` and flip
// to true once Greenfield ships the endpoints — the same honest-capability
// pattern as `pollVote`.

/// How a viewer rates a note. X's three-way scale.
enum CommunityNoteRating: String, Hashable, Sendable, CaseIterable {
    case helpful
    case somewhatHelpful = "somewhat_helpful"
    case notHelpful = "not_helpful"

    /// Wire value the server expects.
    var wireValue: String { rawValue }

    var label: String {
        switch self {
        case .helpful: return "Helpful"
        case .somewhatHelpful: return "Somewhat helpful"
        case .notHelpful: return "Not helpful"
        }
    }

    init?(parsing raw: String) {
        switch raw {
        case "helpful": self = .helpful
        case "somewhat_helpful", "somewhatHelpful", "somewhat": self = .somewhatHelpful
        case "not_helpful", "notHelpful", "not": self = .notHelpful
        default: return nil
        }
    }
}

/// Server-side bridging outcome for a note.
enum CommunityNoteStatus: Hashable, Sendable {
    /// Shown: raters across viewpoints agreed the note is helpful.
    case helpful
    case needsMoreRatings
    case notHelpful
    case unknown

    init(parsing raw: String?) {
        switch raw?.lowercased() {
        case "helpful", "currently_rated_helpful", "shown": self = .helpful
        case "needs_more_ratings", "needs-more-ratings", "pending": self = .needsMoreRatings
        case "not_helpful", "currently_rated_not_helpful": self = .notHelpful
        default: self = .unknown
        }
    }
}

struct CommunityNote: Identifiable, Hashable, Sendable {
    let id: String
    let text: String
    let authorName: String?
    let createdAt: Date?
    let status: CommunityNoteStatus
    var helpfulCount: Int
    var somewhatHelpfulCount: Int
    var notHelpfulCount: Int
    var viewerRating: CommunityNoteRating?
    let sources: [URL]

    var totalRatings: Int { helpfulCount + somewhatHelpfulCount + notHelpfulCount }

    /// The bridging rule, as the server reports it: only a note the server marks
    /// helpful (or explicitly shown) is displayed. Anything else stays invisible,
    /// however many ratings it has.
    var isShown: Bool {
        if let shown = shownFlag { return shown }
        return status == .helpful
    }

    /// Raw `shown` flag when the server sends one; nil means "derive from status".
    private let shownFlag: Bool?

    init(
        id: String,
        text: String,
        authorName: String? = nil,
        createdAt: Date? = nil,
        status: CommunityNoteStatus = .unknown,
        helpfulCount: Int = 0,
        somewhatHelpfulCount: Int = 0,
        notHelpfulCount: Int = 0,
        viewerRating: CommunityNoteRating? = nil,
        sources: [URL] = [],
        shown: Bool? = nil
    ) {
        self.id = id
        self.text = text
        self.authorName = authorName
        self.createdAt = createdAt
        self.status = status
        self.helpfulCount = helpfulCount
        self.somewhatHelpfulCount = somewhatHelpfulCount
        self.notHelpfulCount = notHelpfulCount
        self.viewerRating = viewerRating
        self.sources = sources
        self.shownFlag = shown
    }

    /// Optimistic local rating: moves the viewer between buckets. The server is
    /// the source of truth; the card rolls back when the request fails.
    func withRating(_ rating: CommunityNoteRating?) -> CommunityNote {
        var copy = self
        switch copy.viewerRating {
        case .helpful: copy.helpfulCount = max(0, copy.helpfulCount - 1)
        case .somewhatHelpful: copy.somewhatHelpfulCount = max(0, copy.somewhatHelpfulCount - 1)
        case .notHelpful: copy.notHelpfulCount = max(0, copy.notHelpfulCount - 1)
        case nil: break
        }
        switch rating {
        case .helpful: copy.helpfulCount += 1
        case .somewhatHelpful: copy.somewhatHelpfulCount += 1
        case .notHelpful: copy.notHelpfulCount += 1
        case nil: break
        }
        copy.viewerRating = rating
        return copy
    }

    init?(json value: JSONValue) {
        guard let id = value["id"]?.string ?? value["noteId"]?.string ?? value["note_id"]?.string else { return nil }
        let text = (value["text"]?.string ?? value["body"]?.string ?? value["content"]?.string)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text, !text.isEmpty else { return nil }
        let ratings = value["ratings"] ?? value["ratingCounts"] ?? value["counts"]
        let authorName = value["author"]?["displayName"]?.string
            ?? value["author"]?["name"]?.string
            ?? value["authorName"]?.string
            ?? value["author_name"]?.string
        let sources: [URL] = (value["sources"]?.array ?? value["sourceUrls"]?.array ?? []).compactMap { item in
            let raw = item.string ?? item["url"]?.string
            return raw.flatMap(URL.init(string:))
        }
        self.init(
            id: id,
            text: text,
            authorName: authorName,
            createdAt: SocialPayloadDecoder.decodeDate(
                value["createdAt"]?.string ?? value["created_at"]?.string ?? value["updatedAt"]?.string
            ),
            status: CommunityNoteStatus(parsing: value["status"]?.string),
            helpfulCount: value["helpfulCount"]?.int ?? value["helpful_count"]?.int
                ?? ratings?["helpful"]?.int ?? ratings?["helpfulCount"]?.int ?? 0,
            somewhatHelpfulCount: value["somewhatHelpfulCount"]?.int ?? value["somewhat_helpful_count"]?.int
                ?? ratings?["somewhatHelpful"]?.int ?? ratings?["somewhat_helpful"]?.int ?? 0,
            notHelpfulCount: value["notHelpfulCount"]?.int ?? value["not_helpful_count"]?.int
                ?? ratings?["notHelpful"]?.int ?? ratings?["not_helpful"]?.int ?? 0,
            viewerRating: (value["viewerRating"]?.string ?? value["viewer_rating"]?.string
                ?? value["myRating"]?.string).flatMap(CommunityNoteRating.init(parsing:)),
            sources: sources,
            shown: value["shown"]?.bool ?? value["isShown"]?.bool ?? value["visible"]?.bool
        )
    }
}

/// Contributor bar for writing notes, from `GET /v1/community-notes/eligibility`.
struct CommunityNoteEligibility: Hashable, Sendable {
    let canContribute: Bool
    let reasons: [String]
    let minimumAccountAgeDays: Int

    var userFacingReason: String? {
        guard !canContribute else { return nil }
        if reasons.contains("account-too-new") {
            return "Your account needs to be at least \(minimumAccountAgeDays) days old to add Community Notes."
        }
        if reasons.contains("account-not-active") {
            return "Your account needs to be active to add Community Notes."
        }
        return "You can't add Community Notes yet."
    }

    init(canContribute: Bool, reasons: [String], minimumAccountAgeDays: Int) {
        self.canContribute = canContribute
        self.reasons = reasons
        self.minimumAccountAgeDays = minimumAccountAgeDays
    }

    init?(json value: JSONValue) {
        guard let canContribute = value["canContribute"]?.bool ?? value["can_contribute"]?.bool else { return nil }
        self.init(
            canContribute: canContribute,
            reasons: value["reasons"]?.array?.compactMap { $0.string } ?? [],
            minimumAccountAgeDays: value["minimumAccountAgeDays"]?.int ?? value["minimum_account_age_days"]?.int ?? 7
        )
    }
}
