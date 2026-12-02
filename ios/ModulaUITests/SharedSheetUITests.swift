import XCTest

/// Shared-sheet step 1: the catalog Sheets lab presents the v2 component and
/// sizes to its content. Screenshots land in /tmp/sheet-s1-shots and as xcresult attachments.
/// Reduce Motion is seeded from the shell before the run
/// (`simctl spawn <udid> defaults write com.apple.Accessibility ReduceMotion -bool true`);
/// the test then verifies the sheet still presents and dismisses.
final class SharedSheetUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(extraArgs: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-skip-first-run", "--modula-disable-hang-watchdog", "--debug-route", "/developer/components"] + extraArgs
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["catalog.advanced-interaction"].waitForExistence(timeout: 25), "Components catalog loads")
        return app
    }

    private func openSheetsLab(_ app: XCUIApplication) {
        app.descendants(matching: .any)["catalog.advanced-interaction"].firstMatch.tap()
        let sheets = app.descendants(matching: .any)["catalog.advanced.sheets"]
        XCTAssertTrue(sheets.waitForExistence(timeout: 10), "Sheets lab row")
        sheets.firstMatch.tap()
        XCTAssertTrue(app.buttons["Present sheet"].waitForExistence(timeout: 10), "Present sheet button")
    }

    private func sheetElement(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["modula.sheet"].firstMatch
    }

    private func presentSheet(_ app: XCUIApplication) {
        app.buttons["Present sheet"].tap()
        XCTAssertTrue(sheetElement(app).waitForExistence(timeout: 10), "sheet presents")
    }

    /// The sheet's container: the `Other` element whose frame is the sheet
    /// itself. The `modula.sheet` identifier propagates to every child of the
    /// sheet root, so `sheetElement` resolves to the drag-indicator capsule
    /// (34.6 x 4.8 pt) — never the sheet. The container is the smallest
    /// `Other` that contains the capsule and is shorter than the screen (the
    /// full-screen `Other`s are app chrome). On iOS 27 it is inset 8 pt on
    /// each side, and a `.medium` sheet renders ~14 pt taller than the
    /// detent (drag-zone / safe-area chrome), which the `.form` assertion's
    /// tolerance absorbs.
    private func sheetContainer(_ app: XCUIApplication) -> XCUIElement {
        let handle = sheetElement(app).frame
        let screen = screenHeight(app)
        let candidates = app.descendants(matching: .other).allElementsBoundByIndex.filter {
            $0.frame.height > 100 && $0.frame.height < screen && $0.frame.contains(handle)
        }
        return candidates.first ?? sheetElement(app)
    }

    /// Sheet height from the container's frame, after the sheet settles: the
    /// measured `.content` detent animates in from the medium fallback, so
    /// the container moves for the first second.
    private func sheetHeight(_ app: XCUIApplication) -> CGFloat {
        var last = sheetContainer(app).frame.minY
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            usleep(400_000)
            let container = sheetContainer(app)
            let now = container.frame.minY
            if abs(now - last) <= 1 { return container.frame.height }
            last = now
        }
        return sheetContainer(app).frame.height
    }

    private func screenHeight(_ app: XCUIApplication) -> CGFloat {
        app.windows.firstMatch.frame.height
    }

    private func dismissSheet(_ app: XCUIApplication) {
        app.buttons["Close"].tap()
        XCTAssertTrue(waitForDisappearance(sheetElement(app)), "sheet dismisses")
    }

    private func waitForDisappearance(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if !element.exists { return true }
            usleep(100_000)
        }
        return !element.exists
    }

    private func selectSizing(_ app: XCUIApplication, _ label: String) {
        let picker = app.descendants(matching: .any)["sheet.sizing.picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "sizing picker")
        picker.firstMatch.tap()
        let option = app.buttons[label]
        XCTAssertTrue(option.waitForExistence(timeout: 10), "sizing option \(label)")
        option.firstMatch.tap()
        XCTAssertTrue(app.buttons["Present sheet"].waitForExistence(timeout: 10), "back on the lab")
    }

    /// Screenshot to a fixed /tmp path (xcodebuild does not propagate the
    /// shell environment into the UI test runner, so an env-var directory
    /// never arrives) and as an attachment in the xcresult.
    private func shot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        add(XCTAttachment(screenshot: shot))
        let dir = "/tmp/sheet-s1-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    /// Default sizing (.content): the sheet is shorter than half height — no void —
    /// and the shared header (title, single close, primary action) works.
    func testContentSizedSheet() {
        let app = launch()
        openSheetsLab(app)
        presentSheet(app)
        let height = sheetHeight(app)
        let screen = screenHeight(app)
        XCTAssertLessThan(height, screen * 0.5, "content-sized sheet is shorter than medium")
        XCTAssertGreaterThan(height, 200, "sheet still fits its content")
        shot("sheet-content-default")
        XCTAssertTrue(app.staticTexts["Sheet Lab"].exists, "shared header title")
        XCTAssertTrue(app.buttons["Close"].exists, "single inline close button")
        XCTAssertTrue(app.buttons["Save"].exists, "primary action slot")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Saved 1 time via the header action."].waitForExistence(timeout: 5), "primary action runs")
        dismissSheet(app)
    }

    /// `.form` does not measure: a short list still opens at medium.
    func testFormSizingOpensAtMedium() {
        let app = launch()
        openSheetsLab(app)
        selectSizing(app, "Form")
        presentSheet(app)
        XCTAssertEqual(sheetHeight(app), screenHeight(app) * 0.5, accuracy: 20, "form opens at medium")
        shot("sheet-form")
        dismissSheet(app)
    }

    /// `.card` measures and caps at medium: short content, headline header.
    func testCardSizingIsContentSized() {
        let app = launch()
        openSheetsLab(app)
        selectSizing(app, "Card")
        presentSheet(app)
        let height = sheetHeight(app)
        XCTAssertLessThan(height, screenHeight(app) * 0.5, "card is shorter than medium")
        XCTAssertGreaterThan(height, 200, "card still fits its content")
        shot("sheet-card")
        dismissSheet(app)
    }

    /// Accessibility Dynamic Type: the sheet still presents, fits its (larger)
    /// content, and never exceeds the screen.
    func testContentSizedSheetAtAccessibilitySize() {
        let app = launch(extraArgs: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityLarge"])
        openSheetsLab(app)
        presentSheet(app)
        let height = sheetHeight(app)
        XCTAssertLessThan(height, screenHeight(app), "accessibility sheet fits on screen")
        XCTAssertGreaterThan(height, 200, "accessibility sheet fits its content")
        shot("sheet-content-accessibility")
        dismissSheet(app)
    }

    /// Reduce Motion on: the sheet still presents and dismisses.
    func testSheetWithReduceMotion() {
        let app = launch()
        openSheetsLab(app)
        presentSheet(app)
        XCTAssertGreaterThan(sheetHeight(app), 200, "sheet fits its content with Reduce Motion on")
        shot("sheet-content-reduce-motion")
        dismissSheet(app)
    }
}
