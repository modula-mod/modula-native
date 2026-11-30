import XCTest
@testable import Modula

@MainActor
final class Round59Tests: XCTestCase {
    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: CommunicationDockState.modeKey)
    }

    func testPagesPerMode() {
        XCTAssertEqual(CommunicationHubPage.page(mode: .chat, item: nil), .chats)
        XCTAssertEqual(CommunicationHubPage.page(mode: .chat, item: .folders), .chats)
        XCTAssertEqual(CommunicationHubPage.page(mode: .chat, item: .requests), .requests)
        XCTAssertEqual(CommunicationHubPage.page(mode: .voice, item: nil), .recents)
        XCTAssertEqual(CommunicationHubPage.page(mode: .voice, item: .contacts), .contacts)
        XCTAssertEqual(CommunicationHubPage.page(mode: .inMail, item: .more), .mailMore)
        // A Voice item can never show an In-Mail page (the old "Voice › More" bug).
        XCTAssertEqual(CommunicationHubPage.page(mode: .voice, item: .more), .recents)
    }

    func testEveryPageHasATitle() {
        for page in CommunicationHubPage.allCases { XCTAssertFalse(page.title.isEmpty, page.rawValue) }
    }

    func testTabsKeptPerModeAndHomeOnReselect() {
        let state = CommunicationDockState()
        state.adopt(.messages(.requests))
        XCTAssertEqual(state.page, .requests)
        state.show(.important, in: .inMail)
        XCTAssertEqual(state.page, .mailImportant)
        state.showHome(.chat)
        XCTAssertEqual(state.page, .chats)
        state.show(.important, in: .inMail)
        state.mode = .chat
        state.mode = .inMail
        XCTAssertEqual(state.page, .mailImportant, "In-Mail keeps the tab it was left on")
    }

    func testAdoptOnlyOnce() {
        let state = CommunicationDockState()
        state.adopt(.messages(.inMail(.inbox)))
        state.adopt(.messages(.requests))
        XCTAssertEqual(state.page, .mailInbox)
    }
}
