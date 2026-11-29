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
}
