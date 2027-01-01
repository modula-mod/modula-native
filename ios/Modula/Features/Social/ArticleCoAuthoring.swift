import SwiftUI

// A-N6: article co-authoring (native UI for server slice A-S6).
//
// Contract (A-S6, branch feat/articles-s6-coauthoring-1225 — still in
// flight when this was built, so this file is written against the
// documented contract and the PR flags the dependency):
//
//   GET    /v1/posts/:postId/co-authors
//          -> { coAuthors: [entry], maxCoAuthors: Int? }
//          entry = { id?, status: invited|accepted|declined,
//                    profile|author: <profile DTO>, invitedAt? }
//   POST   /v1/posts/:postId/co-authors            { profileId }
//          Owner only: invite. The server enforces its max-co-authors cap.
//   DELETE /v1/posts/:postId/co-authors/:coAuthorId
//          Owner only: remove (also cancels a pending invitation).
//   POST   /v1/posts/:postId/co-authors/:coAuthorId/accept
//   POST   /v1/posts/:postId/co-authors/:coAuthorId/decline
//          The invited person answers for their own entry.
//   GET    /v1/me/article-collaborations
//          -> { items: [{ post: <post DTO>, status, coAuthorId? }] }
//          Everything shared with the signed-in person, invitations
//          included — this is the invitation discovery surface (see the
//          note on ArticleSharedWithYouView).
//   PATCH  /v1/posts/:postId/article (pre-existing P12 route)
//          Accepted co-authors may edit with expectedVersion locking;
//          ONLY the owner publishes, changes audience or deletes — the
//          UI mirrors that: co-authors never see those controls.
//
// The article DTO and the feed/profile summary DTO both carry the
// ACCEPTED co-authors as `coAuthors`, decoded in SocialArticle and
// rendered as the byline (ArticleBylineView).
//
// No notification plumbing: the Activity timeline's kind set
// (Features/Activity/ActivityModels.swift) has no co-author invitation
// kind and A-S6 had not landed a server type when this was built, so
// invitations are surfaced on the article surfaces themselves — the
// reader shows an invitation banner to the invitee, and "Shared with
// you" (article editor footer) lists invitations and shared articles.
// Nothing here pretends a notification exists.

// MARK: - Models

enum ArticleCoAuthorStatus: String, Hashable, Sendable {
    case invited, accepted, declined, unknown

    init(parsing raw: String?) {
        switch raw?.lowercased() {
        case "invited", "pending": self = .invited
        case "accepted": self = .accepted
        case "declined": self = .declined
        default: self = .unknown
        }
    }

    var label: String {
        switch self {
        case .invited: return "Invited"
        case .accepted: return "Co-author"
        case .declined: return "Declined"
        case .unknown: return "Co-author"
        }
    }
}

/// One co-author row on an article: who, and where the invitation stands.
struct ArticleCoAuthor: Identifiable, Hashable, Sendable {
    /// The server row id when it sent one; otherwise the profile id.
    /// Mutation routes address the row by this id.
    let id: String
    let profile: SocialAuthor
    let status: ArticleCoAuthorStatus
    let invitedAt: Date?

    var isAccepted: Bool { status == .accepted }
    /// Rows that occupy one of the server's co-author places.
    var countsAgainstCap: Bool { status == .invited || status == .accepted }
}

struct ArticleCoAuthorsPayload: Hashable, Sendable {
    let coAuthors: [ArticleCoAuthor]
    /// The server's cap, only when the server stated it. The UI never
    /// invents a number: no stated cap, no cap claim — the server still
    /// enforces its own limit and its refusal is shown as-is.
    let maxCoAuthors: Int?

    var accepted: [ArticleCoAuthor] { coAuthors.filter(\.isAccepted) }
    var activeCount: Int { coAuthors.filter(\.countsAgainstCap).count }
    var capReached: Bool {
        guard let maxCoAuthors else { return false }
        return activeCount >= maxCoAuthors
    }
}

