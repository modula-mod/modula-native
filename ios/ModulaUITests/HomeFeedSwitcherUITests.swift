import XCTest

/// Home feed switcher: the segmented control pinned under the Home header,
/// rendered through the --debug-route harness (signed-out real data).
/// The harness renders Home outside the tab roots, so `replaceContext` is a
/// no-op there: taps and the accessory swipe cannot change the visible route.
/// This file pins render + reflect; taps and swipe are covered through the
/// real shell in `HomeFeedSwitcherShellUITests` (NativeLaunchTests.swift).
final class HomeFeedSwitcherUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(route: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-skip-first-run", "--modula-disable-hang-watchdog", "--debug-route", route]
        app.launch()
        return app
    }

    private func shot(_ name: String, app: XCUIApplication) {
        let shot = app.screenshot()
        add(XCTAttachment(screenshot: shot))
        let dir = "/tmp/home-feed-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    func testSwitcherReflectsCurrentMode() throws {
        let app = launch(route: "/home/for-you")
        let home = app.descendants(matching: .any)["native.home"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 25), "Home loads")
        XCTAssertEqual(home.value as? String, "/home/for-you", "Home opens on For You")
        XCTAssertTrue(app.descendants(matching: .any)["home.feed.switcher"].waitForExistence(timeout: 10),
                      "Feed switcher is pinned on Home")
        let forYou = app.buttons["home.feed.for-you"].firstMatch
        XCTAssertTrue(forYou.waitForExistence(timeout: 10), "For You segment exists")
        XCTAssertTrue(forYou.isSelected, "Control reflects the current mode")
        // Video joins the segments once the feed list loads: the launch
        // set is the three modes + Video, pinned by default.
        let video = app.buttons["home.feed.video"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 15), "Video segment joins after the feed list loads")
        shot("home-feed-switcher-for-you", app: app)
    }
}
