import XCTest
@testable import Modula

/// Slidable tab bar (Round 62): the dock swipe walks Chat → In-Mail → Voice,
/// clamps at the ends (no wrap), and only commits past the threshold; visited
/// modes stay mounted so their lists keep scroll position across mode switches.
@MainActor
final class CommunicationSlidableTabBarTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: CommunicationDockState.modeKey)
    }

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
        XCTAssertNil(state.mode(afterSwipe: -10), "A short swipe must snap back")
        XCTAssertNil(state.mode(afterSwipe: 79))
        XCTAssertEqual(state.mode(afterSwipe: -80), .inMail)
        XCTAssertEqual(state.mode(afterSwipe: -400), .inMail)
        XCTAssertNil(state.mode(afterSwipe: 80), "No mode before Chat: clamped")
        state.mode = .voice
        XCTAssertEqual(state.mode(afterSwipe: 80), .inMail)
        XCTAssertNil(state.mode(afterSwipe: -80), "No mode after Voice: clamped")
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

    func testVisitedModesGrowAndKeepTabs() {
        let state = CommunicationDockState()
        XCTAssertEqual(state.visitedModes, [.chat], "Only the restored mode mounts at launch")
        state.show(.important, in: .inMail)
        XCTAssertEqual(state.visitedModes, [.chat, .inMail])
        XCTAssertEqual(state.page, .mailImportant)
        state.showHome(.chat)
        state.show(.keypad, in: .voice)
        XCTAssertEqual(state.visitedModes, [.chat, .inMail, .voice])
        XCTAssertEqual(state.page, .keypad)
        state.mode = .inMail
        XCTAssertEqual(state.page, .mailImportant, "In-Mail keeps the tab it was left on")
    }
}
