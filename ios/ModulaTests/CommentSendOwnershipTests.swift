import XCTest
@testable import Modula

/// I04 + I01 (comments), 2026-12-10 input audit.
///
/// A comment send owns only the snapshot it submitted: the editor and
/// attachments stay live while the request runs, so success must not discard
/// text, reply/quote context or media that arrived in flight, and failure
/// writes no composer state at all. `send()` returns true only after the
/// server acknowledged, which is what the island success and the assistant
/// celebration are gated on (the view wiring itself needs a device).
/// Reply/quote context persists with the draft text, scoped to the same
/// acting actor + post; staged media does not persist and the composer says
/// so while it is staged. No retry is tested because none exists: the server
/// comment route has no dedupe, so a lost-response retry would duplicate.
@MainActor
final class CommentSendOwnershipTests: XCTestCase {
    private var stores: [PostCommentsStore] = []
    private var keys: [String] = []

    override func tearDown() async throws {
        // Flush cancels the debounced draft save, so nothing rewrites a key
        // after it is removed below.
        for store in stores { store.flushDraft() }
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        stores = []
        keys = []
        try await super.tearDown()
    }

    /// Holds the fake transport open until the test has edited the composer.
    @MainActor
    private final class Gate {
        private(set) var entered = false
        private var continuation: CheckedContinuation<Void, Never>?
        func wait() async {
            entered = true
            await withCheckedContinuation { continuation = $0 }
        }
        func open() {
            continuation?.resume()
            continuation = nil
        }
    }

    @MainActor
    private final class Capture {
        var text: String?
        var parentID: String?
        var quotedID: String?
        var mediaCount = 0
        var shouldFail = false
    }

