import XCTest
@testable import Modula

/// Messaging batch 1: device-local stores (pinned messages, manual unread, scheduled
/// messages, quick replies), reminder planning and chat export. No network.
@MainActor
final class MessagingExtrasTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "MessagingExtrasTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    private let now = Date(timeIntervalSince1970: 1_784_000_000)
    private let sam = ConversationParticipant(id: "a-sam", handle: "sam", displayName: "Sam Lee", avatarURL: nil)

    private func message(_ id: String, _ text: String, own: Bool = false, at offset: TimeInterval = 0, in chat: String = "c1") -> Message {
        Message(id: id, conversationID: chat, sender: sam, body: .text(text), sentAt: now.addingTimeInterval(offset),
                delivery: .sent, isOwn: own, localDraft: nil)
    }

    // MARK: Pinned messages

    func testPinTogglePersistsAndUnpins() {
        let extras = MessagingExtras(defaults: defaults)
        extras.togglePin(message("m1", "Dinner at 8?"), now: now)
        XCTAssertTrue(extras.isMessagePinned("m1", in: "c1"))
        XCTAssertEqual(MessagingExtras(defaults: defaults).pins(for: "c1").map(\.id), ["m1"])
        extras.togglePin(message("m1", "Dinner at 8?"), now: now)
        XCTAssertFalse(extras.isMessagePinned("m1", in: "c1"))
        XCTAssertNil(defaults.data(forKey: MessagePinnedStore.key))
    }

    func testPinLimitDropsOldest() {
        let extras = MessagingExtras(defaults: defaults)
        for i in 1...4 { extras.togglePin(message("m\(i)", "Message \(i)"), now: now.addingTimeInterval(Double(i))) }
        XCTAssertEqual(extras.pins(for: "c1").map(\.id), ["m4", "m3", "m2"])
    }

    func testPinsAreScopedPerChat() {
        let extras = MessagingExtras(defaults: defaults)
        extras.togglePin(message("m1", "Hi", in: "c1"), now: now)
        extras.togglePin(message("m2", "Yo", in: "c2"), now: now)
        XCTAssertEqual(extras.pins(for: "c1").count, 1)
        XCTAssertEqual(extras.pins(for: "c2").count, 1)
        extras.unpin("m2", in: "c2")
        XCTAssertTrue(extras.pins(for: "c2").isEmpty)
    }

    func testPinExcerptIsTrimmed() {
        let long = String(repeating: "a", count: 400)
        let excerpt = MessagePinnedStore.excerpt(long)
        XCTAssertEqual(excerpt.count, MessagePinnedStore.excerptLength)
        XCTAssertTrue(excerpt.hasSuffix("…"))
    }

    // MARK: Manual unread

    func testMarkUnreadPersistsAndClears() {
        let extras = MessagingExtras(defaults: defaults)
        extras.markUnread("c1")
        XCTAssertTrue(MessagingExtras(defaults: defaults).isMarkedUnread("c1"))
        extras.clearUnreadMark("c1")
        XCTAssertFalse(MessagingExtras(defaults: defaults).isMarkedUnread("c1"))
    }

    // MARK: Scheduled messages

    func testScheduleValidation() {
        XCTAssertEqual(MessageScheduleStore.validate(text: "  ", sendAt: now.addingTimeInterval(3600), now: now, pendingCount: 0), .empty)
        XCTAssertEqual(MessageScheduleStore.validate(text: "Hi", sendAt: now.addingTimeInterval(10), now: now, pendingCount: 0), .tooSoon)
        XCTAssertEqual(MessageScheduleStore.validate(text: "Hi", sendAt: now.addingTimeInterval(31 * 86_400), now: now, pendingCount: 0), .tooFar)
        XCTAssertEqual(MessageScheduleStore.validate(text: String(repeating: "x", count: 4001), sendAt: now.addingTimeInterval(3600), now: now, pendingCount: 0), .tooLong)
        XCTAssertEqual(MessageScheduleStore.validate(text: "Hi", sendAt: now.addingTimeInterval(3600), now: now, pendingCount: 50), .queueFull)
        XCTAssertEqual(MessageScheduleStore.validate(text: "Hi", sendAt: now.addingTimeInterval(3600), now: now, pendingCount: 0), .ok)
    }

    func testScheduleStoresSortedAndPersists() {
        let extras = MessagingExtras(defaults: defaults)
        XCTAssertEqual(extras.schedule(text: "later", at: now.addingTimeInterval(7200), in: "c1", now: now), .ok)
        XCTAssertEqual(extras.schedule(text: " sooner ", at: now.addingTimeInterval(3600), in: "c1", now: now), .ok)
        let reloaded = MessagingExtras(defaults: defaults).scheduled(for: "c1")
        XCTAssertEqual(reloaded.map(\.text), ["sooner", "later"])
    }

    func testDispatchSendsOnlyDueAndRemovesThem() async {
        let extras = MessagingExtras(defaults: defaults)
        extras.schedule(text: "first", at: now.addingTimeInterval(120), in: "c1", now: now)
        extras.schedule(text: "second", at: now.addingTimeInterval(7200), in: "c2", now: now)
        var sent: [(String, String)] = []
        let count = await extras.dispatchDue(now: now.addingTimeInterval(600)) { text, id in
            sent.append((text, id)); return true
        }
        XCTAssertEqual(count, 1)
        XCTAssertEqual(sent.map(\.0), ["first"])
        XCTAssertEqual(sent.map(\.1), ["c1"])
        XCTAssertEqual(extras.scheduled.map(\.text), ["second"])
    }

    func testDispatchFailureRetriesThenMarksFailed() async {
        let extras = MessagingExtras(defaults: defaults)
        extras.schedule(text: "hello", at: now.addingTimeInterval(120), in: "c1", now: now)
        // Attempts rest between failures (find 57 backoff), so each one
        // here is past the previous delay.
        _ = await extras.dispatchDue(now: now.addingTimeInterval(600)) { _, _ in false }
        _ = await extras.dispatchDue(now: now.addingTimeInterval(700)) { _, _ in false }
        _ = await extras.dispatchDue(now: now.addingTimeInterval(1100)) { _, _ in false }
        XCTAssertEqual(extras.scheduled.count, 1)
        XCTAssertTrue(extras.scheduled[0].failed)
        var calls = 0
        _ = await extras.dispatchDue(now: now.addingTimeInterval(900)) { _, _ in calls += 1; return true }
        XCTAssertEqual(calls, 0, "Failed items wait for a manual retry")
        extras.retryScheduled(extras.scheduled[0].id)
        XCTAssertFalse(extras.scheduled[0].failed)
    }

    func testBriefOutageDoesNotBurnEveryAttempt() async {
        let extras = MessagingExtras(defaults: defaults)
        extras.schedule(text: "hello", at: now.addingTimeInterval(120), in: "c1", now: now)
        var calls = 0
        // The dispatcher ticks every 15 seconds; a minute offline is one
        // attempt, not three and a permanent failure.
        for tick in stride(from: 600, through: 645, by: 15) {
            _ = await extras.dispatchDue(now: now.addingTimeInterval(TimeInterval(tick))) { _, _ in calls += 1; return false }
        }
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(extras.scheduled[0].failed)
        _ = await extras.dispatchDue(now: now.addingTimeInterval(661)) { _, _ in calls += 1; return true }
        XCTAssertEqual(calls, 2, "due again once the backoff elapses")
        XCTAssertTrue(extras.scheduled.isEmpty)
    }

    func testRescheduleMovesResetsAndKeepsTimeRules() async {
        let extras = MessagingExtras(defaults: defaults)
        extras.schedule(text: "later", at: now.addingTimeInterval(7200), in: "c1", now: now)
        extras.schedule(text: "sooner", at: now.addingTimeInterval(3600), in: "c1", now: now)
        let id = extras.scheduled(for: "c1")[0].id
        XCTAssertEqual(extras.reschedule(id, at: now.addingTimeInterval(10), now: now), .tooSoon)
        XCTAssertEqual(extras.reschedule(id, at: now.addingTimeInterval(31 * 86_400), now: now), .tooFar)
        XCTAssertNil(extras.reschedule("gone", at: now.addingTimeInterval(3600), now: now))
        XCTAssertEqual(extras.reschedule(id, at: now.addingTimeInterval(10_800), now: now), .ok)
        XCTAssertEqual(MessagingExtras(defaults: defaults).scheduled(for: "c1").map(\.text),
                       ["later", "sooner"], "re-sorted and persisted, text kept")
        // A failed item rescheduled is pending again with a clean slate.
        _ = await extras.dispatchDue(now: now.addingTimeInterval(8000)) { _, _ in false }
        let attempted = extras.scheduled.first { $0.attempts > 0 }
        XCTAssertNotNil(attempted)
        if let attempted {
            XCTAssertEqual(extras.reschedule(attempted.id, at: now.addingTimeInterval(20_000),
                                             now: now.addingTimeInterval(8000)), .ok)
            let moved = extras.scheduled.first { $0.id == attempted.id }
            XCTAssertEqual(moved?.attempts, 0)
            XCTAssertEqual(moved?.failed, false)
            XCTAssertNil(moved?.lastAttemptAt)
        }
    }

    func testCancelScheduled() {
        let extras = MessagingExtras(defaults: defaults)
        extras.schedule(text: "bye", at: now.addingTimeInterval(3600), in: "c1", now: now)
        extras.cancelScheduled(extras.scheduled[0].id)
        XCTAssertTrue(MessagingExtras(defaults: defaults).scheduled.isEmpty)
    }

    func testDispatcherSleepsUntilTheQueueCouldBeDue() {
        XCTAssertEqual(MessageScheduleStore.nextDispatchDelay([], now: now), 60)
        let extras = MessagingExtras(defaults: defaults)
        extras.schedule(text: "soon", at: now.addingTimeInterval(90), in: "c1", now: now)
        XCTAssertEqual(MessageScheduleStore.nextDispatchDelay(extras.scheduled, now: now), 60,
                       "far off: a minute at most, so new items are noticed")
        XCTAssertEqual(MessageScheduleStore.nextDispatchDelay(
            extras.scheduled, now: now.addingTimeInterval(60)), 30)
        XCTAssertEqual(MessageScheduleStore.nextDispatchDelay(
            extras.scheduled, now: now.addingTimeInterval(120)), 15,
                       "still due after a pass: old cadence, never a spin")
    }

    func testAccountChangeDropsInMemoryExtras() async {
        let extras = MessagingExtras(defaults: defaults)
        extras.schedule(text: "private", at: now.addingTimeInterval(3600), in: "c1", now: now)
        extras.addQuickReply("my own reply")
        extras.markUnread("c1")
        extras.resetForAccountChange()
        XCTAssertTrue(extras.scheduled.isEmpty)
        XCTAssertFalse(extras.isMarkedUnread("c1"))
        XCTAssertEqual(extras.quickReplies, MessageQuickReplyStore.defaults)
        var calls = 0
        _ = await extras.dispatchDue(now: now.addingTimeInterval(7200)) { _, _ in calls += 1; return true }
        XCTAssertEqual(calls, 0, "nothing of the departed account can send")
    }

    // MARK: Quick replies

    func testQuickRepliesDefaultsAddDedupeAndPersist() {
        let extras = MessagingExtras(defaults: defaults)
        XCTAssertEqual(extras.quickReplies, MessageQuickReplyStore.defaults)
        extras.addQuickReply("  on my way!  ")
        XCTAssertEqual(extras.quickReplies.first, "on my way!")
        XCTAssertEqual(extras.quickReplies.filter { $0.lowercased() == "on my way!" }.count, 1)
        extras.addQuickReply("   ")
        XCTAssertEqual(MessagingExtras(defaults: defaults).quickReplies, extras.quickReplies)
    }

    func testQuickReplyLimit() {
        var items: [String] = []
        for i in 0..<30 { items = MessageQuickReplyStore.adding("Reply \(i)", to: items) }
        XCTAssertEqual(items.count, MessageQuickReplyStore.limit)
        XCTAssertEqual(items.first, "Reply 29")
    }

    func testQuickReplySlashMatching() {
        let items = ["On my way!", "Thanks so much!", "Call you later"]
        XCTAssertNil(MessageQuickReplyStore.matches(for: "hello", in: items))
        XCTAssertEqual(MessageQuickReplyStore.matches(for: "/", in: items), items)
        XCTAssertEqual(MessageQuickReplyStore.matches(for: "/than", in: items), ["Thanks so much!"])
        XCTAssertNil(MessageQuickReplyStore.matches(for: "/a\nb", in: items))
    }

    func testQuickReplyRemoveAndMove() {
        let extras = MessagingExtras(defaults: defaults)
        extras.moveQuickReplies(from: IndexSet(integer: 0), to: 3)
        XCTAssertEqual(extras.quickReplies[2], MessageQuickReplyStore.defaults[0])
        extras.removeQuickReplies(at: IndexSet(integer: 2))
        XCTAssertFalse(extras.quickReplies.contains(MessageQuickReplyStore.defaults[0]))
    }

    // MARK: Reminders

    func testReminderDates() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        XCTAssertEqual(MessageReminderOption.in1Hour.fireDate(from: now, calendar: calendar), now.addingTimeInterval(3600))
        let morning = MessageReminderOption.tomorrowMorning.fireDate(from: now, calendar: calendar)
        XCTAssertEqual(calendar.component(.hour, from: morning), 9)
        XCTAssertGreaterThan(morning, now)
        XCTAssertLessThanOrEqual(morning.timeIntervalSince(now), 2 * 86_400)
    }

    func testReminderContentDeepLinksToChat() {
        let content = MessageReminderPlanner.content(messageText: "Bring the keys", senderName: "Sam Lee", chatTitle: "Sam Lee", conversationID: "c1")
        XCTAssertEqual(content.body, "Sam Lee: Bring the keys")
        let modula = content.userInfo["modula"] as? [String: Any]
        let link = modula?["deepLink"] as? String
        XCTAssertEqual(link.flatMap(RouteParser.parse), .messages(.conversation("c1")))
        XCTAssertEqual(MessageReminderPlanner.identifier(for: "m1"), "messages.reminder.m1")
        XCTAssertEqual(MessageReminderPlanner.seconds(until: now.addingTimeInterval(-10), now: now), 5)
    }

    // MARK: Export

    func testTranscript() {
        var unsent = message("m3", "oops", own: true, at: 120)
        unsent.isDeleted = true
        let text = ChatTranscriptExporter.transcript(
            title: "Sam Lee",
            messages: [message("m1", "Hi"), message("m2", "Hey!", own: true, at: 60), unsent],
            timeZone: TimeZone(identifier: "UTC")!
        )
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "Chat with Sam Lee")
        XCTAssertTrue(lines[1].contains("3 messages"))
        XCTAssertTrue(lines[3].hasSuffix("Sam Lee: Hi"))
        XCTAssertTrue(lines[4].hasSuffix("You: Hey!"))
        XCTAssertTrue(lines[5].hasSuffix("You: (unsent)"))
    }

    // MARK: Actions

    func testExtraActionsSkipLocalAndVoice() {
        let ids = MessageExtraActions.items(for: message("m1", "Hello"), local: false).map(\.id)
        XCTAssertEqual(ids, ["pinMessage", "selectText", "translate", "shareMessage", "remind"])
        let localIDs = MessageExtraActions.items(for: message("local-1", "Hello"), local: true).map(\.id)
        XCTAssertFalse(localIDs.contains("pinMessage"))
        XCTAssertFalse(localIDs.contains("remind"))
    }
}



