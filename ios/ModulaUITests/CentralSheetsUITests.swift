import XCTest

/// Central presentations (shared bottom sheet, step 3): the classic sheet
/// path (spatial off) opens the Modules panel at half height, not full.
/// Runs against the local fixture session (no real sign-in, no network).
///
/// NOTE: on main the panel still sets its own [.medium, .large] detents
/// (step 2 removes them in PR #370), so this test guards the behaviour, not
/// the sizing value itself — the discriminating evidence for step 3 is the
/// `testCentralPresentationSizing` unit test. Once #370 merges, this test is
/// what keeps the central sheet at half: without step 3's `.form` the outer
/// sizing would be [.large] and the sheet would open full-height.
@MainActor
final class CentralSheetsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--uitest-local-module-session",
            "--uitest-local-account", "central-\(UUID().uuidString.prefix(8))",
            "--reset-appearance",
            "--modula-disable-hang-watchdog",
            // Spatial off: openModulesDock falls back to the central sheet.
            "--spatial-navigation-disabled",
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

    /// Opens a Discover person's profile. The fixture's own profile never
    /// loads (the local "modules" handle has no server record, so the own
    /// profile renders the not-found state with no Share button), so the
    /// guard drives another person's profile instead. The share sheet is
    /// the same site either way: `ProfileView` -> `ProfileShareSheet` ->
    /// `ModulaShareSheet`, via the more menu's Share Profile item.
    private func openDiscoverPersonProfile() {
        let discoverTab = app.buttons["tab.discover"].firstMatch
        XCTAssertTrue(discoverTab.waitForExistence(timeout: 10), "Discover tab missing")
        discoverTab.tap()
        let card = app.descendants(matching: .any)["discover.person-card.andrei.modula"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), "Discover person card missing")
        // Element tap, not coordinate: the card sits below the fold (people
        // carousel) and a coordinate tap lands off-screen. The identifier is
        // on the avatar/name button itself, not the Follow button, so tapping
        // the element opens the profile.
        card.tap()
        let more = app.buttons["profile.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 15), "Profile did not open (profile.more missing)")
    }

    private func shot(_ name: String) {
        let shot = app.screenshot()
        add(XCTAttachment(screenshot: shot))
        let dir = "/tmp/sheet-s3-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    /// The central Modules sheet opens at half height (`.form`), with the
    /// panel, the explore banner and a close button — not a full-height page.
    func testInstalledModulesCentralOpensAtHalf() throws {
        // Opener: the Home Modules banner (home.modules.banner) calls the
        // same openModulesDock() as the tab-bar swipe-up.
        // (The drag opener did not fire the non-spatial path in this
        // harness; the drag entry itself is covered by ModulesDockUITests
        // with spatial on.)
        // Position the banner fully in the safe middle band before tapping:
        // it is 366 wide centred at x=201 — the left edge of `tab.modules`
        // (x=202) — so a tap near its centre at tab-bar height selects the
        // Modules tab instead (seen twice). Scroll until the whole banner
        // sits between y=150 and y=760, then let the feed settle.
        let banner = app.descendants(matching: .any)["home.modules.banner"].firstMatch
        var swipes = 0
        while swipes < 10 {
            if banner.exists {
                let f = banner.frame
                if f.maxY < 760 && f.minY > 150 { break }
                if f.minY < 150 { app.swipeDown() } else { app.swipeUp() }
            } else {
                app.swipeUp()
            }
            swipes += 1
            sleep(1)
        }
        XCTAssertTrue(banner.isHittable, "Home Modules banner never became tappable")
        sleep(2) // Let the feed's scroll momentum die before tapping.
        XCTAssertTrue(banner.isHittable, "Home Modules banner moved away")
        // Tap the banner's upper area, not its centre: a centre tap at
        // tab-bar height selects a tab instead (seen: Discover opened and
        // no sheet appeared).
        // The shelf's Dock door (the card itself opens modules now).
        app.buttons["home.modules.dock"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 10), "Central Modules sheet did not open")
        sleep(2) // Let the sheet settle on its detent.
        let screen = app.windows.firstMatch.frame
        let sheet = app.descendants(matching: .other).matching(identifier: "modula.sheet").allElementsBoundByIndex.first {
            $0.frame.height > 100 && $0.frame.height < screen.height
        }
        XCTAssertNotNil(sheet, "Sheet container not found")
        let height = sheet?.frame.height ?? 0
        // Half, not full: before step 3 the outer sizing was [.large].
        XCTAssertLessThan(height, screen.height * 0.65, "Central Modules sheet opened full-height (\(height) pt of \(screen.height) pt)")
        XCTAssertGreaterThan(height, screen.height * 0.35, "Central Modules sheet collapsed (\(height) pt)")
        XCTAssertTrue(app.buttons["accessory.modules.explore"].exists, "Explore banner missing in central sheet")
        XCTAssertTrue(app.buttons["Close"].exists, "Close button missing in central sheet")
        shot("central-installed-modules-half")
    }

    /// F1 guard (shared-sheet step 3): the profile share sheet is a
    /// non-central `ModulaShareSheet` host — it must open at half via
    /// `ModulaSheet(sizing: .form)`, not full-height. Without the wrap the
    /// sheet has no detents of its own and defaults to [.large].
    /// Drives another person's profile (see openDiscoverPersonProfile):
    /// the fixture's own profile never loads.
    func testProfileShareOpensAtHalf() throws {
        // Opener: the profile more menu's Share Profile item.
        openDiscoverPersonProfile()
        let more = app.buttons["profile.more"].firstMatch
        more.tap()
        // The top-row menu button shows the short title ("Share"), not the
        // full "Share Profile" — see ProfileMoreMenuLayout.shortTitle.
        let shareItem = app.descendants(matching: .any)["Share"].firstMatch
        XCTAssertTrue(shareItem.waitForExistence(timeout: 5), "Share menu item missing")
        shareItem.tap()
        XCTAssertTrue(app.buttons["share.close"].waitForExistence(timeout: 10), "Profile share sheet did not open")
        sleep(2) // Let the sheet settle on its detent.
        let screen = app.windows.firstMatch.frame
        let sheet = app.descendants(matching: .other).matching(identifier: "modula.sheet").allElementsBoundByIndex.first {
            $0.frame.height > 100 && $0.frame.height < screen.height
        }
        XCTAssertNotNil(sheet, "Share sheet container not found")
        let height = sheet?.frame.height ?? 0
        // Half, not full: an unwrapped share sheet defaults to [.large].
        XCTAssertLessThan(height, screen.height * 0.65, "Profile share sheet opened full-height (\(height) pt of \(screen.height) pt)")
        XCTAssertGreaterThan(height, screen.height * 0.35, "Profile share sheet collapsed (\(height) pt)")
        shot("profile-share-half")
    }
}