    private func comment(id: String, postID: String, text: String = "target", parentID: String? = nil) -> SocialComment {
        SocialComment(
            id: id, postID: postID,
            author: SocialAuthor(id: "actor-\(id)", handle: "handle-\(id)", displayName: "Name \(id)", avatarURL: nil),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000), editedAt: nil, text: text,
            parentID: parentID, replyCount: 0, liked: false, likeCount: 0, isPending: false
        )
    }

    private func makeStore(postID: String = "post-\(UUID().uuidString)", actingActorId: String? = nil, gate: Gate? = nil, capture: Capture? = nil) -> PostCommentsStore {
        keys.append(PostCommentsStore.draftKey(actingActorId: actingActorId, postID: postID))
        keys.append(PostCommentsStore.draftContextKey(actingActorId: actingActorId, postID: postID))
        // Typed optional, assigned in branches: a nil-vs-closure ternary in
        // the initializer argument left the compiler unable to infer the
        // @MainActor closure type.
        let createCommentOverride: (@MainActor (SocialPostID, String, SocialCommentID?, [JSONValue], SocialCommentID?) async throws -> SocialComment)?
        if gate == nil && capture == nil {
            createCommentOverride = nil
        } else {
            createCommentOverride = { postID, text, parentID, media, quotedID in
                capture?.text = text
                capture?.parentID = parentID
                capture?.quotedID = quotedID
                capture?.mediaCount = media.count
                if let gate { await gate.wait() }
                if capture?.shouldFail == true { throw URLError(.notConnectedToInternet) }
                return SocialComment(id: "sent", postID: postID, author: nil, createdAt: Date(), editedAt: nil,
                                     text: text, parentID: parentID, replyCount: 0, liked: false, likeCount: 0, isPending: false)
            }
        }
        let store = PostCommentsStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")),
            postState: PostStateStore(),
            postID: postID,
            actingActorId: actingActorId,
            createCommentOverride: createCommentOverride
        )
        stores.append(store)
        return store
    }

    private func waitUntilEntered(_ gate: Gate) async {
        while !gate.entered { await Task.yield() }
    }

    // MARK: Success owns only its snapshot

    func testUnchangedComposerClearsEverythingOnAcknowledgement() async {
        let gate = Gate(); let capture = Capture()
        let store = makeStore(gate: gate, capture: capture)
        store.replyingTo = comment(id: "a", postID: store.postID)
        store.draft = "A"
        store.addPoll(question: "Q?", options: ["x", "y"], hours: nil)

        let sending = Task { await store.send() }
        await waitUntilEntered(gate)
        XCTAssertTrue(store.isSending)
        XCTAssertEqual(store.draft, "A", "nothing is cleared before acknowledgement")
        gate.open()

        let sent = await sending.value
        XCTAssertTrue(sent)
        XCTAssertEqual(capture.text, "A")
        XCTAssertEqual(capture.parentID, "a")
        XCTAssertEqual(capture.mediaCount, 1)
        XCTAssertEqual(store.draft, "")
        XCTAssertNil(store.replyingTo)
        XCTAssertTrue(store.pendingMedia.isEmpty)
        XCTAssertEqual(store.items.map(\.id), ["sent"])
        XCTAssertNil(UserDefaults.standard.string(forKey: PostCommentsStore.draftKey(actingActorId: nil, postID: store.postID)))
        XCTAssertNil(UserDefaults.standard.data(forKey: PostCommentsStore.draftContextKey(actingActorId: nil, postID: store.postID)))
    }

    func testEditsAndMediaAddedInFlightSurviveSuccess() async {
        let gate = Gate(); let capture = Capture()
        let store = makeStore(gate: gate, capture: capture)
        store.replyingTo = comment(id: "a", postID: store.postID)
        store.draft = "A"
        store.addPoll(question: "Q?", options: ["x", "y"], hours: nil)
        let submittedMedia = store.pendingMedia.map(\.id)

        let sending = Task { await store.send() }
        await waitUntilEntered(gate)
        store.draft = "A and B"
        store.addLocation(latitude: 1, longitude: 2, name: "Here")
        gate.open()

        let sent = await sending.value
        XCTAssertTrue(sent)
        XCTAssertEqual(capture.text, "A", "the request carried the snapshot, not the live text")
        XCTAssertEqual(store.draft, "A and B", "in-flight typing is not discarded or partially merged")
        XCTAssertEqual(store.replyingTo?.id, "a", "the newer text keeps the context it was typed under")
        XCTAssertEqual(store.pendingMedia.map(\.kind), [.location], "submitted media goes, in-flight media stays")
        XCTAssertTrue(Set(store.pendingMedia.map(\.id)).isDisjoint(with: submittedMedia))
    }

    func testOnlyMediaAddedInFlightClearsTextButKeepsContext() async {
        let gate = Gate()
        let store = makeStore(gate: gate, capture: Capture())
        store.quoting = comment(id: "a", postID: store.postID)
        store.draft = "A"

        let sending = Task { await store.send() }
        await waitUntilEntered(gate)
        store.addPoll(question: "Next?", options: ["x", "y"], hours: nil)
        gate.open()

        let sent = await sending.value
        XCTAssertTrue(sent)
        XCTAssertEqual(store.draft, "", "the submitted text was not edited, so it clears")
        XCTAssertEqual(store.quoting?.id, "a", "media staged in flight does not lose its quote")
        XCTAssertEqual(store.pendingMedia.count, 1)
    }

    func testRetargetingInFlightKeepsTheNewTargetAndSendsTheOldOne() async {
        let gate = Gate(); let capture = Capture()
        let store = makeStore(gate: gate, capture: capture)
        store.replyingTo = comment(id: "a", postID: store.postID)
        store.draft = "A"

        let sending = Task { await store.send() }
        await waitUntilEntered(gate)
        store.replyingTo = comment(id: "b", postID: store.postID)
        gate.open()

        let sent = await sending.value
        XCTAssertTrue(sent)
        XCTAssertEqual(capture.parentID, "a", "the request target was captured at submit")
        XCTAssertEqual(store.draft, "")
        XCTAssertEqual(store.replyingTo?.id, "b")
    }

    func testTypingBackToTheSameTextIsStillANewerEdit() async {
        let gate = Gate()
        let store = makeStore(gate: gate, capture: Capture())
        store.draft = "A"

        let sending = Task { await store.send() }
        await waitUntilEntered(gate)
        store.draft = "AB"
        store.draft = "A"
        gate.open()

        let sent = await sending.value
        XCTAssertTrue(sent)
        XCTAssertEqual(store.draft, "A", "revision, not value: the send never saw this edit")
    }

    func testOwnershipPlanTreatsRemovedMediaAsNothingNew() {
        let submitted = CommentSendOwnership(draftRevision: 3, contextRevision: 1, mediaIDs: ["m1", "m2"])
        XCTAssertEqual(
            submitted.successPlan(draftRevision: 3, contextRevision: 1, mediaIDs: ["m1"]),
            .init(clearsDraft: true, clearsContext: true, mediaIDsToRemove: ["m1", "m2"])
        )
        XCTAssertEqual(
            submitted.successPlan(draftRevision: 4, contextRevision: 2, mediaIDs: ["m1", "m3"]),
            .init(clearsDraft: false, clearsContext: false, mediaIDsToRemove: ["m1", "m2"])
        )
    }

    // MARK: Failure (I01 gate + I04 preservation)

    func testFailureReturnsFalseAndPreservesInFlightWork() async {
        let gate = Gate(); let capture = Capture()
        capture.shouldFail = true
        let store = makeStore(gate: gate, capture: capture)
        store.replyingTo = comment(id: "a", postID: store.postID)
        store.draft = "A"
        store.addPoll(question: "Q?", options: ["x", "y"], hours: nil)

        let sending = Task { await store.send() }
        await waitUntilEntered(gate)
        store.draft = "A and B"
        gate.open()

        let sent = await sending.value
        XCTAssertFalse(sent, "false is what keeps the success island and celebration from firing")
        XCTAssertEqual(store.draft, "A and B")
        XCTAssertEqual(store.replyingTo?.id, "a")
        XCTAssertEqual(store.pendingMedia.count, 1)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNotNil(store.composerError)
        XCTAssertFalse(store.isSending)
    }

    func testGuardedSendReturnsFalseWithoutTouchingTheComposer() async {
        let store = makeStore(capture: Capture())
        store.replyingTo = comment(id: "a", postID: store.postID)
        let sent = await store.send()
        XCTAssertFalse(sent, "empty send can never announce success")
        XCTAssertEqual(store.replyingTo?.id, "a")
    }

    // MARK: Persisted draft scope

    func testReplyContextReturnsWithTheTextForTheSameActorAndPostOnly() {
        let postID = "post-\(UUID().uuidString)"
        let store = makeStore(postID: postID, actingActorId: "page-1")
        store.replyingTo = comment(id: "reply-1", postID: postID, text: "original words", parentID: "root-1")
        store.draft = "unsent reply"
        store.flushDraft()

        let reopened = makeStore(postID: postID, actingActorId: "page-1")
        XCTAssertEqual(reopened.draft, "unsent reply")
        XCTAssertEqual(reopened.replyingTo?.id, "reply-1")
        XCTAssertEqual(reopened.replyingTo?.parentID, "root-1", "a reply to a reply still threads under its root")
        XCTAssertEqual(reopened.replyingTo?.author?.handle, "handle-reply-1")
        XCTAssertEqual(reopened.replyingTo?.text, "original words")
        XCTAssertNil(reopened.quoting)

        let personal = makeStore(postID: postID)
        XCTAssertEqual(personal.draft, "", "a page draft never surfaces in the personal composer")
        XCTAssertNil(personal.replyingTo)

        let otherPost = makeStore(actingActorId: "page-1")
        XCTAssertEqual(otherPost.draft, "")
        XCTAssertNil(otherPost.replyingTo)
    }

    func testQuoteContextPersistsAndCancellingRemovesIt() {
        let postID = "post-\(UUID().uuidString)"
        let store = makeStore(postID: postID)
        store.quoting = comment(id: "q1", postID: postID)
        store.draft = "quoted thought"
        store.flushDraft()

        let reopened = makeStore(postID: postID)
        XCTAssertEqual(reopened.quoting?.id, "q1")
        XCTAssertNil(reopened.replyingTo)

        reopened.quoting = nil
        let again = makeStore(postID: postID)
        XCTAssertNil(again.quoting, "a cancelled quote does not come back")
        XCTAssertEqual(again.draft, "quoted thought")
    }

    func testContextKeyStaysOutOfTheDraftTextFamilyButInsideAccountPurge() {
        let contextKey = PostCommentsStore.draftContextKey(actingActorId: nil, postID: "p1")
        XCTAssertFalse(contextKey.hasPrefix("comments.draft."),
                       "the excerpt is someone else's words: no draft-text export allowlist may match it")
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes.contains { contextKey.hasPrefix($0) })
        let textKey = PostCommentsStore.draftKey(actingActorId: nil, postID: "p1")
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes.contains { textKey.hasPrefix($0) })
    }

    func testUnreadableContextRestoresAsNoContext() {
        let postID = "post-\(UUID().uuidString)"
        keys.append(PostCommentsStore.draftContextKey(actingActorId: nil, postID: postID))
        UserDefaults.standard.set(Data("not json".utf8), forKey: PostCommentsStore.draftContextKey(actingActorId: nil, postID: postID))
        let store = makeStore(postID: postID)
        XCTAssertNil(store.replyingTo)
        XCTAssertNil(store.quoting)
    }

    // MARK: Assistant staging

    func testAssistantSuggestionNeverTakesOverALiveComposer() {
        let store = makeStore()
        let target = comment(id: "a", postID: store.postID)

        store.draft = "mine"
        XCTAssertFalse(store.stageAssistantReply(text: "suggested", comment: target))
        XCTAssertEqual(store.draft, "mine")
        XCTAssertNotNil(store.composerError)

        store.draft = ""
        store.addPoll(question: "Q?", options: ["x", "y"], hours: nil)
        XCTAssertFalse(store.stageAssistantReply(text: "suggested", comment: target),
                       "staged media must not ride along with a suggestion")
        XCTAssertEqual(store.pendingMedia.count, 1)

        store.removeMedia(id: store.pendingMedia[0].id)
        store.quoting = target
        XCTAssertFalse(store.stageAssistantReply(text: "suggested", comment: target))

        store.quoting = nil
        XCTAssertTrue(store.stageAssistantReply(text: "suggested", comment: target))
        XCTAssertEqual(store.draft, "suggested")
        XCTAssertEqual(store.replyingTo?.id, "a")
    }
}