/// Chat pending-sticker strip helpers (shared emoji picker, Phase 0).
/// Emoji values use unicode escapes: literal emoji bytes do not survive the
/// transport to this machine intact.
final class ChatPendingStickersTests: XCTestCase {
    private let unicorn = "\u{1F984}"
    private let party = "\u{1F389}"
    func testCombinedTextJoinsTokensThenTyped() {
        let sticker = PendingChatSticker(sticker: ModulaLocalSticker(kind: .emoji, value: unicorn).asSticker)
        XCTAssertEqual(ChatPendingStickers.combinedText(typed: "hello", stickers: [sticker]),
                       "{{sticker:emoji:" + unicorn + "}}\nhello")
        XCTAssertEqual(ChatPendingStickers.combinedText(typed: "", stickers: [sticker]),
                       "{{sticker:emoji:" + unicorn + "}}")
        XCTAssertEqual(ChatPendingStickers.combinedText(typed: "hello", stickers: []), "hello")
    }

    func testExtractDraftRoundTrips() {
        let first = PendingChatSticker(sticker: ModulaLocalSticker(kind: .emoji, value: unicorn).asSticker)
        let second = PendingChatSticker(sticker: ModulaLocalSticker(kind: .emoji, value: party).asSticker)
        let stored = ChatPendingStickers.combinedText(typed: "hi there", stickers: [first, second])
        let (stickers, text) = ChatPendingStickers.extractDraft(stored)
        XCTAssertEqual(text, "hi there")
        XCTAssertEqual(stickers.count, 2)
        XCTAssertEqual(stickers[0].sticker.emoji, first.sticker.emoji)
        XCTAssertEqual(stickers[1].sticker.emoji, second.sticker.emoji)
        // The round trip is stable: re-combining gives the same stored shape.
        XCTAssertEqual(ChatPendingStickers.combinedText(typed: text, stickers: stickers), stored)
    }

    func testExtractDraftWithNoTokensKeepsText() {
        let (stickers, text) = ChatPendingStickers.extractDraft("just words")
        XCTAssertTrue(stickers.isEmpty)
        XCTAssertEqual(text, "just words")
    }

    func testStickerTokenAcceptsOnlyExactTokens() {
        let local = ChatPendingStickers.stickerToken("{{sticker:emoji:" + unicorn + "}}")
        XCTAssertNotNil(local)
        XCTAssertEqual(local?.kind, .emoji)
        XCTAssertNil(ChatPendingStickers.stickerToken("hi {{sticker:emoji:" + unicorn + "}}"))
        XCTAssertNil(ChatPendingStickers.stickerToken("{{sticker:unknown:x}}"))
        XCTAssertNil(ChatPendingStickers.stickerToken("hello"))
    }

    // MARK: - Audit I13: a sticker-only chat can send

    private func localSticker() -> PendingChatSticker {
        PendingChatSticker(sticker: ModulaLocalSticker(kind: .emoji, value: unicorn).asSticker)
    }

    /// The exact gate both chat hosts pass the composer, for one strip.
    private func gate(text: String = "", stickers: [PendingChatSticker],
                      isEnabled: Bool = true, isSending: Bool = false,
                      attachments: [ModulaComposerAttachment] = [],
                      characterLimit: Int? = nil) -> ModulaComposerState {
        ModulaComposerState(text: text, isEnabled: isEnabled, isSending: isSending,
                            attachments: attachments, characterLimit: characterLimit,
                            hasSendableStagedContent: ChatPendingStickers.hasSendableStickers(stickers))
    }

