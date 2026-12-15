import Foundation

// MARK: - Round 11: polls and quote posts on feed posts
//
// Both are decoded tolerantly from whatever the API sends and render only when present, so they
// light up the moment Greenfield emits them. Voting is gated on `PostBackendCapabilities.pollVote`
// (off until the vote endpoint exists — see docs/server-needs/round-11.md).

struct SocialPostPoll: Hashable, Sendable {
    struct Option: Identifiable, Hashable, Sendable {
        let id: String
        let text: String
        var votes: Int
        /// Find 405: one image per choice, when the server sends one.
        /// The server contract (docs/server-needs/x405-poll-choice-images.md)
        /// requires alt text with every image; a missing description is
        /// never invented here, the choice text carries the row.
        var imageURL: URL? = nil
        var imageAltText: String? = nil
    }

    let id: String
    let question: String?
    var options: [Option]
    var viewerVotes: Set<String>
    let allowsMultiple: Bool
    let closesAt: Date?
    let isClosedFlag: Bool

    var totalVotes: Int { options.reduce(0) { $0 + max($1.votes, 0) } }
    var hasVoted: Bool { !viewerVotes.isEmpty }

    func isClosed(now: Date = Date()) -> Bool {
        if isClosedFlag { return true }
        if let closesAt { return closesAt <= now }
        return false
    }

    /// Share of the vote, 0…1 (0 when nobody has voted yet).
    func fraction(for option: Option) -> Double {
        let total = totalVotes
        guard total > 0 else { return 0 }
        return Double(max(option.votes, 0)) / Double(total)
    }

    /// Whole-number percentages that always add up to 100 (largest-remainder rounding), so the
    /// bars never read 33 + 33 + 33.
    func percentages() -> [String: Int] {
        let total = totalVotes
        guard total > 0 else { return Dictionary(options.map { ($0.id, 0) }, uniquingKeysWith: { a, _ in a }) }
        let exact = options.map { (id: $0.id, value: Double(max($0.votes, 0)) * 100 / Double(total)) }
        var result = Dictionary(exact.map { ($0.id, Int($0.value.rounded(.down))) }, uniquingKeysWith: { a, _ in a })
        var remaining = 100 - result.values.reduce(0, +)
        for entry in exact.sorted(by: { ($0.value - $0.value.rounded(.down)) > ($1.value - $1.value.rounded(.down)) }) where remaining > 0 {
            result[entry.id, default: 0] += 1
            remaining -= 1
        }
        return result
    }

    /// Leading option ids (ties included); empty before any votes.
    var leaders: Set<String> {
        let top = options.map(\.votes).max() ?? 0
        guard top > 0 else { return [] }
        return Set(options.filter { $0.votes == top }.map(\.id))
    }

    /// Optimistic local vote (only used when the server supports voting).
    mutating func applyVote(_ optionID: String) {
        guard options.contains(where: { $0.id == optionID }) else { return }
        if !allowsMultiple {
            for previous in viewerVotes {
                if let i = options.firstIndex(where: { $0.id == previous }) { options[i].votes = max(0, options[i].votes - 1) }
            }
            viewerVotes = []
        }
        guard !viewerVotes.contains(optionID), let i = options.firstIndex(where: { $0.id == optionID }) else { return }
        options[i].votes += 1
        viewerVotes.insert(optionID)
    }

    init(id: String, question: String?, options: [Option], viewerVotes: Set<String> = [], allowsMultiple: Bool = false, closesAt: Date? = nil, isClosed: Bool = false) {
        self.id = id
        self.question = question
        self.options = options
        self.viewerVotes = viewerVotes
        self.allowsMultiple = allowsMultiple
        self.closesAt = closesAt
        self.isClosedFlag = isClosed
    }

