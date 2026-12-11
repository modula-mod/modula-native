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
    /// Navigates to the In-Mail inbox and returns the Primary category
    /// pill. No row assertion: the failed-load state shows the empty state,
    /// not rows.
    private func navigateToInbox() throws -> XCUIElement {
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
        return category
    }

    @discardableResult
    private func openInbox() throws -> (category: XCUIElement, firstRow: XCUIElement) {
        let category = try navigateToInbox()
        let firstRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'inmail.row.'")).firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 30), "No In-Mail row appeared")
        return (category, firstRow)
    }

    func testInboxRendersFixtureRows() throws {
        let (_, firstRow) = try openInbox()
        let rows = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'inmail.row.'"))
        XCTAssertGreaterThanOrEqual(rows.count, 4, "Expected the seven fixture threads")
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

    /// Screenshots must survive a passing run: XCTAttachment defaults to
    /// .deleteOnSuccess, which is how the #374 proof run captured nothing.
    private func captureScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// A4: the "Testing again" thread names nobody on the DTO (empty
    /// participants), so the header falls back to the DTO external sender:
    /// an avatar stack for Ms Joy plus her name in the header line. The
    /// literal "Participants unavailable" must never appear.
    func testThreadHeaderShowsAvatarStackAndNames() throws {
        let (_, firstRow) = try openInbox()
        firstRow.tap()
        let thread = app.descendants(matching: .any)["inmail.thread.fx-inmail-1"]
        XCTAssertTrue(thread.waitForExistence(timeout: 30), "Thread did not open")
        let stack = app.descendants(matching: .any).matching(identifier: "inmail.thread.participants").firstMatch
        XCTAssertTrue(stack.waitForExistence(timeout: 10), "Header avatar stack is missing")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Ms Joy")).firstMatch.waitForExistence(timeout: 10),
            "Header does not name Ms Joy"
        )
        XCTAssertEqual(
            app.staticTexts.matching(NSPredicate(format: "label == %@", "Participants unavailable")).count, 0,
            "The fallback string must never render"
        )
        captureScreenshot("inmail-a4-thread-header")
    }

    /// A5: the reply composer is pinned under the thread - hittable the
    /// moment the thread opens, without scrolling - and sending appends the
    /// message, clears the field and scrolls the new message into view.
    func testReplyComposerPinnedAndScrollsToNewMessage() throws {
        let (_, firstRow) = try openInbox()
        firstRow.tap()
        let thread = app.descendants(matching: .any)["inmail.thread.fx-inmail-1"]
        XCTAssertTrue(thread.waitForExistence(timeout: 30), "Thread did not open")
        let composerField = app.textFields["Write a reply"]
        XCTAssertTrue(composerField.waitForExistence(timeout: 10), "Reply composer is missing")
        XCTAssertTrue(composerField.isHittable, "Reply composer must be pinned and hittable without scrolling")
        composerField.tap()
        composerField.typeText("UI test reply here")
        let send = app.buttons["Send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10), "Send button is missing")
        send.tap()
        let sent = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "UI test reply here")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 10), "Sent reply did not appear in the thread")
        XCTAssertTrue(sent.isHittable, "New message must be scrolled into view after sending")
        XCTAssertEqual(composerField.value as? String, "", "Composer must clear after sending")
        XCTAssertTrue(composerField.isHittable, "Composer must stay pinned after sending")
        captureScreenshot("inmail-a5-pinned-composer")
    }

    /// A6a + A6b: the More list is grouped (Drafts / Mailboxes / Manage),
    /// every row still navigates, and Mail Preferences renders the grouped
    /// rows plus the category-tabs toggle.
    func testMailMoreSectionsAndPreferencesNavigate() throws {
        _ = try openInbox()
        let more = app.buttons["communication.dock.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10), "More dock item is missing")
        more.tap()
        XCTAssertTrue(
            app.buttons["communication.mail.more.drafts"].waitForExistence(timeout: 10),
            "More destination did not open"
        )
        for id in ["communication.mail.more.drafts", "communication.mail.more.spam",
                   "communication.mail.more.archive", "communication.mail.more.trash",
                   "communication.mail.more.all", "communication.mail.more.folders",
                   "communication.mail.more.preferences"] {
            XCTAssertTrue(app.buttons[id].exists, "More row missing: \(id)")
        }
        captureScreenshot("inmail-a6-more-list")
        app.buttons["communication.mail.more.preferences"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["inmail.preferences"].waitForExistence(timeout: 10),
            "Mail Preferences did not open"
        )
        for id in ["inmail.prefs.folders", "inmail.prefs.digests", "inmail.prefs.notifications",
                   "inmail.prefs.push", "inmail.prefs.quiet-hours"] {
            XCTAssertTrue(app.buttons[id].exists, "Preferences row missing: \(id)")
        }
        let toggle = app.switches["inmail.prefs.category-tabs"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "Category-tabs toggle is missing")
        let before = toggle.value as? String
        toggle.tap()
        XCTAssertNotEqual(toggle.value as? String, before, "Category-tabs toggle must flip")
        toggle.tap()
        captureScreenshot("inmail-a6-preferences")
    }

    /// A8: the trailing swipe no longer offers "Open" — tapping the row
    /// opens the thread, so it was pure redundancy taking a slot triage
    /// needs (with the A7 hero source attached). Swipe left shows the
    /// triage set — Archive, Mark read, Move — and no Open; tapping the
    /// row still opens the thread. The swipe tints/haptics themselves are
    /// verified by eye on the simulator, not assertable here.
    func testTrailingSwipeShowsTriageSetAndRowTapOpensThread() throws {
        let (category, firstRow) = try openInbox()
        firstRow.swipeLeft()
        for label in ["Archive", "Mark read", "Move"] {
            XCTAssertTrue(
                app.buttons[label].waitForExistence(timeout: 10),
                "Trailing swipe action missing: \(label)"
            )
        }
        XCTAssertFalse(app.buttons["Open"].exists, "Trailing swipe must no longer offer Open")
        // Dismiss the revealed actions, then tap the row: tapping still
        // opens the thread.
        category.tap()
        firstRow.tap()
        let thread = app.descendants(matching: .any)["inmail.thread.fx-inmail-1"]
        XCTAssertTrue(thread.waitForExistence(timeout: 30), "Thread did not open from row tap")
    }

    /// A8b: the leading swipe offers Important/Pin. The fixture's first
    /// thread is important and unpinned, so the leading set is Unmark +
    /// Pin. A full swipe would fire the first action (allowsFullSwipe),
    /// so the actions are revealed with a short drag, not swipeRight.
    /// Pin is also asserted through the thread menu, which offers the
    /// same Pin/Unpin action as the leading swipe.
    func testLeadingSwipeShowsUnmarkAndPin() throws {
        let (category, firstRow) = try openInbox()
        let start = firstRow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = firstRow.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.5))
        start.press(forDuration: 0.5, thenDragTo: end)
        XCTAssertTrue(
            app.buttons["Unmark"].waitForExistence(timeout: 10),
            "Leading swipe action missing: Unmark"
        )
        XCTAssertTrue(
            app.buttons["Pin"].waitForExistence(timeout: 10),
            "Leading swipe action missing: Pin"
        )
        // Dismiss the revealed actions, open the thread and check the
        // thread menu offers the same Pin action as the leading swipe.
        category.tap()
        firstRow.tap()
        let thread = app.descendants(matching: .any)["inmail.thread.fx-inmail-1"]
        XCTAssertTrue(thread.waitForExistence(timeout: 30), "Thread did not open from row tap")
        let actions = app.buttons["inmail.thread.actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 10), "Thread actions menu is missing")
        actions.tap()
        XCTAssertTrue(app.buttons["Pin"].waitForExistence(timeout: 10), "Thread menu is missing Pin")
    }

    /// A2: the category row is the shared segmented control in scrolling
    /// mode — every category reachable by tap (the control auto-scrolls the
    /// selection into view), and the selection follows the tap. Fixture mode
    /// serves all seven threads regardless of filter, so row counts are not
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
        XCTAssertGreaterThanOrEqual(rows.count, 4, "Expected the seven fixture threads")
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

    /// A16: the empty state carries a Compose CTA that opens the composer.
    /// Reached through search (fixture mode serves all threads regardless
    /// of category, so a no-match search is the empty state — same path as
    /// the scoped-copy test above).
    func testEmptyStateComposeButtonOpensComposer() throws {
        _ = try openInbox()
        let search = app.textFields["Search In-Mail"]
        XCTAssertTrue(search.waitForExistence(timeout: 30), "Search field missing")
        search.tap()
        search.typeText("zzzqqq")
        let compose = app.buttons["inmail.empty.compose"]
        XCTAssertTrue(compose.waitForExistence(timeout: 10), "Empty state has no Compose CTA")
        compose.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["inmail.compose"].waitForExistence(timeout: 10),
            "Compose CTA did not open the composer"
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

    /// The failed-load branch keeps the scoped copy: a failed Social load
    /// still says "Nothing in Social" (with a retry banner), never the
    /// global "Your In-Mail is clear". Needs `--uitest-inmail-load-fails`,
    /// so this test relaunches the app with that argument.
    func testFailedLoadShowsScopedCopyNotGlobalClear() throws {
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--uitest-local-module-session",
            "--uitest-local-account", "inmail-fixture-01",
            "--uitest-inmail-fixture",
            "--uitest-inmail-load-fails",
            "--reset-appearance",
            "--modula-disable-hang-watchdog",
            "-settings.labs.experimentalChrome", "YES",
        ]
        app.launch()
        XCTAssertTrue(
            app.buttons["tab.home"].waitForExistence(timeout: 30),
            "App did not reach the shell (tab.home)"
        )
        _ = try navigateToInbox()
        let social = app.buttons["inmail.category.social"]
        XCTAssertTrue(social.waitForExistence(timeout: 30), "Social category missing")
        social.tap()
        XCTAssertTrue(social.isSelected, "Social did not become selected after tap")
        XCTAssertTrue(
            app.staticTexts["Nothing in Social"].waitForExistence(timeout: 10),
            "Failed Social load did not show the scoped copy"
        )
        XCTAssertFalse(
            app.staticTexts["Your In-Mail is clear"].exists,
            "Failed load still claims the whole In-Mail is clear"
        )
        XCTAssertTrue(
            app.otherElements["messages.retryBanner"].waitForExistence(timeout: 10),
            "Failed load did not show the retry banner"
        )
    }

    /// A15: the composer shows the sending mailbox address as its From
    /// row once the identity loads (fixture identity under
    /// `--uitest-inmail-fixture`), and Send is enabled with it loaded.
    func testComposerShowsFromAddress() throws {
        _ = try openInbox()
        let create = app.buttons["communication.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 30), "Create button missing")
        create.tap()
        let compose = app.buttons["Compose mail"]
        XCTAssertTrue(compose.waitForExistence(timeout: 10), "Compose mail action missing")
        compose.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["inmail.compose"].waitForExistence(timeout: 10),
            "Composer did not open"
        )
        let from = app.descendants(matching: .any)["inmail.compose.from"]
        XCTAssertTrue(from.waitForExistence(timeout: 10), "From row missing")
        XCTAssertTrue(from.label.contains("you@modula.digital"), "From row should show the fixture address, got: \(from.label)")
        let send = app.buttons["Send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10), "Send button missing")
        XCTAssertTrue(send.isEnabled, "Send must be enabled with the identity loaded")
    }
}
