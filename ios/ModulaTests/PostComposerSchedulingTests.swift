import Foundation
import XCTest
@testable import Modula

/// P13 — post scheduling, synced drafts, edit post.
/// Pure-logic coverage: the edit policy, the schedule window, the request body,
/// the scheduled-post decode and the draft round-trip. No network, no UI.
final class PostComposerSchedulingTests: XCTestCase {

    // MARK: - Edit policy (1 hour, 5 edits)

    func testEditPolicyFreshPostHasFiveEdits() {
        let availability = PostEditPolicy.availability(createdAt: Date(), editCount: 0)
        XCTAssertEqual(availability, .available(editsRemaining: 5))
        XCTAssertTrue(PostEditPolicy.canEdit(createdAt: Date(), editCount: 0))
    }

    func testEditPolicyFourthEditLeavesOne() {
        XCTAssertEqual(
            PostEditPolicy.availability(createdAt: Date(), editCount: 4),
            .available(editsRemaining: 1)
        )
    }

    func testEditPolicyFifthEditHitsTheLimit() {
        XCTAssertEqual(PostEditPolicy.availability(createdAt: Date(), editCount: 5), .limitReached)
        XCTAssertFalse(PostEditPolicy.canEdit(createdAt: Date(), editCount: 5))
    }

    func testEditPolicyWindowClosesAfterOneHour() {
        let created = Date().addingTimeInterval(-61 * 60)
        XCTAssertEqual(PostEditPolicy.availability(createdAt: created, editCount: 0), .windowClosed)
        XCTAssertFalse(PostEditPolicy.canEdit(createdAt: created, editCount: 0))
    }

    func testEditPolicyWindowStillOpenJustInsideTheHour() {
        let created = Date().addingTimeInterval(-59 * 60)
        XCTAssertEqual(
            PostEditPolicy.availability(createdAt: created, editCount: 1),
            .available(editsRemaining: 4)
        )
    }

    func testEditPolicyUnknownCountCountsAsZero() {
        XCTAssertEqual(
            PostEditPolicy.availability(createdAt: Date(), editCount: nil),
            .available(editsRemaining: 5)
        )
    }

    func testPostEditWindowEndsOneHourAfterCreation() {
        let created = Date()
        var post = fixturePost(createdAt: created, editCount: 2)
        XCTAssertEqual(post.editWindowEndsAt.timeIntervalSince(created), 3_600, accuracy: 0.001)
        XCTAssertEqual(post.editsRemaining, 3)
        post.editCount = nil
        XCTAssertEqual(post.editsRemaining, 5)
    }

    // MARK: - Schedule window (fallback 5 min – 30 days; server 1 min – 30 days)

    func testSchedulePolicyFallbackBounds() {
        // Hardcoded fallback (5 min – 30 days): used until the composer reads
        // GET /v1/composer/capabilities.
        let now = Date()
        XCTAssertFalse(PostSchedulePolicy.fallback.isValid(now.addingTimeInterval(60), now: now))
        XCTAssertTrue(PostSchedulePolicy.fallback.isValid(now.addingTimeInterval(6 * 60), now: now))
        XCTAssertTrue(PostSchedulePolicy.fallback.isValid(now.addingTimeInterval(24 * 3_600), now: now))
        XCTAssertFalse(PostSchedulePolicy.fallback.isValid(now.addingTimeInterval(31 * 24 * 3_600), now: now))
    }

    func testSchedulePolicyServerBounds() {
        // Server policy (1 min – 30 days, max 50 pending) from
        // GET /v1/composer/capabilities: a 90-second lead is fine here.
        let server = PostSchedulePolicy.server(minLeadSeconds: 60, maxLeadDays: 30, maxPending: 50)
        let now = Date()
        XCTAssertFalse(server.isValid(now.addingTimeInterval(30), now: now))
        XCTAssertTrue(server.isValid(now.addingTimeInterval(90), now: now))
        XCTAssertTrue(server.isValid(now.addingTimeInterval(24 * 3_600), now: now))
        XCTAssertFalse(server.isValid(now.addingTimeInterval(31 * 24 * 3_600), now: now))
        XCTAssertEqual(server.maxPending, 50)
    }

