import XCTest

/// Modules Dock acceptance: the dock is a FULL-BODY panel (Andrei,
/// 2026-12-06) — it covers the whole screen and shows the full launcher at
/// once: no half / expanded detents, no handle, no content-sized peek.
/// Runs against the local fixture session (no real sign-in, no network).
/// NOTE: the fixture installs zero modules, so the grid is the empty state;
/// the geometry proof lives in SpatialNavigationTests
/// (testDockPanelGeometryIsFullBody).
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

    func testDockIsFullBody() throws {
        openDock()
        // Let the slide-up settle before reading the frame.
        sleep(1)
        let screen = app.windows.firstMatch.frame
        // Full body: the panel covers the whole screen — full height, full
        // width (a 2 pt tolerance covers the frame read). No detents remain.
        XCTAssertEqual(
            dock.frame.height, screen.height, accuracy: 2,
            "Dock is not full height (\(dock.frame.height) pt of \(screen.height) pt)"
        )
        XCTAssertEqual(
            dock.frame.width, screen.width, accuracy: 2,
            "Dock is not full width (\(dock.frame.width) pt of \(screen.width) pt)"
        )
        // A full-body panel has no detent handle and no scrim to tap.
        XCTAssertFalse(app.buttons["spatial.dock.handle"].exists, "Detent handle still present")
        XCTAssertFalse(
            app.descendants(matching: .any)["spatial.dock.scrim"].exists,
            "Scrim still present behind a full-body panel"
        )
        // The full launcher is simply there — sort and close, no expand step.
        XCTAssertTrue(
            app.buttons["accessory.modules.sort"].waitForExistence(timeout: 5),
            "Sort missing in the full-body dock"
        )
        XCTAssertTrue(app.buttons["spatial.dock.close"].exists, "Close button missing in the dock")
        XCTAssertFalse(app.buttons["accessory.modules.hub"].exists, "Bare + circle still present")
        add(XCTAttachment(screenshot: app.screenshot()))

        // Close returns the panel to the bottom bar it came from.
        app.buttons["spatial.dock.close"].tap()
        XCTAssertTrue(dock.waitForNonExistence(timeout: 5), "Dock still open after tapping Close")
        add(XCTAttachment(screenshot: app.screenshot()))
    }

    /// Icon launcher (2026-12-11): the one full-body surface shows search
    /// on top, the Modula icon grid (Moliboo, New chat, Games always live,
    /// Product Hub), and no identity or Settings footer — there is no
    /// peek, no expand step and no card. The fixture installs zero modules
    /// and has no conversations, so Pinned, Recently used, All and Recent
    /// chats are omitted entirely — no empty shells, no fake Recommended.
    /// A grid with modules needs a fixture that can install; until one
    /// exists that proof is Andrei's phone check, not a faked catalogue.
    func testQuickAccessPanel() throws {
        openDock()
        XCTAssertTrue(
            app.buttons["quickaccess.moliboo"].waitForExistence(timeout: 5),
            "Moliboo tile missing in the dock"
        )
        XCTAssertTrue(app.buttons["quickaccess.new"].exists, "New chat missing in the dock")
        XCTAssertTrue(
            app.buttons["quickaccess.more.games"].waitForExistence(timeout: 5),
            "Games tile missing in the dock"
        )
        XCTAssertTrue(app.buttons["quickaccess.more.modules"].exists, "Product Hub tile missing in the dock")
        // Andrei, 2026-12-14: no account name or Settings in Modules,
        // in any host -- both already have their homes.
        XCTAssertFalse(app.buttons["quickaccess.more.settings"].exists, "Settings tile still in the grid")
        XCTAssertFalse(app.buttons["accessory.modules.settings"].exists, "Settings gear still in Modules")
        XCTAssertFalse(app.buttons["accessory.modules.identity"].exists, "Identity footer still in Modules")
        XCTAssertFalse(app.descendants(matching: .any)["accessory.modules.footer"].firstMatch.exists,
                       "Modules footer still present")
        XCTAssertTrue(
            app.descendants(matching: .any)["accessory.modules.search"].firstMatch.exists,
            "Search capsule missing in the dock"
        )
        XCTAssertFalse(app.staticTexts["accessory.modules.pinned.title"].exists,
                       "Pinned shell shown with no pins")
        XCTAssertFalse(app.staticTexts["accessory.modules.all.title"].exists,
                       "All shown for an empty library")
        XCTAssertFalse(
            app.staticTexts["quickaccess.recent.title"].exists,
            "Recent chats section shown with no conversations"
        )
        add(XCTAttachment(screenshot: app.screenshot()))

        // Tapping a Modula tile closes the dock and navigates (GUBIC hub).
        app.buttons["quickaccess.more.games"].tap()
        XCTAssertTrue(dock.waitForNonExistence(timeout: 5), "Dock still open after tapping a Modula tile")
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