    init?(json value: JSONValue) {
        let rawOptions = value["options"]?.array ?? value["choices"]?.array ?? []
        let parsed: [Option] = rawOptions.enumerated().compactMap { index, item in
            if let text = item.string, !text.isEmpty { return Option(id: "\(index)", text: text, votes: 0) }
            let text = item["text"]?.string ?? item["label"]?.string ?? item["title"]?.string
            guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            let id = item["id"]?.string ?? (item["id"]?.int).map(String.init) ?? "\(index)"
            // Find 405: `image: {url, altText}` is the contract; flat
            // spellings are read too so a server rename cannot blank a
            // real image. Only http(s) ever loads.
            let image = item["image"]
            let rawURL = image?["url"]?.string ?? item["imageUrl"]?.string ?? item["imageURL"]?.string ?? item["image_url"]?.string
            let url = rawURL.flatMap { URL(string: $0) }.flatMap {
                ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil
            }
            let alt = (image?["altText"]?.string ?? item["imageAltText"]?.string ?? item["image_alt_text"]?.string)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Option(
                id: id, text: text,
                votes: item["votes"]?.int ?? item["voteCount"]?.int ?? item["vote_count"]?.int ?? item["count"]?.int ?? 0,
                imageURL: url,
                imageAltText: url == nil || alt?.isEmpty != false ? nil : alt
            )
        }
        // Duplicate ids would break ForEach and the tallies: keep the first of each.
        var seen = Set<String>()
        let options = parsed.filter { seen.insert($0.id).inserted }
        guard options.count >= 2 else { return nil }
        var votes = Set<String>()
        for key in ["viewerVotes", "viewer_votes", "myVotes"] {
            for entry in value[key]?.array ?? [] {
                if let id = entry.string ?? entry.int.map(String.init) { votes.insert(id) }
            }
        }
        // Server shape (P6 PostPollDto and P4 BroadcastChannelPollDto): the
        // viewer's vote arrives as a single viewerOptionId, not viewerVote.
        // The live PostPollDto carries the viewer's choice as a single viewerOptionId.
        if let single = value["viewerVote"]?.string ?? value["viewer_vote"]?.string ?? (value["viewerVote"]?.int).map(String.init) { votes.insert(single) }
        if let single = value["viewerOptionId"]?.string ?? (value["viewerOptionId"]?.int).map(String.init) { votes.insert(single) }
        let question = value["question"]?.string ?? value["title"]?.string
        self.init(
            id: value["id"]?.string ?? "poll",
            question: question.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            options: options,
            viewerVotes: votes,
            allowsMultiple: value["multiple"]?.bool ?? value["allowsMultiple"]?.bool ?? value["multipleChoice"]?.bool ?? false,
            closesAt: SocialPayloadDecoder.decodeDate(value["closesAt"]?.string ?? value["closes_at"]?.string ?? value["endsAt"]?.string ?? value["expiresAt"]?.string),
            isClosed: value["closed"]?.bool ?? value["isClosed"]?.bool ?? false
        )
    }
}

struct SocialQuotedPost: Identifiable, Hashable, Sendable {
    let id: SocialPostID
    let author: SocialAuthor?
    let text: String?
    let createdAt: Date?
    let thumbnailURL: URL?
    let mediaCount: Int
    /// The original was deleted or is hidden from the viewer: show a tombstone, never a blank card.
    let unavailable: Bool

    init(id: SocialPostID, author: SocialAuthor?, text: String?, createdAt: Date? = nil, thumbnailURL: URL? = nil, mediaCount: Int = 0, unavailable: Bool = false) {
        self.id = id
        self.author = author
        self.text = text
        self.createdAt = createdAt
        self.thumbnailURL = thumbnailURL
        self.mediaCount = mediaCount
        self.unavailable = unavailable
    }

    init?(json value: JSONValue) {
        guard let id = value["id"]?.string ?? value["postId"]?.string else { return nil }
        let media = value["media"]?.array ?? []
        let firstMedia = media.first
        let thumb = (firstMedia?["thumbnailUrl"]?.string ?? firstMedia?["previewUrl"]?.string ?? firstMedia?["url"]?.string)
            .flatMap(URL.init(string:))
        let text = (value["text"]?.string ?? value["caption"]?.string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let unavailable = value["deleted"]?.bool == true || value["unavailable"]?.bool == true
            || value["deletedAt"]?.string != nil || value["visible"]?.bool == false
        self.init(
            id: id,
            author: value["author"].flatMap(SocialPayloadDecoder.author),
            text: (text?.isEmpty ?? true) ? nil : text,
            createdAt: SocialPayloadDecoder.decodeDate(value["createdAt"]?.string ?? value["created_at"]?.string),
            thumbnailURL: thumb,
            mediaCount: media.count,
            unavailable: unavailable
        )
    }
}

// MARK: - Find 210a: the real Quotes list

/// One page of GET /v1/posts/:postId/quotes (authenticated; server find
/// 210a). `quoteCount` is the stored counter and can honestly exceed the
/// visible items — private, blocked, muted, deleted or hidden quotes are
/// skipped server-side and never sent — so the list length is never the total.
struct PostQuotePage: Sendable, Equatable {
    var items: [SocialPost]
    var nextCursor: String?
    var hasMore: Bool
    var quoteCount: Int