    func testStickerOnlyMessageCanSendAndIsContent() {
        let state = gate(stickers: [localSticker()])
        XCTAssertTrue(state.hasContent)
        XCTAssertTrue(state.canSend)
        // The payload the send paths read is the token alone: non-empty
        // ordinary message text, which is all the server requires.
        XCTAssertEqual(ChatPendingStickers.combinedText(typed: "", stickers: [localSticker()]),
                       "{{sticker:emoji:" + unicorn + "}}")
    }

    func testStickerWithOnlyWhitespaceTypedCanSend() {
        XCTAssertTrue(gate(text: "  \n ", stickers: [localSticker()]).canSend)
    }

    func testNothingStagedAndNothingTypedStillCannotSend() {
        XCTAssertFalse(gate(stickers: []).hasContent)
        XCTAssertFalse(gate(stickers: []).canSend)
        XCTAssertFalse(gate(text: "  \n ", stickers: []).canSend)
        // Text and shared attachments keep their existing answers.
        XCTAssertTrue(gate(text: "hello", stickers: []).canSend)
        XCTAssertTrue(gate(stickers: [],
                           attachments: [.init(id: "a", title: "File", systemImage: "doc")]).canSend)
    }

    func testRemovingTheLastStickerClosesTheGateAgain() {
        var strip = [localSticker(), localSticker()]
        XCTAssertTrue(gate(stickers: strip).canSend)
        strip.removeFirst()
        XCTAssertTrue(gate(stickers: strip).canSend)
        strip.removeAll()
        XCTAssertFalse(gate(stickers: strip).canSend)
    }

    func testAPendingItemWithNoLocalTokenNeverOpensTheGate() {
        // Server-pack stickers stay emoji text and never enter the strip;
        // if one ever did, combinedText would drop it, so the gate must
        // drop it too rather than enable a Send with an empty payload.
        let server = PendingChatSticker(sticker: ModulaSticker(id: "s1", packID: "server.pack", emoji: unicorn, label: "Wave"))
        let broken = PendingChatSticker(sticker: ModulaSticker(id: "not-a-token", packID: "local.emoji", emoji: unicorn, label: "Broken"))
        for strip in [[server], [broken], [server, broken]] {
            XCTAssertTrue(ChatPendingStickers.combinedText(typed: "", stickers: strip).isEmpty)
            XCTAssertFalse(ChatPendingStickers.hasSendableStickers(strip))
            XCTAssertFalse(gate(stickers: strip).canSend)
        }
        // One real sticker beside a tokenless item still sends the real one.
        XCTAssertTrue(gate(stickers: [server, localSticker()]).canSend)
    }

    func testStagedStickersNeverOverrideTheComposerGuards() {
        let strip = [localSticker()]
        // Capability off, already sending, over the limit: still no.
        XCTAssertFalse(gate(stickers: strip, isEnabled: false).canSend)
        XCTAssertFalse(gate(stickers: strip, isSending: true).canSend)
        XCTAssertFalse(gate(text: "abcd", stickers: strip, characterLimit: 3).canSend)
        // A shared attachment still uploading or failed blocks Send even
        // though the sticker alone would be sendable.
        XCTAssertFalse(gate(stickers: strip,
                            attachments: [.init(id: "a", title: "Photo", systemImage: "photo", progress: 0.5)]).canSend)
        XCTAssertFalse(gate(stickers: strip,
                            attachments: [.init(id: "a", title: "Photo", systemImage: "photo", failed: true)]).canSend)
        // At the limit exactly is not over it.
        XCTAssertTrue(gate(text: "abc", stickers: strip, characterLimit: 3).canSend)
    }

    func testRestoredStickerOnlyDraftCanSend() {
        // A stored sticker-only draft reloads as an empty field plus the
        // strip; that reload must not strand it unsendable.
        let (stickers, text) = ChatPendingStickers.extractDraft("{{sticker:emoji:" + unicorn + "}}")
        XCTAssertTrue(text.isEmpty)
        XCTAssertEqual(stickers.count, 1)
        XCTAssertTrue(gate(text: text, stickers: stickers).canSend)
    }

    // MARK: - New chat: the strip is restored and flushed, not stranded

    /// The flush DirectMessageView runs on every pick and removal. A
    /// sticker with no words beside it reaches the store, words already
    /// stored are kept, and the tokens in the store are replaced by the
    /// strip rather than added to, so nothing doubles or lingers.
    func testStoredDraftFlushesTheStripAndKeepsTheWords() {
        let token = "{{sticker:emoji:" + unicorn + "}}"
        XCTAssertEqual(ChatPendingStickers.storedDraft(keepingTextFrom: "", stickers: [localSticker()]),
                       token)
        XCTAssertEqual(ChatPendingStickers.storedDraft(keepingTextFrom: "hi there", stickers: [localSticker()]),
                       token + "\nhi there")
        // Removing the last sticker leaves the words, or nothing.
        XCTAssertEqual(ChatPendingStickers.storedDraft(keepingTextFrom: token + "\nhi there", stickers: []),
                       "hi there")
        XCTAssertEqual(ChatPendingStickers.storedDraft(keepingTextFrom: token, stickers: []), "")
        // Flushing a restored strip is stable, never a second copy.
        let restored = ChatPendingStickers.extractDraft(token + "\nhi there").stickers
        XCTAssertEqual(ChatPendingStickers.storedDraft(keepingTextFrom: token + "\nhi there", stickers: restored),
                       token + "\nhi there")
    }

    /// The whole leave-and-return shape, in the existing draft store and
    /// under the pending-direct key: what a pick flushes is what a later
    /// arrival restores, sticker-only included, and a removal leaves no
    /// invisible token behind in storage.
    @MainActor
    func testNewChatStickerDraftSurvivesTheExistingDraftStore() {
        let name = "newchat.sticker.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let key = MessagingStore.pendingDirectKey("@Sophia")
        let token = "{{sticker:emoji:" + unicorn + "}}"

        MessagingDraftStore.save(
            [key: ChatPendingStickers.storedDraft(keepingTextFrom: "", stickers: [localSticker()])],
            defaults)
        let stored = MessagingDraftStore.load(defaults)[key]
        XCTAssertEqual(stored, token)
        let (stickers, text) = ChatPendingStickers.extractDraft(stored ?? "")
        XCTAssertEqual(stickers.count, 1)
        XCTAssertTrue(text.isEmpty)
        XCTAssertTrue(gate(text: text, stickers: stickers).canSend)

        MessagingDraftStore.save(
            [key: ChatPendingStickers.storedDraft(keepingTextFrom: stored ?? "", stickers: [])],
            defaults)
        XCTAssertNil(MessagingDraftStore.load(defaults)[key])
        XCTAssertNil(defaults.object(forKey: MessagingDraftStore.key))
    }

    func testRestoredDuplicateStickersAreTwoStripItems() {
        let token = "{{sticker:emoji:" + unicorn + "}}"
        let stickers = ChatPendingStickers.extractDraft(token + " " + token).stickers
        XCTAssertEqual(stickers.count, 2)
        XCTAssertNotEqual(stickers[0].id, stickers[1].id)
    }

    /// An opener chip replaces the words; the staged sticker it is
    /// combined with stays in the stored draft.
    func testOpenerShapeKeepsAStagedSticker() {
        XCTAssertEqual(ChatPendingStickers.combinedText(typed: "Hey!", stickers: [localSticker()]),
                       "{{sticker:emoji:" + unicorn + "}}\nHey!")
    }

    /// Fail closed across an account change: the defaults purge removes
    /// the key, and the in-memory reset means the next account can
    /// neither restore the previous drafts nor save them back.
    @MainActor
    func testAccountChangeClearsDraftsInMemory() {
        let store = MessagingStore(client: GreenfieldClient(baseURL: nil))
        store.drafts = [
            MessagingStore.pendingDirectKey("sophia"): "{{sticker:emoji:" + unicorn + "}}",
            "c-existing": "Previous account words",
        ]
        store.resetForAccountChange()
        XCTAssertTrue(store.drafts.isEmpty)
    }

    /// PR 569 review blocker, at the store seam the dock actually writes
    /// through: a composer loaded under the previous account still holds
    /// its words and sticker token in view state when the reset unmounts
    /// it, and its parting or debounced write must be refused, not
    /// resurrect the draft after the purge. The next account's own
    /// generation writes normally, and a second reset refuses that one
    /// in turn.
    @MainActor
    func testStaleAccountGenerationDraftWriteIsRefused() {
        let store = MessagingStore(client: GreenfieldClient(baseURL: nil))
        let previous = store.accountGeneration
        let parting = "{{sticker:emoji:" + unicorn + "}}\nPrevious account words"
        XCTAssertTrue(store.writeDraft(parting, for: "c-existing", generation: previous))
        XCTAssertEqual(store.drafts["c-existing"], parting)

        store.resetForAccountChange()
        // Both lifecycle orderings the review traced: the full field plus
        // tokens, and the token alone after the stored-draft change
        // cleared only the text.
        XCTAssertFalse(store.writeDraft(parting, for: "c-existing", generation: previous))
        XCTAssertFalse(store.writeDraft("{{sticker:emoji:" + unicorn + "}}",
                                        for: "c-existing", generation: previous))
        XCTAssertTrue(store.drafts.isEmpty)

        let current = store.accountGeneration
        XCTAssertNotEqual(current, previous)
        XCTAssertTrue(store.writeDraft("Next account words", for: "c-existing", generation: current))
        XCTAssertEqual(store.drafts["c-existing"], "Next account words")
        // A stale clear cannot erase the next account's draft either.
        XCTAssertFalse(store.writeDraft("", for: "c-existing", generation: previous))
        XCTAssertEqual(store.drafts["c-existing"], "Next account words")

        store.resetForAccountChange()
        XCTAssertFalse(store.writeDraft("Next account words", for: "c-existing", generation: current))
        XCTAssertTrue(store.drafts.isEmpty)
    }

