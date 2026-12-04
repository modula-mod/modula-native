import XCTest

/// Comments media panel floats like chat's: same side margins, same gap above the
/// composer. Proved geometrically (the first tab button sits ~33pt from the screen's
/// left edge: 18pt panel inset + 12pt tab-row padding + 3pt track padding — the
/// docked panel would put it at ~15pt) and by screenshot.
/// Navigates the live For You feed through the --debug-route harness (signed-out
/// real data, production), like FeedsUITests: feed item -> post detail, whose
/// embedded comments view carries the composer at the bottom.
@MainActor
final class CommentsMediaPanelUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--modula-disable-hang-watchdog",
            "--debug-route", "/feeds/for-you",
        ]
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    func testCommentsPanelFloatsLikeChat() throws {
        let items = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "feeds.item."))
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 25), "For You timeline shows items")
        items.firstMatch.tap()
        // The post detail embeds the comments view; scroll until the composer face
        // button is hittable.
        let face = app.buttons["Emoji and GIFs"]
        var tries = 0
        while !face.isHittable && tries < 8 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(face.waitForExistence(timeout: 10), "Comments composer face button missing")
        face.tap()
        XCTAssertTrue(app.buttons["Stickers"].waitForExistence(timeout: 10), "Comments panel did not open")
        // Floating, not docked: the first tab sits well clear of the screen edge.
        let emojiTab = app.buttons["Emoji"]
        XCTAssertGreaterThan(emojiTab.frame.minX, 25, "Comments panel is full-width, not floating")
        XCTAssertLessThan(emojiTab.frame.minX, 45, "Comments panel inset is far off chat's 18pt")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "comments-panel-floating"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
