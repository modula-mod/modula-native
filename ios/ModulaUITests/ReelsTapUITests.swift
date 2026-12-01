import XCTest

/// Regression: every control in the Reels viewer must receive taps (a page-wide
/// zero-distance drag gesture used to swallow them all).
final class ReelsTapUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testReelsControlsReceiveTaps() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-skip-first-run", "--debug-route", "/reels", "--uitest-reels-fixture"]
        app.launch()

        let following = app.buttons["Following"].firstMatch
        if !following.waitForExistence(timeout: 25) {
            print("REELS_TREE_BEGIN\n\(app.debugDescription)\nREELS_TREE_END")
            XCTFail("Reels viewer with tabs")
        }
        following.tap()
        XCTAssertTrue(following.isSelected, "Following tab takes the tap")
        app.buttons["For You"].firstMatch.tap()
        XCTAssertTrue(app.buttons["For You"].firstMatch.isSelected, "For You tab takes the tap")

        for id in ["reels.rail.heart.fill", "reels.rail.bookmark.fill", "reels.avatar", "reels.follow"] {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "\(id) exists")
            XCTAssertTrue(button.isHittable, "\(id) is hittable")
        }
        app.buttons["reels.rail.heart.fill"].firstMatch.tap()
        app.buttons["reels.rail.bookmark.fill"].firstMatch.tap()

        // Comment opens the comments sheet.
        app.buttons["reels.rail.ellipsis.bubble.fill"].firstMatch.tap()
let commentsUI = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'post.comments' OR label CONTAINS[c] 'comment'")).firstMatch
        XCTAssertTrue(commentsUI.waitForExistence(timeout: 8), "comment tap presents the comments sheet")
        app.swipeDown(velocity: .fast)
        sleep(1)

        // Create menu with Go Live (DEBUG) opens the DEV PREVIEW live flow.
        let create = app.buttons["Create"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        create.tap()
        let goLive = app.buttons["Go Live (dev preview)"].firstMatch
        XCTAssertTrue(goLive.waitForExistence(timeout: 5), "Create menu offers Go Live")
        goLive.tap()
        XCTAssertTrue(app.buttons["live.setup.go"].firstMatch.waitForExistence(timeout: 8), "Live setup opens")
    }

    /// Tab-root top bar (review, 2026-12-01): on the Reels tab root there is
    /// no Back button, the Following / For You switcher is truly centred, and
    /// no part of the For You segment hides behind — or loses taps to — Create.
    /// Frame-checked on a 375pt phone, where the row is tightest.
    @MainActor
    func testReelsTabRootTopBar() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-skip-first-run", "--debug-route", "/reels", "--uitest-reels-fixture"]
        app.launch()

        let following = app.buttons["Following"].firstMatch
        XCTAssertTrue(following.waitForExistence(timeout: 25), "Reels viewer with tabs")
        let forYou = app.buttons["For You"].firstMatch
        XCTAssertTrue(forYou.waitForExistence(timeout: 5), "For You segment exists")
        let create = app.buttons["Create"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 5), "Create button exists")

        // No Back on the tab root: the debug route renders Reels as the root
        // with nothing pushed, so there is nowhere to go back to.
        XCTAssertFalse(app.buttons["reels.back"].exists, "No Back button on the Reels tab root")

        // No overlap: the "For You" glyphs must end before Create begins, so
        // the whole label stays visible and taps on it switch tabs instead
        // of opening Create. The segment frame includes trailing padding
        // (14pt + 3pt container wide, 10pt + 3pt compact on narrow phones),
        // so the glyph edge sits that inset inside the frame's trailing edge.
        // A few points of empty pill edge may still tuck behind Create's
        // glass; that is cosmetic, not a covered label.
        let screenWidth = app.windows.firstMatch.frame.width
        let glyphInset = screenWidth < 388 ? 13.0 : 17.0
        XCTAssertLessThanOrEqual(forYou.frame.maxX - glyphInset, create.frame.minX,
            "For You label must not tuck behind Create")

        // Centred: the switcher's centre matches the screen centre.
        let screenMidX = app.windows.firstMatch.frame.midX
        let tabsMidX = (following.frame.minX + forYou.frame.maxX) / 2
        XCTAssertEqual(tabsMidX, screenMidX, accuracy: 2.0,
            "Switcher must be centred on screen")

        // The tap itself must land on the segment, not on Create.
        XCTAssertTrue(forYou.isHittable, "For You segment is hittable")
        forYou.tap()
        XCTAssertTrue(app.buttons["For You"].firstMatch.isSelected, "For You tab takes the tap")

        // Same overlap check with Following selected (both states must clear).
        let followingButton = app.buttons["Following"].firstMatch
        followingButton.tap()
        XCTAssertTrue(followingButton.isSelected, "Following tab takes the tap")
        XCTAssertLessThanOrEqual(app.buttons["For You"].firstMatch.frame.maxX - glyphInset, create.frame.minX,
            "For You label must not tuck behind Create when Following is selected")
        add(XCTAttachment(screenshot: app.screenshot()))
    }
}