    func testValidatorRejectsTooSoonSchedule() {
        var draft = scheduledDraft(at: Date().addingTimeInterval(60))
        XCTAssertEqual(
            CreationValidator.problem(for: draft, capabilities: .production),
            .scheduledTooSoon
        )
        draft.scheduledAt = Date().addingTimeInterval(31 * 24 * 3_600)
        XCTAssertEqual(
            CreationValidator.problem(for: draft, capabilities: .production),
            .scheduledTooFar
        )
    }

    func testValidatorAcceptsValidSchedule() {
        let draft = scheduledDraft(at: Date().addingTimeInterval(3_600))
        XCTAssertNil(CreationValidator.problem(for: draft, capabilities: .production))
    }

    func testValidatorAcceptsNinetySecondLeadUnderServerPolicy() {
        var caps = CreationCapabilities.production
        caps.schedulePolicy = .server(minLeadSeconds: 60, maxLeadDays: 30, maxPending: 50)
        let draft = scheduledDraft(at: Date().addingTimeInterval(90))
        XCTAssertNil(CreationValidator.problem(for: draft, capabilities: caps))
    }

    func testValidatorRejectsSchedulingWhenCapabilityIsOff() {
        var caps = CreationCapabilities.production
        caps.scheduledPublish = false
        let draft = scheduledDraft(at: Date().addingTimeInterval(3_600))
        XCTAssertEqual(
            CreationValidator.problem(for: draft, capabilities: caps),
            .schedulingUnavailable
        )
    }

    func testValidatorRejectsStaleRestoredSchedule() {
        // A draft restored after its scheduled time passed cannot be scheduled
        // in the past — the validator catches it even though the picker clamped
        // the range when the date was first picked.
        let draft = scheduledDraft(at: Date().addingTimeInterval(-60))
        XCTAssertEqual(
            CreationValidator.problem(for: draft, capabilities: .production),
            .scheduledTooSoon
        )
    }

    // MARK: - Scheduling a draft carrying a poll (B1)

    @MainActor
    func testScheduleRefusesMediaPostCarryingPollAndKeepsDraft() async {
        // A media post carrying a poll cannot be scheduled: the server's
        // scheduled-posts contract has no poll field, so scheduling it would
        // silently drop the poll. The schedule is refused with the same
        // unavailable error the .poll kind gets, and the draft is kept.
        let drafts = DraftStore(autosaveMilliseconds: 1)
        drafts.setAccountID("acct-1")
        var draft = CreationDraft.fresh(kind: .photo, accountID: "acct-1", audience: .everyone)
        draft.id = "media-poll-draft"
        draft.text = "Photo with a poll"
        draft.media = [CreationMedia(
            id: UUID().uuidString,
            kind: .image,
            filename: "photo.jpg",
            altText: "",
            pixelWidth: nil,
            pixelHeight: nil,
            byteCount: 100,
            duration: nil,
            sensitive: false,
            remoteAttachmentID: "att-1"
        )]
        draft.poll = PollDraft(
            question: "Which one?",
            options: [
                .init(id: UUID().uuidString, text: "First"),
                .init(id: UUID().uuidString, text: "Second")
            ],
            durationHours: 24,
            allowsMultiple: false
        )
        draft.scheduledAt = Date().addingTimeInterval(3_600)
        drafts.upsertCreation(draft, debounce: false)
        let store = CreationStudioStore(
            kind: .photo,
            accountID: "acct-1",
            originPath: "/home/following",
            drafts: drafts,
            mediaStore: DraftMediaStore(),
            publisher: GreenfieldPublishingRepository(
                client: GreenfieldClient(baseURL: nil),
                capabilities: .production
            ),
            uploader: DisabledMediaUploader(),
            capabilities: .production
        )
        store.draft = draft
        let scheduled = await store.schedulePost()
        XCTAssertNil(scheduled)
        XCTAssertEqual(store.publishError, "Couldn't schedule your post. Your draft is safe.")
        let kept = drafts.creationDraft(id: "media-poll-draft")
        XCTAssertEqual(kept?.text, "Photo with a poll")
        XCTAssertEqual(kept?.poll?.question, "Which one?")
        XCTAssertEqual(kept?.scheduledAt, draft.scheduledAt)
        drafts.discardPost(id: "media-poll-draft")
    }

