import XCTest

/// Shared-sheet step 4d: the In-Mail move sheet opens at half, not full.
/// Runs against the DEBUG-only fixture threads (see InMailInboxUITests):
/// `--uitest-inmail-fixture` + `--uitest-local-module-session`, no
/// signed-in session, no network. Screenshots land in /tmp/sheet-s4d-shots
/// and as xcresult attachments.
@MainActor
final class InMailSheetsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--uitest-local-module-session",
            "--uitest-local-account", "inmail-fixture-01",
            "--uitest-inmail-fixture",
            "--reset-appearance",
            "--modula-disable-hang-watchdog",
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

    /// Same inbox-opening path as InMailInboxUITests.openInbox: the Chats
    /// deep link + mode switcher.
    private func openInbox() throws {
        let category = app.buttons["inmail.category.primary"]
        if !category.waitForExistence(timeout: 5) {
            app.open(URL(string: "modula://messages/inbox")!)
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let openButton = springboard.alerts.buttons["Open"].firstMatch
            if openButton.waitForExistence(timeout: 10) { openButton.tap() }
            let switcher = app.buttons["communication.mode.switcher"]
            XCTAssertTrue(switcher.waitForExistence(timeout: 30), "Communication hub did not appear")
            XCTAssertTrue(app.buttons["messages.inbox.menu"].waitForExistence(timeout: 30), "Communication hub did not settle")
            if !category.exists {
                Thread.sleep(forTimeInterval: 1)
                switcher.tap()
                let inMailMode = app.buttons["communication.mode.in-mail"]
                XCTAssertTrue(inMailMode.waitForExistence(timeout: 20), "Mode menu did not open")
                inMailMode.tap()
            }
            XCTAssertTrue(category.waitForExistence(timeout: 30), "In-Mail inbox did not appear")
        }
        let firstRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'inmail.row.'")).firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 30), "No In-Mail row appeared")
    }

    private func sheetElement() -> XCUIElement {
        app.descendants(matching: .any)["modula.sheet"].firstMatch
    }

    /// The sheet's top edge, from the topmost element carrying the
    /// `modula.sheet` identifier. The sheet root itself is not an element in
    /// the accessibility tree, and the app-wide `.other` enumeration the
    /// catalog tests use throws when a WKWebView is in the tree — so the top
    /// is measured from the content instead. The sheet extends to the screen
    /// bottom, so the height is screen minus top, plus the content's top
    /// padding (at most 24 pt).
    private func sheetTop() -> CGFloat {
        let matches = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'modula.sheet'"))
            .allElementsBoundByIndex
        return matches.map { $0.frame.minY }.min() ?? 0
    }

    /// Sheet height after the sheet settles: the measured `.content` detent
    /// animates in from the medium fallback, so the top moves for the first
    /// second.
    private func sheetHeight() -> CGFloat {
        var last = sheetTop()
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            usleep(400_000)
            let now = sheetTop()
            if abs(now - last) <= 1 { return screenHeight() - now + 24 }
            last = now
        }
        return screenHeight() - sheetTop() + 24
    }

    private func screenHeight() -> CGFloat {
        app.windows.firstMatch.frame.height
    }

    private func shot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        add(XCTAttachment(screenshot: shot))
        let dir = "/tmp/sheet-s4d-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    /// Move sheet: .form opens at half. Before this step it had no detents
    /// at all, so it opened full height for a two-picker form.
    func testMoveSheetOpensAtHalf() throws {
        try openInbox()
        let firstRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'inmail.row.'")).firstMatch
        firstRow.tap()
        let actions = app.descendants(matching: .any)["inmail.thread.actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 15), "thread actions menu")
        actions.tap()
        let move = app.buttons["Move to…"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 10), "Move to… menu item")
        move.tap()
        XCTAssertTrue(sheetElement().waitForExistence(timeout: 10), "move sheet presents")
        let height = sheetHeight()
        let screen = screenHeight()
        XCTAssertGreaterThan(height, screen * 0.35, "move sheet opens at half")
        XCTAssertLessThan(height, screen * 0.65, "move sheet opens at half")
        XCTAssertTrue(app.staticTexts["Move thread"].exists, "move sheet title")
        shot("inmail-move")
    }
}