    /// The same parting-write family in the combined reset: a nickname
    /// editor still mounted across the reset must not save the previous
    /// account's nickname back on disappear.
    @MainActor
    func testStaleAccountGenerationNicknameWriteIsRefused() {
        let store = MessagingStore(client: GreenfieldClient(baseURL: nil))
        let previous = store.accountGeneration
        store.setNickname("Old name", for: "c-existing", generation: previous)
        XCTAssertEqual(store.nicknames["c-existing"], "Old name")
        store.resetForAccountChange()
        store.setNickname("Old name", for: "c-existing", generation: previous)
        XCTAssertNil(store.nicknames["c-existing"])
        store.setNickname("New name", for: "c-existing", generation: store.accountGeneration)
        XCTAssertEqual(store.nicknames["c-existing"], "New name")
        store.resetForAccountChange()
    }

    /// PR 569 review 6287492160, at the store seam: the thread scroll
    /// view closures close over the items snapshot that rendered them,
    /// so the parting onDisappear after an account reset still holds
    /// the previous account newest message, and the cleared anchor
    /// guarantees the inequality guard passes. The stale generation
    /// must be refused, never resurrect that conversation and message
    /// pair for the next account. A fresh conversation id is the state
    /// the PR 545 read-anchor clear leaves, so this holds on this
    /// branch alone and combined; the final refusal is asserted as
    /// not-the-stale-value because the exact remainder is PR 545 clear
    /// (nothing) versus this branch (the next account own anchor).
    @MainActor
    func testStaleAccountGenerationReadAnchorWriteIsRefused() {
        let store = MessagingStore(client: GreenfieldClient(baseURL: nil))
        let conversation = "c-read-anchor-" + UUID().uuidString
        let previous = store.accountGeneration
        store.resetForAccountChange()
        store.markReadLocally("m-previous-newest", in: conversation, generation: previous)
        XCTAssertNil(store.lastReadIDs[conversation])

        let current = store.accountGeneration
        XCTAssertNotEqual(current, previous)
        store.markReadLocally("m-next-account", in: conversation, generation: current)
        XCTAssertEqual(store.lastReadIDs[conversation], "m-next-account")
        // A late parting write cannot overwrite the next account anchor.
        store.markReadLocally("m-previous-newest", in: conversation, generation: previous)
        XCTAssertEqual(store.lastReadIDs[conversation], "m-next-account")

        store.resetForAccountChange()
        store.markReadLocally("m-stale-in-turn", in: conversation, generation: current)
        XCTAssertNotEqual(store.lastReadIDs[conversation], "m-stale-in-turn")
    }

    /// PR 636 review blocker, at the seams patchPrivacy lands through:
    /// the reset clears chat privacy to idle, but a patch begun under
    /// the previous account is still in flight. Its success must not
    /// mark that account's receipt/typing settings loaded on the next
    /// account (loadPrivacyIfNeeded trusts loaded all session), the
    /// fresh copy a 409 fetches must not land either, and neither may
    /// its error banner. No network stub exists, so the request itself
    /// is not driven here; these are the only writes it can land by.
    @MainActor
    func testStaleAccountGenerationPrivacyPatchLandingsAreRefused() {
        let store = MessagingStore(client: GreenfieldClient(baseURL: nil))
        let previous = store.accountGeneration
        var old = MessagingPrivacy()
        old.readReceipts = false
        old.typingIndicators = false
        old.version = 7
        XCTAssertTrue(store.landPrivacyResponse(old, markLoaded: true, generation: previous))
        XCTAssertEqual(store.privacy, old)
        XCTAssertEqual(store.privacyState, .loaded)

        store.resetForAccountChange()
        XCTAssertFalse(store.isCurrentAccountGeneration(previous))
        XCTAssertEqual(store.privacy, MessagingPrivacy())
        XCTAssertEqual(store.privacyState, .idle)
        // The in-flight patch's success, its 409 re-fetch, and its error.
        XCTAssertFalse(store.landPrivacyResponse(old, markLoaded: true, generation: previous))
        XCTAssertFalse(store.landPrivacyResponse(old, markLoaded: false, generation: previous))
        XCTAssertFalse(store.landPrivacyError("Couldn't update chat privacy.", generation: previous))
        XCTAssertEqual(store.privacy, MessagingPrivacy())
        XCTAssertEqual(store.privacyState, .idle)
        XCTAssertNil(store.actionError)

        // The next account's own patch lands normally, error included.
        let current = store.accountGeneration
        XCTAssertTrue(store.isCurrentAccountGeneration(current))
        XCTAssertTrue(store.landPrivacyError("Couldn't update chat privacy.", generation: current))
        XCTAssertEqual(store.actionError, "Couldn't update chat privacy.")
        var own = MessagingPrivacy()
        own.readReceipts = false
        own.version = 1
        XCTAssertTrue(store.landPrivacyResponse(own, markLoaded: true, generation: current))
        XCTAssertEqual(store.privacy, own)
        XCTAssertEqual(store.privacyState, .loaded)
        // And a stale landing still cannot overwrite it.
        XCTAssertFalse(store.landPrivacyResponse(old, markLoaded: true, generation: previous))
        XCTAssertEqual(store.privacy, own)
        store.resetForAccountChange()
    }

    /// PR 636 review blocker, at the seam mergeEncryptedEnvelopes writes
    /// through: a batch received or voice-fetched across an account
    /// switch must not resurrect the previous account's thread (or its
    /// applied-control record, which the same refusal covers) after the
    /// reset cleared it. The read loop's own re-checks use
    /// isCurrentAccountGeneration, pinned here and above; with no
    /// network stub the markRead wire call itself is not driven.
    @MainActor
    func testStaleAccountGenerationEncryptedMergeIsRefused() {
        let store = MessagingStore(client: GreenfieldClient(baseURL: nil))
        let conversation = "c-encrypted-" + UUID().uuidString
        let previous = store.accountGeneration
        let sam = ConversationParticipant(id: "a-sam", handle: "sam", displayName: "Sam Lee", avatarURL: nil)
        func item(_ id: String, _ text: String) -> Message {
            Message(id: id, conversationID: conversation, sender: sam, body: .text(text),
                    sentAt: Date(timeIntervalSince1970: 1_784_000_000),
                    delivery: .sent, isOwn: false, localDraft: nil)
        }
        let oldBatch = E2EEEnvelopeMerger.Result(
            items: [item("e2ee-old", "Previous account words")],
            added: 1, changed: true, readableEnvelopeIDs: ["old"],
            newlyAppliedControlEnvelopeIDs: ["old-control"])

        store.resetForAccountChange()
        XCTAssertFalse(store.isCurrentAccountGeneration(previous))
        XCTAssertFalse(store.landEncryptedMerge(oldBatch, into: conversation, generation: previous))
        XCTAssertNil(store.threads[conversation])

        let current = store.accountGeneration
        let ownBatch = E2EEEnvelopeMerger.Result(
            items: [item("e2ee-own", "Next account words")],
            added: 1, changed: true, readableEnvelopeIDs: ["own"])
        XCTAssertTrue(store.landEncryptedMerge(ownBatch, into: conversation, generation: current))
        XCTAssertEqual(store.threads[conversation]?.map(\.id), ["e2ee-own"])
        // A late old batch cannot overwrite the next account's thread.
        XCTAssertFalse(store.landEncryptedMerge(oldBatch, into: conversation, generation: previous))
        XCTAssertEqual(store.threads[conversation]?.map(\.id), ["e2ee-own"])

        store.resetForAccountChange()
        XCTAssertFalse(store.isCurrentAccountGeneration(current))
        XCTAssertFalse(store.landEncryptedMerge(ownBatch, into: conversation, generation: current))
        XCTAssertNil(store.threads[conversation])
    }
}

/// Find 181a: in-chat search used to send an encrypted chat's typed
/// query to GET /v1/messages/search, and server hits could surface
/// plaintext snippets the thread guard hides. The store now refuses
/// the call itself and filters treated chats out of global hits.
/// No network: a nil base URL means any attempted request would land
/// in the failed state, so idle with no retained query is the refusal.
@MainActor
final class Find181EncryptedSearchTests: XCTestCase {
    private func storeWithHistorySearch() -> MessagingStore {
        var caps = MessagingBackendCapabilities.production
        caps.historySearch = true
        return MessagingStore(client: GreenfieldClient(baseURL: nil), capabilities: caps)
    }

    private func hit(_ id: String, in chat: String) -> HistorySearchHit {
        HistorySearchHit(
            id: id, conversationID: chat, conversationKind: .direct, groupTitle: nil,
            sender: ConversationParticipant(id: "a-sam", handle: "sam", displayName: "Sam Lee", avatarURL: nil),
            isOwn: false, snippet: "words the guard hides", kind: .text,
            sentAt: Date(timeIntervalSince1970: 1_784_000_000)
        )
    }