    // MARK: - Request body

    func testScheduleBodyUsesPublishAtNotScheduledAt() throws {
        // The wire field is `publishAt` (POST /v1/me/scheduled-posts); there is
        // no `scheduledAt` anywhere on the wire — the server ignores it on
        // POST /v1/posts and rejects it in the draft sync body.
        let scheduled = scheduledDraft(at: Date().addingTimeInterval(3_600))
        let body = try XCTUnwrap(CreationPayloadEncoder.scheduleBody(from: scheduled))
        let keys = CreationPayloadEncoder.keys(in: body)
        XCTAssertTrue(keys.contains("publishAt"))
        XCTAssertFalse(keys.contains("scheduledAt"))
        let raw = body["publishAt"]?.string
        XCTAssertNotNil(raw)
        let parsed = try XCTUnwrap(ModulaISODate.parse(raw ?? ""))
        XCTAssertEqual(
            parsed.timeIntervalSinceReferenceDate,
            scheduled.scheduledAt?.timeIntervalSinceReferenceDate ?? 0,
            accuracy: 1
        )

        var immediate = scheduled
        immediate.scheduledAt = nil
        XCTAssertNil(CreationPayloadEncoder.scheduleBody(from: immediate))
        XCTAssertFalse(CreationPayloadEncoder.keys(in: CreationPayloadEncoder.postBody(from: immediate)).contains("scheduledAt"))
        XCTAssertFalse(CreationPayloadEncoder.keys(in: CreationPayloadEncoder.postBody(from: scheduled)).contains("scheduledAt"))
    }

    // MARK: - Scheduled-post decode

    func testScheduledPostDecodesServerDto() throws {
        // Server DTO (POST /v1/me/scheduled-posts answers `{ scheduledPost: {...} }`):
        // `publishAt` / `state` / `version`, plus the fields the UI needs.
        let wrapped = try XCTUnwrap(ScheduledPost.decode(.object([
            "scheduledPost": .object([
                "id": .string("sched-1"),
                "text": .string("Hello later"),
                "publishAt": .string("2026-12-05T09:00:00Z"),
                "state": .string("pending"),
                "version": .number(2),
                "publishedPostId": .null,
                "failureReason": .null,
                "attempts": .number(0),
                "feed": .string("following"),
                "audience": .string("public")
            ])
        ])))
        XCTAssertEqual(wrapped.id, "sched-1")
        XCTAssertEqual(wrapped.preview, "Hello later")
        XCTAssertTrue(wrapped.isPending)
        XCTAssertEqual(wrapped.publishAt, ModulaISODate.parse("2026-12-05T09:00:00Z"))
        XCTAssertEqual(wrapped.version, 2)
        XCTAssertNil(wrapped.publishedPostId)

        let sent = try XCTUnwrap(ScheduledPost.decode(.object([
            "id": .string("sched-2"),
            "text": .string("Out now"),
            "publishAt": .string("2026-12-05T08:00:00Z"),
            "state": .string("sent"),
            "version": .number(4),
            "publishedPostId": .string("post-9"),
            "attempts": .number(1)
        ])))
        XCTAssertEqual(sent.state, .sent)
        XCTAssertFalse(sent.isPending)
        XCTAssertEqual(sent.publishedPostId, "post-9")

        let failed = try XCTUnwrap(ScheduledPost.decode(.object([
            "id": .string("sched-3"),
            "text": .string("Broke"),
            "publishAt": .string("2026-12-05T08:00:00Z"),
            "state": .string("failed"),
            "version": .number(1),
            "failureReason": .string("publish failed"),
            "attempts": .number(3)
        ])))
        XCTAssertEqual(failed.failureReason, "publish failed")
        XCTAssertEqual(failed.attempts, 3)
    }

