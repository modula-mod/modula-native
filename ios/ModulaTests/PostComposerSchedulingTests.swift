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

    // MARK: - Scheduling a draft carrying a poll (B1, I11)

    func testValidatorRefusesScheduledPollInEveryShape() {
        // The server contract has no poll field and rejects unknown fields,
        // so every shape that carries a poll conflicts with a schedule: a
        // poll post, a text post with a poll, and a media post with a poll.
        var pollPost = CreationDraft.fresh(kind: .poll, accountID: "acct-1", audience: .everyone)
        pollPost.poll = validPoll()
        pollPost.scheduledAt = Date().addingTimeInterval(3_600)
        XCTAssertEqual(CreationValidator.problem(for: pollPost, capabilities: .production), .pollCannotBeScheduled)

        var textPost = scheduledDraft(at: Date().addingTimeInterval(3_600))
        textPost.poll = validPoll()
        XCTAssertEqual(CreationValidator.problem(for: textPost, capabilities: .production), .pollCannotBeScheduled)

        var mediaPost = textPost
        mediaPost.kind = .photo
        mediaPost.media = [CreationMedia(
            id: UUID().uuidString, kind: .image, filename: "photo.jpg", altText: "",
            pixelWidth: nil, pixelHeight: nil, byteCount: 100, duration: nil, sensitive: false
        )]
        XCTAssertEqual(CreationValidator.problem(for: mediaPost, capabilities: .production), .pollCannotBeScheduled)
    }

    func testValidatorNamesPollConflictBeforeThePollIsFilledIn() {
        // Synchronous means as soon as both are set. A blank poll on a
        // scheduled draft must not be sent away to write a question first,
        // only to be refused once the work is done.
        var draft = scheduledDraft(at: Date().addingTimeInterval(3_600))
        draft.poll = PollDraft.blank(optionLimit: 4)
        XCTAssertEqual(CreationValidator.problem(for: draft, capabilities: .production), .pollCannotBeScheduled)
    }

    func testRemovingEitherThePollOrTheScheduleClearsTheConflict() {
        var draft = scheduledDraft(at: Date().addingTimeInterval(3_600))
        draft.poll = validPoll()
        XCTAssertEqual(CreationValidator.problem(for: draft, capabilities: .production), .pollCannotBeScheduled)

        var postNow = draft
        postNow.scheduledAt = nil
        XCTAssertNil(CreationValidator.problem(for: postNow, capabilities: .production))

        var noPoll = draft
        noPoll.poll = nil
        XCTAssertNil(CreationValidator.problem(for: noPoll, capabilities: .production))
    }

    func testSchedulingOffWinsOverThePollConflict() {
        // When the server does not offer scheduling at all, that is the
        // plainer fact; the poll is not the problem.
        var caps = CreationCapabilities.production
        caps.scheduledPublish = false
        var draft = scheduledDraft(at: Date().addingTimeInterval(3_600))
        draft.poll = validPoll()
        XCTAssertEqual(CreationValidator.problem(for: draft, capabilities: caps), .schedulingUnavailable)

        // And it wins before the poll is filled in and before the empty
        // check, not only for a valid draft: nobody should be sent away
        // to finish a poll, or write the post, for a schedule that
        // cannot happen at all.
        draft.poll = PollDraft.blank(optionLimit: 4)
        XCTAssertEqual(CreationValidator.problem(for: draft, capabilities: caps), .schedulingUnavailable)

        var blankPollKind = CreationDraft.fresh(kind: .poll, accountID: "acct-1", audience: .everyone)
        blankPollKind.scheduledAt = Date().addingTimeInterval(3_600)
        XCTAssertEqual(CreationValidator.problem(for: blankPollKind, capabilities: caps), .schedulingUnavailable)

        var empty = scheduledDraft(at: Date().addingTimeInterval(3_600))
        empty.text = ""
        XCTAssertEqual(CreationValidator.problem(for: empty, capabilities: caps), .schedulingUnavailable)
    }

    func testPollConflictCopyNamesThePollAndBothWaysOut() {
        XCTAssertEqual(
            CreationValidation.pollCannotBeScheduled.accessibilityHint,
            "Polls can’t be scheduled yet. Remove the schedule to post now, or remove the poll. Your draft is safe."
        )
    }

    func testScheduleBodyIsNeverBuiltForAPoll() {
        // Wire-boundary defence: the body has no poll field, so building one
        // for a poll draft could only lose the poll.
        var draft = scheduledDraft(at: Date().addingTimeInterval(3_600))
        XCTAssertNotNil(CreationPayloadEncoder.scheduleBody(from: draft))
        draft.poll = validPoll()
        XCTAssertNil(CreationPayloadEncoder.scheduleBody(from: draft))
        draft.poll = nil
        draft.kind = .poll
        XCTAssertNil(CreationPayloadEncoder.scheduleBody(from: draft))
    }

    func testRepositoryRefusesScheduledPollBeforeAnyRequest() async {
        // Defence in depth for a caller that skipped the validator. The
        // client has no base URL, so reaching the network would fail
        // differently; the local refusal is the 501 unavailable error.
        var draft = scheduledDraft(at: Date().addingTimeInterval(3_600))
        draft.poll = validPoll()
        let repository = GreenfieldPublishingRepository(
            client: GreenfieldClient(baseURL: nil),
            capabilities: .production
        )
        do {
            _ = try await repository.schedule(draft)
            XCTFail("a scheduled poll must be refused")
        } catch let error as APIError {
            XCTAssertEqual(error, .rejected(501, "UNAVAILABLE"))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    @MainActor
    func testScheduleRefusesMediaPostCarryingPollAndKeepsDraft() async {
        // A media post carrying a poll cannot be scheduled: the server's
        // scheduled-posts contract has no poll field, so scheduling it would
        // silently drop the poll. I11: the refusal is synchronous and names
        // the poll. The photo is still pending, and neither the uploader nor
        // the publisher may be touched — the old path uploaded first and
        // then blamed a generic unavailable error.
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
            sensitive: false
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
        let uploads = ScheduleCallCounter()
        let publishes = ScheduleCallCounter()
        let store = makeStudio(
            draft: draft,
            drafts: drafts,
            publisher: SpyPublishingRepository(counter: publishes),
            uploader: SpyMediaUploader(counter: uploads)
        )
        XCTAssertFalse(store.canPublish)
        let scheduled = await store.schedulePost()
        XCTAssertNil(scheduled)
        XCTAssertEqual(store.publishError, CreationValidation.pollCannotBeScheduled.accessibilityHint)
        XCTAssertEqual(uploads.count, 0, "pending media must not upload for a schedule that cannot happen")
        XCTAssertEqual(publishes.count, 0)
        XCTAssertEqual(store.draft.state, .editing)
        XCTAssertNil(store.draft.media.first?.uploadState)
        let kept = drafts.creationDraft(id: "media-poll-draft")
        XCTAssertEqual(kept?.text, "Photo with a poll")
        XCTAssertEqual(kept?.poll?.question, "Which one?")
        XCTAssertEqual(kept?.scheduledAt, draft.scheduledAt)
        drafts.discardPost(id: "media-poll-draft")
    }

    @MainActor
    func testScheduleOutcomeUnknownIsNeverReportedAsPlainFailure() async {
        // A 5xx, an unusable answer or an account change mid-request may
        // still have committed. The draft and its stable idempotency key are
        // kept, so retrying the same post cannot schedule it twice. The
        // client's own 501 refusal is the one known generic failure.
        let cases: [(APIError, String)] = [
            (.rejected(500, "SERVER_ERROR"),
             "We don’t know whether this was scheduled. Your draft is safe, and trying again with the same post won’t schedule it twice."),
            (.invalidResponse,
             "We don’t know whether this was scheduled. Your draft is safe, and trying again with the same post won’t schedule it twice."),
            (.accountChanged,
             "The account changed, so we don’t know whether this was scheduled. Your draft is safe."),
            (.rejected(501, "UNAVAILABLE"), "Couldn't schedule your post. Your draft is safe.")
        ]
        for (index, entry) in cases.enumerated() {
            let drafts = DraftStore(autosaveMilliseconds: 1)
            drafts.setAccountID("acct-1")
            var draft = scheduledDraft(at: Date().addingTimeInterval(3_600))
            draft.id = "schedule-outcome-\(index)"
            drafts.upsertCreation(draft, debounce: false)
            let store = makeStudio(
                draft: draft,
                drafts: drafts,
                publisher: SpyPublishingRepository(counter: ScheduleCallCounter(), error: entry.0),
                uploader: SpyMediaUploader(counter: ScheduleCallCounter())
            )
            let scheduled = await store.schedulePost()
            XCTAssertNil(scheduled)
            XCTAssertEqual(store.publishError, entry.1)
            XCTAssertEqual(drafts.creationDraft(id: draft.id)?.text, draft.text)
            XCTAssertEqual(store.draft.idempotencyKey, draft.idempotencyKey)
            drafts.discardPost(id: draft.id)
        }
    }

    func testUploadStageFailureIsAKnownNotScheduled() {
        // The same 5xx before the schedule request is reached (a media
        // upload) must not borrow the unknown-outcome sentence.
        XCTAssertEqual(
            CreationStudioStore.scheduleFailureMessage(.rejected(500, "SERVER_ERROR"), requestReached: false),
            "Couldn't schedule your post. Your draft is safe."
        )
        XCTAssertEqual(
            CreationStudioStore.scheduleFailureMessage(.accountChanged, requestReached: false),
            "The account changed before this was scheduled. Your draft is safe."
        )
    }

    @MainActor
    func testTransportTimeoutAfterScheduleRequestIsUnknownOutcome() async {
        // GreenfieldClient lets URLSession failures throw URLError
        // unchanged, never wrapped in APIError, so a timeout after the
        // schedule POST was sent lands in the generic catch. The server
        // may have committed: the copy must be the unknown-outcome
        // sentence, never the plain could-not-schedule failure.
        let drafts = DraftStore(autosaveMilliseconds: 1)
        drafts.setAccountID("acct-1")
        var draft = scheduledDraft(at: Date().addingTimeInterval(3_600))
        draft.id = "schedule-transport-timeout"
        drafts.upsertCreation(draft, debounce: false)
        let publishes = ScheduleCallCounter()
        let store = makeStudio(
            draft: draft,
            drafts: drafts,
            publisher: SpyPublishingRepository(counter: publishes, throwsTimedOut: true),
            uploader: SpyMediaUploader(counter: ScheduleCallCounter())
        )
        let scheduled = await store.schedulePost()
        XCTAssertNil(scheduled)
        XCTAssertEqual(publishes.count, 1, "the schedule request must have been reached")
        XCTAssertEqual(
            store.publishError,
            "We don’t know whether this was scheduled. Your draft is safe, and trying again with the same post won’t schedule it twice."
        )
        XCTAssertEqual(drafts.creationDraft(id: draft.id)?.text, draft.text)
        XCTAssertEqual(store.draft.idempotencyKey, draft.idempotencyKey)
        drafts.discardPost(id: draft.id)
    }

    @MainActor
    func testUploadStageGenericErrorIsAKnownNotScheduled() async throws {
        // The other side of the generic catch: MediaUploadError from a
        // genuinely pending photo, before the schedule request is
        // reached, is a known not-scheduled. It keeps the plain
        // sentence, and the publisher is never touched.
        let mediaStore = DraftMediaStore()
        let photo = try mediaStore.importJPEG(
            Data([0xFF, 0xD8, 0xFF]), accountID: "acct-1", id: "schedule-upload-failure", width: nil, height: nil
        )
        defer { mediaStore.remove(photo) }
        let drafts = DraftStore(autosaveMilliseconds: 1)
        drafts.setAccountID("acct-1")
        var draft = scheduledDraft(at: Date().addingTimeInterval(3_600))
        draft.id = "schedule-upload-generic"
        draft.kind = .photo
        draft.media = [photo]
        drafts.upsertCreation(draft, debounce: false)
        let uploads = ScheduleCallCounter()
        let publishes = ScheduleCallCounter()
        let store = makeStudio(
            draft: draft,
            drafts: drafts,
            publisher: SpyPublishingRepository(counter: publishes),
            uploader: SpyMediaUploader(counter: uploads)
        )
        let scheduled = await store.schedulePost()
        XCTAssertNil(scheduled)
        XCTAssertEqual(uploads.count, 1, "the pending photo must have reached the uploader")
        XCTAssertEqual(publishes.count, 0, "the schedule request must not be reached")
        XCTAssertEqual(store.publishError, "Couldn't schedule your post. Your draft is safe.")
        XCTAssertEqual(drafts.creationDraft(id: draft.id)?.text, draft.text)
        drafts.discardPost(id: draft.id)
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

    // MARK: - Find 179 failed recovery

    func testFind179PlainFailureReasonsNeverShowTheServerCode() {
        XCTAssertEqual(
            ScheduledPost.plainFailureReason(forCode: "attachment-unavailable"),
            "A photo or video is no longer available."
        )
        XCTAssertEqual(
            ScheduledPost.plainFailureReason(forCode: "attempts-exhausted"),
            "modula couldn’t publish this after several tries."
        )
        XCTAssertEqual(
            ScheduledPost.plainFailureReason(forCode: "author-unavailable"),
            "The account that scheduled this wasn’t available when it was due."
        )
        // Unknown and missing codes claim no cause they do not know.
        XCTAssertEqual(ScheduledPost.plainFailureReason(forCode: "something-new"), "modula couldn’t publish this post.")
        XCTAssertEqual(ScheduledPost.plainFailureReason(forCode: nil), "modula couldn’t publish this post.")
        for code in ["attachment-unavailable", "attempts-exhausted", "author-unavailable", "something-new"] {
            XCTAssertFalse(ScheduledPost.plainFailureReason(forCode: code).contains(code))
        }
    }

    func testFind179TimeLineNamesTheZoneItIsShownIn() throws {
        let london = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let bucharest = try XCTUnwrap(TimeZone(identifier: "Europe/Bucharest"))
        let instant = Date(timeIntervalSince1970: 1_797_000_000)
        XCTAssertEqual(ScheduledPostTimeZone.label(london), "Europe/London")
        XCTAssertTrue(ScheduledPostTimeZone.line(for: instant, timeZone: london).hasSuffix("· Europe/London"))
        XCTAssertTrue(ScheduledPostTimeZone.line(for: instant, timeZone: bucharest).hasSuffix("· Europe/Bucharest"))
        // The same instant, honestly re-rendered: the label is what
        // explains the different clock time.
        XCTAssertNotEqual(
            ScheduledPostTimeZone.line(for: instant, timeZone: london),
            ScheduledPostTimeZone.line(for: instant, timeZone: bucharest)
        )
    }

    func testFind417PreviewSentenceNamesExactInstantAndZone() throws {
        let london = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let bucharest = try XCTUnwrap(TimeZone(identifier: "Europe/Bucharest"))
        let instant = Date(timeIntervalSince1970: 1_797_000_000)
        let sentence = ScheduledPostTimeZone.previewSentence(for: instant, timeZone: london)
        XCTAssertTrue(sentence.hasPrefix("This post will be sent "))
        XCTAssertTrue(sentence.contains(ScheduledPostTimeZone.line(for: instant, timeZone: london)))
        XCTAssertTrue(sentence.hasSuffix("Europe/London."))
        // The same instant in another zone is a different sentence, so
        // travel can never silently change what the preview promised.
        XCTAssertNotEqual(sentence, ScheduledPostTimeZone.previewSentence(for: instant, timeZone: bucharest))
    }

    func testFind179TextOnlyDraftKeepsTheWordsAndNothingElse() throws {
        var post = fixtureScheduledPost()
        post.state = .failed
        post.failureReason = "attachment-unavailable"
        post.audience = "followers"
        post.replyPermission = "mentioned"
        let draft = try XCTUnwrap(post.textOnlyDraft(id: "rescue-1", now: Date(timeIntervalSince1970: 1_797_000_000)))
        XCTAssertEqual(draft.id, "rescue-1")
        XCTAssertEqual(draft.text, "Hello later")
        XCTAssertEqual(draft.audience, "followers")
        XCTAssertEqual(draft.replyPermission, "mentioned")
        XCTAssertTrue(draft.mediaReferences.isEmpty)
        XCTAssertTrue(draft.media.isEmpty)
        XCTAssertNil(draft.scheduledAt)
        XCTAssertNil(draft.serverID)
        XCTAssertNil(draft.serverVersion)
        // A missing audience stays unknown (Only Me), never Everyone.
        post.audience = nil
        XCTAssertEqual(post.textOnlyDraft()?.audience, "")
        post.text = "   "
        XCTAssertNil(post.textOnlyDraft())
    }

    @MainActor
    func testFind179RetryQueuesTheFailedPostAndItLeavesFailed() async {
        let repository = Find179ScheduledRepository()
        var failed = fixtureScheduledPost()
        failed.state = .failed
        failed.failureReason = "attempts-exhausted"
        var pending = failed
        pending.state = .pending
        pending.failureReason = nil
        pending.version = 4
        repository.retryResult = pending
        let store = ScheduledPostsStore(repository: repository)
        store.filter = .failed
        store.noteScheduled(failed)
        let chosen = Date().addingTimeInterval(7_200)
        let ok = await store.retry(id: "sched-1", publishAt: chosen)
        XCTAssertTrue(ok)
        XCTAssertEqual(repository.retryCalls.count, 1)
        XCTAssertEqual(repository.retryCalls.first?.1, 3)
        XCTAssertEqual(repository.retryCalls.first?.2, chosen)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNil(store.loadError)
        // A pending post is never sent to the retry route.
        store.filter = .pending
        store.noteScheduled(pending)
        let refused = await store.retry(id: "sched-1")
        XCTAssertFalse(refused)
        XCTAssertEqual(repository.retryCalls.count, 1)
    }

    @MainActor
    func testFind179RetryRefusalIsNotMisreportedAsAVersionConflict() async {
        let repository = Find179ScheduledRepository()
        var failed = fixtureScheduledPost()
        failed.state = .failed
        failed.failureReason = "attachment-unavailable"
        repository.listed = [failed]
        repository.retryError = .rejected(409, "CONFLICT")
        let store = ScheduledPostsStore(repository: repository)
        store.filter = .failed
        store.noteScheduled(failed)
        let ok = await store.retry(id: "sched-1")
        XCTAssertFalse(ok)
        XCTAssertEqual(store.loadError, ScheduledPostsStore.retryRefusedMessage)
        XCTAssertTrue(store.items.contains(where: { $0.id == "sched-1" && $0.state == .failed }))
        // The stale version has its own code and its own message.
        repository.retryError = .rejected(409, "REVISION_CONFLICT")
        let stale = await store.retry(id: "sched-1")
        XCTAssertFalse(stale)
        XCTAssertEqual(store.loadError, ScheduledPostsStore.versionConflictMessage)
    }

    @MainActor
    func testFind179DiscardOnAnOldServerSaysUnavailableNotVersionConflict() async {
        // A server without the retry route cancels only pending posts and
        // refuses a failed row with the same 409 CONFLICT as a stale
        // version. The refetched row is still failed at the version sent,
        // so nothing changed and the copy must not claim it did.
        let repository = Find179ScheduledRepository()
        var failed = fixtureScheduledPost()
        failed.state = .failed
        failed.failureReason = "attempts-exhausted"
        repository.listed = [failed]
        repository.fetched = failed
        repository.cancelError = .rejected(409, "CONFLICT")
        let store = ScheduledPostsStore(repository: repository)
        store.filter = .failed
        store.noteScheduled(failed)
        let discarded = await store.cancel(id: "sched-1")
        XCTAssertFalse(discarded)
        XCTAssertEqual(store.loadError, ScheduledPostsStore.discardUnavailableMessage)
        XCTAssertTrue(store.items.contains(where: { $0.id == "sched-1" && $0.state == .failed }))
        // Trying again on that server stays honest instead of looping
        // through review-and-try-again for a row that never changed.
        let again = await store.cancel(id: "sched-1")
        XCTAssertFalse(again)
        XCTAssertEqual(store.loadError, ScheduledPostsStore.discardUnavailableMessage)
        // If the row cannot be refetched, neither cause is claimed.
        repository.fetched = nil
        let unchecked = await store.cancel(id: "sched-1")
        XCTAssertFalse(unchecked)
        XCTAssertEqual(store.loadError, ScheduledPostsStore.discardUncheckedMessage)
        XCTAssertTrue(store.items.contains(where: { $0.id == "sched-1" && $0.state == .failed }))
    }

    @MainActor
    func testFind179DiscardKeepsTheRealVersionConflict() async {
        let repository = Find179ScheduledRepository()
        var failed = fixtureScheduledPost()
        failed.state = .failed
        failed.failureReason = "attempts-exhausted"
        repository.cancelError = .rejected(409, "CONFLICT")
        let store = ScheduledPostsStore(repository: repository)
        store.filter = .failed
        store.noteScheduled(failed)
        // Still failed, but at a newer version than the one sent: the
        // schedule really did change, and the reloaded row shows it.
        var newer = failed
        newer.version = failed.version + 1
        repository.fetched = newer
        repository.listed = [newer]
        let stale = await store.cancel(id: "sched-1")
        XCTAssertFalse(stale)
        XCTAssertEqual(store.loadError, ScheduledPostsStore.versionConflictMessage)
        XCTAssertEqual(store.items.first?.version, newer.version)
        // Moved out of failed entirely (retried on another device): also a
        // real change, and the row leaves the failed list.
        var pending = newer
        pending.state = .pending
        pending.failureReason = nil
        pending.version = newer.version + 1
        repository.fetched = pending
        repository.listed = [pending]
        let moved = await store.cancel(id: "sched-1")
        XCTAssertFalse(moved)
        XCTAssertEqual(store.loadError, ScheduledPostsStore.versionConflictMessage)
        XCTAssertTrue(store.items.isEmpty)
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

    private func validPoll() -> PollDraft {
        PollDraft(
            question: "Which one?",
            options: [
                .init(id: UUID().uuidString, text: "First"),
                .init(id: UUID().uuidString, text: "Second")
            ],
            durationHours: 24,
            allowsMultiple: false
        )
    }

    @MainActor
    private func makeStudio(
        draft: CreationDraft,
        drafts: DraftStore,
        publisher: PublishingRepository,
        uploader: MediaUploading
    ) -> CreationStudioStore {
        let store = CreationStudioStore(
            kind: draft.kind,
            accountID: "acct-1",
            originPath: "/home/following",
            drafts: drafts,
            mediaStore: DraftMediaStore(),
            publisher: publisher,
            uploader: uploader,
            capabilities: .production
        )
        store.draft = draft
        return store
    }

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

    func retry(id: String, expectedVersion: Int, publishAt: Date?) async throws -> ScheduledPost {
        throw APIError.rejected(409, "CONFLICT")
    }
}

/// Find 179 double: a list the test controls, and a retry that either
/// answers the re-queued post or throws the server's refusal.
private final class Find179ScheduledRepository: ScheduledPostRepository, @unchecked Sendable {
    var listed: [ScheduledPost] = []
    var fetched: ScheduledPost?
    var cancelError: APIError?
    var retryResult: ScheduledPost?
    var retryError: APIError?
    private(set) var retryCalls: [(String, Int, Date?)] = []

    func list(state: ScheduledPostState?, cursor: String?) async throws -> ScheduledPostPage {
        ScheduledPostPage(items: listed.filter { state == nil || $0.state == state }, nextCursor: nil)
    }

    func fetch(id: String) async throws -> ScheduledPost {
        guard let fetched else { throw APIError.invalidResponse }
        return fetched
    }

    func cancel(id: String, version: Int) async throws -> ScheduledPost {
        if let cancelError { throw cancelError }
        throw APIError.invalidResponse
    }

    func update(id: String, expectedVersion: Int, publishAt: Date?, text: String?) async throws -> ScheduledPost {
        throw APIError.invalidResponse
    }

    func sendNow(id: String) async throws -> ScheduledPost { throw APIError.invalidResponse }

    func retry(id: String, expectedVersion: Int, publishAt: Date?) async throws -> ScheduledPost {
        retryCalls.append((id, expectedVersion, publishAt))
        if let retryError { throw retryError }
        guard let retryResult else { throw APIError.invalidResponse }
        return retryResult
    }
}

/// Counts calls across the async boundaries the schedule path crosses.
private final class ScheduleCallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
    func increment() {
        lock.lock()
        storage += 1
        lock.unlock()
    }
}

/// Records every upload attempt and fails it, so a test can prove the
/// uploader was never reached rather than merely unsuccessful.
private struct SpyMediaUploader: MediaUploading {
    let counter: ScheduleCallCounter
    var supportsProgress: Bool { false }
    var supportsCancellation: Bool { false }
    var supportsBackground: Bool { false }

    func upload(
        _ media: PreparedMedia,
        progress: @escaping @Sendable (Double) -> Void,
        sessionCreated: @escaping @Sendable (String, String) -> Void
    ) async throws -> UploadedMedia {
        counter.increment()
        throw MediaUploadError.failed
    }
}

/// Records every schedule attempt and answers with one chosen error:
/// an APIError, or the URLError a real transport failure throws
/// unchanged (GreenfieldClient never wraps URLSession failures).
private struct SpyPublishingRepository: PublishingRepository {
    let counter: ScheduleCallCounter
    var error: APIError = .rejected(500, "SERVER_ERROR")
    var throwsTimedOut = false

    func publish(_ draft: CreationDraft) async throws -> SocialPost {
        counter.increment()
        if throwsTimedOut { throw URLError(.timedOut) }
        throw error
    }

    func schedule(_ draft: CreationDraft) async throws -> ScheduledPost {
        counter.increment()
        if throwsTimedOut { throw URLError(.timedOut) }
        throw error
    }
}


/// Find 91: media-description reminder scope and the shared wire limit.
final class MediaDescriptionReminderTests: XCTestCase {
    private func media(_ kind: CreationMedia.Kind, alt: String = "") -> CreationMedia {
        CreationMedia(id: "m", kind: kind, filename: "f", altText: alt,
                      pixelWidth: nil, pixelHeight: nil, byteCount: nil, duration: nil, sensitive: false)
    }

    func testReminderCoversPhotosAndVideosOnly() {
        XCTAssertTrue(media(.image).needsDescriptionReminder)
        XCTAssertTrue(media(.video).needsDescriptionReminder, "Video descriptions are sent and spoken too")
        XCTAssertTrue(media(.image, alt: "  \n ").needsDescriptionReminder, "Whitespace is no description")
        XCTAssertFalse(media(.image, alt: "A harbour at dawn").needsDescriptionReminder)
        XCTAssertFalse(media(.video, alt: "Waves").needsDescriptionReminder)
        XCTAssertFalse(media(.audio).needsDescriptionReminder)
        XCTAssertFalse(media(.pdf).needsDescriptionReminder)
        XCTAssertFalse(media(.document).needsDescriptionReminder)
    }

    func testDescriptionLimitMatchesTheWire() {
        XCTAssertEqual(CreationMedia.descriptionLimit, 500)
        XCTAssertTrue(CreationMedia.descriptionWithinLimit(String(repeating: "a", count: 500)))
        XCTAssertFalse(CreationMedia.descriptionWithinLimit(String(repeating: "a", count: 501)))
        // The wire trims before capping, so the editor counts trimmed too.
        XCTAssertTrue(CreationMedia.descriptionWithinLimit("  " + String(repeating: "a", count: 500) + "\n"))
        XCTAssertTrue(CreationMedia.descriptionWithinLimit(""))
    }
}

/// 2026-12-14 composer overhaul: the identity dropdown may never show
/// one name and post under another, lose a draft, or switch mid-post.
final class ComposerIdentitySwitchRulesTests: XCTestCase {
    func testEmptyDraftSwitchesAtOnce() {
        XCTAssertEqual(ComposerIdentitySwitchRules.decision(
            draftActorID: nil, currentActorID: nil, targetActorID: "page-1",
            hasMeaningfulDraft: false, isPublishing: false), .switchNow)
    }
    func testDraftWithContentNeedsNamedConfirmation() {
        XCTAssertEqual(ComposerIdentitySwitchRules.decision(
            draftActorID: nil, currentActorID: nil, targetActorID: "page-1",
            hasMeaningfulDraft: true, isPublishing: false), .needsConfirmation)
        // Even when the screen already shows the target, moving the
        // draft itself is the person's explicit choice.
        XCTAssertEqual(ComposerIdentitySwitchRules.decision(
            draftActorID: nil, currentActorID: "page-1", targetActorID: "page-1",
            hasMeaningfulDraft: true, isPublishing: false), .needsConfirmation)
    }
    func testRealigningToTheDraftsOwnIdentityMovesNothing() {
        XCTAssertEqual(ComposerIdentitySwitchRules.decision(
            draftActorID: "page-1", currentActorID: nil, targetActorID: "page-1",
            hasMeaningfulDraft: true, isPublishing: false), .switchNow)
    }
    func testAlreadyCurrentAndEmptyStringIsPrimary() {
        XCTAssertEqual(ComposerIdentitySwitchRules.decision(
            draftActorID: "", currentActorID: nil, targetActorID: nil,
            hasMeaningfulDraft: true, isPublishing: false), .alreadyCurrent)
    }
    func testNeverSwitchesWhilePosting() {
        XCTAssertEqual(ComposerIdentitySwitchRules.decision(
            draftActorID: nil, currentActorID: nil, targetActorID: "page-1",
            hasMeaningfulDraft: false, isPublishing: true), .blockedWhilePublishing)
    }
    func testMeaningfulDraftCountsScheduleAndPollChoices() {
        var draft = CreationDraft.fresh(kind: .post, accountID: "a1", audience: .everyone)
        XCTAssertFalse(ComposerIdentitySwitchRules.hasMeaningfulDraft(draft))
        draft.scheduledAt = Date().addingTimeInterval(3600)
        XCTAssertTrue(ComposerIdentitySwitchRules.hasMeaningfulDraft(draft))
        draft.scheduledAt = nil
        draft.poll = PollDraft(question: "", options: [.init(id: "1", text: "Yes")],
                               durationHours: 24, allowsMultiple: false)
        XCTAssertTrue(ComposerIdentitySwitchRules.hasMeaningfulDraft(draft))
    }
}

/// PR #757 independent-review blockers: persisted identity, the
/// fail-closed publish/schedule guard, and switch race guards.
final class ComposerIdentityBlockerTests: XCTestCase {
    func testDraftIdentityPlaceAndWarningRoundTrip() throws {
        var draft = CreationDraft.fresh(kind: .post, accountID: "a1", audience: .everyone)
        draft.text = "As the page"
        draft.actingActorId = "page-1"
        draft.location = LocationAttachment(placeID: "p1", name: "King's Lynn", subtitle: nil)
        draft.accessibility.contentWarning = "Spoilers"
        draft.accessibility.sensitive = true
        let data = try JSONEncoder().encode(PostDraft(draft))
        let restored = try JSONDecoder().decode(PostDraft.self, from: data).asCreationDraft(fallbackAccount: "a1")
        XCTAssertEqual(restored.actingActorId, "page-1")
        XCTAssertEqual(restored.location?.placeID, "p1")
        XCTAssertEqual(restored.accessibility.contentWarning, "Spoilers")
        XCTAssertTrue(restored.accessibility.sensitive)
    }

    func testLegacyDraftFileDecodesAsPrimary() throws {
        var draft = CreationDraft.fresh(kind: .post, accountID: "a1", audience: .everyone)
        draft.text = "Old"
        draft.actingActorId = "page-1"
        var object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(PostDraft(draft))) as? [String: Any])
        for key in ["actingActorId", "location", "contentWarning", "sensitive"] { object[key] = nil }
        let restored = try JSONDecoder().decode(
            PostDraft.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(restored.actingActorId)
        XCTAssertFalse(restored.sensitive)
    }

    func testLocalIdentityNeverEntersServerSyncBody() {
        var draft = CreationDraft.fresh(kind: .post, accountID: "a1", audience: .everyone)
        draft.text = "Hi"; draft.actingActorId = "page-1"
        draft.location = LocationAttachment(placeID: "p1", name: "X", subtitle: nil)
        let body = GreenfieldDraftRepository.bodyObject(PostDraft(draft))
        for key in ["actingActorId", "location", "contentWarning", "sensitive", "scheduledAt"] {
            XCTAssertNil(body[key], key)
        }
    }

    func testGuardCases() {
        func problem(draft: String?, current: String?, scheduled: Bool = false, account: String? = "a1") -> ComposerIdentityGuard.Problem? {
            ComposerIdentityGuard.problem(draftAccountID: "a1", currentAccountID: account,
                                          draftActorID: draft, currentActorID: current, scheduled: scheduled)
        }
        XCTAssertNil(problem(draft: nil, current: nil))
        XCTAssertNil(problem(draft: "page-1", current: "page-1"))
        XCTAssertEqual(problem(draft: "page-1", current: nil), .identityChanged)
        XCTAssertEqual(problem(draft: nil, current: "page-1"), .identityChanged)
        XCTAssertEqual(problem(draft: "page-1", current: "page-2"), .identityChanged)
        XCTAssertEqual(problem(draft: "page-1", current: "page-1", scheduled: true), .scheduledAsNonPrimary)
        XCTAssertNil(problem(draft: nil, current: nil, scheduled: true))
        XCTAssertEqual(problem(draft: nil, current: nil, account: "a2"), .accountChanged)
        XCTAssertEqual(problem(draft: nil, current: nil, account: nil), .accountChanged)
    }

    @MainActor
    private func store(draft: CreationDraft, counter: ScheduleCallCounter,
                       context: ComposerIdentityContext) -> CreationStudioStore {
        let drafts = DraftStore(autosaveMilliseconds: 1)
        drafts.setAccountID(draft.accountID)
        let store = CreationStudioStore(
            kind: draft.kind, accountID: draft.accountID, originPath: nil, drafts: drafts,
            mediaStore: DraftMediaStore(), publisher: SpyPublishingRepository(counter: counter),
            uploader: SpyMediaUploader(counter: ScheduleCallCounter()), capabilities: .production)
        store.draft = draft
        store.identityContextProvider = { context }
        return store
    }

    @MainActor
    func testStorePublishBlocksMismatchBeforeAnyRequest() async {
        var draft = CreationDraft.fresh(kind: .post, accountID: "a1", audience: .everyone)
        draft.text = "Page words"; draft.actingActorId = "page-1"
        let counter = ScheduleCallCounter()
        let store = store(draft: draft, counter: counter,
                          context: ComposerIdentityContext(accountID: "a1", actorID: nil))
        let result = await store.publish()
        XCTAssertNil(result)
        XCTAssertEqual(counter.count, 0)
        XCTAssertEqual(store.publishError, ComposerIdentityGuard.Problem.identityChanged.message)
    }

    @MainActor
    func testStoreScheduleBlocksNonPrimaryBeforeAnyRequest() async {
        var draft = CreationDraft.fresh(kind: .post, accountID: "a1", audience: .everyone)
        draft.text = "Later"; draft.actingActorId = "page-1"
        draft.scheduledAt = Date().addingTimeInterval(3600)
        let counter = ScheduleCallCounter()
        let store = store(draft: draft, counter: counter,
                          context: ComposerIdentityContext(accountID: "a1", actorID: "page-1"))
        let result = await store.schedulePost()
        XCTAssertNil(result)
        XCTAssertEqual(counter.count, 0)
        XCTAssertEqual(store.publishError, ComposerIdentityGuard.Problem.scheduledAsNonPrimary.message)
    }

    func testContextGuardRejectsResetAndNewerSwitch() {
        var guardValue = ActingActorContextGuard()
        let nilToken = guardValue.token(actorID: nil)
        XCTAssertTrue(guardValue.accepts(nilToken, currentActorID: nil))
        guardValue.resetForAccountChange()
        XCTAssertFalse(guardValue.accepts(nilToken, currentActorID: nil), "nil == nil must not survive an account reset")
        let token = guardValue.token(actorID: "page-1")
        guardValue.invalidateContext()
        XCTAssertFalse(guardValue.accepts(token, currentActorID: "page-1"))
        XCTAssertTrue(ActingActorContextGuard.resolvedMatches(requested: "page-1", resolvedActorID: nil))
        XCTAssertTrue(ActingActorContextGuard.resolvedMatches(requested: "page-1", resolvedActorID: "page-1"))
        XCTAssertFalse(ActingActorContextGuard.resolvedMatches(requested: "page-1", resolvedActorID: "page-2"))
    }

    func testMeaningfulDraftWiderState() {
        var draft = CreationDraft.fresh(kind: .post, accountID: "a1", audience: .everyone)
        XCTAssertTrue(ComposerIdentitySwitchRules.hasMeaningfulDraft(draft, preparingMedia: true))
        XCTAssertTrue(ComposerIdentitySwitchRules.hasMeaningfulDraft(draft, voiceActive: true))
        XCTAssertTrue(ComposerIdentitySwitchRules.hasMeaningfulDraft(draft, audienceChanged: true))
        XCTAssertTrue(ComposerIdentitySwitchRules.hasMeaningfulDraft(draft, localEditorOpen: true))
        draft.text = "  \n"
        XCTAssertTrue(ComposerIdentitySwitchRules.hasMeaningfulDraft(draft))
        draft.text = ""; draft.accessibility.sensitive = true
        XCTAssertTrue(ComposerIdentitySwitchRules.hasMeaningfulDraft(draft))
        draft.accessibility = .empty; draft.accessibility.contentWarning = "CW"
        XCTAssertTrue(ComposerIdentitySwitchRules.hasMeaningfulDraft(draft))
        var poll = CreationDraft.fresh(kind: .poll, accountID: "a1", audience: .everyone)
        XCTAssertFalse(ComposerIdentitySwitchRules.hasMeaningfulDraft(poll))
        poll.poll?.durationHours = 48
        XCTAssertTrue(ComposerIdentitySwitchRules.hasMeaningfulDraft(poll))
        poll.poll?.durationHours = 24; poll.poll?.allowsMultiple = true
        XCTAssertTrue(ComposerIdentitySwitchRules.hasMeaningfulDraft(poll))
    }
}

/// Council session 2, composer, same owner sequential: the
/// unpublished-draft link gate (step 1 only) and attachment capacity
/// truth. No test contacts a real URL -- the link fetch is an injected
/// counter -- and every attach test runs the real store against real
/// files in a temporary root. `PhotosPickerItem` cannot be built in a
/// unit test, so the picker-image/video loops themselves are not
/// exercised here; they share the same capacity check, append gate and
/// outcome the file, captured-photo and camera-video paths prove. The
/// view's own ordering -- GIF and panel downloads, dock capture and
/// picking, voice recording and its haptic -- is not exercised either;
/// the store preflights those paths call, and the copy they show, are.
final class ComposerLinkGateTests: XCTestCase {

    // MARK: - Link gate

    func testCapabilityOffGivesNoPreviewURL() {
        let text = "look at https://example.com/page please"
        XCTAssertFalse(CreationCapabilities.production.linkPreview)
        XCTAssertNil(ComposerLinkDetector.previewURL(
            in: text, capabilities: .production, hasStructuredLink: false))
        var on = CreationCapabilities.production
        on.linkPreview = true
        XCTAssertEqual(ComposerLinkDetector.previewURL(
            in: text, capabilities: on, hasStructuredLink: false)?.host(), "example.com")
        // A structured link already on the draft still means no card.
        XCTAssertNil(ComposerLinkDetector.previewURL(
            in: text, capabilities: on, hasStructuredLink: true))
    }

    func testHiddenLinkNeverProducesAPreviewEvenWhenEnabled() {
        var on = CreationCapabilities.production
        on.linkPreview = true
        XCTAssertNil(ComposerLinkDetector.previewURL(
            in: "secret ||https://example.com/hidden|| here",
            capabilities: on, hasStructuredLink: false))
    }

    func testDisabledPreviewPerformsZeroFetches() async throws {
        let counter = ScheduleCallCounter()
        let external = try XCTUnwrap(URL(string: "https://example.com/page"))
        let disabled = try await ComposerLinkDetector.loadPreview(enabled: false, url: external) {
            counter.increment()
            return "fetched"
        }
        XCTAssertNil(disabled)
        XCTAssertEqual(counter.count, 0, "capability off must not call the fetcher at all")
        // Enabled is not enough: a modula or reserved link typed into
        // the composer is never fetched as web metadata.
        for value in ["https://modula.digital/post/p1",
                      "https://modula.digital/docs",
                      "https://modula.digital/reset-password?token=test",
                      "https://modula.digital/verify-email?token=test"] {
            let skipped = try await ComposerLinkDetector.loadPreview(enabled: true, url: XCTUnwrap(URL(string: value))) {
                counter.increment()
                return "fetched"
            }
            XCTAssertNil(skipped, value)
        }
        XCTAssertEqual(counter.count, 0, "non-external links must not call the fetcher at all")
        let enabled = try await ComposerLinkDetector.loadPreview(enabled: true, url: external) {
            counter.increment()
            return "fetched"
        }
        XCTAssertEqual(enabled, "fetched")
        XCTAssertEqual(counter.count, 1)
    }

    func testFetchTaskIdentityCarriesTheGateNotOnlyTheURL() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/page"))
        let off = ComposerLinkPreviewCard(url: url, isEnabled: false).taskID
        let on = ComposerLinkPreviewCard(url: url, isEnabled: true).taskID
        XCTAssertNotEqual(off, on, "same URL, changed capability must restart the task")
        XCTAssertEqual(on, ComposerLinkPreviewCard(url: url, isEnabled: true).taskID)
        let other = try XCTUnwrap(URL(string: "https://example.com/other"))
        XCTAssertNotEqual(on, ComposerLinkPreviewCard(url: other, isEnabled: true).taskID)
    }
}

