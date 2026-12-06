import XCTest

/// Search overlay acceptance: Search is a top-anchored layer over the screen it
/// was opened from — back from it returns to exactly that screen, never to
/// Discover. Runs against the local fixture session (no real sign-in, no network);
/// the Moliboo result is matched on-device, so the result-tap test needs no server.
@MainActor
final class SearchOverlayUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--uitest-local-module-session",
            "--uitest-local-account", "search-\(UUID().uuidString.prefix(8))",
            "--reset-appearance",
            "--modula-disable-hang-watchdog",
            // The test reads the shell through tab.home, which only exists on the
            // experimental bottom chrome. Force it on (NSArgumentDomain) so the test
            // does not depend on whatever Labs flag the simulator happens to hold.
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

    /// `.isModal` makes XCUI expose the panel as an Alert, not an Other — the
    /// same note as the dock test (`otherElements["spatial.search"]` never resolves).
    private var panel: XCUIElement {
        app.descendants(matching: .any)["spatial.search"].firstMatch
    }

    private var homeTab: XCUIElement { app.buttons["tab.home"] }
    private var discoverTab: XCUIElement { app.buttons["tab.discover"] }

    private func openSearchFromHome() {
        let searchButton = app.buttons["accessory.search"]
        XCTAssertTrue(searchButton.waitForExistence(timeout: 10), "Search icon missing on Home")
        searchButton.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5), "Search overlay did not open")
    }

    private func assertBackAtHome(_ message: String) {
        // The panel stays mounted ~460 ms while the dismiss morph plays, so
        // wait for it to leave instead of asserting it is gone already.
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5), "Search overlay still present: \(message)")
        XCTAssertTrue(homeTab.isSelected, "Home tab is not selected: \(message)")
        XCTAssertFalse(discoverTab.isSelected, "Discover tab is selected: \(message)")
    }

    /// The bug, on screen: Home → Search → back landed on Discover. Now the
    /// back chevron dismisses the overlay and Home is underneath.
    func testBackFromSearchReturnsHomeNotDiscover() throws {
        openSearchFromHome()
        let field = app.textFields["spatial.search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Search field missing in the overlay")
        app.buttons["spatial.search.back"].tap()
        assertBackAtHome("after Back from Search opened on Home")
    }

    /// Opening from Discover dismisses back to Discover — the origin, not a redirect.
    func testOpenFromDiscoverReturnsToDiscover() throws {
        discoverTab.tap()
        XCTAssertTrue(discoverTab.waitForExistence(timeout: 5))
        let entry = app.buttons["discover.search-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "Discover search entry missing")
        entry.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5), "Search overlay did not open from Discover")
        app.buttons["spatial.search.back"].tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5), "Search overlay still present after Back from Discover")
        XCTAssertTrue(discoverTab.isSelected, "Discover tab is not selected after closing Search")
        XCTAssertFalse(homeTab.isSelected, "Home tab is selected after closing Search from Discover")
    }

    /// Full body, not a sheet: the panel has no handle, no scrim and no detents.
    /// Back still dismisses it to the origin.
    func testSearchPanelIsFullBody() throws {
        openSearchFromHome()
        let field = app.textFields["spatial.search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Search field missing in the overlay")
        XCTAssertFalse(app.descendants(matching: .any)["spatial.search.handle"].exists,
                       "A full-body panel has no detent handle")
        XCTAssertFalse(app.descendants(matching: .any)["spatial.search.scrim"].exists,
                       "A full-body panel has no scrim to tap")
        app.buttons["spatial.search.back"].tap()
        assertBackAtHome("after Back from the full-body Search panel")
    }

    /// A result tap closes the panel first, then pushes the destination on the
    /// origin stack — Back from it returns to Home, never to Search. The Moliboo
    /// match is on-device (no server), so the fixture session can drive it.
    func testMolibooResultPushesThenBackReturnsToOrigin() throws {
        openSearchFromHome()
        let field = app.textFields["spatial.search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Search field missing in the overlay")
        field.tap()
        field.typeText("Pip")
        let pipRow = app.buttons["search.moliboo.pip"]
        XCTAssertTrue(pipRow.waitForExistence(timeout: 10), "Moliboo result for Pip missing")
        pipRow.tap()
        // The panel is gone and the destination (Moliboo settings) is up.
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5), "Search overlay still present after tapping a result")
        XCTAssertTrue(homeTab.isSelected, "Home tab is not selected after opening the result")
        XCTAssertTrue(
            app.navigationBars["Moliboo"].waitForExistence(timeout: 10)
                || app.staticTexts["Moliboo"].firstMatch.waitForExistence(timeout: 10),
            "Moliboo settings did not open"
        )
        // Back (system edge swipe) returns to Home — never to Search.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(homeTab.waitForExistence(timeout: 5), "Did not return to Home")
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5), "Search overlay reappeared after Back from the result")
        XCTAssertTrue(homeTab.isSelected, "Home tab is not selected after Back from the result")
    }
}

private extension XCUIElement {
    /// `waitForExistence` inverted: true once the element is gone.
    func waitForNonExistence(timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
}