/// One row of GET /v1/me/article-collaborations: a post shared with the
/// signed-in person, plus their own standing on it.
struct ArticleCollaboration: Identifiable, Hashable, Sendable {
    let post: SocialPost
    let status: ArticleCoAuthorStatus
    /// The viewer's own co-author row id, when the payload carried it.
    let coAuthorID: String?
    var id: String { post.id }
}

/// The signed-in person's standing on one article, resolved from the
/// post's ownership plus the co-author list — never guessed.
enum ArticleViewerRole: Equatable, Sendable {
    /// The article's owner (primary identity): full control.
    case owner
    /// An accepted co-author: may edit the article body only.
    case coAuthor
    /// Invited, not yet answered.
    case invited
    case none

    var canEditArticle: Bool { self == .owner || self == .coAuthor }
    /// Publish, audience and delete stay the owner's alone (server rule).
    var canManageArticle: Bool { self == .owner }
}

// MARK: - Decoding + shared helpers

enum ArticleCoAuthoring {
    /// Decodes one co-author entry. `fallbackStatus` covers payloads
    /// that carry no status of their own: the article DTOs carry only
    /// accepted co-authors, so their entries decode as accepted.
    static func coAuthor(_ value: JSONValue, fallbackStatus: ArticleCoAuthorStatus = .unknown) -> ArticleCoAuthor? {
        let profileValue = value["profile"] ?? value["author"] ?? value["user"] ?? value["coAuthorProfile"] ?? value
        guard let profile = SocialPayloadDecoder.author(profileValue) else { return nil }
        let status: ArticleCoAuthorStatus = value["status"]?.string.map { ArticleCoAuthorStatus(parsing: $0) } ?? fallbackStatus
        let rowID = value["id"]?.string ?? value["coAuthorId"]?.string ?? value["co_author_id"]?.string
        return ArticleCoAuthor(
            id: rowID ?? profile.id,
            profile: profile,
            status: status,
            invitedAt: SocialPayloadDecoder.decodeDate(value["invitedAt"]?.string ?? value["createdAt"]?.string)
        )
    }

    static func coAuthors(_ value: JSONValue?, fallbackStatus: ArticleCoAuthorStatus = .unknown) -> [ArticleCoAuthor] {
        (value?.array ?? []).compactMap { coAuthor($0, fallbackStatus: fallbackStatus) }
    }

    static func payload(_ value: JSONValue) -> ArticleCoAuthorsPayload {
        let root = value["coAuthors"] != nil || value["maxCoAuthors"] != nil ? value : (value["data"] ?? value)
        let items = root["coAuthors"]?.array ?? root["items"]?.array ?? root.array ?? []
        return ArticleCoAuthorsPayload(
            coAuthors: items.compactMap { coAuthor($0) },
            maxCoAuthors: root["maxCoAuthors"]?.int ?? value["maxCoAuthors"]?.int
        )
    }

    static func collaborations(_ value: JSONValue) -> [ArticleCollaboration] {
        let root = value["data"] ?? value
        let items = root["items"]?.array ?? root["collaborations"]?.array ?? root.array ?? []
        return items.compactMap { item in
            let postValue = item["post"] ?? item
            guard let post = SocialPayloadDecoder.post(postValue) else { return nil }
            let statusRaw = item["status"]?.string ?? item["coAuthorStatus"]?.string ?? item["co_author_status"]?.string
            return ArticleCollaboration(
                post: post,
                status: ArticleCoAuthorStatus(parsing: statusRaw),
                coAuthorID: item["coAuthorId"]?.string ?? item["coAuthor"]?["id"]?.string
            )
        }
    }

    /// The article version in a full-article or PATCH response, wherever
    /// the envelope kept it.
    static func version(from value: JSONValue) -> Int? {
        value["version"]?.int
            ?? value["article"]?["version"]?.int
            ?? value["post"]?["article"]?["version"]?.int
    }