/// Attachment capacity truth (see the link-gate class above for the
/// shared limits of these tests).
final class ComposerCapacityTests: XCTestCase {

    // MARK: - Capacity policy

    func testOneCapacityForStorePickerAndValidator() {
        XCTAssertEqual(CreationCapabilities.production.mediaLimit, 10)
        XCTAssertEqual(CreationCapabilities.production.remainingMediaSlots(existingCount: 0), 10)
        XCTAssertEqual(CreationCapabilities.production.remainingMediaSlots(existingCount: 9), 1)
        XCTAssertEqual(CreationCapabilities.production.remainingMediaSlots(existingCount: 10), 0)
        XCTAssertEqual(CreationCapabilities.production.remainingMediaSlots(existingCount: 14), 0)

        var noCarousel = CreationCapabilities.production
        noCarousel.carouselPost = false
        XCTAssertEqual(noCarousel.mediaLimit, 1, "carousel off is one item, whatever the stated count")

        var uncapped = CreationCapabilities.production
        uncapped.maxMediaCount = nil
        XCTAssertNil(uncapped.mediaLimit, "no stated count invents no server limit")
        XCTAssertNil(uncapped.remainingMediaSlots(existingCount: 50))
        XCTAssertEqual(CreationCapabilities.production.remainingMediaSlots(existingCount: -4), 10,
                       "a nonsensical existing count never mints extra slots")
    }

