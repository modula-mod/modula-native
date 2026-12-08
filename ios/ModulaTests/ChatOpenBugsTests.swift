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
}
