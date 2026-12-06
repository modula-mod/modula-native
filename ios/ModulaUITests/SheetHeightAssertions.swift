import XCTest

/// Shared-sheet step 7: one place for sheet-height measurement in UI tests.
///
/// The sheet root itself is not an element in the accessibility tree, and
/// the `modula.sheet` identifier propagates to every child of the sheet
/// root, so `modula.sheet` resolves to the drag-indicator capsule
/// (34.6 x 4.8 pt) — never the sheet. The sheet container is the smallest
/// `Other` that contains the capsule and is shorter than the screen (the
/// full-screen `Other`s are app chrome). On iOS 27 it is inset 8 pt on each
/// side, and a `.medium` sheet renders ~14 pt taller than the detent
/// (drag-zone / safe-area chrome), which the tolerances absorb.
///
/// The measured `.content` detent animates in from the medium fallback, so
/// the container moves for the first second — every measurement here waits
/// for the top to settle before reading the height.
enum SheetHeightAssertions {
    /// The element carrying the `modula.sheet` identifier (the handle capsule).
    static func sheetElement(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["modula.sheet"].firstMatch
    }

    /// The sheet's container: the smallest `Other` containing the handle and
    /// shorter than the screen.
    static func sheetContainer(_ app: XCUIApplication) -> XCUIElement {
        let handle = sheetElement(app).frame
        let screen = screenHeight(app)
        let candidates = app.descendants(matching: .other).allElementsBoundByIndex.filter {
            $0.frame.height > 100 && $0.frame.height < screen && $0.frame.contains(handle)
        }
        return candidates.first ?? sheetElement(app)
    }

    /// Sheet height after the sheet settles (the `.content` detent animates
    /// in from the medium fallback).
    static func settledSheetHeight(_ app: XCUIApplication) -> CGFloat {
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

    static func screenHeight(_ app: XCUIApplication) -> CGFloat {
        app.windows.firstMatch.frame.height
    }

    /// The step-7 rule: a sheet's visible height must not exceed its content
    /// height + chrome + a tolerance. `contentHeight` is the height the
    /// sheet's content takes on its own (from a known fixture — the catalog
    /// content is fixed, so its height is a constant the test passes in);
    /// `chrome` is the sheet chrome (handle + header + safe area, 54 pt on
    /// iPhone 18 Pro); `tolerance` absorbs detent rounding and the drag-zone.
    /// A sheet that violates this has a void (too tall for its content) or is
    /// clipping (too short — caught by the floor in the content-sized check).
    static func assertSheetHeightWithinContent(
        _ app: XCUIApplication,
        contentHeight: CGFloat,
        chrome: CGFloat = 54,
        tolerance: CGFloat = 24,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let height = settledSheetHeight(app)
        XCTAssertLessThanOrEqual(
            height, contentHeight + chrome + tolerance,
            "sheet height (\(height)) exceeds content (\(contentHeight)) + chrome (\(chrome)) + tolerance (\(tolerance)) — void above the content",
            file: file, line: line)
    }

    /// A content-sized sheet is shorter than the medium detent (no void) and
    /// still tall enough to fit its content (no clipping).
    static func assertSheetIsContentSized(
        _ app: XCUIApplication,
        minHeight: CGFloat = 200,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let height = settledSheetHeight(app)
        let screen = screenHeight(app)
        XCTAssertLessThan(height, screen * 0.5, "content-sized sheet is shorter than medium (no void)", file: file, line: line)
        XCTAssertGreaterThan(height, minHeight, "sheet still fits its content (no clipping)", file: file, line: line)
    }

    /// A detent-sized sheet opens at the given fraction of the screen height.
    static func assertSheetOpensAtDetent(
        _ app: XCUIApplication,
        fraction: CGFloat,
        accuracy: CGFloat = 20,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            settledSheetHeight(app), screenHeight(app) * fraction,
            accuracy: accuracy, "sheet opens at \(fraction) of screen height",
            file: file, line: line)
    }
}
