import XCTest
@testable import Modula

/// Item 13 — chat open bugs: warm thread cache, first-open scroll, compact jump pill.
@MainActor
final class ChatOpenBugsTests: XCTestCase {

    // MARK: - Warm thread cache (freeze fix)

    func testThreadCacheNameKeepsUUIDsAndStripsUnsafeCharacters() {
        XCTAssertEqual(
            GreenfieldMessagingRepository.threadCacheName("23bb55b0-f5ff-4691-9631-4a41ff622296"),
            "thread-23bb55b0-f5ff-4691-9631-4a41ff622296")
        XCTAssertEqual(GreenfieldMessagingRepository.threadCacheName("a/b?c=d"), "thread-abcd")
        XCTAssertEqual(GreenfieldMessagingRepository.threadCacheName(String(repeating: "x", count: 150)).count, 107)
    }

    func testWarmMessagesRoundTripAndIsolation() async {
        let repository = GreenfieldMessagingRepository(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")))
        let payload: JSONValue = .object([
            "items": .array([
                .object(["id": .string("m1"), "body": .string("First"), "sentAt": .string("2026-09-01T00:01:00Z"),
                         "sender": .object(["id": .string("u1"), "displayName": .string("Sophia")])]),
                .object(["id": .string("m2"), "body": .string("Second"), "sentAt": .string("2026-09-01T00:02:00Z"),
                         "sender": .object(["id": .string("me"), "displayName": .string("You")])]),
            ]),
        ])
        ModulaWarmCache.store(payload, name: GreenfieldMessagingRepository.threadCacheName("c1"), account: "test-account")
        // The warm store writes on a detached task; poll until it lands.
        var page: MessagePage?
        let deadline = Date().addingTimeInterval(2)
        while page == nil, Date() < deadline {
            page = await repository.warmMessages(for: "c1", account: "test-account")
            if page == nil { try? await Task.sleep(for: .milliseconds(50)) }
        }
        XCTAssertEqual(page?.items.map(\.id), ["m1", "m2"])
        // The warm cache is per-account: another account sees nothing.
        let otherAccount = await repository.warmMessages(for: "c1", account: "other-account")
        XCTAssertNil(otherAccount)
        let missing = await repository.warmMessages(for: "nope", account: "test-account")
        XCTAssertNil(missing)
        // Empty pages are not warm.
        ModulaWarmCache.store(.object(["items": .array([])]),
                              name: GreenfieldMessagingRepository.threadCacheName("c2"), account: "test-account")
        try? await Task.sleep(for: .milliseconds(300))
        let emptyPage = await repository.warmMessages(for: "c2", account: "test-account")
        XCTAssertNil(emptyPage)
    }

    func testColdOpenWithoutSessionFailsVisiblyInsteadOfHanging() async {
        let store = MessagingStore(client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")))
        await store.loadThreadIfNeeded("c1-cold-open")
        if case .failed = store.threadState["c1-cold-open"] {
            // Expected: no session, no warm cache — the thread shows a failed
            // state instead of the skeleton forever.
        } else {
            XCTFail("Cold open without a session must fail visibly, got \(String(describing: store.threadState["c1-cold-open"]))")
        }
        XCTAssertTrue(store.messages(for: "c1-cold-open").isEmpty)
    }

    // MARK: - First unread (divider + jump survive the scroll fix)

    func testFirstUnreadIsFirstIncomingAfterSavedPosition() {
        #if DEBUG
        let store = MessagingStore(client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")))
        store.installDebugThread("c1-unread", messages: MessagingDebugFixture.thread("c1-unread"))
        store.markReadLocally("h3-0", in: "c1-unread")
        // h3-1 is own; the first unread incoming message is h3-2.
        XCTAssertEqual(store.firstUnreadLocally(in: "c1-unread"), "h3-2")
        #endif
    }

    // MARK: - Compact jump pill (13c)

    func testFloatingPillDefaultsToRegularSize() {
        let pill = ModulaFloatingPill(title: nil, symbol: "arrow.down", identifier: "messages.jumpToLatest") {}
        XCTAssertFalse(pill.compact)
        XCTAssertNil(pill.title)
    }

    func testFloatingPillCompactVariantKeepsTitle() {
        let pill = ModulaFloatingPill(title: "1 new message", symbol: "arrow.down", prominent: true, compact: true,
                                      identifier: "messages.jumpToLatest") {}
        XCTAssertTrue(pill.compact)
        XCTAssertEqual(pill.title, "1 new message")
        XCTAssertTrue(pill.prominent)
    }

    // MARK: - C1: composer focus sequencing after the hold-to-react overlay

    /// No overlay up (swipe-to-reply, keyboard): focus lands immediately.
    func testComposerFocusDelayImmediateWithoutOverlay() {
        XCTAssertEqual(ChatComposerFocusDelay.milliseconds(overlayUp: false, reduceMotion: false), 0)
        XCTAssertEqual(ChatComposerFocusDelay.milliseconds(overlayUp: false, reduceMotion: true), 0)
    }

    /// Overlay up: focus waits out the dismissal (0.16 s fade, onDismiss at
    /// 140 ms) so the keyboard + reply banner arrive after the overlay is gone.
    func testComposerFocusDelayWaitsForOverlayDismissal() {
        XCTAssertEqual(ChatComposerFocusDelay.milliseconds(overlayUp: true, reduceMotion: false), 320)
        XCTAssertEqual(ChatComposerFocusDelay.milliseconds(overlayUp: true, reduceMotion: true), 80)
    }

    func testComposerFocusDelayClearsTheDismissalWindow() {
        XCTAssertGreaterThan(ChatComposerFocusDelay.milliseconds(overlayUp: true, reduceMotion: false), 140)
        XCTAssertGreaterThan(ChatComposerFocusDelay.milliseconds(overlayUp: true, reduceMotion: true), 0)
    }

    // MARK: - Voice note retry

    private func failedVoiceMessage(fileURL: URL?, clientMessageId: String? = "voice-retry-key-0001") -> Message {
        let viewer = ConversationParticipant(id: "me", handle: "me", displayName: "You", avatarURL: nil)
        return Message(
            id: "local-voice-1", conversationID: "c1-voice-retry", sender: viewer, body: .text(""),
            sentAt: Date(), delivery: .failed, isOwn: true, localDraft: nil, kind: .voice,
            attachments: [MessageAttachment(id: "local-voice-1", kind: .audio, mimeType: "audio/mp4", byteSize: 0, durationMs: 4200, waveform: [0.0, 0.5, 1.0], width: nil, height: nil, url: fileURL)],
            clientMessageId: clientMessageId)
    }

    /// The retry rebuilds the note from the failed bubble's stored attachment:
    /// same local file, same duration, waveform back in 0...100 samples.
    func testVoiceNoteForRetryRebuildsNoteFromStoredAttachment() {
        let url = URL(fileURLWithPath: "/tmp/voice-retry-test.m4a")
        let note = MessagingStore.voiceNote(forRetryOf: failedVoiceMessage(fileURL: url))
        XCTAssertEqual(note?.fileURL, url)
        XCTAssertEqual(note?.durationMs, 4200)
        XCTAssertEqual(note?.waveform, [0, 50, 100])
    }

    /// No local recording on the bubble (or not a voice message): no retry note.
    func testVoiceNoteForRetryIsNilWithoutLocalRecording() {
        XCTAssertNil(MessagingStore.voiceNote(forRetryOf: failedVoiceMessage(fileURL: nil)))
        let viewer = ConversationParticipant(id: "me", handle: "me", displayName: "You", avatarURL: nil)
        let text = Message(id: "m-text", conversationID: "c1-voice-retry", sender: viewer, body: .text("hi"),
                           sentAt: Date(), delivery: .failed, isOwn: true, localDraft: "hi")
        XCTAssertNil(MessagingStore.voiceNote(forRetryOf: text))
    }

    /// The recording file is gone: retry must fail visibly and leave the
    /// bubble failed — never silently drop it or send an empty note.
    func testVoiceRetryWithMissingRecordingFailsVisiblyAndKeepsBubble() async {
        #if DEBUG
        let store = MessagingStore(client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")))
        let missing = URL(fileURLWithPath: "/tmp/voice-retry-definitely-missing-\(UUID().uuidString).m4a")
        let message = failedVoiceMessage(fileURL: missing)
        store.installDebugThread("c1-voice-retry", messages: [message])
        let viewer = ConversationParticipant(id: "me", handle: "me", displayName: "You", avatarURL: nil)
        await store.retry(message: message, viewer: viewer)
        XCTAssertEqual(store.actionError, "Couldn't retry this voice note — the recording is no longer on this device.")
        let remaining = store.messages(for: "c1-voice-retry")
        XCTAssertEqual(remaining.map(\.id), ["local-voice-1"])
        XCTAssertEqual(remaining.first?.delivery, .failed)
        XCTAssertEqual(remaining.first?.clientMessageId, "voice-retry-key-0001")
        #endif
    }

    /// Without the stored idempotency key a retry would have to mint a fresh
    /// one (the duplicate-send bug), so it refuses visibly instead.
    func testVoiceRetryWithoutStoredKeyFailsVisibly() async {
        #if DEBUG
        let store = MessagingStore(client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-retry-keyless-\(UUID().uuidString).m4a")
        try? Data([0x01]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let message = failedVoiceMessage(fileURL: url, clientMessageId: nil)
        store.installDebugThread("c1-voice-retry", messages: [message])
        let viewer = ConversationParticipant(id: "me", handle: "me", displayName: "You", avatarURL: nil)
        await store.retry(message: message, viewer: viewer)
        XCTAssertEqual(store.actionError, "Couldn't retry this voice note.")
        XCTAssertEqual(store.messages(for: "c1-voice-retry").first?.delivery, .failed)
        #endif
    }

    // MARK: - Audit I02: chat send ownership
    //
    // An unconfigured client has no session, so every authenticated call
    // throws locally before any network: these are real failure
    // completions of the store paths, not a fake seam. In each one the
    // next message is already in the live draft when the failure lands,
    // which is exactly the order that used to lose it.

    private var ownershipViewer: ConversationParticipant {
        ConversationParticipant(id: "me", handle: "me", displayName: "You", avatarURL: nil)
    }

    private func ownershipStore(send: Bool = true) -> MessagingStore {
        var caps = MessagingBackendCapabilities()
        caps.send = send
        caps.startConversation = true
        caps.edit = true
        caps.reply = true
        caps.idempotentSend = true
        return MessagingStore(client: GreenfieldClient(baseURL: nil), capabilities: caps)
    }

    private func ownershipFailedReply(in conversation: ConversationID) -> Message {
        Message(id: "local-failed-1", conversationID: conversation, sender: ownershipViewer,
                body: .text("First words"), sentAt: Date(), delivery: .failed, isOwn: true,
                localDraft: "First words",
                replyTo: MessageReplyPreview(id: "m-origin", senderName: "Sophia", body: "Original", deleted: false),
                clientMessageId: "chat-ownership-key-0001")
    }

    /// Send A as a reply, type B, then A fails: B is still the draft and
    /// the failed bubble owns A, its reply and its idempotency key.
    func testFailedChatSendKeepsTheNextDraftAndOwnsItsBubble() async throws {
        let store = ownershipStore()
        let id = "c-chat-ownership-send"
        let origin = Message(id: "m-origin", conversationID: id,
                             sender: ConversationParticipant(id: "u1", handle: "sophia", displayName: "Sophia", avatarURL: nil),
                             body: .text("Original"), sentAt: Date(), delivery: .sent, isOwn: false, localDraft: nil)
        store.drafts[id] = "First words"
        let attempt = try XCTUnwrap(store.takeDraftForSend(conversation: id, replyTo: origin))
        XCTAssertEqual(store.drafts[id], "")
        store.drafts[id] = "Next message"
        let sent = await store.send(attempt, conversation: id, viewer: ownershipViewer)
        XCTAssertNil(sent)
        XCTAssertEqual(store.drafts[id], "Next message")
        let bubble = try XCTUnwrap(store.messages(for: id).first)
        XCTAssertEqual(store.messages(for: id).count, 1)
        XCTAssertEqual(bubble.delivery, .failed)
        XCTAssertEqual(bubble.localDraft, "First words")
        XCTAssertEqual(bubble.replyTo?.id, "m-origin")
        XCTAssertEqual(bubble.clientMessageId, attempt.clientMessageId)
        XCTAssertNotNil(bubble.clientMessageId)
    }

    /// Retry with B in the composer: B survives the retry and its failure,
    /// and the bubble comes back with the same text, reply and key.
    func testChatRetryNeverOverwritesTheLiveDraftAndKeepsTheReply() async throws {
        #if DEBUG
        let store = ownershipStore()
        let id = "c-chat-ownership-retry"
        let failed = ownershipFailedReply(in: id)
        store.installDebugThread(id, messages: [failed])
        store.drafts[id] = "Next message"
        await store.retry(message: failed, viewer: ownershipViewer)
        XCTAssertEqual(store.drafts[id], "Next message")
        let bubble = try XCTUnwrap(store.messages(for: id).first)
        XCTAssertEqual(store.messages(for: id).count, 1)
        XCTAssertEqual(bubble.delivery, .failed)
        XCTAssertEqual(bubble.localDraft, "First words")
        XCTAssertEqual(bubble.replyTo, failed.replyTo)
        XCTAssertEqual(bubble.clientMessageId, "chat-ownership-key-0001")
        #endif
    }

    /// A retry refused before it starts leaves the failed bubble itself
    /// in place, rather than deleting it and parking its words in the draft.
    func testRefusedChatRetryKeepsTheFailedBubbleAndTheDraft() async {
        #if DEBUG
        let store = ownershipStore(send: false)
        let id = "c-chat-ownership-refused"
        let failed = ownershipFailedReply(in: id)
        store.installDebugThread(id, messages: [failed])
        store.drafts[id] = "Next message"
        await store.retry(message: failed, viewer: ownershipViewer)
        XCTAssertEqual(store.drafts[id], "Next message")
        XCTAssertEqual(store.messages(for: id).map(\.id), ["local-failed-1"])
        XCTAssertEqual(store.messages(for: id).first?.delivery, .failed)
        // Taking a draft that cannot be sent leaves it exactly as it was.
        XCTAssertNil(store.takeDraftForSend(conversation: id))
        XCTAssertEqual(store.drafts[id], "Next message")
        #endif
    }

    /// The attempt rebuilt from a failed bubble is the same logical send;
    /// the reply id is gated on the wire only, never dropped locally.
    func testChatSendAttemptFromFailedBubbleCarriesReplyAndKey() throws {
        let failed = ownershipFailedReply(in: "c-chat-ownership-attempt")
        let attempt = try XCTUnwrap(ChatSendAttempt(failed: failed))
        XCTAssertEqual(attempt.text, "First words")
        XCTAssertEqual(attempt.replyTo, failed.replyTo)
        XCTAssertEqual(attempt.clientMessageId, "chat-ownership-key-0001")
        let wire = attempt.wireDraft(conversation: "c-chat-ownership-attempt", replyAllowed: true)
        XCTAssertEqual(wire.replyToID, "m-origin")
        XCTAssertEqual(wire.clientMessageId, "chat-ownership-key-0001")
        XCTAssertNil(attempt.wireDraft(conversation: "c-chat-ownership-attempt", replyAllowed: false).replyToID)
        var settled = failed
        settled.delivery = .sent
        XCTAssertNil(ChatSendAttempt(failed: settled))
    }

    /// A refused edit is held against its message: the next draft stays,
    /// editing again can load the refused words, and cancelling drops them.
    func testFailedEditIsHeldOnTheMessageNotTheLiveDraft() async {
        let store = ownershipStore()
        let id = "c-chat-ownership-edit"
        let message = Message(id: "m-edit", conversationID: id, sender: ownershipViewer,
                              body: .text("Before"), sentAt: Date(), delivery: .sent, isOwn: true, localDraft: nil)
        store.drafts[id] = "Next message"
        let edited = await store.edit(message, text: "After")
        XCTAssertFalse(edited)
        XCTAssertEqual(store.drafts[id], "Next message")
        XCTAssertEqual(store.failedEditText(for: message), "After")
        store.discardFailedEdit(for: message)
        XCTAssertNil(store.failedEditText(for: message))
    }

    /// First message to a new chat, then its retry, with B typed meanwhile.
    func testFailedFirstMessageAndRetryKeepTheNextDraft() async throws {
        let store = ownershipStore()
        let handle = "chat.ownership.first"
        let key = MessagingStore.pendingDirectKey(handle)
        store.drafts[key] = "First words"
        let text = try XCTUnwrap(store.takePendingDirectDraft(handle: handle))
        XCTAssertEqual(store.drafts[key], "")
        store.drafts[key] = "Next message"
        let started = await store.startDirect(handle: handle, viewer: ownershipViewer, text: text)
        XCTAssertNil(started)
        XCTAssertEqual(store.drafts[key], "Next message")
        let failed = try XCTUnwrap(store.messages(for: key).first)
        XCTAssertEqual(failed.delivery, .failed)
        XCTAssertEqual(failed.localDraft, "First words")
        let retried = await store.retryStartDirect(message: failed, handle: handle, viewer: ownershipViewer)
        XCTAssertNil(retried)
        XCTAssertEqual(store.drafts[key], "Next message")
        XCTAssertEqual(store.messages(for: key).count, 1)
        XCTAssertEqual(store.messages(for: key).first?.localDraft, "First words")
        XCTAssertEqual(store.messages(for: key).first?.delivery, .failed)
    }

    // MARK: - P0 freeze (2026-12-16): bounded chat open

    /// The deadline is a real one: work that hangs does not hold the
    /// caller (a task group would wait for its hung child on exit),
    /// the deadline lands first, and the work finishing late cannot
    /// resume anything a second time.
    func testMainActorDeadlineReturnsWhileWorkHangs() async {
        var deadlineLanded = false
        let started = Date()
        let finished = await ModulaMainActorDeadline.run(
            after: .milliseconds(50),
            onDeadline: { deadlineLanded = true },
            operation: { try? await Task.sleep(for: .seconds(30)) }
        )
        XCTAssertFalse(finished)
        XCTAssertTrue(deadlineLanded)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testMainActorDeadlineReportsWorkThatFinishedInTime() async {
        var deadlineLanded = false
        let finished = await ModulaMainActorDeadline.run(
            after: .seconds(30),
            onDeadline: { deadlineLanded = true },
            operation: {}
        )
        XCTAssertTrue(finished)
        XCTAssertFalse(deadlineLanded)
    }

    #if DEBUG
    private func freezeStore() -> MessagingStore {
        let store = MessagingStore(client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")))
        store.threadLoadDeadline = .milliseconds(60)
        return store
    }

    /// A hung first load with nothing cached becomes the failed state
    /// with its retry, at the deadline — not a skeleton forever — and
    /// the hung load's ticket can never land afterwards.
    func testHungThreadLoadFailsVisiblyAndLateTicketCannotLand() async {
        let store = freezeStore()
        var ticket: ThreadLoadTicket?
        store.threadLoadWorkOverride = { _, _, _, loadTicket in
            ticket = loadTicket
            try? await Task.sleep(for: .seconds(30))
        }
        await store.loadThreadIfNeeded("freeze-hung")
        XCTAssertEqual(store.threadState["freeze-hung"], .failed(ThreadLoadPolicy.timeoutMessage))
        let captured = ticket
        XCTAssertNotNil(captured)
        if let captured {
            XCTAssertFalse(store.mayLandThreadLoad(captured, for: "freeze-hung"))
        }
    }

    /// Content already on screen survives a hung refresh: loaded,
    /// same messages, quiet error.
    func testHungRefreshKeepsCachedContent() async {
        let store = freezeStore()
        store.installDebugThread("freeze-cached", messages: MessagingDebugFixture.thread("freeze-cached"))
        let before = store.messages(for: "freeze-cached").map(\.id)
        XCTAssertFalse(before.isEmpty)
        store.threadLoadWorkOverride = { _, _, _, _ in try? await Task.sleep(for: .seconds(30)) }
        await store.refreshThread("freeze-cached")
        XCTAssertEqual(store.threadState["freeze-cached"], .loaded)
        XCTAssertEqual(store.messages(for: "freeze-cached").map(\.id), before)
        XCTAssertEqual(store.actionError, ThreadLoadPolicy.timeoutMessage)
    }

    /// Two callers, one flight: the second joins instead of starting
    /// a rival load.
    func testThreadLoadIsSingleFlightPerConversation() async {
        let store = freezeStore()
        store.threadLoadDeadline = .seconds(30)
        var loads = 0
        store.threadLoadWorkOverride = { _, _, _, _ in
            loads += 1
            try? await Task.sleep(for: .milliseconds(120))
        }
        async let first: Void = store.refreshThread("freeze-flight")
        async let second: Void = store.refreshThread("freeze-flight")
        _ = await (first, second)
        XCTAssertEqual(loads, 1)
    }

    /// After a timeout the retry starts fresh requests, never the
    /// coalesced GET that already hung.
    func testRetryAfterTimeoutRequestsFresh() async {
        let store = freezeStore()
        var freshFlags: [Bool] = []
        store.threadLoadWorkOverride = { _, _, fresh, _ in
            freshFlags.append(fresh)
            if freshFlags.count == 1 { try? await Task.sleep(for: .seconds(30)) }
        }
        await store.loadThreadIfNeeded("freeze-retry")
        XCTAssertEqual(store.threadState["freeze-retry"], .failed(ThreadLoadPolicy.timeoutMessage))
        await store.retryThread("freeze-retry")
        XCTAssertEqual(freshFlags, [false, true])
    }

    /// An explicit retry is fresh even when the load before it simply
    /// failed fast.
    func testExplicitRetryRequestsFresh() async {
        let store = freezeStore()
        var freshFlags: [Bool] = []
        store.threadLoadWorkOverride = { _, _, fresh, _ in freshFlags.append(fresh) }
        await store.refreshThread("freeze-explicit")
        await store.retryThread("freeze-explicit")
        XCTAssertEqual(freshFlags, [false, true])
    }

    /// A ticket begun under the previous account lands nothing after
    /// the reset, whatever its sequence.
    func testAccountResetRefusesPreviousTicket() async {
        let store = freezeStore()
        var ticket: ThreadLoadTicket?
        store.threadLoadWorkOverride = { _, _, _, loadTicket in ticket = loadTicket }
        await store.refreshThread("freeze-account")
        let captured = ticket
        XCTAssertNotNil(captured)
        store.resetForAccountChange()
        if let captured {
            XCTAssertFalse(store.mayLandThreadLoad(captured, for: "freeze-account"))
        }
    }
    #endif

    func testThreadLoadPolicyNeedsSequenceAndGeneration() {
        let ticket = ThreadLoadTicket(sequence: 3, accountGeneration: 1)
        XCTAssertTrue(ThreadLoadPolicy.mayLand(ticket, currentSequence: 3, accountGeneration: 1))
        XCTAssertFalse(ThreadLoadPolicy.mayLand(ticket, currentSequence: 4, accountGeneration: 1))
        XCTAssertFalse(ThreadLoadPolicy.mayLand(ticket, currentSequence: 3, accountGeneration: 2))
        XCTAssertFalse(ThreadLoadPolicy.mayLand(ticket, currentSequence: nil, accountGeneration: 1))
        XCTAssertEqual(ThreadLoadPolicy.deadline, .seconds(8))
    }

    // MARK: - P0 freeze: Board scroll and launch gate

    func testBoardTopBlurQuantisesInsideVisualRangeOnly() {
        XCTAssertEqual(BoardTopBlurPolicy.quantisedOffset(-40), 0)
        XCTAssertEqual(BoardTopBlurPolicy.quantisedOffset(0), 0)
        XCTAssertEqual(BoardTopBlurPolicy.quantisedOffset(1), 0)
        XCTAssertEqual(BoardTopBlurPolicy.quantisedOffset(10), 12)
        // Past saturation nothing changes, however far the scroll goes.
        XCTAssertEqual(BoardTopBlurPolicy.quantisedOffset(24), 24)
        XCTAssertEqual(BoardTopBlurPolicy.quantisedOffset(130), 24)
        XCTAssertEqual(BoardTopBlurPolicy.quantisedOffset(4_000), 24)
        // The whole scroll can only ever publish seven values.
        let published = Set(stride(from: CGFloat(0), through: 500, by: 0.5).map(BoardTopBlurPolicy.quantisedOffset))
        XCTAssertEqual(published, [0, 4, 8, 12, 16, 20, 24])
        XCTAssertEqual(BoardTopBlurPolicy.opacity(forQuantisedOffset: 0), 0)
        XCTAssertEqual(BoardTopBlurPolicy.opacity(forQuantisedOffset: 12), 0.5)
        XCTAssertEqual(BoardTopBlurPolicy.opacity(forQuantisedOffset: 24), 1)
    }

    func testLaunchGateWaitsForCatalogueOnlyForDeepLink() {
        XCTAssertFalse(LaunchCatalogueGate.waitsForCatalogue(pendingDeepLink: false))
        XCTAssertTrue(LaunchCatalogueGate.waitsForCatalogue(pendingDeepLink: true))
    }
}