    func testScheduledPostDecodeFailsWithoutPublishAt() {
        XCTAssertNil(ScheduledPost.decode(.object([
            "id": .string("sched-4"),
            "text": .string("No date"),
            "state": .string("pending")
        ])))
        // The old `scheduledAt` field is not read: a DTO carrying only it
        // has no publish time.
        XCTAssertNil(ScheduledPost.decode(.object([
            "id": .string("sched-5"),
            "text": .string("Old shape"),
            "scheduledAt": .string("2026-12-05T09:00:00Z"),
            "status": .string("scheduled")
        ])))
    }

    // MARK: - Post decode carries the edit count

    func testPostDecoderReadsEditCount() throws {
        let post = try XCTUnwrap(SocialPayloadDecoder.post(.object([
            "id": .string("p-edit"),
            "createdAt": .string("2026-12-04T10:00:00.000Z"),
            "editedAt": .string("2026-12-04T10:20:00.000Z"),
            "editCount": .number(2),
            "kind": .string("text"),
            "text": .string("Edited body"),
            "liked": .bool(false),
            "saved": .bool(false),
            "reposted": .bool(false),
            "likeCount": .number(0),
            "replyCount": .number(0),
            "repostCount": .number(0),
            "quoteCount": .number(0)
        ])))
        XCTAssertEqual(post.editCount, 2)
        XCTAssertTrue(post.isEdited)
        XCTAssertEqual(post.editsRemaining, 3)
    }

    func testPostDecoderDefaultsEditCountToNil() throws {
        let post = try XCTUnwrap(SocialPayloadDecoder.post(.object([
            "id": .string("p-plain"),
            "createdAt": .string("2026-12-04T10:00:00.000Z"),
            "kind": .string("text"),
            "text": .string("Plain"),
            "liked": .bool(false),
            "saved": .bool(false),
            "reposted": .bool(false),
            "likeCount": .number(0),
            "replyCount": .number(0),
            "repostCount": .number(0),
            "quoteCount": .number(0)
        ])))
        XCTAssertNil(post.editCount)
        XCTAssertFalse(post.isEdited)
    }

    // MARK: - Draft round-trip keeps the schedule

    func testDraftRoundTripKeepsScheduledAt() {
        var creation = CreationDraft.fresh(kind: .post, accountID: "acct-1", audience: .everyone)
        creation.text = "Later"
        creation.scheduledAt = Date().addingTimeInterval(7_200)
        let stored = PostDraft(creation)
        XCTAssertEqual(stored.scheduledAt, creation.scheduledAt)
        let restored = stored.asCreationDraft(fallbackAccount: "acct-1")
        XCTAssertEqual(restored.scheduledAt, creation.scheduledAt)
        XCTAssertEqual(restored.text, "Later")
    }

    // MARK: - Schedule sheet default

    func testScheduleSheetDefaultIsTomorrowAtNine() {
        let now = Date()
        let expected = Calendar.current.date(
            bySettingHour: 9, minute: 0, second: 0,
            of: Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
        )
        XCTAssertEqual(
            PostScheduleSheet.defaultDate(now: now).timeIntervalSinceReferenceDate,
            expected?.timeIntervalSinceReferenceDate ?? 0,
            accuracy: 1
        )
    }

    // MARK: - Version conflicts (409)

    @MainActor
    func testCancelWithStaleVersionReloadsAndSurfacesConflict() async {
        let store = ScheduledPostsStore(repository: ConflictScheduledPostRepository())
        store.noteScheduled(fixtureScheduledPost())
        let cancelled = await store.cancel(id: "sched-1")
        XCTAssertFalse(cancelled)
        XCTAssertEqual(store.loadError, ScheduledPostsStore.versionConflictMessage)
        // The stale version is never retried: the post stays listed and the
        // store holds the conflict message instead of silently succeeding.
        XCTAssertTrue(store.items.contains(where: { $0.id == "sched-1" }))
    }

    // MARK: - Account change

    @MainActor
    func testResetForAccountChangeClearsScheduledPosts() {
        let store = ScheduledPostsStore(repository: ConflictScheduledPostRepository())
        store.noteScheduled(fixtureScheduledPost())
        XCTAssertFalse(store.items.isEmpty)
        store.resetForAccountChange()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNil(store.loadError)
        XCTAssertNil(store.nextCursor)
        XCTAssertFalse(store.isLoading)
    }

