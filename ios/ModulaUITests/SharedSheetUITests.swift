import XCTest

/// Shared-sheet step 1: the catalog Sheets lab presents the v2 component and
/// sizes to its content. Screenshots land in $SHARED_SHEET_SHOTS when set.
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

    private func sheetHeight(_ app: XCUIApplication) -> CGFloat {
        sheetElement(app).frame.height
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

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHARED_SHEET_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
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
        XCTAssertEqual(sheetHeight(app), screenHeight(app) * 0.5, accuracy: 12, "form opens at medium")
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