    @MainActor
    func testZeroOrNegativeStatedCountMeansNoAttachmentsNeverANegativeLimit() async throws {
        for stated in [0, -3] {
            for carousel in [true, false] {
                var caps = CreationCapabilities.production
                caps.maxMediaCount = stated
                caps.carouselPost = carousel
                XCTAssertEqual(caps.mediaLimit, 0, "stated \(stated), carousel \(carousel)")
                XCTAssertEqual(caps.remainingMediaSlots(existingCount: 0), 0)
                XCTAssertEqual(caps.remainingMediaSlots(existingCount: 2), 0)
            }
        }
        XCTAssertEqual(CreationValidation.tooManyFiles(limit: 0).accessibilityHint,
                       "Attachments aren’t available for this draft.")
        XCTAssertEqual(CreationValidation.tooManyFiles(limit: 1).accessibilityHint,
                       "You can attach up to 1 item.")

        var negative = CreationCapabilities.production
        negative.maxMediaCount = -3
        let (store, root) = makeStore(capabilities: negative, existing: 0)
        defer { try? FileManager.default.removeItem(at: root) }
        let outcome = await store.attachFiles(try [file(root, "a.txt")])
        XCTAssertEqual(outcome.added, 0)
        XCTAssertEqual(outcome.skippedForCapacity, 1)
        XCTAssertEqual(outcome.limit, 0)
        XCTAssertTrue(store.draft.media.isEmpty)
        XCTAssertEqual(importedFileCount(root.appendingPathComponent("media")), 0)
        XCTAssertEqual(store.publishError,
            "1 item wasn't added because attachments aren't available for this draft. Your draft is safe.")

        // Media already on a zero-limit draft is refused whole by the
        // validator at limit 0, never at a negative number.
        let (carrying, carryingRoot) = makeStore(capabilities: negative, existing: 1)
        defer { try? FileManager.default.removeItem(at: carryingRoot) }
        XCTAssertEqual(CreationValidator.problem(for: carrying.draft, capabilities: negative),
                       .tooManyFiles(limit: 0))
        XCTAssertEqual(carrying.draft.media.count, 1)
    }

