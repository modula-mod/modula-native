import Foundation
import XCTest
@testable import Modula

/// X screen audit finds 402, 403 and 405: audience and reply
/// permission as separate real choices, an honest comment order, and
/// one described image per poll choice on the reading side.
@MainActor
final class XAudit402403405Tests: XCTestCase {

    // MARK: 402

    func testReplyPermissionIsExactlyTheServerEnumAndFailsClosed() {
        XCTAssertEqual(
            ReplyPermissionSelection.allCases.map(\.greenfieldValue),
            ["everyone", "followers", "mentioned", "none"])
        XCTAssertEqual(ReplyPermissionSelection(greenfield: "verified"), .nobody)
        XCTAssertEqual(ReplyPermissionSelection(greenfield: "region:GB"), .nobody)
        XCTAssertEqual(ReplyPermissionSelection(greenfield: nil), .nobody)
        XCTAssertNil(ReplyPermissionSelection.known(greenfield: "Everyone"))
    }

    func testPostAndScheduleBodiesCarryTheChosenReplyLimit() throws {
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct", audience: .everyone)
        draft.text = "Hello"
        XCTAssertEqual(
            CreationPayloadEncoder.postBody(from: draft)["replyPermission"]?.string, "everyone",
            "a draft from before the pill keeps the server default it would have published as")
        draft.replyPermission = .mentioned
        XCTAssertEqual(
            CreationPayloadEncoder.postBody(from: draft)["replyPermission"]?.string, "mentioned")
        XCTAssertEqual(
            CreationPayloadEncoder.textPostBody(from: draft)["replyPermission"]?.string, "mentioned")
        draft.scheduledAt = Date().addingTimeInterval(3_600)
        let scheduled = try XCTUnwrap(CreationPayloadEncoder.scheduleBody(from: draft))
        XCTAssertEqual(scheduled["replyPermission"]?.string, "mentioned")
        XCTAssertEqual(scheduled["audience"]?.string, "public", "audience and replies stay separate")
    }

    func testDraftConversionKeepsTheLimitBothWays() {
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct", audience: .followers)
        draft.text = "Words"
        draft.replyPermission = .nobody
        let stored = PostDraft(draft)
        XCTAssertEqual(stored.replyPermission, "none")
        XCTAssertEqual(stored.asCreationDraft(fallbackAccount: "acct").replyPermission, .nobody)

        var damaged = stored
        damaged.replyPermission = "verified-only"
        XCTAssertEqual(
            damaged.asCreationDraft(fallbackAccount: "acct").replyPermission, .nobody,
            "an unknown stored limit must never widen")
    }

