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

    // Audit 9 (selection only): capsule and VoiceOver's selected trait both
    // derive from CommunicationDockSelection, so one destination is selected.
    func testChatHomeSelectsFoldersNotTheSwitcher() {
        let selection = CommunicationDockSelection.resolve(mode: .chat, item: nil)
        XCTAssertEqual(selection, .item(.folders))
        XCTAssertFalse(selection.switcherIsSelected)
        XCTAssertTrue(selection.isSelected(.folders))
    }

    func testOtherHomesSelectOnlyTheSwitcher() {
        for mode in [CommunicationMode.inMail, .voice] {
            let selection = CommunicationDockSelection.resolve(mode: mode, item: nil)
            XCTAssertEqual(selection, .modeHome, mode.rawValue)
            XCTAssertTrue(selection.switcherIsSelected)
            XCTAssertFalse(CommunicationDockItem.items(for: mode).contains { selection.isSelected($0) })
        }
    }

    func testExactlyOneDockElementSelectedInEveryState() {
        for mode in CommunicationMode.allCases {
            // No tab, every tab of this mode, and tabs belonging to other
            // modes (the hub shows those as this mode's home).
            let items: [CommunicationDockItem?] = [nil] + CommunicationDockItem.allCases.map { $0 }
            for item in items {
                let selection = CommunicationDockSelection.resolve(mode: mode, item: item)
                let selected = (selection.switcherIsSelected ? 1 : 0)
                    + CommunicationDockItem.items(for: mode).filter { selection.isSelected($0) }.count
                XCTAssertEqual(selected, 1, "\(mode.rawValue) / \(item?.rawValue ?? "home")")
            }
        }
    }

    func testDockStateSelectionFollowsThePage() {
        let state = CommunicationDockState()
        state.adopt(.messages(.inbox))
        XCTAssertEqual(state.selection, .item(.folders))
        state.show(.requests, in: .chat)
        XCTAssertEqual(state.selection, .item(.requests))
        state.showHome(.chat)
        XCTAssertEqual(state.selection, .item(.folders), "back on the inbox, Folders again - never both")
        state.showHome(.inMail)
        XCTAssertEqual(state.selection, .modeHome)
        state.show(.sent, in: .inMail)
        XCTAssertEqual(state.selection, .item(.sent))
        state.showHome(.voice)
        XCTAssertEqual(state.selection, .modeHome)
    }
}