/// I10: attachment capacity is reserved before any await, a failed
/// upload retries in place without re-picking, and removing a row
/// cancels its upload.
@MainActor
final class CommentAttachmentReservationTests: XCTestCase {
    @MainActor
    private final class UploadScript {
        var attempts: [PreparedMedia] = []
        var failuresLeft = 0
        var gate = false
        private(set) var entered = false
        private var continuation: CheckedContinuation<Void, Never>?
        func open() { continuation?.resume(); continuation = nil }
        func run(_ media: PreparedMedia) async throws -> String {
            attempts.append(media)
            entered = true
            if gate { await withCheckedContinuation { continuation = $0 } }
            if failuresLeft > 0 {
                failuresLeft -= 1
                throw URLError(.notConnectedToInternet)
            }
            return "remote-\(media.id)"
        }
    }

    private func makeStore(_ script: UploadScript) -> PostCommentsStore {
        PostCommentsStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")),
            postState: PostStateStore(),
            postID: "post-\(UUID().uuidString)",
            uploadOverride: { media in try await script.run(media) }
        )
    }

    private func tempFile(_ name: String = "notes.txt", bytes: String = "hello") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try Data(bytes.utf8).write(to: url)
        return url
    }

    func testSlotsReserveSynchronouslyAndRefuseBeyondLimit() {
        let store = makeStore(UploadScript())
        let ids = (0..<4).compactMap { _ in store.reserveMediaSlot(kind: .image) }
        XCTAssertEqual(ids.count, 4)
        XCTAssertEqual(store.remainingMediaCapacity, 0)
        XCTAssertNil(store.reserveMediaSlot(kind: .file), "a fifth source sees the reserved rows, not a stale count")
        XCTAssertNotNil(store.composerError)
        store.addPoll(question: "Q?", options: ["A", "B"], hours: nil)
        XCTAssertEqual(store.pendingMedia.count, 4, "synchronous paths count reservations too")
        store.removeMedia(id: ids[0])
        XCTAssertEqual(store.remainingMediaCapacity, 1)
        XCTAssertNotNil(store.reserveMediaSlot(kind: .video))
    }

    func testInFlightUploadHoldsItsSlotAgainstOtherSources() async throws {
        let script = UploadScript()
        script.gate = true
        let store = makeStore(script)
        for _ in 0..<3 { store.reserveMediaSlot(kind: .image) }
        let url = try tempFile()
        let adding = Task { await store.addFile(url) }
        while !script.entered { await Task.yield() }
        XCTAssertEqual(store.pendingMedia.count, 4, "the file row exists while it uploads")
        XCTAssertNil(store.reserveMediaSlot(kind: .image))
        store.addLocation(latitude: 1, longitude: 2, name: "Here")
        XCTAssertEqual(store.pendingMedia.count, 4)
        script.open()
        await adding.value
        XCTAssertTrue(store.pendingMedia.contains { $0.attachmentID != nil })
    }

    func testFailedUploadRetriesInPlaceWithoutRepicking() async throws {
        let script = UploadScript()
        script.failuresLeft = 1
        let store = makeStore(script)
        let url = try tempFile(bytes: "the exact bytes")
        await store.addFile(url)
        // The original is gone; retry must use what the first attempt kept.
        try FileManager.default.removeItem(at: url)
        let failed = try XCTUnwrap(store.pendingMedia.first)
        XCTAssertTrue(failed.failed)
        XCTAssertFalse(failed.isReady)
        await store.retryMedia(id: failed.id)
        let retried = try XCTUnwrap(store.pendingMedia.first)
        XCTAssertEqual(retried.id, failed.id, "same row, same slot")
        XCTAssertFalse(retried.failed)
        XCTAssertTrue(retried.isReady)
        XCTAssertEqual(script.attempts.count, 2)
        XCTAssertEqual(script.attempts[1].data, Data("the exact bytes".utf8))
        XCTAssertEqual(script.attempts[1].filename, script.attempts[0].filename)
        XCTAssertEqual(script.attempts[1].mimeType, script.attempts[0].mimeType)
    }

    func testRemoveCancelsTheUpload() async throws {
        let script = UploadScript()
        let store = PostCommentsStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")),
            postState: PostStateStore(),
            postID: "post-\(UUID().uuidString)",
            uploadOverride: { media in
                script.attempts.append(media)
                try await Task.sleep(for: .seconds(30))
                return "never"
            }
        )
        let url = try tempFile()
        let adding = Task { await store.addFile(url) }
        while script.attempts.isEmpty { await Task.yield() }
        let id = try XCTUnwrap(store.pendingMedia.first?.id)
        store.removeMedia(id: id)
        // Returns promptly only if the upload task was really cancelled;
        // an uncancelled 30-second sleep would hang this test.
        await adding.value
        XCTAssertTrue(store.pendingMedia.isEmpty)
        XCTAssertNil(store.composerError, "a deliberate removal is not an upload failure")
    }

    /// A retry read held open until the test lets it finish. Only the
    /// first read gates, so a second attempt that wrongly started one
    /// would run to completion and fail an assertion, not hang.
    @MainActor
    private final class ReadGate {
        var reads = 0
        var result: Data?
        private var continuation: CheckedContinuation<Void, Never>?
        func open() { continuation?.resume(); continuation = nil }
        func run(_ url: URL) async -> Data? {
            reads += 1
            if reads > 1 { return result }
            await withCheckedContinuation { continuation = $0 }
            return result
        }
    }

    private func makeStore(_ script: UploadScript, readGate: ReadGate) -> PostCommentsStore {
        PostCommentsStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")),
            postState: PostStateStore(),
            postID: "post-\(UUID().uuidString)",
            uploadOverride: { media in try await script.run(media) },
            retryReadOverride: { url in await readGate.run(url) }
        )
    }

    func testDoubleRetryDuringASlowReadUploadsExactlyOnce() async throws {
        let script = UploadScript()
        script.failuresLeft = 1
        let gate = ReadGate()
        gate.result = Data("the exact bytes".utf8)
        let store = makeStore(script, readGate: gate)
        await store.addFile(try tempFile(bytes: "the exact bytes"))
        let id = try XCTUnwrap(store.pendingMedia.first?.id)
        XCTAssertEqual(script.attempts.count, 1)

        let first = Task { await store.retryMedia(id: id) }
        while gate.reads == 0 { await Task.yield() }
        XCTAssertFalse(try XCTUnwrap(store.pendingMedia.first).failed,
                       "the row stops offering Retry before the read finishes")
        // The second tap, while the first read is still held open.
        await store.retryMedia(id: id)
        XCTAssertEqual(gate.reads, 1, "the claimed id starts no second read")
        XCTAssertEqual(script.attempts.count, 1, "and no second upload")
        gate.open()
        await first.value
        XCTAssertEqual(script.attempts.count, 2, "exactly one retry upload")
        XCTAssertTrue(try XCTUnwrap(store.pendingMedia.first).isReady)
    }

    func testRemovalDuringTheRetryReadUploadsNothing() async throws {
        let script = UploadScript()
        script.failuresLeft = 1
        let gate = ReadGate()
        gate.result = Data("the exact bytes".utf8)
        let store = makeStore(script, readGate: gate)
        await store.addFile(try tempFile(bytes: "the exact bytes"))
        let id = try XCTUnwrap(store.pendingMedia.first?.id)

        let retrying = Task { await store.retryMedia(id: id) }
        while gate.reads == 0 { await Task.yield() }
        store.removeMedia(id: id)
        gate.open()
        await retrying.value
        XCTAssertTrue(store.pendingMedia.isEmpty)
        XCTAssertEqual(script.attempts.count, 1,
                       "a claim invalidated by removal never starts an upload")
        XCTAssertNil(store.composerError, "a deliberate removal is not an upload failure")
    }

    func testRemovalDuringTheRetryUploadCancelsTheRegisteredTask() async throws {
        let script = UploadScript()
        let store = PostCommentsStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")),
            postState: PostStateStore(),
            postID: "post-\(UUID().uuidString)",
            uploadOverride: { media in
                script.attempts.append(media)
                if script.attempts.count == 1 { throw URLError(.notConnectedToInternet) }
                try await Task.sleep(for: .seconds(30))
                return "never"
            }
        )
        await store.addFile(try tempFile())
        let id = try XCTUnwrap(store.pendingMedia.first?.id)
        let retrying = Task { await store.retryMedia(id: id) }
        while script.attempts.count < 2 { await Task.yield() }
        store.removeMedia(id: id)
        // Returns promptly only if removal cancelled the one registered
        // retry task; an uncancelled 30-second sleep would hang this test.
        await retrying.value
        XCTAssertTrue(store.pendingMedia.isEmpty)
        XCTAssertNil(store.composerError)
    }

    func testAFailedRetryReleasesItsClaimForTheNextOne() async throws {
        let script = UploadScript()
        script.failuresLeft = 2
        let store = makeStore(script)
        await store.addFile(try tempFile())
        let id = try XCTUnwrap(store.pendingMedia.first?.id)
        await store.retryMedia(id: id)
        XCTAssertTrue(try XCTUnwrap(store.pendingMedia.first).failed)
        await store.retryMedia(id: id)
        XCTAssertEqual(script.attempts.count, 3,
                       "cleanup releases the finished attempt, never latches the id")
        XCTAssertTrue(try XCTUnwrap(store.pendingMedia.first).isReady)
    }

    func testFailedTempWriteRefusesTheAttachmentInsteadOfADeadRetry() async throws {
        let script = UploadScript()
        let store = PostCommentsStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")),
            postState: PostStateStore(),
            postID: "post-\(UUID().uuidString)",
            uploadOverride: { media in try await script.run(media) },
            tempWriteOverride: { _, _ in false }
        )
        await store.addFile(try tempFile())
        XCTAssertTrue(store.pendingMedia.isEmpty, "the slot is released")
        XCTAssertTrue(script.attempts.isEmpty, "no upload without the copy a retry needs")
        XCTAssertNotNil(store.composerError)
    }

    func testZeroCapacityOffersNoPickerAndLocationSaysWhy() {
        let store = makeStore(UploadScript())
        XCTAssertEqual(store.mediaPickerMaxSelectionCount, PostCommentsStore.mediaLimit)
        for _ in 0..<PostCommentsStore.mediaLimit { store.reserveMediaSlot(kind: .image) }
        XCTAssertNil(store.mediaPickerMaxSelectionCount,
                     "no picker offers one item that reservation would refuse")
        XCTAssertNil(store.composerError)
        store.addLocation(latitude: 1, longitude: 2, name: "Here")
        XCTAssertEqual(store.pendingMedia.count, PostCommentsStore.mediaLimit)
        XCTAssertEqual(store.composerError, "A comment can have up to 4 attachments.")
    }
}


