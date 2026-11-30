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
}
