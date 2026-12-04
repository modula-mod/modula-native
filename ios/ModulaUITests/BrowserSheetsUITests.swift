import XCTest

/// Shared-sheet step 4a: the browser sheets hug their content.
/// The browser opens with `--debug-browser <url>` (see
/// BrowserFirstPaintUITests); the sheets open from the `browser.menu`
/// menu (QR, History) and the address pill (Address).
/// Screenshots land in /tmp/sheet-s4a-shots and as xcresult attachments.
///
/// Test-harness notes (learned the hard way):
/// - Never enumerate `app.descendants(matching: .other)` app-wide: the
///   WKWebView in the tree makes `allElementsBoundByIndex` throw
///   ("Failed to get matching snapshot"). The sheet container is found by
///   enumerating only the `modula.sheet` query, which never includes the
///   web view; the tallest match is the sheet root.
/// - The "more" menu holds ~18 items and scrolls: "History" sits below
///   the fold, so the opener swipes the menu to reveal it.
final class BrowserSheetsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-skip-first-run", "--modula-disable-hang-watchdog",
                               "--debug-browser", "https://www.example.org/"]
        app.launch()
        let browser = app.descendants(matching: .any)["browser"].firstMatch
        XCTAssertTrue(browser.waitForExistence(timeout: 30), "browser presents")
        return app
    }

    private func sheetElement(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["modula.sheet"].firstMatch
    }

    /// The sheet's top edge, from the topmost element carrying the
    /// `modula.sheet` identifier. The sheet root itself is not an element in
    /// the accessibility tree, and the system sheet container can only be
    /// found by an app-wide `.other` enumeration — which throws when a
    /// WKWebView is in the tree — so the top is measured from the content
    /// instead. The sheet extends to the screen bottom, so the height is
    /// screen minus top, plus the content's top padding (at most 24 pt:
    /// the QR sheet's outer padding; the Address handle sits 8 pt down).
    private func sheetTop(_ app: XCUIApplication) -> CGFloat {
        let matches = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'modula.sheet'"))
            .allElementsBoundByIndex
        return matches.map { $0.frame.minY }.min() ?? 0
    }

    /// Sheet height after the sheet settles: the measured `.content` detent
    /// animates in from the medium fallback, so the top moves for the first
    /// second.
    private func sheetHeight(_ app: XCUIApplication) -> CGFloat {
        var last = sheetTop(app)
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            usleep(400_000)
            let now = sheetTop(app)
            if abs(now - last) <= 1 { return screenHeight(app) - now + 24 }
            last = now
        }
        return screenHeight(app) - sheetTop(app) + 24
    }

    private func screenHeight(_ app: XCUIApplication) -> CGFloat {
        app.windows.firstMatch.frame.height
    }

    private func openMenuItem(_ app: XCUIApplication, _ label: String) {
        let menu = app.descendants(matching: .any)["browser.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "browser menu")
        menu.tap()
        let item = app.buttons[label].firstMatch
        if item.waitForExistence(timeout: 5) { item.tap() } else {
            // Below the fold in the scrolling menu: swipe it into view.
            var found = false
            for _ in 0..<3 {
                app.swipeUp()
                if item.waitForExistence(timeout: 5) { found = true; break }
            }
            XCTAssertTrue(found, "menu item \(label)")
            item.tap()
        }
        XCTAssertTrue(sheetElement(app).waitForExistence(timeout: 10), "sheet presents")
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let shot = XCUIScreen.main.screenshot()
        add(XCTAttachment(screenshot: shot))
        let dir = "/tmp/sheet-s4a-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    /// QR: the code + title + URL + Share button measure ~470 pt — taller
    /// than half, shorter than two-thirds. Before this step it opened at
    /// exactly half height ([.medium]) with the Share button clipped.
    func testQRCodeSheetIsContentSized() {
        let app = launch()
        openMenuItem(app, "QR code")
        let height = sheetHeight(app)
        let screen = screenHeight(app)
        XCTAssertGreaterThan(height, 300, "QR sheet fits its content")
        XCTAssertLessThan(height, screen * 0.62, "QR sheet is content-sized, not full height")
        // The Share button must be hittable: clipped below the sheet it
        // would exist but never be tappable.
        let share = app.buttons["Share QR code"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10), "Share QR code button")
        XCTAssertTrue(share.isHittable, "Share button is inside the sheet (not clipped)")
        shot(app, "browser-qr")
    }

    /// Address: one URL field, no history matches on a fresh simulator.
    /// Content-sized, well under half height. Before this step it opened
    /// at exactly half ([.medium]) with ~190 pt of void.
    /// The pill is found by its accessibility label ("Address, <domain>"):
    /// the `browser.domain` identifier does not resolve in this harness.
    func testAddressSheetIsContentSized() {
        let app = launch()
        // The bottom bar (menu + pill) is up once the menu resolves.
        let menu = app.descendants(matching: .any)["browser.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 30), "browser menu (bottom bar up)")
        let pill = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Address, '")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 30), "address pill")
        pill.tap()
        XCTAssertTrue(sheetElement(app).waitForExistence(timeout: 10), "address sheet presents")
        let height = sheetHeight(app)
        let screen = screenHeight(app)
        XCTAssertGreaterThan(height, 200, "address sheet fits its content")
        XCTAssertLessThan(height, screen * 0.5, "address sheet is shorter than half height")
        XCTAssertTrue(app.staticTexts["Address"].exists, "shared header title")
        shot(app, "browser-address")
    }

    /// History: a scrollable list, so .form opens at half and pulls to full.
    /// At rest it sits at the medium detent, like before — now owned by
    /// ModulaSheet.
    func testHistorySheetOpensAtHalf() {
        let app = launch()
        openMenuItem(app, "History")
        let height = sheetHeight(app)
        let screen = screenHeight(app)
        XCTAssertGreaterThan(height, screen * 0.35, "history sheet opens at half")
        XCTAssertLessThan(height, screen * 0.65, "history sheet opens at half")
        shot(app, "browser-history")
    }
}