/// Find 42: the comment tray only offers live taps that can really run.
final class CommentAttachmentAvailabilityTests: XCTestCase {
    private func reason(_ id: String, remaining: Int = 4, poll: Bool = false, location: Bool = false, locating: Bool = false) -> String? {
        CommentAttachmentAvailability.unavailableReason(id: id, remainingCapacity: remaining, hasPoll: poll, hasLocation: location, locating: locating)
    }
    func testEverythingLiveWithCapacity() {
        for id in ["photos","camera","gif","sticker","mascot","poll","file","voice","scan","sketch","audio","paste","location","link","code","quote","contact","event"] {
            XCTAssertNil(reason(id), id)
        }
    }
    func testAtLimitMediaStopsButTextStays() {
        for id in CommentAttachmentAvailability.mediaConsuming {
            XCTAssertEqual(reason(id, remaining: 0), CommentAttachmentAvailability.full, id)
        }
        for id in ["link","code","quote","contact","event"] { XCTAssertNil(reason(id, remaining: 0), id) }
        XCTAssertNotNil(reason("location", remaining: 0))
    }
    func testLocationReplacementAndPollAndLocating() {
        XCTAssertNil(reason("location", remaining: 0, location: true))
        XCTAssertEqual(reason("poll", poll: true), "One poll per comment.")
        XCTAssertNotNil(reason("location", locating: true))
    }
}
