import XCTest

/// Browser speed (link morph UI test, item 17): `--debug-browser` with a
/// synthetic link frame (`--debug-browser-link-frame x,y,w,h`) opens the
/// browser growing out of that rect and closes back out of it. The morph math
/// is pinned by BrowserGlassMorphTests; this test proves the link-frame path
/// presents, settles, and closes — and captures the morph frames for the PR.
final class BrowserLinkMorphUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testBrowserOpensFromLinkFrameAndCloses() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--debug-browser", "https://www.new.kl-cc.co.uk/",
            "--debug-browser-link-frame", "70,600,260,32",
        ]
        app.launch()
        let browser = app.descendants(matching: .any)["browser"].firstMatch
        guard browser.waitForExistence(timeout: 30) else {
            XCTFail("Browser sheet never presented after --debug-browser with a link frame")
            return
        }
        // Mid-morph frame for the PR (the 0.46 s spring is still running).
        Thread.sleep(forTimeInterval: 0.15)
        let midMorph = XCTAttachment(screenshot: app.screenshot())
        midMorph.name = "link-morph-mid"
        midMorph.lifetime = .keepAlways
        add(midMorph)
        // Settled open: the close control is present and tappable.
        Thread.sleep(forTimeInterval: 1.0)
        let open = XCTAttachment(screenshot: app.screenshot())
        open.name = "link-morph-open"
        open.lifetime = .keepAlways
        add(open)
        // The close button's identifier reads as 'browser' in the hierarchy
        // (the browser view's container identifier), so query by its label and
        // take the hittable one — a second zero-frame Close button from
        // another browser instance is also present.
        //
        // The debug presentation has no post drawer, so the bottom bar hides
        // on scroll (barsHidden pushes it 120 pt down, off-screen) and only
        // returns on an upward scroll: scroll the page down then up to reveal
        // the chrome, then wait for Close to be hittable before tapping.
        let webView = app.webViews.firstMatch
        if webView.waitForExistence(timeout: 10) {
            webView.swipeUp()
            webView.swipeDown()
        }
        let close = app.buttons["Close"].firstMatch
        let hittable = expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: close, handler: nil)
        wait(for: [hittable], timeout: 30)
        close.tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(browser.exists)
    }
}
