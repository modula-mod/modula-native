import UIKit
import XCTest
@testable import Modula

/// Round 6 (branch round/6): inbox, long threads, Activity, Saved/Reader, Board and Edit Home.
final class Round6Tests: XCTestCase {
    // MARK: Inbox ordering and search

    private func convo(_ id: String, title: String = "Chat", minutesAgo: Double = 0) -> Conversation {
        Conversation(id: id, kind: .direct, participants: [MessagingFixtures.marcus], lastMessage: nil, unreadCount: 0,
                     updatedAt: Date(timeIntervalSince1970: 1_800_000_000 - minutesAgo * 60), titleOverride: title)
    }

    func testPinnedFirstKeepsPinOrderAndSkipsMissingPins() {
        let items = [convo("a"), convo("b"), convo("c"), convo("d")]
        XCTAssertEqual(MessagingOrdering.pinnedFirst(items, pinnedIDs: ["c", "gone", "a"]).map(\.id), ["c", "a", "b", "d"])
        XCTAssertEqual(MessagingOrdering.pinnedFirst(items, pinnedIDs: []).map(\.id), ["a", "b", "c", "d"])
    }

    func testInboxSearchIsCaseAndAccentInsensitive() {
        XCTAssertTrue(MessagingOrdering.contains("José Álvarez", "jose"))
        XCTAssertTrue(MessagingOrdering.contains("Sophia", "SOPH"))
        XCTAssertFalse(MessagingOrdering.contains(nil, "x"))
        XCTAssertFalse(MessagingOrdering.contains("Marcus", "sophia"))
    }

    func testReadSwipeHonoursLocalUnreadMark() {
        XCTAssertEqual(MessageInboxReadSwipe.choice(serverUnread: true, locallyMarkedUnread: false, canMarkRead: true, canMarkUnreadOnServer: true), .markRead(server: true))
        XCTAssertEqual(MessageInboxReadSwipe.choice(serverUnread: false, locallyMarkedUnread: true, canMarkRead: true, canMarkUnreadOnServer: true), .markRead(server: false))
        XCTAssertEqual(MessageInboxReadSwipe.choice(serverUnread: false, locallyMarkedUnread: false, canMarkRead: true, canMarkUnreadOnServer: false), .markUnread(server: false))
        XCTAssertEqual(MessageInboxReadSwipe.choice(serverUnread: true, locallyMarkedUnread: false, canMarkRead: false, canMarkUnreadOnServer: false), .none)
    }

    func testThreadLayoutMatchesPerIndexResolution() {
        let base = Date(timeIntervalSince1970: 1_790_000_000)
        let other = ConversationParticipant(id: "u2", handle: "lena", displayName: "Lena", avatarURL: nil)
        func msg(_ id: String, _ offset: TimeInterval, own: Bool) -> Message {
            Message(id: id, conversationID: "c", sender: own ? MessagingFixtures.marcus : other, body: .text(id), sentAt: base.addingTimeInterval(offset),
                    delivery: .read, isOwn: own, localDraft: nil)
        }
        let items = [msg("a", 0, own: true), msg("b", 60, own: true), msg("c", 120, own: false),
                     msg("d", 4000, own: false), msg("e", 4100, own: false), msg("f", 90_000, own: false)]
        let layout = MessageThreadLayout.build(items)
        XCTAssertEqual(layout.rows.map(\.id), items.map(\.id))
        for index in items.indices {
            XCTAssertEqual(layout.rows[index].position, MessageGroupPosition.resolve(index: index, in: items), "position \(index)")
            XCTAssertEqual(layout.rows[index].separator, MessageTimeline.separator(at: index, in: items), "separator \(index)")
        }
        XCTAssertTrue(MessageThreadLayout.build([]).rows.isEmpty)
    }

    func testSavedFolderCountsInOnePass() {
        let counts = SavedFolderStore.counts(of: ["a", "b", "c", "d"], assignments: ["a": "Recipes", "c": "Recipes", "d": "Trips", "z": "Trips"])
        XCTAssertEqual(counts, ["Recipes": 2, "Trips": 1])
    }

    func testSavedRestoreIndexIsClamped() {
        XCTAssertEqual(SavedStore.restoreIndex(3, count: 10), 3)
        XCTAssertEqual(SavedStore.restoreIndex(12, count: 4), 4)
        XCTAssertEqual(SavedStore.restoreIndex(-1, count: 4), 0)
    }

    func testActivityRestoreMergesBackInTimeOrder() {
        let now = Date()
        func ev(_ id: String, _ minutesAgo: Double) -> ActivityEvent {
            ActivityEvent(id: id, kind: .like, actor: nil, actors: [], createdAt: now.addingTimeInterval(-minutesAgo * 60), isRead: true,
                          subject: nil, preview: nil, destination: .none, descriptionText: "liked your post", groupHint: nil, requestID: nil)
        }
        let list = [ev("a", 1), ev("c", 30)]
        let merged = ActivityStore.merging([ev("b", 10), ev("a", 1)], into: list)
        XCTAssertEqual(merged.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(ActivityStore.merging([], into: list).map(\.id), ["a", "c"])
    }

    func testBoardMoveWidgetToAnotherPage() {
        var layout = BoardLayout.default
        let first = layout.pages[0], second = layout.pages[1]
        let widgetID = first.widgets[1].id
        XCTAssertTrue(layout.moveWidget(widgetID, toPage: second.id))
        XCTAssertFalse(layout.pages[0].widgets.contains { $0.id == widgetID })
        XCTAssertEqual(layout.pages[1].widgets.last?.id, widgetID)
        XCTAssertFalse(layout.moveWidget(widgetID, toPage: second.id), "already there")
        XCTAssertFalse(layout.moveWidget("missing", toPage: first.id))
    }
}