    /// A refused save because the article moved on: HTTP 409 or a
    /// conflict-flavoured error code. Anything else is shown as itself.
    static func isVersionConflict(_ error: Error) -> Bool {
        guard let apiError = error as? APIError else { return false }
        switch apiError {
        case .rejected(let status, let code):
            return status == 409 || code.contains("CONFLICT") || code.contains("VERSION")
        case .reasonRejected(let status, let code, _):
            return status == 409 || code.contains("CONFLICT") || code.contains("VERSION")
        default:
            return false
        }
    }

    /// Block kinds the article editor cannot represent yet (its block
    /// menu has no list or code block — audit §2.5; A-N2 owns adding
    /// them). Editing an article that contains one here would drop it
    /// on save, so remote editing refuses honestly instead.
    static func unsupportedRemoteKinds(in article: SocialArticle) -> [String] {
        var kinds: [String] = []
        for block in article.blocks {
            switch block {
            case .list: if !kinds.contains("lists") { kinds.append("lists") }
            case .code: if !kinds.contains("code blocks") { kinds.append("code blocks") }
            default: break
            }
        }
        return kinds
    }
}

extension AppEnvironment {
    /// True when `author` is the signed-in person in any standing the
    /// ownership resolver recognises (primary, acting, owned identity,
    /// page role) — the same inputs PostOwnership resolves from, so a
    /// co-author row is matched to the viewer exactly the way a post
    /// author is.
    func isViewer(_ author: SocialAuthor) -> Bool {
        PostOwnership.resolve(
            author: author,
            accountID: auth.account?.accountId,
            primaryHandle: auth.account?.primaryHandle,
            actingActorID: actingActor.actingActorId,
            actingHandle: actingActor.actingHandle ?? actingActor.actingProfile?.handle,
            owned: identities.secondaryIdentities.map { (actorID: $0.actorId, handle: $0.handle) },
            pages: actingActor.pages.map { (actorID: $0.actorId, handle: $0.handle) }
        ) != .other
    }

    /// The viewer's role on an article: owner first (the primary
    /// identity only — publish/audience/delete are the owner's alone),
    /// then their own co-author row, if any.
    func articleViewerRole(for post: SocialPost, coAuthors: [ArticleCoAuthor]) -> ArticleViewerRole {
        if postOwnership(for: post) == .primary { return .owner }
        if let own = coAuthors.first(where: { isViewer($0.profile) }) {
            switch own.status {
            case .accepted: return .coAuthor
            case .invited: return .invited
            case .declined, .unknown: return .none
            }
        }
        return .none
    }
}

// MARK: - Repository

struct ArticleCoAuthorRepository {
    let client: GreenfieldClient

    func coAuthors(postID: String) async throws -> ArticleCoAuthorsPayload {
        let value = try await client.authenticatedJSON("GET", path: "/v1/posts/\(Self.escaped(postID))/co-authors")
        return ArticleCoAuthoring.payload(value)
    }

    func invite(postID: String, profileID: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/posts/\(Self.escaped(postID))/co-authors",
            body: .object(["profileId": .string(profileID)])
        )
    }

    func remove(postID: String, coAuthorID: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/posts/\(Self.escaped(postID))/co-authors/\(Self.escaped(coAuthorID))",
            body: nil
        )
    }

    func respond(postID: String, coAuthorID: String, accept: Bool) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/posts/\(Self.escaped(postID))/co-authors/\(Self.escaped(coAuthorID))/\(accept ? "accept" : "decline")",
            body: .object([:])
        )
    }

    func sharedWithMe() async throws -> [ArticleCollaboration] {
        let value = try await client.authenticatedJSON("GET", path: "/v1/me/article-collaborations")
        return ArticleCoAuthoring.collaborations(value)
    }

    /// The full article plus its current version, for the remote editor.
    func fullArticle(postID: String) async throws -> (article: SocialArticle, version: Int?) {
        let value = try await client.authenticatedJSON("GET", path: "/v1/posts/\(Self.escaped(postID))/article")
        guard let article = SocialArticle(json: value["article"] ?? value), !article.isSummaryOnly else {
            throw APIError.invalidResponse
        }
        return (article, ArticleCoAuthoring.version(from: value))
    }

    private static func escaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}

// MARK: - Draft conversion for remote editing