    func testPolicyAndCaption() {
        XCTAssertFalse(MessagingStore.serverSearchAllowed(treatedAsEncrypted: true))
        XCTAssertTrue(MessagingStore.serverSearchAllowed(treatedAsEncrypted: false))
        XCTAssertEqual(
            MessagingStore.encryptedSearchCaption,
            "Encrypted chat \u{2014} search covers the messages on this iPhone."
        )
        XCTAssertFalse(MessagingStore.encryptedSearchCaption.contains("server"))
        XCTAssertFalse(MessagingStore.encryptedSearchCaption.contains("full history"))
    }

    func testGlobalHitsDropTreatedChatsAndKeepPlaintextOrder() {
        let hits = [hit("m1", in: "sealed"), hit("m2", in: "plain"), hit("m3", in: "local-only"), hit("m4", in: "plain")]
        let kept = MessagingStore.searchHitsExcludingEncrypted(hits) { $0 != "plain" }
        XCTAssertEqual(kept.map(\.id), ["m2", "m4"])
        XCTAssertEqual(MessagingStore.searchHitsExcludingEncrypted(hits) { _ in false }.map(\.id),
                       ["m1", "m2", "m3", "m4"])
        XCTAssertTrue(MessagingStore.searchHitsExcludingEncrypted(hits) { _ in true }.isEmpty)
    }

    /// B1: a page filtered to empty while the server has more must keep
    /// searching older pages, within a bound, and the explicit
    /// continuation must still be available when the bound is reached.
    /// Pure decision only — no network stub, so no wire claim.
    func testEmptyFilteredGlobalPageKeepsSearchingWithinBound() {
        // First page all encrypted here: no allowed hits, hasMore, a
        // fresh cursor. This is the case that used to strand everything.
        XCTAssertTrue(MessagingStore.historySearchShouldFetchNextPage(
            newAllowedHitCount: 0, pagesFetched: 1,
            hasMore: true, nextCursor: "c2", previousCursor: nil))
        // Same for a later empty page, right up to the cap.
        XCTAssertTrue(MessagingStore.historySearchShouldFetchNextPage(
            newAllowedHitCount: 0, pagesFetched: MessagingStore.historySearchPagesPerBatch - 1,
            hasMore: true, nextCursor: "c9", previousCursor: "c8"))
        // At the cap the batch stops — never an unbounded loop — but the
        // continuation is real, so the older-messages control remains.
        XCTAssertFalse(MessagingStore.historySearchShouldFetchNextPage(
            newAllowedHitCount: 0, pagesFetched: MessagingStore.historySearchPagesPerBatch,
            hasMore: true, nextCursor: "c10", previousCursor: "c9"))
        XCTAssertTrue(MessagingStore.historySearchHasContinuation(
            hasMore: true, nextCursor: "c10", previousCursor: "c9"))
        XCTAssertEqual(MessagingStore.historySearchPagesPerBatch, 10)
        // A page that contributed allowed hits ends the batch as before;
        // normal last-hit paging takes it from there.
        XCTAssertFalse(MessagingStore.historySearchShouldFetchNextPage(
            newAllowedHitCount: 1, pagesFetched: 1,
            hasMore: true, nextCursor: "c2", previousCursor: nil))
        // Nothing older, or a cursor that cannot advance, never pages.
        let deadEnds: [(Bool, String?, String?)] = [(false, "c2", nil), (true, nil, "c1"), (true, "c1", "c1")]
        for (hasMore, next, previous) in deadEnds {
            XCTAssertFalse(MessagingStore.historySearchHasContinuation(
                hasMore: hasMore, nextCursor: next, previousCursor: previous))
            XCTAssertFalse(MessagingStore.historySearchShouldFetchNextPage(
                newAllowedHitCount: 0, pagesFetched: 1,
                hasMore: hasMore, nextCursor: next, previousCursor: previous))
        }
    }

    /// Either signal alone refuses: the local enablement record, and
    /// the persisted server state. The query is not even retained.
    func testSearchThreadRefusesEncryptedChatOnEitherSignal() async {
        let store = storeWithHistorySearch()
        let local = "c-181-local-" + UUID().uuidString
        let server = "c-181-server-" + UUID().uuidString
        E2EEEnabledStore.setEnabled(true, conversationID: local)
        E2EEServerEncryptionStore.record(conversationID: server, encryption: "e2ee")
        defer {
            E2EEEnabledStore.setEnabled(false, conversationID: local)
            E2EEServerEncryptionStore.record(conversationID: server, encryption: nil)
        }
        for chat in [local, server] {
            XCTAssertTrue(store.isTreatedAsEncrypted(chat))
            await store.searchThread("the words themselves", conversationID: chat)
            XCTAssertEqual(store.threadSearchState, .idle, "a request would have failed, not idled")
            XCTAssertTrue(store.threadSearchHits.isEmpty)
            XCTAssertFalse(store.threadSearchHasMore)
            XCTAssertNil(store.threadSearchCursor)
            XCTAssertEqual(store.threadSearchQuery, "", "the query is not retained")
            // Paging cannot reopen it either.
            await store.loadMoreThreadSearch()
            XCTAssertEqual(store.threadSearchState, .idle)
            XCTAssertTrue(store.threadSearchHits.isEmpty)
        }
    }

    /// Plaintext is unchanged in kind: the guard passes it through to
    /// the existing request path, which with no server fails honestly
    /// instead of idling as if refused.
    func testSearchThreadStillAttemptsPlaintextChat() async {
        let store = storeWithHistorySearch()
        let plain = "c-181-plain-" + UUID().uuidString
        XCTAssertFalse(store.isTreatedAsEncrypted(plain))
        await store.searchThread("zebra", conversationID: plain)
        XCTAssertEqual(store.threadSearchQuery, "zebra")
        if case .failed = store.threadSearchState {} else {
            XCTFail("plaintext search should have attempted the request, got \(store.threadSearchState)")
        }
    }
}


/// GIF/sticker chat bug: a picked GIF stages as artwork and animates in
/// the bubble, and a sticker this build cannot draw is said plainly.
/// The wire text is unchanged in kind (tokens plus the GIF address), so
/// plain and encrypted sends, which carry the same string, both work.
final class ChatGifStickerTests: XCTestCase {
    private let gif = "https://media2.giphy.com/media/abc/giphy.gif?cid=x"
    private let unknown = "{{sticker:hologram:future_1}}"

    func testUnknownKindAndIDAreUnavailableNeverRaw() {
        for token in [unknown, "{{sticker:anim:nope}}", "{{sticker:mascot:nope}}", "{{sticker:sprout:nope}}"] {
            let parsed = ModulaLocalSticker.parse(token)
            XCTAssertTrue(parsed.stickers.isEmpty, token)
            XCTAssertEqual(parsed.unavailableTokens, [token])
            XCTAssertEqual(parsed.text, "")
            XCTAssertEqual(MessagePreviewText.plain(token), "Sticker unavailable")
            XCTAssertEqual(MessagePreviewText.humanText("hi " + token), "hi [Sticker unavailable]")
            let display = MessageDisplayContent.resolve(body: token, inlineMedia: true, linkPreviews: true)
            XCTAssertEqual(display.unavailableStickerCount, 1)
            XCTAssertFalse(display.text.contains("{{"))
        }
        XCTAssertEqual(MessagePreviewText.plain(unknown + " " + unknown), "2 stickers unavailable")
        XCTAssertEqual(MessagePreviewText.humanText("{{sticker:anim:party}}"), "[Sticker]")
    }

    func testUnavailableStickerSurvivesADraftAndEditRoundTrip() {
        let stored = "{{sticker:anim:party}} " + unknown + "\nwords"
        let content = ChatPendingStickers.extractContent(stored)
        XCTAssertEqual(content.text, "words")
        XCTAssertEqual(content.stickers.count, 2)
        XCTAssertEqual(content.stickers[1].unavailableToken, unknown)
        XCTAssertEqual(ChatPendingStickers.combinedText(typed: content.text, stickers: content.stickers), stored)
        XCTAssertTrue(ChatPendingStickers.hasSendableContent(stickers: [.unavailable(token: unknown)], gif: nil))
    }

    func testHiddenTokensAndGifsStayHidden() {
        let hidden = "||" + unknown + "||"
        XCTAssertTrue(ModulaLocalSticker.parse(hidden).items.isEmpty)
        XCTAssertEqual(MessagePreviewText.plain(hidden), "Spoiler hidden")
        XCTAssertNil(ChatGifLink.extractingFirst(from: "|| " + gif + " ||"))
        XCTAssertFalse(MessagePreviewText.plain("|| " + gif + " ||").contains("giphy"))
    }

    func testGifStagesInTheStripAndRoundTripsTheDraft() throws {
        let url = try XCTUnwrap(URL(string: gif))
        let stored = ChatPendingStickers.combinedText(
            typed: "look", stickers: [PendingChatSticker(sticker: ModulaLocalSticker(kind: .anim, value: "party").asSticker)],
            gif: PendingChatGif(url: url))
        XCTAssertEqual(stored, "{{sticker:anim:party}}\n" + gif + "\nlook")
        let content = ChatPendingStickers.extractContent(stored)
        XCTAssertEqual(content.text, "look")
        XCTAssertEqual(content.gif?.url, url)
        XCTAssertEqual(content.stickers.count, 1)
        XCTAssertEqual(ChatPendingStickers.combinedText(typed: content.text, stickers: content.stickers, gif: content.gif), stored)
        // A GIF on its own is a message.
        XCTAssertTrue(ChatPendingStickers.hasSendableContent(stickers: [], gif: PendingChatGif(url: url)))
        XCTAssertEqual(ChatPendingStickers.storedDraft(keepingTextFrom: stored, stickers: [], gif: nil), "look")
    }

