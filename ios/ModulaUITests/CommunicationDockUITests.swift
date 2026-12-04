import XCTest

/// Communication Dock acceptance: one dock in all three modes, mode switching
/// restores each mode's last route, the switcher label aggregates unread across
/// modes, Spam lives under More (never a top-level dock item).
/// Runs against the local fixture session (no real sign-in, no network).
@MainActor
final class CommunicationDockUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--uitest-local-module-session",
            "--uitest-local-account", "dock-\(UUID().uuidString.prefix(8))",
            "--reset-appearance",
            "--modula-disable-hang-watchdog",
            // The test reads the shell through tab.home, which only exists on the
            // experimental bottom chrome. Force it on (NSArgumentDomain) so the test
            // does not depend on whatever Labs flag the simulator happens to hold.
            "-settings.labs.experimentalChrome", "YES",
        ]
        app.launch()
        XCTAssertTrue(
            app.buttons["tab.home"].waitForExistence(timeout: 30),
            "App did not reach the shell (tab.home)"
        )
    }

    override func tearDownWithError() throws {
        app = nil
    }

    func testDockAcrossModes() throws {
        // 1. Land on Messages (Chat mode home) via deep link.
        app.open(URL(string: "modula://messages/inbox")!)
        // NOTE: the inbox container identifier ("messages.inbox") does not resolve
        // as an otherElements entry since the Round 59 hub refactor renders the
        // inbox inside CommunicationHubPages, so assert on the inbox menu button
        // instead - it only exists when the inbox is showing.
        XCTAssertTrue(
            app.buttons["messages.inbox.menu"].waitForExistence(timeout: 15),
            "Messages inbox did not appear"
        )
        assertOneDock("chat")

        // Chat-mode dock items.
        XCTAssertTrue(app.buttons["communication.dock.folders"].exists, "Chat: Folders missing")
        XCTAssertTrue(app.buttons["communication.dock.requests"].exists, "Chat: Requests missing")
        XCTAssertTrue(app.buttons["communication.dock.contacts"].exists, "Chat: Contacts missing")

        // 2. Switcher aggregates unread across modes (label always carries the total).
        let switcher = app.buttons["communication.mode.switcher"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 5))
        XCTAssertTrue(
            switcher.label.contains("unread in total"),
            "Switcher label does not aggregate unread: \(switcher.label)"
        )

        // 3. Chat state: open Requests, then switch away and back — last route restored.
        app.buttons["communication.dock.requests"].tap()
        // NOTE: same container-identifier issue as the inbox above - the requests
        // screen is only identifiable by its empty state when there are no requests.
        XCTAssertTrue(
            app.otherElements["messages.empty.requests"].waitForExistence(timeout: 10),
            "Requests view did not open"
        )
        switchMode(to: "communication.mode.voice")
        assertOneDock("voice")
        XCTAssertTrue(app.buttons["communication.dock.favourites"].exists, "Voice: Favourites missing")
        XCTAssertTrue(app.buttons["communication.dock.keypad"].exists, "Voice: Keypad missing")
        // calls.home container does not resolve either, and the Recents edit
        // button only renders when there are recents - the All segment of the
        // Recents filter proves the calls home is showing.
        XCTAssertTrue(app.buttons["calls.recents.all"].waitForExistence(timeout: 10))
        switchMode(to: "communication.mode.chat")
        assertOneDock("chat")
        XCTAssertTrue(
            app.otherElements["messages.empty.requests"].waitForExistence(timeout: 10),
            "Chat did not restore its last route (Requests) after switching modes"
        )

        // 4. Voice state: pick Keypad, switch away and back — calls tab restored.
        switchMode(to: "communication.mode.voice")
        app.buttons["communication.dock.keypad"].tap()
        XCTAssertTrue(app.buttons["communication.dock.keypad"].isSelected, "Keypad not selected after tap")
        switchMode(to: "communication.mode.chat")
        switchMode(to: "communication.mode.voice")
        assertOneDock("voice")
        XCTAssertTrue(app.buttons["communication.dock.keypad"].isSelected, "Voice did not restore Keypad tab after switching modes")

        // 5. In-Mail mode: one dock, In-Mail items, Spam under More only.
        switchMode(to: "communication.mode.in-mail")
        assertOneDock("in-mail")
        XCTAssertTrue(app.buttons["communication.dock.important"].exists, "In-Mail: Important missing")
        XCTAssertTrue(app.buttons["communication.dock.sent"].exists, "In-Mail: Sent missing")
        XCTAssertTrue(app.buttons["communication.dock.more"].exists, "In-Mail: More missing")
        XCTAssertFalse(app.buttons["communication.dock.spam"].exists, "Spam must not be a top-level dock item")
        app.buttons["communication.dock.more"].tap()
        XCTAssertTrue(
            // The More screen is a List: it exposes itself as a CollectionView,
            // so there is no otherElements entry for "communication.mail.more".
            // The Drafts row is the destination first row -- its presence
            // proves the destination opened.
            app.buttons["communication.mail.more.drafts"].waitForExistence(timeout: 5),
            "More destination did not open"
        )
        // The More rows are plain folder buttons now (the folders rework
        // removed the old Title-note rows), so Spam is the row button itself.
        XCTAssertTrue(app.buttons["communication.mail.more.spam"].exists, "Spam is not under More")
        XCTAssertTrue(app.staticTexts["Drafts"].exists, "Drafts is not under More")
    }

    // MARK: - Slidable tab bar (Round 62)

    func testDockSwipeSwitchesMode() throws {
        app.open(URL(string: "modula://messages/inbox")!)
        XCTAssertTrue(
            app.buttons["messages.inbox.menu"].waitForExistence(timeout: 15),
            "Messages inbox did not appear"
        )
        assertOneDock("chat")
        let dock = app.otherElements["communication.dock"]
        XCTAssertTrue(dock.waitForExistence(timeout: 5), "Dock did not appear")

        // Swipe left on the dock: Chat -> In-Mail.
        dock.swipeLeft()
        XCTAssertTrue(
            app.buttons["communication.dock.important"].waitForExistence(timeout: 5),
            "Swipe left on the dock did not switch to In-Mail"
        )
        assertOneDock("in-mail")

        // Swipe left again: In-Mail -> Voice.
        dock.swipeLeft()
        XCTAssertTrue(
            app.buttons["communication.dock.keypad"].waitForExistence(timeout: 5),
            "Second swipe left on the dock did not switch to Voice"
        )
        assertOneDock("voice")

        // Swiping left past Voice clamps: still Voice, still one dock.
        dock.swipeLeft()
        XCTAssertTrue(app.buttons["communication.dock.keypad"].exists, "Swipe past Voice left Voice")
        assertOneDock("voice")

        // Swipe right: Voice -> In-Mail -> Chat.
        dock.swipeRight()
        XCTAssertTrue(
            app.buttons["communication.dock.sent"].waitForExistence(timeout: 5),
            "Swipe right on the dock did not switch back to In-Mail"
        )
        dock.swipeRight()
        XCTAssertTrue(
            app.buttons["communication.dock.requests"].waitForExistence(timeout: 5),
            "Swipe right on the dock did not switch back to Chat"
        )
        assertOneDock("chat")

        // Swiping right past Chat clamps: still Chat.
        dock.swipeRight()
        XCTAssertTrue(app.buttons["communication.dock.folders"].exists, "Swipe past Chat left Chat")

        // The switcher menu still works after swiping.
        switchMode(to: "communication.mode.voice")
        assertOneDock("voice")
        XCTAssertTrue(app.buttons["communication.dock.favourites"].exists, "Voice: Favourites missing after swipe")
    }

    // MARK: - Helpers

    private func assertOneDock(_ mode: String) {
        let docks = app.otherElements.matching(identifier: "communication.dock")
        XCTAssertEqual(docks.count, 1, "Expected exactly one dock in \(mode) mode, found \(docks.count)")
    }

    private func switchMode(to identifier: String) {
        app.buttons["communication.mode.switcher"].tap()
        XCTAssertTrue(
            app.otherElements["communication.mode.menu"].waitForExistence(timeout: 5),
            "Mode menu did not open"
        )
        app.buttons[identifier].tap()
    }
}