extension [SocialArticleSpan] {
    /// Rebuilds the editor's light markup from spans (**bold**, _italic_)
    /// — the inverse of SocialArticleSpan.parse(markup:). Underline,
    /// strikethrough and links have no editor markup and do not survive
    /// a trip through the editor; that is the editor's pre-existing
    /// limit, not one this slice adds.
    var markupText: String {
        map { span in
            if span.bold { return "**\(span.text)**" }
            if span.italic { return "_\(span.text)_" }
            return span.text
        }.joined()
    }
}

extension SocialArticleDraft {
    /// A local editing copy of a published article, for the remote
    /// editor (owner or accepted co-author). List and code blocks are
    /// dropped from the copy — ArticleCoAuthoring.unsupportedRemoteKinds
    /// names them and the editor refuses to save while they exist, so
    /// the dropped blocks can never be lost on the server by saving
    /// from here.
    static func editing(postID: String, audience: String?, article: SocialArticle) -> SocialArticleDraft {
        let blocks: [ArticleDraftBlock] = article.blocks.compactMap { block in
            let id = UUID().uuidString
            switch block {
            case .paragraph(let spans):
                return ArticleDraftBlock(id: id, kind: "paragraph", text: spans.markupText, image: nil)
            case .heading(let level, let spans):
                return ArticleDraftBlock(id: id, kind: "heading\(min(max(level, 1), 3))", text: spans.markupText, image: nil)
            case .quote(let spans):
                return ArticleDraftBlock(id: id, kind: "quote", text: spans.markupText, image: nil)
            case .divider:
                return ArticleDraftBlock(id: id, kind: "divider", text: "", image: nil)
            case .image(let media, let caption):
                return ArticleDraftBlock(
                    id: id, kind: "image", text: caption ?? "",
                    image: ArticleDraftImage(
                        id: media.id, fileName: nil, altText: media.altText ?? "",
                        remoteAttachmentID: media.id, remoteURLString: media.url?.absoluteString
                    )
                )
            case .list, .code:
                return nil
            }
        }
        let headerImage: ArticleDraftImage? = article.headerImage.map { media in
            ArticleDraftImage(
                id: media.id, fileName: nil, altText: media.altText ?? "",
                // The full-article DTO resolves the header through
                // headerImageUrl and gives the media the placeholder id
                // "header" — that is not an attachment id, so it is not
                // sent back as one; a real attachment id is kept.
                remoteAttachmentID: media.id == "header" ? nil : media.id,
                remoteURLString: media.url?.absoluteString
            )
        }
        return SocialArticleDraft(
            id: postID,
            mode: .article,
            longPostText: "",
            title: article.title,
            subtitle: article.subtitle ?? "",
            headerImage: headerImage,
            blocks: blocks.isEmpty ? [ArticleDraftBlock(id: UUID().uuidString, kind: "paragraph", text: "", image: nil)] : blocks,
            audience: audience ?? "public",
            updatedAt: Date()
        )
    }
}

/// What the remote editor needs beyond the draft itself.
struct ArticleRemoteContext: Sendable {
    let postID: String
    let isOwner: Bool
    var version: Int?
    /// Block kinds present in the fetched article that this editor
    /// cannot represent; saving is refused while non-empty.
    var unsupportedKinds: [String]

    var unsupportedNote: String? {
        guard !unsupportedKinds.isEmpty else { return nil }
        return "This article contains \(unsupportedKinds.joined(separator: " and ")), which this editor can't edit yet. Editing here would drop them, so saving is off — they stay safe in the published article."
    }
}

/// Identifiable hand-off for presenting the remote editor.
struct ArticleEditorContext: Identifiable {
    let id = UUID()
    let post: SocialPost
    let article: SocialArticle
    let version: Int?
    let isOwner: Bool

    var remoteContext: ArticleRemoteContext {
        ArticleRemoteContext(
            postID: post.id,
            isOwner: isOwner,
            version: version,
            unsupportedKinds: ArticleCoAuthoring.unsupportedRemoteKinds(in: article)
        )
    }
}
