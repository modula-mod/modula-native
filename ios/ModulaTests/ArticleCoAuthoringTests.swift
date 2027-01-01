import XCTest
@testable import Modula

/// A-N6: decoding and role rules for article co-authoring, against the
/// documented A-S6 contract (see ArticleCoAuthoring.swift).
final class ArticleCoAuthoringTests: XCTestCase {

    private func profileJSON(id: String, handle: String, name: String) -> JSONValue {
        .object([
            "id": .string(id),
            "handle": .string(handle),
            "displayName": .string(name)
        ])
    }

    func testCoAuthorEntryDecoding() {
        let entry: JSONValue = .object([
            "id": .string("row-1"),
            "status": .string("invited"),
            "profile": profileJSON(id: "profile-1", handle: "ana", name: "Ana Pop")
        ])
        let decoded = ArticleCoAuthoring.coAuthor(entry)
        XCTAssertEqual(decoded?.id, "row-1")
        XCTAssertEqual(decoded?.profile.handle, "ana")
        XCTAssertEqual(decoded?.status, .invited)
        XCTAssertTrue(decoded?.countsAgainstCap == true)
    }

    func testPayloadDecodesCapAndStatuses() {
        let value: JSONValue = .object([
            "maxCoAuthors": .number(5),
            "coAuthors": .array([
                .object(["status": .string("accepted"), "profile": profileJSON(id: "p1", handle: "ana", name: "Ana Pop")]),
                .object(["status": .string("declined"), "profile": profileJSON(id: "p2", handle: "dan", name: "Dan Ion")])
            ])
        ])
        let payload = ArticleCoAuthoring.payload(value)
        XCTAssertEqual(payload.maxCoAuthors, 5)
        XCTAssertEqual(payload.accepted.map(\.profile.handle), ["ana"])
        XCTAssertEqual(payload.activeCount, 1)
        XCTAssertFalse(payload.capReached)
    }

    func testCapReachedCountsInvitedAndAcceptedOnly() {
        let payload = ArticleCoAuthorsPayload(
            coAuthors: [
                ArticleCoAuthor(id: "1", profile: SocialAuthor(id: "p1", handle: "ana", displayName: "Ana Pop", avatarURL: nil), status: .invited, invitedAt: nil),
                ArticleCoAuthor(id: "2", profile: SocialAuthor(id: "p2", handle: "dan", displayName: "Dan Ion", avatarURL: nil), status: .declined, invitedAt: nil)
            ],
            maxCoAuthors: 1
        )
        XCTAssertTrue(payload.capReached)
    }

    func testArticleDTOCarriesAcceptedCoAuthorsForByline() {
        let articleJSON: JSONValue = .object([
            "title": .string("Written together"),
            "excerpt": .string("An excerpt"),
            "coAuthors": .array([
                .object(["profile": profileJSON(id: "p1", handle: "ana", name: "Ana Pop")])
            ])
        ])
        let article = SocialArticle(json: articleJSON)
        XCTAssertEqual(article?.coAuthors.count, 1)
        // DTO entries carry no status of their own: the DTO only ever
        // carries accepted co-authors, so they decode as accepted.
        XCTAssertEqual(article?.coAuthors.first?.status, .accepted)
    }

    func testVersionConflictDetection() {
        XCTAssertTrue(ArticleCoAuthoring.isVersionConflict(APIError.rejected(409, "VERSION_CONFLICT")))
        XCTAssertTrue(ArticleCoAuthoring.isVersionConflict(APIError.rejected(409, "CONFLICT")))
        XCTAssertFalse(ArticleCoAuthoring.isVersionConflict(APIError.rejected(403, "FORBIDDEN")))
        XCTAssertFalse(ArticleCoAuthoring.isVersionConflict(APIError.invalidResponse))
    }

    func testDraftConversionRebuildsMarkupAndFlagsUnsupportedBlocks() {
        let article = SocialArticle(
            title: "Together",
            subtitle: nil,
            headerImage: nil,
            blocks: [
                .paragraph(spans: [SocialArticleSpan(text: "Hello ", bold: false), SocialArticleSpan(text: "world", bold: true)]),
                .heading(level: 2, spans: [SocialArticleSpan(text: "Section")]),
                .list(ordered: false, items: [[SocialArticleSpan(text: "One")]])
            ]
        )
        XCTAssertEqual(ArticleCoAuthoring.unsupportedRemoteKinds(in: article), ["lists"])
        let draft = SocialArticleDraft.editing(postID: "post-1", audience: "public", article: article)
        XCTAssertEqual(draft.title, "Together")
        XCTAssertEqual(draft.blocks.first?.text, "Hello **world**")
        XCTAssertEqual(draft.blocks.count, 2, "The list block is dropped from the editing copy; saving is refused while it exists (see ArticleRemoteContext.unsupportedNote).")
    }

    func testVersionExtraction() {
        XCTAssertEqual(ArticleCoAuthoring.version(from: .object(["article": .object(["version": .number(7)])])), 7)
        XCTAssertEqual(ArticleCoAuthoring.version(from: .object(["version": .number(3)])), 3)
        XCTAssertNil(ArticleCoAuthoring.version(from: .object([:])))
    }
}