    func testBubbleAnimatesTheGifInsteadOfPrintingItsAddress() throws {
        let url = try XCTUnwrap(URL(string: gif))
        let display = MessageDisplayContent.resolve(body: gif + "\nlook", inlineMedia: true, linkPreviews: true)
        XCTAssertEqual(display.text, "look")
        XCTAssertEqual(display.inline, .image(url))
        XCTAssertTrue(display.hasGIF)
        // Inline media off: the address stays in the words, honestly.
        let off = MessageDisplayContent.resolve(body: gif, inlineMedia: false, linkPreviews: true)
        XCTAssertEqual(off.text, gif)
        XCTAssertEqual(off.inline, .link(url))
        // Provider renditions without a .gif path count; lookalikes do not.
        XCTAssertTrue(ChatGifLink.isGIF(try XCTUnwrap(URL(string: "https://media.giphy.com/media/abc/200"))))
        XCTAssertFalse(ChatGifLink.isGIF(try XCTUnwrap(URL(string: "https://media.giphy.com.evil.example/abc"))))
        XCTAssertFalse(ChatGifLink.isGIF(try XCTUnwrap(URL(string: "https://example.com/a.png"))))
    }

    func testPreviewsRemindersAndRecentsSayGifNotTheAddress() {
        XCTAssertEqual(MessagePreviewText.plain(gif), "GIF")
        XCTAssertEqual(MessagePreviewText.plain(gif + "\nlook"), "look")
        XCTAssertEqual(MessagePreviewText.plain("{{sticker:anim:party}}\n" + gif), "GIF · Sticker")
        let reminder = MessageReminderPlanner.content(
            messageText: gif, senderName: "Ana", chatTitle: "Ana",
            conversationID: "c1", preview: .full, encrypted: false)
        XCTAssertEqual(reminder.body, "Ana: GIF")
        let unavailable = MessageReminderPlanner.content(
            messageText: unknown, senderName: "Ana", chatTitle: "Ana",
            conversationID: "c1", preview: .full, encrypted: false)
        XCTAssertEqual(unavailable.body, "Ana: Sticker unavailable")
        XCTAssertEqual(ChatPendingStickers.recentTokenLabel(gif), "GIF")
        XCTAssertEqual(ChatPendingStickers.recentTokenLabel(unknown), "Sticker unavailable")
        XCTAssertEqual(ChatPendingStickers.recentTokenLabel("{{sticker:anim:party}}"), "Party sticker")
    }

    func testUnavailableTilesAreCappedAndTheRestAreCounted() {
        XCTAssertEqual(ModulaUnavailableStickerRow.tileCount(for: 0), 0)
        XCTAssertEqual(ModulaUnavailableStickerRow.tileCount(for: 1), 1)
        XCTAssertEqual(ModulaUnavailableStickerRow.tileCount(for: 4), 4)
        XCTAssertEqual(ModulaUnavailableStickerRow.tileCount(for: 9), 4)
        XCTAssertEqual(ModulaUnavailableStickerRow.remainder(for: 4), 0)
        XCTAssertEqual(ModulaUnavailableStickerRow.remainder(for: 9), 5)
        XCTAssertEqual(ModulaUnavailableStickerRow.label(for: 1), "Sticker unavailable")
        XCTAssertEqual(ModulaUnavailableStickerRow.label(for: 9), "9 stickers unavailable")
        // The cap is only what is drawn: previews and the display
        // content behind VoiceOver keep the full count.
        let many = Array(repeating: unknown, count: 9).joined(separator: " ")
        XCTAssertEqual(MessagePreviewText.plain(many), "9 stickers unavailable")
        XCTAssertEqual(MessageDisplayContent.resolve(body: many, inlineMedia: true, linkPreviews: true)
            .unavailableStickerCount, 9)
    }

    func testProviderVideoRenditionsAreNotGifs() throws {
        let mp4 = "https://media2.giphy.com/media/abc/giphy.mp4"
        XCTAssertFalse(ChatGifLink.isGIF(try XCTUnwrap(URL(string: mp4))))
        XCTAssertFalse(ChatGifLink.isGIF(try XCTUnwrap(URL(string: "https://i.giphy.com/abc.mp4"))))
        XCTAssertFalse(ChatGifLink.isGIF(try XCTUnwrap(URL(string: "https://media.giphy.com/media/abc/giphy.webm"))))
        // It stays a video link, with its address still in the words,
        // instead of a grey GIF box the decoder could never draw.
        let display = MessageDisplayContent.resolve(body: mp4, inlineMedia: true, linkPreviews: true)
        XCTAssertEqual(display.inline, .video(try XCTUnwrap(URL(string: mp4))))
        XCTAssertEqual(display.text, mp4)
        XCTAssertFalse(display.hasGIF)
        XCTAssertTrue(ChatGifLink.isGIF(try XCTUnwrap(URL(string: gif))))
    }

    func testGifTileKeepsTheDecodedAspectInsideChatBounds() {
        XCTAssertEqual(MessageInlineGifView.tileSize(for: CGSize(width: 200, height: 400)),
                       CGSize(width: 150, height: 300))
        XCTAssertEqual(MessageInlineGifView.tileSize(for: CGSize(width: 480, height: 270)),
                       CGSize(width: 240, height: 135))
        XCTAssertEqual(MessageInlineGifView.tileSize(for: CGSize(width: 480, height: 480)),
                       CGSize(width: 240, height: 240))
        XCTAssertEqual(MessageInlineGifView.tileSize(for: .zero), CGSize(width: 240, height: 180))
    }

    func testFlyInAndTranslateNeverShowTokensOrGifAddresses() {
        XCTAssertEqual(MessagePreviewText.flyInText(gif), "GIF")
        XCTAssertEqual(MessagePreviewText.flyInText(gif + "\nlook at this"), "look at this")
        XCTAssertEqual(MessagePreviewText.flyInText("{{sticker:anim:party}}\n" + gif + "\nhi"), "hi")
        XCTAssertEqual(MessagePreviewText.flyInText("{{sticker:anim:party}}"), "")
        XCTAssertEqual(MessagePreviewText.flyInText("hi " + gif + " https://example.com/other.gif"), "hi")
        XCTAssertEqual(MessagePreviewText.translationText(
            "> quoted words\n{{sticker:anim:party}} " + unknown + "\n" + gif + "\nhola"), "hola")
        XCTAssertEqual(MessagePreviewText.translationText(gif), "")
        XCTAssertEqual(MessagePreviewText.translationText(unknown), "")
    }

    func testInProgressTypingIsStoredAsTyped() {
        // The field owns its text: completing the extension stages
        // nothing, and the query typed after it is not stray text.
        let bare = "https://media2.giphy.com/media/abc/giphy.gif"
        XCTAssertEqual(ChatPendingStickers.storedDraft(typed: bare, stickers: []), bare)
        let queried = bare + "?cid=x&rid=y"
        XCTAssertEqual(ChatPendingStickers.storedDraft(typed: queried, stickers: []), queried)
        // Only a later load stages it, query and all.
        XCTAssertEqual(ChatPendingStickers.extractContent(queried).gif?.url.absoluteString, queried)
        // An unclosed spoiler keeps its GIF and its token, typed and
        // reloaded alike; a staged sticker before it still stages.
        let spoiler = "wait || " + gif
        XCTAssertEqual(ChatPendingStickers.storedDraft(typed: spoiler, stickers: []), spoiler)
        let reloaded = ChatPendingStickers.extractContent(spoiler)
        XCTAssertNil(reloaded.gif)
        XCTAssertTrue(reloaded.stickers.isEmpty)
        XCTAssertEqual(reloaded.text, spoiler)
        let withStaged = ChatPendingStickers.extractContent("{{sticker:anim:party}}\n" + spoiler)
        XCTAssertEqual(withStaged.stickers.count, 1)
        XCTAssertNil(withStaged.gif)
        XCTAssertEqual(withStaged.text, spoiler)
        let tokenSpoiler = "|| {{sticker:anim:party}}"
        XCTAssertEqual(ChatPendingStickers.extractContent(tokenSpoiler).text, tokenSpoiler)
        XCTAssertTrue(ChatPendingStickers.extractContent(tokenSpoiler).stickers.isEmpty)
        let details = "<details><summary>more</summary> " + gif
        XCTAssertNil(ChatPendingStickers.extractContent(details).gif)
        XCTAssertEqual(ChatPendingStickers.extractContent(details).text, details)
    }

    func testAnOverFullPasteDropsNothing() {
        let tokens = ["party", "love", "fire", "laugh", "wave", "star"]
            .map { "{{sticker:anim:\($0)}}" }
        let pasted = tokens.joined(separator: " ") + " hi"
        XCTAssertEqual(ChatPendingStickers.storedDraft(typed: pasted, stickers: []), pasted)
        let reloaded = ChatPendingStickers.extractContent(pasted)
        XCTAssertEqual(reloaded.stickers.count, 6)
        XCTAssertEqual(reloaded.text, "hi")
        XCTAssertEqual(ChatPendingStickers.extractContent(
            ChatPendingStickers.combinedText(typed: reloaded.text, stickers: reloaded.stickers)).stickers.count, 6)
        // Pasted extras beside a full strip survive too.
        let full = ChatPendingStickers.extractContent(tokens.prefix(4).joined(separator: " ")).stickers
        let stored = ChatPendingStickers.storedDraft(
            typed: tokens.suffix(2).joined(separator: " "), stickers: full)
        XCTAssertEqual(ChatPendingStickers.extractContent(stored).stickers.count, 6)
    }