    // MARK: - Store attach paths

    @MainActor
    func testFilesStopAtTheLimitAndReportTheWholePick() async throws {
        let (store, root) = makeStore(existing: 8)
        defer { try? FileManager.default.removeItem(at: root) }
        let pick = try [
            file(root, "a.txt"), file(root, "b.unknownext"),
            root.appendingPathComponent("missing.txt"),
            file(root, "c.txt"), file(root, "d.txt"), file(root, "e.txt")
        ]
        let outcome = await store.attachFiles(pick)
        // The unsupported and missing files do not eat slots: the
        // second good file still lands, and only the true excess is
        // capacity-skipped. One message, exact counts, no last-error.
        XCTAssertEqual(outcome, CreationAttachOutcome(
            added: 2, skippedForCapacity: 2, unsupported: 1, failed: 1, limit: 10))
        XCTAssertEqual(store.draft.media.count, 10)
        XCTAssertEqual(store.publishError,
            "Added 2 of 6. 2 items weren't added because this draft can hold up to 10 items. "
            + "1 item had an unsupported type or size. 1 item couldn't be added. Your draft is safe.")
        XCTAssertNil(CreationValidator.problem(for: store.draft, capabilities: store.capabilities),
                     "a draft the store filled is never refused for a different number")
    }

    @MainActor
    func testNinePlusThreeAndFullDraftImportsNothing() async throws {
        let (store, root) = makeStore(existing: 9)
        defer { try? FileManager.default.removeItem(at: root) }
        let outcome = await store.attachFiles(try [file(root, "a.txt"), file(root, "b.txt"), file(root, "c.txt")])
        XCTAssertEqual(outcome.added, 1)
        XCTAssertEqual(outcome.skippedForCapacity, 2)
        XCTAssertEqual(store.draft.media.count, 10)

        let (full, fullRoot) = makeStore(existing: 10)
        defer { try? FileManager.default.removeItem(at: fullRoot) }
        let refused = await full.attachFiles(try [file(fullRoot, "x.txt"), file(fullRoot, "y.txt")])
        XCTAssertEqual(refused.added, 0)
        XCTAssertEqual(refused.skippedForCapacity, 2)
        XCTAssertEqual(full.draft.media.count, 10)
        XCTAssertEqual(importedFileCount(fullRoot.appendingPathComponent("media")), 0,
                       "a refused item is not imported into the draft media store")
        XCTAssertEqual(full.publishError,
            "2 items weren't added because this draft can hold up to 10 items. Your draft is safe.")
    }

