import XCTest

/// Shared-sheet step 1: the catalog Sheets lab presents the v2 component and
/// sizes to its content. Screenshots land in /tmp/sheet-s1-shots and as xcresult attachments.
/// Reduce Motion is seeded from the shell before the run
/// (`simctl spawn <udid> defaults write com.apple.Accessibility ReduceMotion -bool true`);
/// the test then verifies the sheet still presents and dismisses.
///
/// Step 7: height measurement lives in `SheetHeightAssertions` (shared with
/// the Browser and In-Mail sheet tests); this file keeps only the lab flow.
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

    private func presentSheet(_ app: XCUIApplication) {
        app.buttons["Present sheet"].tap()
        XCTAssertTrue(SheetHeightAssertions.sheetElement(app).waitForExistence(timeout: 10), "sheet presents")
    }

    private func dismissSheet(_ app: XCUIApplication) {
        app.buttons["Close"].tap()
        XCTAssertTrue(waitForDisappearance(SheetHeightAssertions.sheetElement(app)), "sheet dismisses")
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
        SheetHeightAssertions.assertSheetIsContentSized(app)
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
        SheetHeightAssertions.assertSheetOpensAtDetent(app, fraction: 0.5)
        shot("sheet-form")
        dismissSheet(app)
    }

    /// `.card` measures and caps at medium: short content, headline header.
    func testCardSizingIsContentSized() {
        let app = launch()
        openSheetsLab(app)
        selectSizing(app, "Card")
        presentSheet(app)
        SheetHeightAssertions.assertSheetIsContentSized(app)
        shot("sheet-card")
        dismissSheet(app)
    }

    /// `.full` opens at large: editors, galleries and media take the screen.
    /// A `.large` sheet renders ~62 pt shorter than the screen on iPhone 18
    /// Pro (status bar + drag zone + safe-area chrome above the sheet), so
    /// the assertion is a bound, not an exact detent.
    func testFullSizingOpensAtLarge() {
        let app = launch()
        openSheetsLab(app)
        selectSizing(app, "Full")
        presentSheet(app)
        let height = SheetHeightAssertions.settledSheetHeight(app)
        let screen = SheetHeightAssertions.screenHeight(app)
        XCTAssertGreaterThan(height, screen * 0.9, "full sheet takes (nearly) the whole screen")
        XCTAssertLessThan(height, screen, "full sheet fits on screen")
        shot("sheet-full")
        dismissSheet(app)
    }

    /// `.content` capped at medium never exceeds half height, even when the
    /// content would be taller — the cap, not the content, governs.
    func testContentCappedAtMedium() {
        let app = launch()
        openSheetsLab(app)
        selectSizing(app, "Content · capped at medium")
        presentSheet(app)
        let height = SheetHeightAssertions.settledSheetHeight(app)
        XCTAssertLessThanOrEqual(height, SheetHeightAssertions.screenHeight(app) * 0.5 + 20, "capped content sheet never exceeds medium")
        XCTAssertGreaterThan(height, 200, "capped sheet still fits its content")
        shot("sheet-content-capped-medium")
        dismissSheet(app)
    }

    /// Accessibility Dynamic Type: the sheet still presents, fits its (larger)
    /// content, and never exceeds the screen.
    func testContentSizedSheetAtAccessibilitySize() {
        let app = launch(extraArgs: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityLarge"])
        openSheetsLab(app)
        presentSheet(app)
        let height = SheetHeightAssertions.settledSheetHeight(app)
        XCTAssertLessThan(height, SheetHeightAssertions.screenHeight(app), "accessibility sheet fits on screen")
        XCTAssertGreaterThan(height, 200, "accessibility sheet fits its content")
        shot("sheet-content-accessibility")
        dismissSheet(app)
    }

    /// Reduce Motion on: the sheet still presents and dismisses.
    func testSheetWithReduceMotion() {
        let app = launch()
        openSheetsLab(app)
        presentSheet(app)
        XCTAssertGreaterThan(SheetHeightAssertions.settledSheetHeight(app), 200, "sheet fits its content with Reduce Motion on")
        shot("sheet-content-reduce-motion")
        dismissSheet(app)
    }

    /// Dark mode: the sheet still presents, fits its content, and the glass
    /// chrome stays legible (screenshot is the evidence — the assertion is
    /// the same content-sized bound as in light mode).
    func testContentSizedSheetInDarkMode() {
        XCUIDevice.shared.appearance = .dark
        addTeardownBlock { XCUIDevice.shared.appearance = .light }
        let app = launch()
        openSheetsLab(app)
        presentSheet(app)
        SheetHeightAssertions.assertSheetIsContentSized(app)
        shot("sheet-content-dark")
        dismissSheet(app)
    }
}