    func testQuotedGifsAndTokensStayQuotedInAnEdit() {
        let quoted = "> Ana: " + gif + "\n> " + unknown + "\nmy words"
        let content = ChatPendingStickers.extractContent(quoted)
        XCTAssertNil(content.gif)
        XCTAssertTrue(content.stickers.isEmpty)
        XCTAssertEqual(content.text, quoted)
        // The sender's own items still stage, the quote still leads,
        // and the edit goes back out byte for byte.
        let own = "https://example.com/mine.gif"
        let stored = "> " + gif + "\n{{sticker:anim:party}}\n" + own + "\nwords"
        let edit = ChatPendingStickers.extractContent(stored)
        XCTAssertEqual(edit.stickers.count, 1)
        XCTAssertEqual(edit.gif?.url.absoluteString, own)
        XCTAssertEqual(edit.text, "> " + gif + "\nwords")
        XCTAssertEqual(ChatPendingStickers.combinedText(
            typed: edit.text, stickers: edit.stickers, gif: edit.gif), stored)
        XCTAssertEqual(ChatPendingStickers.extractContent("> " + gif).text, "> " + gif)
        let party = PendingChatSticker(sticker: ModulaLocalSticker(kind: .anim, value: "party").asSticker)
        XCTAssertEqual(ChatPendingStickers.combinedText(typed: "> q\nwords", stickers: [party]),
                       "> q\n{{sticker:anim:party}}\nwords")
    }

    /// The remaining raw-token leaks after the chat composer fix:
    /// every String-only surface reads stored comment and chat text
    /// through ModulaRichText.plainText (comment quotes and reply
    /// excerpts, the pinned-chat bubble, share, translation and
    /// accessibility text), and it used to pass the token through.
    func testPlainTextNeverShowsAStickerToken() {
        let quoted = ModulaRichText.plainText("{{sticker:sprout:01_02_forex}}\nnice")
        XCTAssertFalse(quoted.contains("{{"), quoted)
        XCTAssertTrue(quoted.contains("[Sticker]"), quoted)
        XCTAssertTrue(quoted.contains("nice"), quoted)
        XCTAssertEqual(ModulaRichText.plainText(unknown), "[Sticker unavailable]")
        // Markup still renders around it, and a hidden token is
        // redacted with its run, never decoded into [Sticker].
        let hidden = ModulaRichText.plainText("||{{sticker:anim:party}}||")
        XCTAssertFalse(hidden.contains("{{"), hidden)
        XCTAssertFalse(hidden.contains("[Sticker]"), hidden)
        XCTAssertFalse(ModulaRichText.plainText("**bold** {{sticker:anim:party}}").contains("**"))
        // A comment this build cannot draw is counted, not stripped
        // to nothing (the comment row renders that count).
        let comment = ModulaLocalSticker.parse(unknown + "\nwords")
        XCTAssertEqual(comment.unavailableTokens, [unknown])
        XCTAssertEqual(comment.text, "words")
    }

    /// Editing a scheduled message handed the stored text itself to
    /// the field, raw token and GIF address included. The field now
    /// holds the words alone and the staged items go back unchanged.
    func testScheduledEditHidesTokensAndKeepsThem() {
        let stored = "{{sticker:anim:party}} " + unknown + "\n" + gif + "\nwords"
        let edit = ChatStagedTextEdit(stored: stored)
        XCTAssertEqual(edit.words, "words")
        XCTAssertFalse(edit.words.contains("{{"))
        XCTAssertFalse(edit.words.contains("giphy"))
        XCTAssertTrue(edit.hasStagedItems)
        XCTAssertEqual(edit.stagedSummary, "2 stickers and 1 GIF stay attached.")
        XCTAssertEqual(edit.recombined(words: "words"), stored)
        XCTAssertEqual(edit.recombined(words: "changed"),
                       "{{sticker:anim:party}} " + unknown + "\n" + gif + "\nchanged")
        // Words alone stay words alone, with nothing claimed attached.
        let plain = ChatStagedTextEdit(stored: "just words")
        XCTAssertFalse(plain.hasStagedItems)
        XCTAssertNil(plain.stagedSummary)
        XCTAssertEqual(plain.recombined(words: "edited"), "edited")
        XCTAssertEqual(ChatStagedTextEdit(stored: "{{sticker:anim:party}}").stagedSummary,
                       "1 sticker stays attached.")
    }
}

/// Finds 455 and 453: the locked-chat notification rule, the one door
/// into a thread, and page hours decoding. Pure, no network.
final class LockedChatsAndPageHoursTests: XCTestCase {
    func testLockingAsksForGenericAndFallsBackToSilence() {
        let full = ["all", "mentions", "generic", "none"]
        XCTAssertEqual(LockedChatPolicy.levelOnLock(prior: "all", offered: full), "generic")
        // A server without generic yet: silence, never a named push.
        XCTAssertEqual(LockedChatPolicy.levelOnLock(prior: "all", offered: ["all", "mentions", "none"]), "none")
        // Capabilities not loaded, or no unnamed level: no protection
        // can be put in place, so hiding must refuse.
        XCTAssertNil(LockedChatPolicy.levelOnLock(prior: "all", offered: []))
        XCTAssertNil(LockedChatPolicy.levelOnLock(prior: "all", offered: ["all", "mentions"]))
        XCTAssertNil(LockedChatPolicy.levelOnLock(prior: "something-new", offered: full))
    }

    func testLockingNeverWidensNotifications() {
        let full = ["all", "mentions", "generic", "none"]
        // Silent stays silent, generic stays generic.
        XCTAssertEqual(LockedChatPolicy.levelOnLock(prior: "none", offered: full), "none")
        XCTAssertEqual(LockedChatPolicy.levelOnLock(prior: "generic", offered: full), "generic")
        // Mentions goes silent: generic would notify for every
        // message instead of mentions alone.
        XCTAssertEqual(LockedChatPolicy.levelOnLock(prior: "mentions", offered: full), "none")
        XCTAssertNil(LockedChatPolicy.levelOnLock(prior: "mentions", offered: ["all", "mentions", "generic"]))
        XCTAssertTrue(LockedChatPolicy.honestLimits.contains("mentions only goes silent"))
    }

