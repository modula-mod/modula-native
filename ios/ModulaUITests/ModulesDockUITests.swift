import XCTest

/// Modules Dock acceptance (shared bottom sheet, step 2): the half dock is as
/// tall as its content — no 46%-of-screen void with a few modules — and the
/// expanded dock is the full launcher with sort and the explore banner.
/// Runs against the local fixture session (no real sign-in, no network).
/// NOTE: the fixture installs zero modules, so the half dock is measured from
/// header + empty state + explore banner; the shrinkage proof for a few
/// modules lives in SpatialNavigationTests (dockHeight contentHeight cases)
/// plus the no-void assertion below (last content ends at the dock bottom).
@MainActor
final class ModulesDockUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--uitest-local-module-session",
            "--uitest-local-account", "dock-\(UUID().uuidString.prefix(8))",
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

    /// The dock container: `.isModal` makes XCUI expose it as an Alert, not an
    /// Other — `otherElements["spatial.dock"]` never resolves.
    private var dock: XCUIElement {
        app.descendants(matching: .any)["spatial.dock"].firstMatch
    }

    func testHalfDockIsContentSized() throws {
        // Open the dock: drag up from the tab bar itself (AccessoryModulesLift
        // lives on ModulaTabBar). Dragging from a raw screen coordinate can
        // start on the home-indicator strip instead of the bar.
        let homeTab = app.buttons["tab.home"]
        XCTAssertTrue(homeTab.waitForExistence(timeout: 5), "Home tab missing")
        let start = homeTab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        start.press(forDuration: 0.1, thenDragTo: end)
        if !dock.waitForExistence(timeout: 5) {
            // Retry once: a slow first drag can settle back to collapsed.
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        XCTAssertTrue(dock.waitForExistence(timeout: 10), "Modules dock did not open")
        // Let the measured-height settle land (first open uses the 46 % fallback).
        sleep(2)
        let screenHeight = app.windows.firstMatch.frame.height
        let dockHeight = dock.frame.height
        // The half dock never exceeds its 46 % cap, and never collapses to a sliver.
        XCTAssertLessThanOrEqual(
            dockHeight, screenHeight * 0.46 + 1,
            "Half dock exceeds the 46 % cap (\(dockHeight) pt of \(screenHeight) pt)"
        )
        XCTAssertGreaterThan(dockHeight, 300, "Half dock collapsed to a sliver (\(dockHeight) pt)")
        // The add path is visible at half: the explore banner, not a bare + circle.
        let banner = app.buttons["accessory.modules.explore"]
        XCTAssertTrue(banner.exists, "Explore banner missing at half detent")
        XCTAssertFalse(app.buttons["accessory.modules.hub"].exists, "Bare + circle still present")
        XCTAssertTrue(app.buttons["spatial.dock.close"].exists, "Close button missing in half dock")
        // No void: the last content (the banner) reaches the dock bottom — the
        // gap is small when the banner ends just above it, negative when the
        // content is taller than the 46 % cap and the banner scrolls (the
        // 0-module fixture: content ~446 pt vs a 402 pt cap). A void would
        // make the gap large and positive.
        XCTAssertLessThan(
            dock.frame.maxY - banner.frame.maxY, 80,
            "Void below the last content: banner ends \(dock.frame.maxY - banner.frame.maxY) pt above the dock bottom"
        )
        add(XCTAttachment(screenshot: app.screenshot()))

        // Expand via the handle: sort is restored, banner stays.
        app.buttons["spatial.dock.handle"].tap()
        XCTAssertTrue(
            app.buttons["accessory.modules.sort"].waitForExistence(timeout: 5),
            "Sort missing in expanded dock"
        )
        XCTAssertTrue(app.buttons["accessory.modules.explore"].exists, "Explore banner missing in expanded dock")
        XCTAssertGreaterThan(dock.frame.height, dockHeight, "Expanded dock is not taller than half")
        add(XCTAttachment(screenshot: app.screenshot()))
    }

    /// Quick Access (U1): the half peek already shows the Moliboo row and the
    /// New chat pill; the More grid lives at the expanded detent only; the
    /// Games tile is always live; tapping a More tile closes the dock and
    /// navigates. The fixture has no conversations, so the Recent chats
    /// section is omitted entirely — no empty shell.
    func testQuickAccessPanel() throws {
        openDock()
        XCTAssertTrue(
            app.buttons["quickaccess.moliboo"].waitForExistence(timeout: 5),
            "Moliboo row missing at half detent"
        )
        XCTAssertTrue(app.buttons["quickaccess.new"].exists, "New chat missing at half detent")
        XCTAssertFalse(
            app.buttons["quickaccess.more.games"].exists,
            "More grid visible at half detent — it is expanded-only"
        )
        XCTAssertTrue(app.buttons["accessory.modules.explore"].exists, "Explore banner missing at half detent")

        // Expand via the handle: the More grid appears, Games tile live.
        app.buttons["spatial.dock.handle"].tap()
        XCTAssertTrue(
            app.buttons["quickaccess.more.games"].waitForExistence(timeout: 5),
            "Games tile missing in expanded dock"
        )
        XCTAssertTrue(app.buttons["quickaccess.more.modules"].exists, "Modules tile missing in expanded dock")
        XCTAssertTrue(app.buttons["quickaccess.more.settings"].exists, "Settings tile missing in expanded dock")
        XCTAssertFalse(
            app.staticTexts["quickaccess.recent.title"].exists,
            "Recent chats section shown with no conversations"
        )
        add(XCTAttachment(screenshot: app.screenshot()))

        // Tapping a More tile closes the dock and navigates (GUBIC hub).
        app.buttons["quickaccess.more.games"].tap()
        XCTAssertTrue(dock.waitForNonExistence(timeout: 5), "Dock still open after tapping a More tile")
        add(XCTAttachment(screenshot: app.screenshot()))
    }

    /// Drag up from the tab bar itself (AccessoryModulesLift lives on
    /// ModulaTabBar). Dragging from a raw screen coordinate can start on the
    /// home-indicator strip instead of the bar.
    private func openDock() {
        let homeTab = app.buttons["tab.home"]
        XCTAssertTrue(homeTab.waitForExistence(timeout: 5), "Home tab missing")
        let start = homeTab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        start.press(forDuration: 0.1, thenDragTo: end)
        if !dock.waitForExistence(timeout: 5) {
            // Retry once: a slow first drag can settle back to collapsed.
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        XCTAssertTrue(dock.waitForExistence(timeout: 10), "Modules dock did not open")
    }
}