    // MARK: - Draft sync body

    func testDraftSyncBodyHasNoScheduledAt() {
        // The server rejects `scheduledAt` in the draft sync body
        // (VALIDATION_FAILED): it is local-only, stripped at the wire boundary.
        var creation = CreationDraft.fresh(kind: .post, accountID: "acct-1", audience: .everyone)
        creation.text = "Later"
        creation.scheduledAt = Date().addingTimeInterval(7_200)
        let draft = PostDraft(creation)
        let keys = GreenfieldDraftRepository.bodyObject(draft).keys.sorted()
        XCTAssertFalse(keys.contains("scheduledAt"))
        XCTAssertTrue(keys.contains("text"))
    }

    // MARK: - Composer capabilities

    func testComposerCapabilitiesDecode() throws {
        let decoded = try XCTUnwrap(ComposerCapabilities.decode(.object([
            "scheduledPosts": .object([
                "enabled": .bool(true),
                "minLeadSeconds": .number(60),
                "maxLeadDays": .number(30),
                "maxPending": .number(50)
            ]),
            "drafts": .object(["enabled": .bool(true)]),
            "postEdits": .object([
                "enabled": .bool(true),
                "windowSeconds": .number(3_600),
                "maxEdits": .number(5)
            ])
        ])))
        XCTAssertTrue(decoded.scheduledPostsEnabled)
        XCTAssertEqual(decoded.schedulePolicy.minimumLeadSeconds, 60)
        XCTAssertEqual(decoded.schedulePolicy.maxPending, 50)
        XCTAssertTrue(decoded.schedulePolicy.isValid(Date().addingTimeInterval(90)))
        XCTAssertEqual(decoded.editWindowSeconds, 3_600)
        XCTAssertEqual(decoded.editMaxCount, 5)
        XCTAssertNil(ComposerCapabilities.decode(.object([:])))
    }

    // MARK: - Helpers

    private func scheduledDraft(at date: Date) -> CreationDraft {
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct-1", audience: .everyone)
        draft.text = "Scheduled hello"
        draft.scheduledAt = date
        return draft
    }

    private func fixtureScheduledPost() -> ScheduledPost {
        ScheduledPost(
            id: "sched-1",
            text: "Hello later",
            publishAt: Date().addingTimeInterval(3_600),
            state: .pending,
            version: 3,
            publishedPostId: nil,
            failureReason: nil,
            attempts: 0,
            feed: "following",
            audience: "public",
            replyPermission: "everyone",
            publishToAtproto: false
        )
    }

    private func fixturePost(createdAt: Date, editCount: Int?) -> SocialPost {
        SocialPost(
            id: "p-fixture",
            author: nil,
            createdAt: createdAt,
            editedAt: nil,
            editCount: editCount,
            feed: "forYou",
            text: "Hello",
            kind: .text,
            visibility: .public,
            audience: "public",
            media: [],
            link: nil,
            module: nil,
            glowColour: nil,
            engagement: PostEngagement(
                liked: false,
                saved: false,
                reposted: false,
                viewerReaction: nil,
                likeCount: 0,
                replyCount: 0,
                repostCount: 0,
                quoteCount: 0,
                reactionCount: 0
            )
        )
    }
}

/// Test double that answers every scheduled-post call with a 409 CONFLICT —
/// the server's answer to a stale `expectedVersion`.
private struct ConflictScheduledPostRepository: ScheduledPostRepository {
    func list(state: ScheduledPostState?, cursor: String?) async throws -> ScheduledPostPage {
        throw APIError.rejected(409, "CONFLICT")
    }

    func fetch(id: String) async throws -> ScheduledPost {
        throw APIError.rejected(409, "CONFLICT")
    }

    func cancel(id: String, version: Int) async throws -> ScheduledPost {
        throw APIError.rejected(409, "CONFLICT")
    }

    func update(id: String, expectedVersion: Int, publishAt: Date?, text: String?) async throws -> ScheduledPost {
        throw APIError.rejected(409, "CONFLICT")
    }

    func sendNow(id: String) async throws -> ScheduledPost {
        throw APIError.rejected(409, "CONFLICT")
    }
}
