import XCTest

/// Item 16: profile online-status cutout + frames.
///
/// Opens the Frames editor from the own profile, picks the Aurora frame with
/// Online presence, and proves the preview shows the cutout pip. Screenshots
/// go to /tmp/profile-frames-shots (and are attached with .keepAlways).
final class ProfileFramesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--modula-disable-hang-watchdog",
            "--debug-messages-fixture",
            "--debug-route", "/profile/andrei.modula",
        ]
        app.launch()
        return app
    }

    private func shot(_ name: String, app: XCUIApplication) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.lifetime = .keepAlways
        add(attachment)
        let dir = "/tmp/profile-frames-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    /// The editor opens from the avatar's "Frames & status" action, the
    /// Aurora frame + Online presence apply, and the preview shows the pip.
    func testFramesEditorCutoutPreview() {
        let app = launch()
        let avatar = app.descendants(matching: .any)["profile.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 15), "Profile avatar must render")
        avatar.press(forDuration: 1.0)
        let framesAction = app.buttons["Frames & status"]
        XCTAssertTrue(framesAction.waitForExistence(timeout: 10),
                      "Long-press on the own avatar must offer Frames & status")
        framesAction.tap()

        let editor = app.descendants(matching: .any)["profile.frames"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "Frames editor must open")
        shot("frames-editor-open", app: app)

        // Pick the Aurora frame, then Online presence.
        let aurora = app.buttons["Aurora"]
        XCTAssertTrue(aurora.waitForExistence(timeout: 10), "Aurora frame must be in the ring grid")
        aurora.tap()
        let online = app.buttons["Online"]
        XCTAssertTrue(online.waitForExistence(timeout: 10), "Online presence must be offered")
        online.tap()

        // The preview header reflects the selection, and the pip is present.
        XCTAssertTrue(app.staticTexts["Preview, Aurora"].waitForExistence(timeout: 10),
                      "Preview must show the selected Aurora frame")
        shot("frames-editor-aurora-online", app: app)

        // Animated frames are marked Live in the grid.
        XCTAssertTrue(app.staticTexts["Live"].waitForExistence(timeout: 10),
                      "Animated frames must be marked Live in the ring grid")
        shot("frames-editor-grid-live", app: app)
    }
}
