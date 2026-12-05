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

    // MARK: - Schedule window (5 min – 30 days)

    func testSchedulePolicyBounds() {
        let now = Date()
        XCTAssertFalse(PostSchedulePolicy.isValid(now.addingTimeInterval(60), now: now))
        XCTAssertTrue(PostSchedulePolicy.isValid(now.addingTimeInterval(6 * 60), now: now))
        XCTAssertTrue(PostSchedulePolicy.isValid(now.addingTimeInterval(24 * 3_600), now: now))
        XCTAssertFalse(PostSchedulePolicy.isValid(now.addingTimeInterval(31 * 24 * 3_600), now: now))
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

    // MARK: - Request body

    func testPostBodyIncludesScheduledAtOnlyWhenSet() {
        let scheduled = scheduledDraft(at: Date().addingTimeInterval(3_600))
        let body = CreationPayloadEncoder.postBody(from: scheduled)
        XCTAssertTrue(CreationPayloadEncoder.keys(in: body).contains("scheduledAt"))
        let raw = body["scheduledAt"]?.string
        XCTAssertNotNil(raw)
        XCTAssertNotNil(ModulaISODate.parse(raw ?? ""))
        XCTAssertEqual(
            ModulaISODate.parse(raw ?? "")?.timeIntervalSinceReferenceDate,
            scheduled.scheduledAt?.timeIntervalSinceReferenceDate ?? 0,
            accuracy: 1
        )

        var immediate = scheduled
        immediate.scheduledAt = nil
        XCTAssertFalse(CreationPayloadEncoder.keys(in: CreationPayloadEncoder.postBody(from: immediate)).contains("scheduledAt"))
    }

    // MARK: - Scheduled-post decode

    func testScheduledPostDecodesBareAndEnveloped() throws {
        let bare = try XCTUnwrap(ScheduledPost.decode(.object([
            "id": .string("sched-1"),
            "text": .string("Hello later"),
            "scheduledAt": .string("2026-12-05T09:00:00Z"),
            "status": .string("scheduled"),
            "audience": .string("public")
        ])))
        XCTAssertEqual(bare.id, "sched-1")
        XCTAssertEqual(bare.preview, "Hello later")
        XCTAssertTrue(bare.isPending)
        XCTAssertEqual(bare.scheduledAt, ModulaISODate.parse("2026-12-05T09:00:00Z"))

        let enveloped = try XCTUnwrap(ScheduledPost.decode(.object([
            "post": .object([
                "id": .string("sched-2"),
                "text": .string("Wrapped"),
                "scheduledAt": .string("2026-12-05T10:00:00Z"),
                "status": .string("scheduled")
            ])
        ])))
        XCTAssertEqual(enveloped.id, "sched-2")
    }

    func testScheduledPostDecodeFailsWithoutScheduledAt() {
        XCTAssertNil(ScheduledPost.decode(.object([
            "id": .string("sched-3"),
            "text": .string("No date"),
            "status": .string("published")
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

    // MARK: - Helpers

    private func scheduledDraft(at date: Date) -> CreationDraft {
        var draft = CreationDraft.fresh(kind: .post, accountID: "acct-1", audience: .everyone)
        draft.text = "Scheduled hello"
        draft.scheduledAt = date
        return draft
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
