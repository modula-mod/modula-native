import XCTest
@testable import Modula

@MainActor
final class Round61Tests: XCTestCase {
    func testTrailingSwipeOrder() {
        XCTAssertEqual(InboxSwipeAction.trailingOrder(first: nil, canArchive: true, canMute: true), [.archive, .mute])
        XCTAssertEqual(InboxSwipeAction.trailingOrder(first: nil, canArchive: false, canMute: true), [.mute])
        XCTAssertEqual(InboxSwipeAction.trailingOrder(first: .mute, canArchive: true, canMute: true), [.mute, .archive])
        // A gated action never shows, even when chosen in Settings.
        XCTAssertEqual(InboxSwipeAction.trailingOrder(first: .archive, canArchive: false, canMute: false), [])
    }

    func testLeadingSwipeOrderHasNoRepeats() {
        XCTAssertEqual(InboxSwipeAction.leadingOrder(first: .readToggle), [.readToggle, .pin])
        XCTAssertEqual(InboxSwipeAction.leadingOrder(first: .pin), [.pin, .readToggle])
        XCTAssertEqual(InboxSwipeAction.leadingOrder(first: .archive), [.archive, .readToggle, .pin])
    }

    func testReselectTarget() {
        XCTAssertEqual(InboxReselect.target(scrolled: true, firstUnread: "c1", top: "top"), AnyHashable("top"))
        XCTAssertEqual(InboxReselect.target(scrolled: false, firstUnread: "c1", top: "top"), AnyHashable("c1"))
        XCTAssertEqual(InboxReselect.target(scrolled: false, firstUnread: nil, top: "top"), AnyHashable("top"))
    }

    func testShowHomeDoesNotScroll() {
        let state = CommunicationDockState()
        let before = state.inboxReselectTick
        state.showHome(.chat)
        XCTAssertEqual(state.inboxReselectTick, before)
        XCTAssertFalse(state.selectingChats)
    }

    func testPinnedFilterTitle() {
        XCTAssertEqual(ConversationListView.InboxFilter.favourites.title, "Pinned")
    }

    func testPreviewCacheKeyDoesNotLetSnippetShadowFullThread() {
        InboxChatPreviewCache.clear()
        let conversation = Conversation(
            id: "convo-preview-key",
            kind: .direct,
            participants: [MessagingFixtures.sophia],
            lastMessage: MessagePreview(id: "m3", body: "Hey ya", sentAt: MessagingFixtures.now, senderID: MessagingFixtures.sophia.id),
            unreadCount: 0,
            updatedAt: MessagingFixtures.now,
            titleOverride: "ImPuLs1V"
        )
        // First look: inbox snippet only.
        let snippet = InboxChatPreviewCache.lines(for: conversation, messages: [])
        XCTAssertEqual(snippet.map(\.text), ["Hey ya"])
        InboxChatPreviewCache.clearMemoryForTests()
        let loaded = [
            Message(id: "m1", conversationID: conversation.id, sender: MessagingFixtures.me, body: .text("Sh"),
                    sentAt: MessagingFixtures.now.addingTimeInterval(-120), delivery: .sent, isOwn: true),
            Message(id: "m2", conversationID: conversation.id, sender: MessagingFixtures.me, body: .text("My brother"),
                    sentAt: MessagingFixtures.now.addingTimeInterval(-60), delivery: .sent, isOwn: true),
            Message(id: "m3", conversationID: conversation.id, sender: MessagingFixtures.sophia, body: .text("Hey ya"),
                    sentAt: MessagingFixtures.now, delivery: .sent, isOwn: false),
        ]
        let lines = InboxChatPreviewCache.lines(for: conversation, messages: loaded)
        XCTAssertEqual(lines.map(\.text), ["Sh", "My brother", "Hey ya"])
    }

    func testOutgoingColorStorageRoundTrips() {
        XCTAssertEqual(ChatOutgoingColor(stored: nil), .default)
        XCTAssertNil(ChatOutgoingColor.default.fill)
        XCTAssertNotNil(ChatOutgoingColor.blue.fill)
        XCTAssertEqual(ChatOutgoingColor(stored: "custom:1122AA"), .custom("1122AA"))
        XCTAssertEqual(ChatOutgoingColor.custom("1122AA").storage, "custom:1122AA")
    }
}

/// Slidable dock (Round 62, swipe only): the dock swipe walks Chat, In-Mail,
/// Voice, clamps at the ends (no wrap), and only commits past the threshold
/// on a mostly horizontal drag. The Addition-1 mounted pager is not ported
/// (see CommunicationDockState), so there is no visited-modes state to test.
@MainActor
final class CommunicationSlidableDockTests: XCTestCase {
    func testSwipeOrderAndClamp() {
        XCTAssertEqual(CommunicationDockState.neighbour(of: .chat, step: 1), .inMail)
        XCTAssertEqual(CommunicationDockState.neighbour(of: .inMail, step: 1), .voice)
        XCTAssertNil(CommunicationDockState.neighbour(of: .voice, step: 1), "No mode after Voice: clamped")
        XCTAssertEqual(CommunicationDockState.neighbour(of: .voice, step: -1), .inMail)
        XCTAssertEqual(CommunicationDockState.neighbour(of: .inMail, step: -1), .chat)
        XCTAssertNil(CommunicationDockState.neighbour(of: .chat, step: -1), "No mode before Chat: clamped")
    }

    func testSwipeCommitsOnlyPastThreshold() {
        let state = CommunicationDockState()
        state.mode = .chat
        XCTAssertNil(state.mode(afterSwipe: CGSize(width: -10, height: 0)), "A short swipe must snap back")
        XCTAssertNil(state.mode(afterSwipe: CGSize(width: 79, height: 0)))
        XCTAssertEqual(state.mode(afterSwipe: CGSize(width: -80, height: 0)), .inMail)
        XCTAssertEqual(state.mode(afterSwipe: CGSize(width: -400, height: 20)), .inMail)
        XCTAssertNil(state.mode(afterSwipe: CGSize(width: 80, height: 0)), "No mode before Chat: clamped")
        state.mode = .voice
        XCTAssertEqual(state.mode(afterSwipe: CGSize(width: 80, height: 0)), .inMail)
        XCTAssertNil(state.mode(afterSwipe: CGSize(width: -80, height: 0)), "No mode after Voice: clamped")
    }

    func testMostlyVerticalDragNeverSwitchesMode() {
        let state = CommunicationDockState()
        state.mode = .chat
        XCTAssertNil(state.mode(afterSwipe: CGSize(width: -90, height: 140)),
                     "A scroll that started on the dock is not a mode swipe")
        XCTAssertNil(state.mode(afterSwipe: CGSize(width: -90, height: -90)))
    }

    func testDragTargetFollowsFinger() {
        let state = CommunicationDockState()
        state.mode = .chat
        XCTAssertNil(state.modeDragTarget)
        state.modeDragTranslation = -40
        XCTAssertEqual(state.modeDragTarget, .inMail)
        state.modeDragTranslation = 40
        XCTAssertNil(state.modeDragTarget, "Dragging right past Chat has no target")
        state.mode = .voice
        state.modeDragTranslation = 40
        XCTAssertEqual(state.modeDragTarget, .inMail)
        state.modeDragTranslation = -40
        XCTAssertNil(state.modeDragTarget, "Dragging left past Voice has no target")
    }
}