    @MainActor
    func testHideFailsClosedWithoutConfirmedProtection() async {
        #if DEBUG
        let store = MessagingStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        )
        store.resetInboxOrganisationForTesting()
        defer { store.resetInboxOrganisationForTesting() }
        var named = MessagingFixtures.readConversation
        named.notificationLevel = "all"
        store.installDebugInbox([named])
        // Capabilities not loaded: the chat stays visible, with a reason.
        let hidden = await store.hide(named.id)
        XCTAssertFalse(hidden)
        XCTAssertFalse(store.isHidden(named.id))
        XCTAssertNotNil(store.actionError)
        // A chat not in the list cannot be protected either.
        let missing = await store.hide("convo-not-loaded")
        XCTAssertFalse(missing)
        XCTAssertFalse(store.isHidden("convo-not-loaded"))
        // Already silent needs no request and stays silent; unhiding
        // it has no prior level to lose.
        var silent = MessagingFixtures.readConversation
        silent.notificationLevel = "none"
        store.installDebugInbox([silent])
        let silentHidden = await store.hide(silent.id)
        XCTAssertTrue(silentHidden)
        XCTAssertTrue(store.isHidden(silent.id))
        let restored = await store.unhide(silent.id)
        XCTAssertTrue(restored)
        XCTAssertFalse(store.isHidden(silent.id))
        #endif
    }

    func testOlderServerAndConflictNeverClaimHoursSaved() {
        let hours = PageOpeningHours(
            timeZone: "Europe/London",
            weekly: ["mon": [PageHoursInterval(opens: "09:00", closes: "17:00")]],
            overrides: [])
        var bare = ProfilePageBlock(category: "company", about: nil, links: [],
                                    verifiedOrganisation: false, teamCount: 0)
        // Older server: created without the hours it was sent.
        XCTAssertTrue(PageHoursSaveCheck.wasDropped(hours: hours, awayMessage: nil, saved: bare))
        XCTAssertTrue(PageHoursSaveCheck.wasDropped(hours: nil, awayMessage: "Back soon.", saved: bare))
        XCTAssertFalse(PageHoursSaveCheck.wasDropped(hours: nil, awayMessage: nil, saved: bare))
        // Create retry hitting CONFLICT: the existing page without
        // hours, or with different hours, is not a save of these.
        XCTAssertTrue(PageHoursSaveCheck.existingDiffers(hours: hours, awayMessage: nil, saved: bare))
        bare.hours = PageOpeningHours(timeZone: "Europe/London", weekly: [:], overrides: [])
        XCTAssertTrue(PageHoursSaveCheck.existingDiffers(hours: hours, awayMessage: nil, saved: bare))
        bare.hours = hours
        XCTAssertFalse(PageHoursSaveCheck.existingDiffers(hours: hours, awayMessage: nil, saved: bare))
        XCTAssertFalse(PageHoursSaveCheck.wasDropped(hours: hours, awayMessage: nil, saved: bare))
    }

    func testMidnightCloseIsPreservedNotRewritten() {
        let hours = PageOpeningHours(
            timeZone: "Europe/London",
            weekly: ["fri": [PageHoursInterval(opens: "18:00", closes: "24:00")]],
            overrides: [])
        XCTAssertFalse(hours.isSimple)
    }

    func testUnlockingRestoresOnlyWhatTheServerStillOffers() {
        XCTAssertEqual(LockedChatPolicy.levelOnUnlock(prior: "mentions", offered: ["all", "mentions", "generic", "none"]), "mentions")
        XCTAssertNil(LockedChatPolicy.levelOnUnlock(prior: "mentions", offered: ["all", "none"]))
        XCTAssertNil(LockedChatPolicy.levelOnUnlock(prior: nil, offered: ["all"]))
    }

    func testEveryRouteAsksTheLock() {
        XCTAssertTrue(LockedChatPolicy.mayOpen(hidden: false, unlockedThisSession: false))
        XCTAssertFalse(LockedChatPolicy.mayOpen(hidden: true, unlockedThisSession: false))
        XCTAssertTrue(LockedChatPolicy.mayOpen(hidden: true, unlockedThisSession: true))
        // The limits are stated, not sold.
        XCTAssertTrue(LockedChatPolicy.honestLimits.contains("not encryption"))
        XCTAssertTrue(LockedChatPolicy.honestLimits.contains("calls can still arrive"))
    }

    func testPageHoursDecodeAndRoundTrip() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data("""
        {"category":"company","links":[],"verifiedOrganisation":false,"teamCount":0,
         "hours":{"timeZone":"Europe/London",
                  "weekly":{"mon":[{"opens":"09:00","closes":"17:00"}],
                            "tue":[{"opens":"09:00","closes":"12:30"},{"opens":"13:30","closes":"17:00"}]},
                  "overrides":[{"date":"2026-12-25","intervals":[]}]},
         "openNow":false,"opensAt":"2026-12-15T13:30:00.000Z","closesAt":null,
         "awayMessage":"Back after lunch."}
        """.utf8))
        let page = try XCTUnwrap(ProfilePageBlock.from(value))
        XCTAssertEqual(page.hours?.timeZone, "Europe/London")
        XCTAssertEqual(page.hours?.weekly["mon"], [PageHoursInterval(opens: "09:00", closes: "17:00")])
        XCTAssertEqual(page.hours?.weekly["sun"], [])
        XCTAssertEqual(page.openNow, false)
        XCTAssertEqual(page.awayMessage, "Back after lunch.")
        // Split days plus an override: shown and preserved, not flattened.
        XCTAssertEqual(page.hours?.isSimple, false)
        XCTAssertEqual(PageOpeningHours.from(page.hours?.json), page.hours)
    }

    func testAPageWithoutHoursClaimsNothing() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(
            #"{"category":"brand","links":[],"verifiedOrganisation":true,"teamCount":2}"#.utf8))
        let page = try XCTUnwrap(ProfilePageBlock.from(value))
        XCTAssertNil(page.hours)
        XCTAssertNil(page.openNow)
    }
}

/// Find 492: pure grace-outbox decisions. No Keychain, no network.
final class UndoSendGraceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_784_000_000)

    private func entry(state: ChatGraceOutboxEntry.State = .held, in seconds: TimeInterval = 10) -> ChatGraceOutboxEntry {
        ChatGraceOutboxEntry(
            id: "e1", conversationID: "c1", text: "hello", replyID: "m1",
            replySenderName: "Sam", replyBody: "hi", replyDeleted: false,
            clientMessageId: "client-1234", dispatchAt: now.addingTimeInterval(seconds),
            viewerID: "me", viewerHandle: "me", viewerName: "You", state: state)
    }

    func testOffByDefaultAndOnlyOfferedChoices() {
        let suite = "UndoSendGraceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(UndoSendGrace.seconds(defaults), 0)
        defaults.set(10, forKey: UndoSendGrace.key)
        XCTAssertEqual(UndoSendGrace.seconds(defaults), 10)
        defaults.set(7, forKey: UndoSendGrace.key)
        XCTAssertEqual(UndoSendGrace.seconds(defaults), 0)
    }

    func testHeldIsNeverCalledSent() {
        XCTAssertEqual(entry().label(now: now), "Sending in 10s")
        XCTAssertEqual(entry().label(now: now.addingTimeInterval(9.2)), "Sending in 1s")
        XCTAssertEqual(entry().label(now: now.addingTimeInterval(11)), "Sending now")
        XCTAssertFalse(entry(state: .dispatching).label(now: now).contains("Sent"))
    }

    func testInterruptedDispatchIsUncertainNotResent() {
        let recovered = ChatGraceOutboxEntry.recovered([entry(state: .dispatching), entry()])
        XCTAssertEqual(recovered[0].state, .uncertain)
        XCTAssertEqual(recovered[1].state, .held)
        XCTAssertTrue(recovered[0].label(now: now).contains("did not finish"))
    }

    func testAttemptKeepsWordsReplyAndIdempotencyKey() {
        let attempt = entry().attempt
        XCTAssertEqual(attempt.text, "hello")
        XCTAssertEqual(attempt.replyTo?.id, "m1")
        XCTAssertEqual(attempt.clientMessageId, "client-1234")
    }

    func testUndoDoesNotClobberNewDraft() {
        XCTAssertEqual(ChatGraceOutboxEntry.restoredDraft(held: "old", current: ""), "old")
        XCTAssertEqual(ChatGraceOutboxEntry.restoredDraft(held: "old", current: "new"), "old\nnew")
    }

    /// Review 6343194927 blocker 1: a due entry that cannot dispatch
    /// is rescheduled with a future timer and an honest label, never
    /// stranded on "Sending now".
    func testDueEntryThatCannotDispatchIsRescheduledNotStranded() {
        let due = entry(in: -60)
        let waiting = due.rescheduled(reason: "this chat could not be loaded yet", now: now)
        XCTAssertEqual(waiting.state, .held)
        XCTAssertEqual(waiting.dispatchAttempts, 1)
        XCTAssertEqual(waiting.fireAt, now.addingTimeInterval(5))
        XCTAssertGreaterThan(waiting.fireAt, now)
        XCTAssertTrue(waiting.label(now: now).contains("Kept on this iPhone, waiting to send"))
        XCTAssertTrue(waiting.label(now: now).contains("could not be loaded"))
        XCTAssertFalse(waiting.label(now: now).contains("Sending now"))
        // Backoff grows and is capped; the words ride every reschedule.
        let again = waiting.rescheduled(reason: "sending is not available yet", now: now)
        XCTAssertEqual(again.dispatchAttempts, 2)
        XCTAssertEqual(again.fireAt, now.addingTimeInterval(10))
        XCTAssertEqual(again.text, "hello")
        XCTAssertEqual(again.clientMessageId, "client-1234")
        XCTAssertEqual(ChatGraceOutboxEntry.retryDelay(attempts: 1), 5)
        XCTAssertEqual(ChatGraceOutboxEntry.retryDelay(attempts: 3), 20)
        XCTAssertEqual(ChatGraceOutboxEntry.retryDelay(attempts: 50), 300)
    }

    func testWaitingLabelShowsEvenWhenSendNowFailedEarly() {
        // Send now before the deadline, chat unloaded: the bar says it
        // is waiting, not a countdown pretending nothing happened.
        var held = entry(in: 10)
        held.waitReason = "this chat could not be loaded yet"
        XCTAssertTrue(held.label(now: now).contains("waiting to send"))
        XCTAssertEqual(held.fireAt, held.dispatchAt)
        var uncertain = entry(state: .uncertain)
        uncertain.waitReason = "sending is not available yet"
        XCTAssertTrue(uncertain.label(now: now).contains("Last try: sending is not available yet"))
    }

    /// Review 6343194927 blocker 2: only an acknowledged send deletes
    /// the persisted entry; a failed or offline dispatch keeps the
    /// words as uncertain, with no timer to auto-resend them.
    func testFailedDispatchKeepsPersistedWords() {
        XCTAssertNil(entry(state: .dispatching).afterDispatch(acknowledged: true))
        let kept = entry(state: .dispatching).afterDispatch(acknowledged: false)
        XCTAssertEqual(kept?.state, .uncertain)
        XCTAssertEqual(kept?.text, "hello")
        XCTAssertEqual(kept?.clientMessageId, "client-1234")
        XCTAssertNil(kept?.nextAttemptAt)
        XCTAssertTrue(kept?.label(now: now).contains("kept on this iPhone") == true)
        // And relaunch recovery keeps it uncertain, not held again.
        XCTAssertEqual(ChatGraceOutboxEntry.recovered([kept!]).first?.state, .uncertain)
    }

    func testEntryPersistedBeforeRetryFieldsStillDecodes() throws {
        // The first version's Keychain shape: no retry fields at all.
        let data = try JSONEncoder().encode([entry()])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        object[0].removeValue(forKey: "dispatchAttempts")
        object[0].removeValue(forKey: "nextAttemptAt")
        object[0].removeValue(forKey: "waitReason")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode([ChatGraceOutboxEntry].self, from: legacy)
        XCTAssertEqual(decoded.first?.text, "hello")
        XCTAssertNil(decoded.first?.dispatchAttempts)
    }
}
