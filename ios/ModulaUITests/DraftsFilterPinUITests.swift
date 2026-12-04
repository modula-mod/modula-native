import XCTest

/// Motion step 4: the Drafts filter bar must not shift when the selection changes.
/// The bar is pinned to scrolling mode (`forceScroll: true`); before the fix the
/// shared control's `ViewThatFits` flipped between the fixed and scrolling rows
/// whenever badge counts changed the segments' widths, and the whole bar moved.
final class DraftsFilterPinUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--modula-disable-hang-watchdog",
            // Drafts is not in the default tab bar, so navigate directly.
            "--debug-route", "/drafts",
        ]
        app.launch()
        return app
    }

    private func shot(_ name: String, app: XCUIApplication) {
        let shot = app.screenshot()
        add(XCTAttachment(screenshot: shot))
        let dir = "/tmp/motion-step4-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    private func openDrafts(_ app: XCUIApplication) -> XCUIElement {
        // Launched straight onto /drafts via --debug-route (see launch()).
        let bar = app.descendants(matching: .any)["drafts.filters"]
        XCTAssertTrue(bar.waitForExistence(timeout: 15), "Drafts filter bar loads")
        return bar
    }

    func testFilterBarFrameDoesNotMoveWhenSwitchingFilters() {
        let app = launch()
        let bar = openDrafts(app)
        // Let the 0.3 s list/filter animations settle before measuring.
        sleep(1)
        let before = bar.frame

        // Walk every filter. The Reels segment starts off-screen right in the
        // scrolling row, so swipe the bar left before tapping it.
        for id in ["posts", "stories", "inMail", "reels", "all"] {
            let segment = app.descendants(matching: .any)["drafts.filter.\(id)"]
            XCTAssertTrue(segment.waitForExistence(timeout: 10), "Filter segment missing: \(id)")
            var attempts = 0
            while !segment.isHittable, attempts < 3 {
                bar.swipeLeft()
                sleep(1)
                attempts += 1
            }
            XCTAssertTrue(segment.isHittable, "Filter segment not reachable: \(id)")
            segment.tap()
            sleep(1)
            let after = bar.frame
            XCTAssertEqual(after.minY, before.minY, accuracy: 0.5,
                           "Filter bar moved vertically after selecting \(id)")
            XCTAssertEqual(after.height, before.height, accuracy: 0.5,
                           "Filter bar height changed after selecting \(id)")
        }
        shot("drafts-filter-bar-pinned", app: app)
    }

    func testAllFiveFilterSegmentsExist() {
        let app = launch()
        _ = openDrafts(app)
        for id in ["all", "posts", "stories", "inMail", "reels"] {
            XCTAssertTrue(app.descendants(matching: .any)["drafts.filter.\(id)"].waitForExistence(timeout: 10),
                          "Filter segment missing: \(id)")
        }
    }
}
