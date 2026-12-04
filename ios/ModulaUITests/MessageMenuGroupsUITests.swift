import XCTest

/// Item 14: the long-press menu is grouped controls, not a flat list.
/// The reaction bar (above the bubble) is unchanged; the card below the
/// bubble holds three icon-button control groups — Respond / Keep / Manage —
/// with the More overflow row underneath. A group with nothing in it is
/// omitted, so the fixture's failed own message (no Unsend/Report under
/// fixture caps) shows Respond + Keep only, while Sophia's message shows
/// all three (Manage = Report).
///
/// Fixture caps are the store defaults (`.production` + report): Reply comes
/// from `quoteReply`, reactions stay off, `features4` stays off, so Pin
/// comes from `MessageExtraActions` and Unsend is not offered.
final class MessageMenuGroupsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--modula-disable-hang-watchdog",
            "--debug-messages-fixture",
            "--debug-route", "/messages/fx-sophia",
        ]
        app.launch()
        return app
    }

    private func shot(_ name: String, app: XCUIApplication) {
        let shot = app.screenshot()
        add(XCTAttachment(screenshot: shot))
        let dir = "/tmp/msgmenu-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    /// Long-press `bubbleID`, waiting until the focus menu appears.
    private func openMenu(forBubble bubbleID: String, app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["This one didn't go through."].waitForExistence(timeout: 15),
                      "Thread opens at the newest message")
        let dismissTip = app.buttons["messages.gestureTip.dismiss"]
        if dismissTip.waitForExistence(timeout: 3) { dismissTip.tap() }
        let bubble = app.descendants(matching: .any)["messages.bubble.\(bubbleID)"]
        var hittable = false
        for _ in 0..<10 {
            if bubble.isHittable { hittable = true; break }
            app.swipeDown()
        }
        XCTAssertTrue(hittable, "Bubble \(bubbleID) never became hittable")
        bubble.press(forDuration: 0.7)
        XCTAssertTrue(app.descendants(matching: .any)["messages.focus.menu"].waitForExistence(timeout: 5),
                      "Long-press opens the focus menu")
    }

    private func group(_ id: String, app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["messages.focus.group.\(id)"]
    }

    /// Own failed message (t8): Retry joins Respond, no Manage group —
    /// nothing to manage under fixture caps (no Unsend, no Report).
    func testOwnFailedMessageShowsRespondAndKeepGroups() {
        let app = launch()
        openMenu(forBubble: "t8", app: app)
        shot("msgmenu-own-failed", app: app)

        XCTAssertTrue(group("respond", app: app).waitForExistence(timeout: 5), "Respond group exists")
        XCTAssertTrue(group("keep", app: app).exists, "Keep group exists")
        XCTAssertFalse(group("manage", app: app).exists, "Manage group is omitted when empty")
        for label in ["Reply", "Retry", "Forward", "Copy", "Pin", "Star"] {
            XCTAssertTrue(app.buttons[label].exists, "Grouped menu still offers \(label)")
        }
        XCTAssertFalse(app.buttons["Unsend"].exists, "Unsend is not offered under fixture caps")
        XCTAssertTrue(app.buttons["More"].exists, "More overflow row stays below the groups")
    }

    /// Other message (t3): all three groups, Manage holding Report.
    func testOtherMessageShowsAllThreeGroups() {
        let app = launch()
        openMenu(forBubble: "t3", app: app)
        shot("msgmenu-other", app: app)

        for id in ["respond", "keep", "manage"] {
            XCTAssertTrue(group(id, app: app).waitForExistence(timeout: 5), "\(id) group exists")
        }
        for label in ["Reply", "Forward", "Copy", "Pin", "Star", "Report"] {
            XCTAssertTrue(app.buttons[label].exists, "Grouped menu still offers \(label)")
        }
        XCTAssertFalse(app.buttons["Unsend"].exists, "Unsend is own-messages only")
        XCTAssertTrue(app.buttons["More"].exists, "More overflow row stays below the groups")
    }

    /// The More overflow still opens its submenu and Back returns to the groups.
    func testMoreSubmenuStillWorksFromGroupedMenu() {
        let app = launch()
        openMenu(forBubble: "t3", app: app)
        app.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Select Text"].waitForExistence(timeout: 5),
                      "More submenu shows its children")
        XCTAssertTrue(app.buttons["Translate"].exists, "Translate stays in More")
        XCTAssertFalse(group("respond", app: app).exists, "Groups hide while the submenu is open")
        app.buttons["Back to message actions"].tap()
        XCTAssertTrue(group("respond", app: app).waitForExistence(timeout: 5),
                      "Back returns to the grouped menu")
        XCTAssertTrue(app.buttons["Reply"].exists, "Reply is back after leaving the submenu")
    }
}