    @MainActor
    func testCarouselOffHoldsOneAndUncappedHoldsMoreThanTen() async throws {
        var noCarousel = CreationCapabilities.production
        noCarousel.carouselPost = false
        let (single, root) = makeStore(capabilities: noCarousel, existing: 0)
        defer { try? FileManager.default.removeItem(at: root) }
        let outcome = await single.attachFiles(try [file(root, "a.txt"), file(root, "b.txt"), file(root, "c.txt")])
        XCTAssertEqual(outcome.added, 1)
        XCTAssertEqual(outcome.skippedForCapacity, 2)
        XCTAssertEqual(outcome.limit, 1)
        XCTAssertNil(CreationValidator.problem(for: single.draft, capabilities: noCarousel))

        var uncapped = CreationCapabilities.production
        uncapped.maxMediaCount = nil
        let (open, openRoot) = makeStore(capabilities: uncapped, existing: 0)
        defer { try? FileManager.default.removeItem(at: openRoot) }
        let many = try (0..<12).map { try file(openRoot, "f\($0).txt") }
        let added = await open.attachFiles(many)
        XCTAssertEqual(added.added, 12, "the picker's per-pick batch is not a draft limit")
        XCTAssertEqual(added.skippedForCapacity, 0)
        XCTAssertNil(added.message)
        XCTAssertNil(CreationValidator.problem(for: open.draft, capabilities: uncapped))
    }

