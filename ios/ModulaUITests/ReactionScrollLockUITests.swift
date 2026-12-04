import XCTest

/// Reaction-picker scroll-lock latch: long-pressing Like opens the overlay
/// picker, which disables the whole feed's scrolling while it is open.
/// Before the fix the picker had no tap-outside dismiss, so the feed stayed
/// frozen until a reaction was tapped (or the app was killed / the tab was
/// switched). Tapping outside must close the picker and restore scrolling.
///
/// "Post actions" is the `PostActions` row label, which pins the test to
/// the standard post card (the immersive rail is labelled "Post action
/// rail" instead). The test runs against the live public Home feed,
/// signed out, like FeedsUITests.
final class ReactionScrollLockUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        // For You, not the default Following: Following requires auth, so
        // signed out it shows "Sign in to see Following" and no posts.
        app.launchArguments = ["--uitest-skip-first-run", "--modula-disable-hang-watchdog", "--debug-route", "/home/for-you"]
        app.launch()
        return app
    }

    private func shot(_ name: String, app: XCUIApplication) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.lifetime = .keepAlways
        add(attachment)
        let dir = "/tmp/reaction-scroll-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    func testTapOutsideReactionPickerRestoresFeedScrolling() {
        let app = launch()
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Post actions"))
        let row = rows.firstMatch
        // For You is ranked and can open on all-media posts (immersive
        // rail, no standard row); scroll until a standard row materialises.
        var foundRow = false
        for _ in 0..<4 {
            if row.waitForExistence(timeout: 10) { foundRow = true; break }
            app.swipeUp()
        }
        XCTAssertTrue(foundRow, "Home feed shows a post action row")
        // The Like button is the first button in the row; its identifier
        // carries the post id, which pins the card element below.
        let like = row.buttons.firstMatch
        XCTAssertTrue(like.waitForExistence(timeout: 10), "Like button exists in the row")
        let likeID = like.identifier
        XCTAssertTrue(likeID.hasPrefix("home.action.like."), "Like button has the expected identifier, got \(likeID)")
        let postID = String(likeID.dropFirst("home.action.like.".count))
        let card = app.descendants(matching: .any)["home.post.\(postID)"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "Post card exists for \(postID)")

        // Long-press Like past the 0.28 s reaction threshold.
        like.press(forDuration: 0.6)
        let picker = app.descendants(matching: .any)["post.reaction.picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "Long-press opens the reaction picker")
        shot("reaction-picker-open", app: app)

        // Baseline AFTER the press: pressing an off-screen Like scrolls
        // the feed to bring it into view, so a pre-press frame is stale.
        // The picker overlay itself does not move the card.
        let cardTopLocked = card.frame.minY

        // While the picker is open the feed is locked by design: a swipe
        // must not move the card.
        app.swipeUp()
        XCTAssertEqual(card.frame.minY, cardTopLocked, accuracy: 4,
                       "Feed stays locked while the picker is open")

        // Tap outside the picker, just above it on the same post: the
        // scrim dismisses the picker. (Tapping the header/tab bar would
        // miss the scrim, which lives inside the feed scroll view.)
        let screenHeight = app.windows.firstMatch.frame.height
        let tapY = max(picker.frame.minY - 100, 140)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: tapY / screenHeight)).tap()
        let pickerGone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: picker, handler: nil)
        wait(for: [pickerGone], timeout: 5)
        shot("reaction-picker-dismissed", app: app)

        // The feed scrolls again. Try up first; the live feed may already
        // sit at its end (the press auto-scrolled the card into view), in
        // which case a swipe up has nowhere to go — then a swipe down must
        // move the card instead, since the feed was scrolled down to reach
        // it. Either direction moving proves the lock released.
        app.swipeUp()
        var scrolledAgain = !card.isHittable || card.frame.minY < cardTopLocked - 40
        if !scrolledAgain {
            app.swipeDown()
            scrolledAgain = !card.isHittable || card.frame.minY > cardTopLocked + 40
        }
        XCTAssertTrue(scrolledAgain, "Feed scrolls again after dismissing the picker")
        shot("reaction-feed-scrolled", app: app)
    }
}
