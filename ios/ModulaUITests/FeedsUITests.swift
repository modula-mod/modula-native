import XCTest

// Feeds UI: the list and one timeline render from the live public API
// through the --debug-route harness (signed-out real data, production).
// Pin and like are covered by the FeedsStore unit tests; the UI test does
// not tap them, because signed-out taps open the auth flow.
final class FeedsUITests: XCTestCase {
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
        let dir = "/tmp/feeds-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    func testFeedsListShowsBuiltIns() throws {
        let app = launch(route: "/feeds")
        let list = app.descendants(matching: .any)["feeds.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 25), "Feeds screen loads")
        for id in ["discover", "following", "for-you", "video", "modules"] {
            let row = app.descendants(matching: .any)["feeds.row.\(id)"]
            XCTAssertTrue(row.waitForExistence(timeout: 25), "My Feeds row missing: \(id)")
        }
        let pin = app.descendants(matching: .any)["feeds.row.for-you.pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 10), "Pin button is a separate control")
        XCTAssertTrue(pin.firstMatch.isHittable, "Pin button is hittable")
        shot("feeds-list", app: app)
    }

    func testFeedDetailOpensFromListAndShowsItems() throws {
        let app = launch(route: "/feeds")
        let row = app.descendants(matching: .any)["feeds.row.for-you"]
        XCTAssertTrue(row.waitForExistence(timeout: 25), "For You row missing")
        // Row tap selects the feed in Home (Home IS the feed); the info
        // button opens the feed detail.
        row.firstMatch.tap()
        let home = app.descendants(matching: .any)["native.home"]
        XCTAssertTrue(home.waitForExistence(timeout: 10), "Row tap selects the feed in Home")
        // Back to the list, then detail via the info button.
        app.terminate()
        app.launch()
        let detailButton = app.descendants(matching: .any)["feeds.row.for-you.detail"]
        XCTAssertTrue(detailButton.waitForExistence(timeout: 25), "Detail button missing")
        detailButton.firstMatch.tap()
        let detail = app.descendants(matching: .any)["feeds.detail.for-you"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10), "For You detail opens")
        XCTAssertTrue(app.descendants(matching: .any)["feeds.detail.for-you.pin"].waitForExistence(timeout: 10), "Pin control present")
        XCTAssertTrue(app.descendants(matching: .any)["feeds.detail.for-you.like"].waitForExistence(timeout: 10), "Like control present")
        let items = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "feeds.item."))
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 25), "For You timeline shows items")
        shot("feeds-detail-for-you", app: app)
    }

    func testFeedDetailDeepLinkLoads() throws {
        let app = launch(route: "/feeds/for-you")
        let detail = app.descendants(matching: .any)["feeds.detail.for-you"]
        XCTAssertTrue(detail.waitForExistence(timeout: 25), "For You detail loads from a deep link")
        let items = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "feeds.item."))
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 25), "For You timeline shows items from a deep link")
    }
}