    @MainActor
    func testFullDraftRefusesCameraBeforePreparingAndRestoredExcessIsKept() async {
        let (store, root) = makeStore(existing: 10)
        defer { try? FileManager.default.removeItem(at: root) }
        // Bytes that could never be prepared, and a video that does
        // not exist: capacity answers first, so neither is a failure
        // and no re-encode or asset load is paid for.
        let photo = await store.attachCapturedPhoto(Data([0, 1, 2]), mimeType: "image/jpeg")
        XCTAssertEqual(photo.skippedForCapacity, 1)
        XCTAssertEqual(photo.failed, 0)
        let video = await store.attachCameraVideo(root.appendingPathComponent("nope.mov"))
        XCTAssertEqual(video.skippedForCapacity, 1)
        XCTAssertEqual(video.failed, 0)
        XCTAssertEqual(store.draft.media.count, 10)

        // A draft restored over the limit keeps every item: refused
        // whole by the validator, never trimmed behind the person.
        let (over, overRoot) = makeStore(existing: 11)
        defer { try? FileManager.default.removeItem(at: overRoot) }
        XCTAssertEqual(over.remainingMediaSlots, 0)
        XCTAssertEqual(CreationValidator.problem(for: over.draft, capabilities: over.capabilities),
                       .tooManyFiles(limit: 10))
        let refused = await over.attachCapturedPhoto(Data([0]), mimeType: "image/jpeg")
        XCTAssertEqual(refused.skippedForCapacity, 1)
        XCTAssertEqual(over.draft.media.count, 11)
    }

