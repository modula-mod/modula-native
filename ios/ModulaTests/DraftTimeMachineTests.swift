import Foundation
import XCTest
@testable import Modula

/// Composer slice C — draft time machine, A/B branches, recovery,
/// offline queue, quiet hours and captures. Local stores in a temporary
/// root and a spy publisher; no network, no UI, no clipboard.
@MainActor
final class DraftTimeMachineTests: XCTestCase {

    private func makeStore(account: String = "acct-c") -> (DraftStore, DraftMediaStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let media = DraftMediaStore(fileStore: PrivateFileStore(domain: .draftMedia, rootURL: root))
        let store = DraftStore(
            capabilities: DraftBackendCapabilities(),
            fileStore: PrivateFileStore(domain: .drafts, rootURL: root),
            mediaStore: media, autosaveMilliseconds: 1
        )
        store.setAccountID(account)
        return (store, media, root)
    }

    private func post(_ id: String, _ text: String, account: String = "acct-c") -> PostDraft {
        PostDraft(id: id, accountID: account, text: text, mediaReferences: [],
                  audience: "private", lastEdited: Date())
    }

    // MARK: Versions

    func testAutosaveCheckpointsReplacedWordsAndRestoreIsUndoable() throws {
        let (store, _, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        store.upsertPost(post("d1", "First words"), debounce: false)
        store.upsertPost(post("d1", "Second words"), debounce: false)
        XCTAssertEqual(store.versions(for: "d1").map(\.snapshot.text), ["First words"])

        let version = try XCTUnwrap(store.versions(for: "d1").first)
        XCTAssertTrue(store.restoreVersion(version))
        XCTAssertEqual(store.postDraft(id: "d1")?.text, "First words")
        XCTAssertTrue(store.versions(for: "d1").contains { $0.snapshot.text == "Second words" },
                      "restoring keeps the words it replaced")
    }

    func testSyncBookkeepingIsNotAVersion() {
        var a = post("d1", "Same")
        var b = a
        b.serverID = "srv"; b.serverVersion = 3; b.syncState = .synced
        b.lastEdited = Date().addingTimeInterval(9_999); b.state = "failed"
        a.syncState = .pending
        XCTAssertTrue(DraftTimeMachineLogic.sameContent(a, b))
        XCTAssertFalse(DraftTimeMachineLogic.shouldCheckpoint(
            previous: a, next: b, lastVersionAt: nil, now: Date()))
    }

    func testCheckpointThrottleAndCap() {
        let now = Date()
        XCTAssertFalse(DraftTimeMachineLogic.shouldCheckpoint(
            previous: post("d", "a"), next: post("d", "b"),
            lastVersionAt: now.addingTimeInterval(-30), now: now))
        XCTAssertTrue(DraftTimeMachineLogic.shouldCheckpoint(
            previous: post("d", "a"), next: post("d", "b"),
            lastVersionAt: now.addingTimeInterval(-121), now: now))
        let many = (0..<70).map {
            DraftVersion(id: "\($0)", draftID: "d", createdAt: now.addingTimeInterval(Double($0)),
                         reason: "Autosave", snapshot: post("d", "v\($0)"))
        }
        XCTAssertEqual(DraftTimeMachineLogic.trimmedVersions(many).count, 50)
        XCTAssertEqual(DraftTimeMachineLogic.trimmedVersions(many).first?.snapshot.text, "v69")
    }

    func testHistorySurvivesReloadAndAccountResetClearsIt() {
        let (store, media, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        store.upsertPost(post("d1", "Keep"), debounce: false)
        XCTAssertTrue(store.saveVersionNow(id: "d1"))
        let reloaded = DraftStore(
            capabilities: DraftBackendCapabilities(),
            fileStore: PrivateFileStore(domain: .drafts, rootURL: root), mediaStore: media)
        reloaded.setAccountID("acct-c")
        XCTAssertEqual(reloaded.versions(for: "d1").count, 1)
        reloaded.resetForAccountChange()
        XCTAssertTrue(reloaded.timeArchive.isEmpty)
        XCTAssertTrue(reloaded.posts.isEmpty)
    }

    func testArchiveIsAccountScoped() {
        let (store, _, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        store.upsertPost(post("d1", "Mine"), debounce: false)
        _ = store.saveVersionNow(id: "d1")
        store.setAccountID("someone-else")
        XCTAssertTrue(store.versions(for: "d1").isEmpty)
        XCTAssertTrue(store.posts.isEmpty)
    }

    // MARK: Branches

    func testBranchIsIndependentDraftWithCopiedLocalMedia() throws {
        let (store, media, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = try media.importJPEG(Data([0xff, 0xd8, 0xff]), accountID: "acct-c", width: 1, height: 1)
        var draft = post("d1", "Original")
        draft.media = [photo]; draft.mediaReferences = [photo.id]
        draft.scheduledAt = Date().addingTimeInterval(3_600)
        store.upsertPost(draft, debounce: false)

        let result = try XCTUnwrap(store.createBranch(from: "d1"))
        XCTAssertEqual(result.label, "B")
        XCTAssertEqual(result.droppedMediaCount, 0)
        let branch = try XCTUnwrap(store.postDraft(id: result.draftID))
        XCTAssertNotEqual(branch.id, "d1")
        XCTAssertNotEqual(branch.idempotencyKey, store.postDraft(id: "d1")?.idempotencyKey)
        XCTAssertNil(branch.serverID)
        XCTAssertNil(branch.scheduledAt, "a branch does not inherit the schedule")
        XCTAssertEqual(branch.media.count, 1)
        XCTAssertNotEqual(branch.media.first?.id, photo.id, "media is copied, never shared")
        XCTAssertNil(branch.media.first?.remoteAttachmentID)
        XCTAssertEqual(store.branchLabel(for: result.draftID), "Version B")

        let second = try XCTUnwrap(store.createBranch(from: result.draftID))
        XCTAssertEqual(second.label, "C", "branching a branch stays in the same family")
    }

    func testBranchDropsServerOnlyMediaAndCountsIt() throws {
        let (store, _, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var draft = post("d1", "Words")
        draft.media = [CreationMedia(id: "m1", kind: .image, filename: "greenfield-m1",
                                     altText: "", pixelWidth: nil, pixelHeight: nil,
                                     byteCount: nil, duration: nil, sensitive: false,
                                     remoteAttachmentID: "att-1")]
        store.upsertPost(draft, debounce: false)
        let result = try XCTUnwrap(store.createBranch(from: "d1"))
        XCTAssertEqual(result.droppedMediaCount, 1)
        XCTAssertTrue(store.postDraft(id: result.draftID)?.media.isEmpty == true)
    }

    // MARK: Recovery

    func testDiscardedPostRestoresAsFreshDraft() throws {
        let (store, _, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var draft = post("d1", "Thrown away")
        draft.serverID = "srv-1"; draft.serverVersion = 2
        let oldKey = draft.idempotencyKey
        store.upsertPost(draft, debounce: false)
        store.discardPost(id: "d1")
        XCTAssertNil(store.postDraft(id: "d1"))
        let deleted = try XCTUnwrap(store.deletedDrafts.first)
        XCTAssertTrue(store.restoreDeleted(id: deleted.id))
        let restored = try XCTUnwrap(store.postDraft(id: "d1"))
        XCTAssertEqual(restored.text, "Thrown away")
        XCTAssertNil(restored.serverID, "the server copy was really deleted")
        XCTAssertNotEqual(restored.idempotencyKey, oldKey)
        XCTAssertTrue(store.deletedDrafts.isEmpty)
    }

    func testSentAndPublishedDiscardsKeepNoRecoveryCopy() {
        let (store, _, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        store.upsertInMail(InMailDraft(toHandle: "reader", subject: "S", body: "Sent words"), debounce: false)
        store.discardInMail(keepForRecovery: false)
        XCTAssertTrue(store.deletedDrafts.isEmpty)
        store.upsertStory(StoryDraft(id: "s1", mediaAssetIDs: [], caption: "Live", lastEdited: Date()), debounce: false)
        store.discardStory(id: "s1", keepForRecovery: false)
        XCTAssertTrue(store.deletedDrafts.isEmpty)
    }

    func testDeletedRetentionIsThirtyDays() {
        let now = Date()
        let old = DeletedDraft(id: "a", deletedAt: now.addingTimeInterval(-31 * 86_400), payload: .post(post("d", "x")))
        let fresh = DeletedDraft(id: "b", deletedAt: now.addingTimeInterval(-86_400), payload: .post(post("e", "y")))
        XCTAssertEqual(DraftTimeMachineLogic.retainedDeleted([old, fresh], now: now).map(\.id), ["b"])
    }

    // MARK: Offline queue

    func testRetryableClassification() {
        XCTAssertTrue(DraftTimeMachineLogic.isRetryable(URLError(.notConnectedToInternet)))
        XCTAssertTrue(DraftTimeMachineLogic.isRetryable(URLError(.timedOut)))
        XCTAssertFalse(DraftTimeMachineLogic.isRetryable(URLError(.cancelled)))
        XCTAssertTrue(DraftTimeMachineLogic.isRetryable(APIError.rejected(503, "UNAVAILABLE")))
        XCTAssertTrue(DraftTimeMachineLogic.isRetryable(APIError.rejected(429, "RATE_LIMITED")))
        XCTAssertFalse(DraftTimeMachineLogic.isRetryable(APIError.rejected(400, "VALIDATION_FAILED")))
        XCTAssertFalse(DraftTimeMachineLogic.isRetryable(APIError.rejected(500, "VALIDATION_FAILED")))
        XCTAssertFalse(DraftTimeMachineLogic.isRetryable(APIError.rejected(409, "CONFLICT")))
        XCTAssertFalse(DraftTimeMachineLogic.isRetryable(APIError.unauthenticated))
        XCTAssertTrue(DraftTimeMachineLogic.isRetryable(DraftSyncError.waiting("later")))
        XCTAssertFalse(DraftTimeMachineLogic.isRetryable(DraftSyncError.conflict))
    }

    func testBackoffDoublesAndCaps() {
        XCTAssertEqual(DraftTimeMachineLogic.backoff(attempts: 1), 60)
        XCTAssertEqual(DraftTimeMachineLogic.backoff(attempts: 2), 120)
        XCTAssertEqual(DraftTimeMachineLogic.backoff(attempts: 4), 480)
        XCTAssertEqual(DraftTimeMachineLogic.backoff(attempts: 30), 3_600)
    }

    func testQueuePublishesExactlyTheFrozenWordsAndIdentity() async throws {
        let (store, _, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var creation = CreationDraft.fresh(kind: .post, accountID: "acct-c", audience: .onlyMe)
        creation.id = "q1"; creation.text = "Queued words"; creation.actingActorId = "page-7"
        store.upsertCreation(creation, debounce: false)
        XCTAssertNil(store.enqueueOfflinePublish(creation, error: URLError(.notConnectedToInternet)))
        XCTAssertEqual(store.queuedItem(for: "q1")?.actingActorId, "page-7")

        let spy = QueueSpyPublisher()
        // Not due yet: backoff is honoured.
        var count = await store.retryOfflineQueue(publisher: spy)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(spy.published.isEmpty)
        count = await store.retryOfflineQueue(publisher: spy, force: true)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(spy.published.map(\.text), ["Queued words"])
        XCTAssertEqual(spy.published.first?.actingActorId, "page-7")
        XCTAssertEqual(spy.published.first?.idempotencyKey, creation.idempotencyKey)
        XCTAssertTrue(store.offlineQueue.isEmpty)
        XCTAssertNil(store.postDraft(id: "q1"))
    }

    func testEditingAQueuedDraftStopsItPosting() async {
        let (store, _, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var creation = CreationDraft.fresh(kind: .post, accountID: "acct-c", audience: .onlyMe)
        creation.id = "q2"; creation.text = "Before"
        store.upsertCreation(creation, debounce: false)
        XCTAssertNil(store.enqueueOfflinePublish(creation, error: URLError(.timedOut)))
        store.upsertPost(post("q2", "Edited after queueing"), debounce: false)
        let spy = QueueSpyPublisher()
        let count = await store.retryOfflineQueue(publisher: spy, force: true)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(spy.published.isEmpty, "neither stale nor unreviewed words post")
        XCTAssertNotNil(store.queuedItem(for: "q2")?.blockedReason)
        XCTAssertEqual(store.postDraft(id: "q2")?.text, "Edited after queueing")
    }

    func testPollsAndRefusalsNeverQueue() {
        let (store, _, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var creation = CreationDraft.fresh(kind: .poll, accountID: "acct-c", audience: .onlyMe)
        creation.id = "q3"; creation.text = "Which?"
        creation.poll = PollDraft.blank(optionLimit: 4)
        store.upsertCreation(creation, debounce: false)
        XCTAssertNotNil(store.enqueueOfflinePublish(creation, error: URLError(.timedOut)))
        XCTAssertTrue(store.offlineQueue.isEmpty)

        var plain = CreationDraft.fresh(kind: .post, accountID: "acct-c", audience: .onlyMe)
        plain.id = "q4"; plain.text = "Words"
        store.upsertCreation(plain, debounce: false)
        XCTAssertNotNil(store.enqueueOfflinePublish(plain, error: APIError.rejected(400, "VALIDATION_FAILED")))
        XCTAssertTrue(store.offlineQueue.isEmpty)
    }

    func testRetryFailureBacksOffAndKeepsThePost() async throws {
        let (store, _, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var creation = CreationDraft.fresh(kind: .post, accountID: "acct-c", audience: .onlyMe)
        creation.id = "q5"; creation.text = "Still here"
        store.upsertCreation(creation, debounce: false)
        XCTAssertNil(store.enqueueOfflinePublish(creation, error: URLError(.timedOut)))
        let spy = QueueSpyPublisher()
        spy.error = URLError(.notConnectedToInternet)
        let count = await store.retryOfflineQueue(publisher: spy, force: true)
        XCTAssertEqual(count, 0)
        let item = try XCTUnwrap(store.queuedItem(for: "q5"))
        XCTAssertEqual(item.attempts, 2)
        XCTAssertNil(item.blockedReason)
        XCTAssertGreaterThan(item.nextAttemptAt, Date())
        XCTAssertEqual(store.postDraft(id: "q5")?.text, "Still here")
    }

    // MARK: Quiet Hours

    func testQuietHoursMovesToWindowEndInSavedZone() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let window = QuietHoursWindow(enabled: true, startMinutes: 22 * 60, endMinutes: 7 * 60,
                                      timezoneIdentifier: "Europe/London")
        // 23:30 London on 14 Dec 2026 is inside 22:00–07:00.
        let inside = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 14, hour: 23, minute: 30)))
        let adjusted = DraftTimeMachineLogic.quietAdjusted(inside, window: window)
        let parts = calendar.dateComponents([.day, .hour, .minute], from: adjusted)
        XCTAssertEqual(parts.day, 15)
        XCTAssertEqual(parts.hour, 7)
        XCTAssertEqual(parts.minute, 0)
        XCTAssertFalse(window.contains(adjusted))

        let daytime = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 14, hour: 12, minute: 0)))
        XCTAssertEqual(DraftTimeMachineLogic.quietAdjusted(daytime, window: window), daytime)
    }

    func testQuietHoursAcrossDaylightSavingAndManualForms() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let window = QuietHoursWindow(enabled: true, startMinutes: 22 * 60, endMinutes: 7 * 60,
                                      timezoneIdentifier: "Europe/London")
        // The night the clocks go forward (29 Mar 2026): the result is
        // still 07:00 wall clock, not an hour out.
        let inside = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 3, day: 28, hour: 23, minute: 0)))
        let adjusted = DraftTimeMachineLogic.quietAdjusted(inside, window: window)
        XCTAssertEqual(calendar.dateComponents([.hour, .minute], from: adjusted).hour, 7)
        XCTAssertFalse(window.contains(adjusted))

        let until = Date().addingTimeInterval(7_200)
        var manual = QuietHoursWindow(enabled: false, startMinutes: 22 * 60, endMinutes: 7 * 60)
        manual.manualActive = true; manual.manualUntil = until
        XCTAssertEqual(DraftTimeMachineLogic.quietAdjusted(Date().addingTimeInterval(600), window: manual), until)
        manual.manualUntil = nil
        let picked = Date().addingTimeInterval(600)
        XCTAssertEqual(DraftTimeMachineLogic.quietAdjusted(picked, window: manual), picked,
                       "until-I-turn-it-off has no end to hold a post to")
    }

