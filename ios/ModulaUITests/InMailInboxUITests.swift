import XCTest

/// In-Mail inbox UI tests (A1): run against the DEBUG-only fixture threads
/// (`--uitest-inmail-fixture` + `--uitest-local-module-session`) — no
/// signed-in session, no network. They exercise the real inbox layout.
@MainActor
final class InMailInboxUITests: XCTestCase {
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

    /// Opens the inbox on the fixture threads and returns the frames needed
    /// by the layout assertions. Navigation is by hand, not by deep link:
    /// `modula://messages/in-mail` parks behind the app gate on a cold
    /// launch (the route is stored pending and the inbox never appears in
    /// the test's window), while the Chats deep link + mode switcher is the
    /// path the Communication Dock tests already prove.
    @discardableResult
    private func openInbox() throws -> (category: XCUIElement, firstRow: XCUIElement) {
        // Anchor on the Primary category pill, not `inmail.inbox`: the
        // container identifier does not resolve since the Round 59 hub
        // refactor renders the inbox inside CommunicationHubPages (the same
        // reason CommunicationDockUITests assert on `messages.inbox.menu`
        // instead of `messages.inbox`). The pill only exists in the In-Mail
        // inbox, so it proves the inbox is showing.
        let category = app.buttons["inmail.category.primary"]
        if !category.waitForExistence(timeout: 5) {
            app.open(URL(string: "modula://messages/inbox")!)
            // A fresh install re-arms the system "Open in 'Modula'?" prompt:
            // it covers the screen, so a switcher tap would land on it and
            // the menu would never open. Dismiss it when it appears.
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let openButton = springboard.alerts.buttons["Open"].firstMatch
            if openButton.waitForExistence(timeout: 10) { openButton.tap() }
            let switcher = app.buttons["communication.mode.switcher"]
            XCTAssertTrue(switcher.waitForExistence(timeout: 30), "Communication hub did not appear")
            // Let the hub settle after the push transition before tapping:
            // a tap during the transition is swallowed and the menu never opens.
            XCTAssertTrue(app.buttons["messages.inbox.menu"].waitForExistence(timeout: 30), "Communication hub did not settle")
            if !category.exists {
                // One tap only: the switcher toggles, so a retry tap can close
                // the menu the first tap opened. Wait long for the menu after
                // it — on a loaded simulator each snapshot takes seconds.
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
        return (category, firstRow)
    }

    func testInboxRendersFixtureRows() throws {
        let (_, firstRow) = try openInbox()
        let rows = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'inmail.row.'"))
        XCTAssertGreaterThanOrEqual(rows.count, 4, "Expected the six fixture threads")
        XCTAssertTrue(firstRow.label.contains("Ms Joy"), "First row should name the external sender, got: \(firstRow.label)")
        XCTAssertTrue(firstRow.label.contains("Testing again"), "First row should show the fixture subject, got: \(firstRow.label)")
        XCTAssertTrue(firstRow.label.contains("Has attachments"), "First fixture thread carries an attachment, got: \(firstRow.label)")
    }

    /// A3: the "Testing again" thread renders as message cards with the
    /// Gmail quote collapsed by default; expanding shows the quoted text.
    /// Only the latest own message shows "Sent" (the older own send does
    /// not); the failed send keeps its error line.
    func testThreadQuoteCollapsesAndExpands() throws {
        let (_, firstRow) = try openInbox()
        firstRow.tap()
        let quoteToggle = app.buttons["inmail.thread.quote.toggle"]
        XCTAssertTrue(quoteToggle.waitForExistence(timeout: 30), "Thread did not load the quoted message")
        XCTAssertEqual(quoteToggle.label, "Show quoted text", "Quote must start collapsed")
        let quoteHeader = "On Tue, 1 Dec 2026 at 14:56, Andrei milea <modula.digital@modula.digital> wrote:"
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", quoteHeader)).count, 0, "Quoted text must be hidden while collapsed")
        // Exactly one "Sent" row: the latest own message only. Count distinct
        // frames, not raw matches: the combined status row and its inner label
        // share a frame and label, so XCUI matches that one row twice.
        let sent = app.staticTexts.matching(NSPredicate(format: "label == %@", "Sent"))
        let sentFrames = Set(sent.allElementsBoundByIndex.map(\.frame))
        print("PROBE Sent matches: \(sent.count) distinct frames: \(sentFrames.count) — \(sentFrames)")
        XCTAssertEqual(sentFrames.count, 1, "Only the latest own message shows its send status")
        // The failed send keeps its error line.
        let failedFrames = Set(app.staticTexts.matching(NSPredicate(format: "label == %@", "Couldn't send message.")).allElementsBoundByIndex.map(\.frame))
        XCTAssertEqual(failedFrames.count, 1, "Failed send must keep its error line")
        quoteToggle.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", quoteHeader)).firstMatch.waitForExistence(timeout: 10), "Quoted text did not expand")
        XCTAssertEqual(quoteToggle.label, "Hide quoted text")
    }

    /// A2: the category row is the shared segmented control in scrolling
    /// mode — every category reachable by tap (the control auto-scrolls the
    /// selection into view), and the selection follows the tap. Fixture mode
    /// serves all six threads regardless of filter, so row counts are not
    /// asserted here; the re-filter path itself is covered by
    /// InMailDomainTests (`testStoreSendsSelectedFilterToRepository`).
    func testCategoryControlReachesEveryCategory() throws {
        _ = try openInbox()
        for rawValue in ["primary", "social", "promotions", "updates", "forums"] {
            let button = app.buttons["inmail.category.\(rawValue)"]
            XCTAssertTrue(button.waitForExistence(timeout: 30), "Category \(rawValue) missing from the control")
            button.tap()
            XCTAssertTrue(button.isSelected, "Category \(rawValue) did not become selected after tap")
        }
        // Back to Primary: the thumb slides back and the first segment is selected again.
        let primary = app.buttons["inmail.category.primary"]
        primary.tap()
        XCTAssertTrue(primary.isSelected, "Primary did not become selected again")
    }

    /// A1 regression: the ~145 pt dead gap between the category tabs and the
    /// first row (phone screenshot 2026-12-01) must not come back. A healthy
    /// layout is the tab padding plus the row's own top padding — well under
    /// 40 pt on any width. Measure the topmost row (min minY over all rows),
    /// not firstMatch, whose order in the tree is not the visual order.
    func testGapBetweenCategoryTabsAndFirstRowIsSmall() throws {
        let (category, _) = try openInbox()
        let rows = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'inmail.row.'"))
        XCTAssertGreaterThanOrEqual(rows.count, 4, "Expected the six fixture threads")
        var top = CGFloat.greatestFiniteMagnitude
        for row in rows.allElementsBoundByIndex {
            print("PROBE row \(row.identifier) frame: \(row.frame)")
            top = min(top, row.frame.minY)
        }
        let gap = top - category.frame.maxY
        let frames = rows.allElementsBoundByIndex.map { "\($0.identifier)=\(String(format: "%.0f", $0.frame.minY))" }.joined(separator: " ")
        // The List's own top edge distinguishes the cause: a gap above the
        // List means the VStack/scaffold; a gap inside it means the List's
        // top content inset. Scroll views: the horizontal category rail is
        // short; the vertical List spans the page.
        let scrolls = app.scrollViews.allElementsBoundByIndex.map {
            "sv(\(String(format: "%.0f", $0.frame.minY))-\(String(format: "%.0f", $0.frame.maxY)))"
        }.joined(separator: " ")
        let folderMenu = app.buttons["inmail.folder.menu"]
        let folderFrame = folderMenu.exists ? "folderMenu maxY \(String(format: "%.0f", folderMenu.frame.maxY))" : "folderMenu missing"
        XCTAssertLessThan(gap, 40, "Dead gap between category tabs and first row is back: \(gap) pt (category maxY \(category.frame.maxY), \(folderFrame), scrolls \(scrolls), rows \(frames))")
        XCTAssertGreaterThanOrEqual(gap, 0, "First row overlaps the category tabs: \(gap) pt")
    }

    /// List bug 2026-12-02: an empty filtered view showed the global
    /// "Your In-Mail is clear". Fixture mode serves all threads regardless
    /// of category, so the empty state is reached through search (the query
    /// filter applies locally): a search with no matches must show the
    /// scoped "No matches" copy, never the global clear copy.
    func testEmptySearchShowsScopedCopyNotGlobalClear() throws {
        _ = try openInbox()
        let search = app.textFields["Search In-Mail"]
        XCTAssertTrue(search.waitForExistence(timeout: 30), "Search field missing")
        search.tap()
        search.typeText("zzzqqq")
        XCTAssertTrue(
            app.staticTexts["No matches"].waitForExistence(timeout: 10),
            "Empty search did not show the scoped copy"
        )
        XCTAssertFalse(
            app.staticTexts["Your In-Mail is clear"].exists,
            "Empty search still claims the whole In-Mail is clear"
        )
    }

    /// The reported flip, guarded: tapping Social must not empty the list
    /// or show the global clear copy when the category has threads.
    func testTappingSocialKeepsThreadsVisible() throws {
        _ = try openInbox()
        let social = app.buttons["inmail.category.social"]
        XCTAssertTrue(social.waitForExistence(timeout: 30), "Social category missing")
        social.tap()
        XCTAssertTrue(social.isSelected, "Social did not become selected after tap")
        let rows = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'inmail.row.'"))
        XCTAssertGreaterThanOrEqual(rows.count, 1, "Tapping Social emptied the list")
        XCTAssertFalse(
            app.staticTexts["Your In-Mail is clear"].exists,
            "Tapping Social showed the global clear copy"
        )
    }
}