    // MARK: - Full-draft copy and preflights (review 6342321245)

    func testCapacityNoticeIsTrueAtAndOverTheLimit() {
        let caps = CreationCapabilities.production
        XCTAssertNil(caps.mediaCapacityNotice(existingCount: 9))
        var uncapped = caps
        uncapped.maxMediaCount = nil
        XCTAssertNil(uncapped.mediaCapacityNotice(existingCount: 50),
                     "an uncapped draft is never full")

        XCTAssertEqual(caps.mediaCapacityNotice(existingCount: 10),
            CreationMediaCapacityNotice(
                title: "This draft is full.",
                detail: "It can hold up to 10 items. Remove one to add another."))
        // The restored 11-at-10 draft: removing one only brings it
        // within the limit, so the copy must not promise a slot for it.
        XCTAssertEqual(caps.mediaCapacityNotice(existingCount: 11),
            CreationMediaCapacityNotice(
                title: "This draft is over the limit.",
                detail: "It has 11 items, but it can hold up to 10 items. "
                    + "Remove 1 item to bring it within the limit, or 2 items to add another."))
        XCTAssertEqual(caps.mediaCapacityNotice(existingCount: 14)?.detail,
            "It has 14 items, but it can hold up to 10 items. "
            + "Remove 4 items to bring it within the limit, or 5 items to add another.")

        var single = caps
        single.carouselPost = false
        XCTAssertEqual(single.mediaCapacityNotice(existingCount: 1)?.detail,
            "It can hold up to 1 item. Remove one to add another.")
        XCTAssertEqual(single.mediaCapacityNotice(existingCount: 2)?.detail,
            "It has 2 items, but it can hold up to 1 item. "
            + "Remove 1 item to bring it within the limit, or 2 items to add another.")

        var none = caps
        none.maxMediaCount = 0
        XCTAssertEqual(none.mediaCapacityNotice(existingCount: 0),
            CreationMediaCapacityNotice(
                title: "Attachments aren't available.",
                detail: "This draft can't hold attachments."))
        XCTAssertEqual(none.mediaCapacityNotice(existingCount: 1)?.detail,
            "This draft can't hold attachments. Remove its 1 item before posting.")
        XCTAssertEqual(none.mediaCapacityNotice(existingCount: 3)?.detail,
            "This draft can't hold attachments. Remove its 3 items before posting.")
    }