    // MARK: Captures

    func testCapturePartsKeepsOnlyHttpLinks() {
        XCTAssertEqual(DraftTimeMachineLogic.captureParts("look https://example.com/a now")?.urlString,
                       "https://example.com/a")
        XCTAssertEqual(DraftTimeMachineLogic.captureParts("look https://example.com/a now")?.text, "look now")
        XCTAssertNil(DraftTimeMachineLogic.captureParts("javascript:alert(1)")?.urlString)
        XCTAssertNil(DraftTimeMachineLogic.captureParts("file:///etc/passwd")?.urlString)
        XCTAssertNil(DraftTimeMachineLogic.captureParts("   "))
    }

    func testCaptureBecomesSyncedShapeDraftAndLeavesInbox() throws {
        let (store, _, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertTrue(store.addCapture(rawText: "worth reading https://example.com/x", source: "Pasted"))
        let capture = try XCTUnwrap(store.captures.first)
        let id = try XCTUnwrap(store.draftFromCapture(id: capture.id))
        XCTAssertEqual(store.postDraft(id: id)?.text, "worth reading")
        XCTAssertEqual(store.postDraft(id: id)?.linkURL, "https://example.com/x")
        XCTAssertEqual(store.postDraft(id: id)?.accountID, "acct-c")
        XCTAssertTrue(store.captures.isEmpty)
    }

    func testPhotoCaptureMediaSurvivesCleanupAndMovesToDraft() throws {
        let (store, media, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertTrue(store.addCapturePhoto(jpeg: Data([0xff, 0xd8, 0xff]), width: 1, height: 1))
        let capture = try XCTUnwrap(store.captures.first)
        let photo = try XCTUnwrap(capture.media)
        // An unrelated discard runs orphan cleanup; the capture photo stays.
        store.upsertPost(post("other", "x"), debounce: false)
        store.discardPost(id: "other", keepForRecovery: false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: media.fileURL(photo).path))
        let id = try XCTUnwrap(store.draftFromCapture(id: capture.id))
        XCTAssertEqual(store.postDraft(id: id)?.media.first?.id, photo.id)
    }
}

private final class QueueSpyPublisher: PublishingRepository, @unchecked Sendable {
    var published: [CreationDraft] = []
    var error: (any Error)?

    func publish(_ draft: CreationDraft) async throws -> SocialPost {
        if let error { throw error }
        published.append(draft)
        return Self.post(text: draft.text)
    }

    func schedule(_ draft: CreationDraft) async throws -> ScheduledPost {
        throw APIError.invalidResponse
    }
}

private extension QueueSpyPublisher {
    static func post(text: String) -> SocialPost {
        SocialPost(
            id: UUID().uuidString, author: nil, createdAt: Date(), editedAt: nil, editCount: nil,
            feed: "following", text: text, kind: .text, visibility: .public, audience: "private",
            media: [], link: nil, module: nil, glowColour: nil,
            engagement: PostEngagement(liked: false, saved: false, reposted: false, viewerReaction: nil,
                                       likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0)
        )
    }
}