    static func decode(from value: JSONValue) -> PostQuotePage {
        let payload = value["data"] ?? value
        let nextCursor = payload["nextCursor"]?.string
        return PostQuotePage(
            items: (payload["items"]?.array ?? []).compactMap(SocialPayloadDecoder.post),
            nextCursor: nextCursor,
            hasMore: payload["hasMore"]?.bool ?? (nextCursor != nil),
            quoteCount: max(payload["quoteCount"]?.int ?? 0, 0)
        )
    }
}

/// Pure list rules, tested without a view or a server.
enum PostQuotesLogic {
    enum Failure: Equatable {
        /// Non-envelope 404: the route is not on this server build yet.
        /// Deliberately NOT `APIError.isRouteNotFound`, which also matches
        /// an envelope 404 — a live route saying this post is unavailable
        /// must never read as "old server", and an old server must never
        /// read as an empty list.
        case notOnThisServer
        case postUnavailable
        case failed(String)
    }

    static func failure(for error: APIError) -> Failure {
        if error == .routeNotFound { return .notOnThisServer }
        if case .rejected(404, _) = error { return .postUnavailable }
        return .failed(error.userFacingMessage)
    }

    /// The server scans a bounded run of quote candidates per request, so
    /// a page can honestly be empty with hasMore true and a frontier
    /// cursor: everything scanned was invisible to this viewer, and older
    /// quotes remain unchecked. That is never "no quotes you can see".
    /// One user action follows at most this many pages; after that the
    /// list offers to search older quotes instead of scanning forever.
    static let maxPagesPerSearch = 5

    enum EmptyPresentation: Equatable {
        case noQuotes
        /// Only once the server says nothing remains unchecked.
        case noneVisible
        /// Empty so far, but a usable cursor leads to older quotes.
        case moreToCheck
        /// The server said more remain but gave no usable way onward
        /// (missing, empty or repeated cursor): incomplete, not empty.
        case couldNotContinue
    }

    static func canContinue(hasMore: Bool, nextCursor: String?) -> Bool {
        guard hasMore, let nextCursor else { return false }
        return !nextCursor.isEmpty
    }

    static func emptyPresentation(quoteCount: Int, hasMore: Bool, nextCursor: String?) -> EmptyPresentation {
        if hasMore {
            return canContinue(hasMore: hasMore, nextCursor: nextCursor) ? .moreToCheck : .couldNotContinue
        }
        return quoteCount > 0 ? .noneVisible : .noQuotes
    }

    /// Fetch one page, automatically following empty hasMore pages up to
    /// maxPagesPerSearch requests in total. Stops at the first page with
    /// visible items (a short page is a real page, never prefetched past),
    /// at a real end, or at the bound — in which case the returned empty
    /// page keeps its cursor so the person can search older quotes. A
    /// missing, empty or repeated cursor is dropped while hasMore stays
    /// true, so the list reads as incomplete rather than finished. Errors
    /// propagate, including from a continuation: a failed check is a
    /// failure, and an account change must never be swallowed.
    @MainActor
    static func followingEmptyPages(
        startingAt startingCursor: String?,
        fetch: @MainActor (String?) async throws -> PostQuotePage
    ) async throws -> PostQuotePage {
        var cursor = startingCursor
        var requested: Set<String> = []
        for pageNumber in 1...maxPagesPerSearch {
            if let cursor { requested.insert(cursor) }
            var page = try await fetch(cursor)
            guard page.hasMore else { return page }
            guard let next = page.nextCursor, !next.isEmpty, !requested.contains(next) else {
                page.nextCursor = nil
                return page
            }
            if !page.items.isEmpty || pageNumber == maxPagesPerSearch { return page }
            cursor = next
        }
        preconditionFailure("the bounded loop always returns its last page")
    }

    /// Append a page, dropping ids already shown (a quote created between
    /// pages can shift nothing with a cursor, but a retry can repeat one).
    static func merging(_ shown: [SocialPost], page: [SocialPost]) -> [SocialPost] {
        var seen = Set(shown.map(\.id))
        return shown + page.filter { seen.insert($0.id).inserted }
    }

    /// The honest footer: only once the list is fully loaded and the stored
    /// count is higher than what this viewer can see.
    static func showsHiddenQuotesNote(loaded: Int, quoteCount: Int, hasMore: Bool) -> Bool {
        !hasMore && quoteCount > loaded
    }

    static func countLabel(_ count: Int) -> String {
        count == 1 ? "1 quote" : "\(count) quotes"
    }
}