    @MainActor
    func testPreflightsRefuseBeforeDownloadCaptureOrRecording() {
        // What the GIF and panel paths call before any network work:
        // the same one-item outcome the store would have reported
        // after the download, said before it.
        let (full, root) = makeStore(existing: 10)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertTrue(full.refuseSingleAttachIfFull())
        XCTAssertEqual(full.publishError,
            "1 item wasn't added because this draft can hold up to 10 items. Your draft is safe.")
        XCTAssertEqual(full.draft.media.count, 10)
        // What the dock camera, video, file and voice tools call,
        // when no item exists yet to count.
        XCTAssertTrue(full.refuseAttachStartIfFull())
        XCTAssertEqual(full.publishError,
            "This draft is full. It can hold up to 10 items. Remove one to add another. Your draft is safe.")

        let (over, overRoot) = makeStore(existing: 11)
        defer { try? FileManager.default.removeItem(at: overRoot) }
        XCTAssertTrue(over.refuseAttachStartIfFull())
        XCTAssertEqual(over.publishError,
            "This draft is over the limit. It has 11 items, but it can hold up to 10 items. "
            + "Remove 1 item to bring it within the limit, or 2 items to add another. Your draft is safe.")
        XCTAssertEqual(over.draft.media.count, 11, "refusing never trims the draft")

        var none = CreationCapabilities.production
        none.maxMediaCount = 0
        let (zero, zeroRoot) = makeStore(capabilities: none, existing: 0)
        defer { try? FileManager.default.removeItem(at: zeroRoot) }
        XCTAssertTrue(zero.refuseSingleAttachIfFull())
        XCTAssertEqual(zero.publishError,
            "1 item wasn't added because attachments aren't available for this draft. Your draft is safe.")
        XCTAssertTrue(zero.refuseAttachStartIfFull())

        // A slot left, and an uncapped draft, refuse nothing and say
        // nothing -- the preflights never invent an error.
        let (room, roomRoot) = makeStore(existing: 9)
        defer { try? FileManager.default.removeItem(at: roomRoot) }
        XCTAssertFalse(room.refuseSingleAttachIfFull())
        XCTAssertFalse(room.refuseAttachStartIfFull())
        XCTAssertNil(room.mediaCapacityNotice)
        XCTAssertNil(room.publishError)

        var uncapped = CreationCapabilities.production
        uncapped.maxMediaCount = nil
        let (open, openRoot) = makeStore(capabilities: uncapped, existing: 12)
        defer { try? FileManager.default.removeItem(at: openRoot) }
        XCTAssertFalse(open.refuseSingleAttachIfFull())
        XCTAssertFalse(open.refuseAttachStartIfFull())
        XCTAssertNil(open.publishError)
    }

    @MainActor
    func testPerItemCallsCanLeaveReportingToTheAggregate() async {
        // The asset grid's shape: the per-item call publishes no
        // message of its own, and the one aggregate is what is said.
        let (store, root) = makeStore(existing: 10)
        defer { try? FileManager.default.removeItem(at: root) }
        let refused = await store.attachCameraVideo(
            root.appendingPathComponent("nope.mov"), reportsOutcome: false)
        XCTAssertEqual(refused.skippedForCapacity, 1)
        XCTAssertNil(store.publishError, "no intermediate per-item message")
        var outcome = CreationAttachOutcome(limit: store.capabilities.mediaLimit)
        outcome.merge(refused)
        store.reportAttachOutcome(outcome)
        XCTAssertEqual(store.publishError,
            "1 item wasn't added because this draft can hold up to 10 items. Your draft is safe.")
    }

    // MARK: - Fixtures

    @MainActor
    private func makeStore(
        capabilities: CreationCapabilities = .production,
        existing: Int
    ) -> (CreationStudioStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let media = DraftMediaStore(fileStore: PrivateFileStore(
            domain: .draftMedia, rootURL: root.appendingPathComponent("media")))
        let drafts = DraftStore(
            capabilities: DraftBackendCapabilities(),
            fileStore: PrivateFileStore(domain: .drafts, rootURL: root.appendingPathComponent("drafts")),
            mediaStore: media, autosaveMilliseconds: 1)
        drafts.setAccountID("acct-cap")
        let store = CreationStudioStore(
            kind: .post, accountID: "acct-cap", originPath: nil, drafts: drafts,
            mediaStore: media, publisher: SpyPublishingRepository(counter: ScheduleCallCounter()),
            uploader: SpyMediaUploader(counter: ScheduleCallCounter()), capabilities: capabilities)
        store.draft.media = (0..<existing).map {
            CreationMedia(id: "existing-\($0)", kind: .document, filename: "acct-cap/existing-\($0).txt",
                          altText: "", pixelWidth: nil, pixelHeight: nil, byteCount: 4,
                          duration: nil, sensitive: false)
        }
        return (store, root)
    }

    private func file(_ root: URL, _ name: String) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(name)
        try Data("real bytes for \(name)".utf8).write(to: url)
        return url
    }

    private func importedFileCount(_ root: URL) -> Int {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return 0 }
        return enumerator.compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
            .count
    }
}