    func testUpsertDoesNotUndoThePill() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let media = DraftMediaStore(fileStore: PrivateFileStore(domain: .draftMedia, rootURL: root))
        let store = DraftStore(
            capabilities: DraftBackendCapabilities(),
            fileStore: PrivateFileStore(domain: .drafts, rootURL: root),
            mediaStore: media, autosaveMilliseconds: 1)
        store.setAccountID("acct")
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct", audience: .everyone)
        draft.text = "First"
        store.upsertCreation(draft, debounce: false)
        XCTAssertEqual(store.postDraft(id: draft.id)?.replyPermission, "everyone")
        draft.replyPermission = .followers
        draft.text = "Second"
        store.upsertCreation(draft, debounce: false)
        XCTAssertEqual(
            store.postDraft(id: draft.id)?.replyPermission, "followers",
            "the old copy used to overwrite the chosen limit on every autosave")
        // Change it again, through the same writePost path, and
        // reopen from storage: the persisted draft is the truth,
        // not the in-memory copy the pill was tapped on.
        draft.replyPermission = .nobody
        draft.text = "Third"
        store.upsertCreation(draft, debounce: false)
        XCTAssertEqual(store.postDraft(id: draft.id)?.replyPermission, "none")
        let reopened = DraftStore(
            capabilities: DraftBackendCapabilities(),
            fileStore: PrivateFileStore(domain: .drafts, rootURL: root),
            mediaStore: DraftMediaStore(
                fileStore: PrivateFileStore(domain: .draftMedia, rootURL: root)),
            autosaveMilliseconds: 1)
        reopened.setAccountID("acct")
        XCTAssertEqual(
            reopened.postDraft(id: draft.id)?.replyPermission, "none",
            "writePost must not restore the stored limit over the chosen one")
        XCTAssertEqual(reopened.postDraft(id: draft.id)?.text, "Third")
    }

    func testLensAnswersWithTheChosenLimit() {
        let rows = ComposerIdentityLens.rows(
            audience: .everyone, replyPermission: .nobody,
            identityName: "Modula", identityKind: "identity",
            hasMedia: false, scheduled: false)
        XCTAssertEqual(rows.first { $0.id == "reply" }?.answer,
                       ReplyPermissionSelection.nobody.explanation)
        let privateRows = ComposerIdentityLens.rows(
            audience: .onlyMe, replyPermission: .everyone,
            identityName: "Modula", identityKind: "identity",
            hasMedia: false, scheduled: false)
        XCTAssertTrue(privateRows.first { $0.id == "reply" }!.answer.contains("Only you"),
                      "the audience still applies first")
    }

    func testOtherDestinationsNameTheReplyLimitTheyCannotCarry() {
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct", audience: .everyone)
        draft.text = "Words"
        draft.replyPermission = .nobody
        let plan = { (destination: ComposerDestination) in
            ComposerShapePlanner.plan(
                destination, draft: draft, postProblem: nil, preparingMedia: false,
                storyCreate: true, channelsEnabled: true, inMailSend: true)
        }
        XCTAssertTrue(plan(.post).audienceLine.contains("Replies: No one"))
        XCTAssertTrue(plan(.channel).warnings.contains { $0.contains("reply limit") })
        XCTAssertTrue(plan(.inMail).warnings.contains { $0.contains("reply limit") })
    }

    // MARK: 403

    private func comment(
        _ id: String, at seconds: TimeInterval, likes: Int = 0,
        reactions: [CommentReactionCount] = [], pinned: Bool = false
    ) -> SocialComment {
        var item = SocialComment(
            id: id, postID: "p1", author: nil,
            createdAt: Date(timeIntervalSince1970: seconds), editedAt: nil,
            text: id, parentID: nil, replyCount: 0,
            liked: false, likeCount: likes, isPending: false)
        item.reactions = reactions
        item.pinned = pinned
        return item
    }

    func testLikedCountsLikesOnceAndNeverOtherReactions() {
        // The old Top added likeCount to every reaction: "loud" would
        // have won on fires, and a like counted twice.
        let liked = comment("liked", at: 10, likes: 3,
                            reactions: [.init(type: "like", count: 3)])
        let loud = comment("loud", at: 20, likes: 1,
                           reactions: [.init(type: "like", count: 1), .init(type: "fire", count: 40)])
        let tieNewer = comment("tie-newer", at: 30, likes: 3)
        XCTAssertEqual(
            CommentSort.liked.ordered([loud, liked, tieNewer]).map(\.id),
            ["tie-newer", "liked", "loud"])
    }

    func testRecentOldestPinnedAndStableTies() {
        let a = comment("a", at: 10)
        let b = comment("b", at: 10)
        let c = comment("c", at: 30)
        let pinned = comment("z-pinned", at: 1, pinned: true)
        XCTAssertEqual(CommentSort.recent.ordered([a, c, b, pinned]).map(\.id),
                       ["z-pinned", "c", "a", "b"])
        XCTAssertEqual(CommentSort.oldest.ordered([c, b, a, pinned]).map(\.id),
                       ["z-pinned", "a", "b", "c"])
        XCTAssertEqual(CommentSort.allCases.map(\.title), ["Recent", "Liked", "Oldest"],
                       "no Relevant until real relevance signals with reasons exist")
    }

    func testSortIsRememberedPerIdentityAndPurged() {
        let name = "x403-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(CommentSortPreference.load(actingActorId: nil, defaults: defaults), .recent)
        defaults.set("best", forKey: "comments.sort")
        XCTAssertEqual(CommentSortPreference.load(actingActorId: nil, defaults: defaults), .liked,
                       "the primary inherits the old Top choice as Liked")
        XCTAssertEqual(CommentSortPreference.load(actingActorId: "page-1", defaults: defaults), .recent,
                       "another identity does not inherit it")
        CommentSortPreference.save(.oldest, actingActorId: "page-1", defaults: defaults)
        XCTAssertEqual(CommentSortPreference.load(actingActorId: "page-1", defaults: defaults), .oldest)
        XCTAssertEqual(CommentSortPreference.load(actingActorId: nil, defaults: defaults), .liked)
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes.contains("comments.sort.v1."))
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeys.contains("comments.sort"))
    }

    // MARK: 405

    func testPollChoiceImageDecodesWithItsAltText() throws {
        let poll = try XCTUnwrap(SocialPostPoll(json: .object([
            "id": .string("p1"),
            "options": .array([
                .object([
                    "id": .string("o1"), "text": .string("Harbour"), "voteCount": .number(2),
                    "image": .object([
                        "url": .string("https://api.modula.digital/v1/attachments/a1/content"),
                        "altText": .string(" Boats in the harbour at dusk "),
                    ]),
                ]),
                .object(["id": .string("o2"), "text": .string("Hills"), "voteCount": .number(1)]),
                .object([
                    "id": .string("o3"), "text": .string("Bad"), "voteCount": .number(0),
                    "image": .object([
                        "url": .string("javascript:alert(1)"),
                        "altText": .string("never shown"),
                    ]),
                ]),
            ]),
        ])))
        XCTAssertEqual(poll.options[0].imageURL?.host, "api.modula.digital")
        XCTAssertEqual(poll.options[0].imageAltText, "Boats in the harbour at dusk")
        XCTAssertNil(poll.options[1].imageURL)
        XCTAssertNil(poll.options[2].imageURL, "only http(s) ever loads")
        XCTAssertNil(poll.options[2].imageAltText, "no description without an image")
    }
}
