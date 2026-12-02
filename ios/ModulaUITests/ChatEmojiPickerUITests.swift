import XCTest

/// Shared emoji/sticker picker in chat: the face button opens the shared
/// composer panel (Emoji tab by default), an emoji pick appends the literal
/// character to the field, a sticker pick lands in the pending strip (never as
/// a raw token in the field), and the last tab persists per surface.
/// Runs through the --debug-route harness (like the Feeds UI tests): the DM
/// route renders signed-out with no shell, so its resolve() fails fast and the
/// composer is always present with no thread needed. The local-session shell
/// path cannot host this: resolve() there does real inbox fetches that hang on
/// network timeouts (90 s was not enough for the composer to appear).
/// The dock-only paths (accessory GIF button, dock strip) share the same panel
/// and strip code; they are covered by ChatPendingStickersTests plus review.
///
/// Query note: identifiers set on container views (composer.media,
/// composer.panel, composer.panel.*.grid, messages.composer.pendingStickers)
/// do not resolve in XCTest on this codebase, so the tests use labels and
/// identifiers set directly on Buttons instead. The panel being open is
/// proven by its tab buttons; the strip by its per-item remove button.
@MainActor
final class ChatEmojiPickerUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "--uitest-skip-first-run",
            "--modula-disable-hang-watchdog",
            "--debug-route", "/messages/to/andrei.modula",
        ]
        app.launch()
        XCTAssertTrue(
            app.buttons["Emoji and GIFs"].waitForExistence(timeout: 30),
            "Direct-message composer did not appear"
        )
        // The persisted tab lives in shared UserDefaults, so a previous test
        // (or run) can leave it on Stickers. Reset it to Emoji here so every
        // test starts from the same tab; the persistence test proves the
        // stored value is honoured. Inlined (not the openPanel/closePanel
        // helpers): setUpWithError is nonisolated, so calling self methods
        // from it trips Swift 6 region isolation.
        app.buttons["Emoji and GIFs"].tap()
        XCTAssertTrue(app.buttons["Stickers"].waitForExistence(timeout: 10))
        app.buttons["Emoji"].tap()
        app.buttons["Show keyboard"].tap()
        XCTAssertTrue(app.buttons["Emoji and GIFs"].waitForExistence(timeout: 10))
    }

    override func tearDownWithError() throws {
        app = nil
    }

    private var fieldValue: String {
        (app.textViews.firstMatch.value as? String) ?? ""
    }

    private func openPanel() {
        app.buttons["Emoji and GIFs"].tap()
        XCTAssertTrue(
            app.buttons["Stickers"].waitForExistence(timeout: 10),
            "Composer panel did not open"
        )
    }

    private func closePanel() {
        app.buttons["Show keyboard"].tap()
        XCTAssertTrue(
            app.buttons["Emoji and GIFs"].waitForExistence(timeout: 10),
            "Composer panel did not close"
        )
    }

    func testFaceButtonOpensEmojiPanelByDefault() {
        openPanel()
        XCTAssertTrue(
            app.buttons["grinning face"].waitForExistence(timeout: 10),
            "Panel did not open on the Emoji tab"
        )
        let emojiShot = XCTAttachment(screenshot: app.screenshot())
        emojiShot.name = "chat-panel-emoji"
        emojiShot.lifetime = .keepAlways
        add(emojiShot)
        closePanel()
        XCTAssertFalse(app.buttons["Stickers"].exists, "Panel tabs still present after close")
    }

    func testEmojiPickAppendsLiteralToField() {
        openPanel()
        let cell = app.buttons["grinning face"]
        XCTAssertTrue(cell.waitForExistence(timeout: 10), "First emoji cell missing")
        cell.tap()
        XCTAssertFalse(fieldValue.isEmpty, "Emoji pick did not land in the field")
        XCTAssertFalse(fieldValue.contains("{{sticker:"), "Field holds a sticker token: \(fieldValue)")
    }

    func testStickerPickLandsInPendingStripNotField() {
        openPanel()
        app.buttons["Stickers"].tap()
        let sticker = app.buttons["stickers.sprout.01_04_builder"]
        XCTAssertTrue(sticker.waitForExistence(timeout: 10), "Sprout sticker cell missing")
        sticker.tap()
        XCTAssertTrue(
            app.buttons["Remove Builder sticker"].waitForExistence(timeout: 10),
            "Pending sticker strip did not appear"
        )
        let stripShot = XCTAttachment(screenshot: app.screenshot())
        stripShot.name = "chat-panel-stickers-strip"
        stripShot.lifetime = .keepAlways
        add(stripShot)
        XCTAssertFalse(fieldValue.contains("{{sticker:"), "Raw token leaked into the field: \(fieldValue)")
    }

    func testStripCapsAtFourAndDropsTheFifthPick() {
        openPanel()
        app.buttons["Stickers"].tap()
        for id in ["stickers.sprout.01_01_crypto", "stickers.sprout.01_02_forex", "stickers.sprout.01_03_chemistry", "stickers.sprout.01_04_builder", "stickers.sprout.01_05_developer"] {
            let sticker = app.buttons[id]
            XCTAssertTrue(sticker.waitForExistence(timeout: 10), "Sprout sticker cell missing: \(id)")
            sticker.tap()
        }
        let removeButtons = app.buttons.allElementsBoundByIndex.filter { $0.label.hasPrefix("Remove ") && $0.label.hasSuffix(" sticker") }
        XCTAssertEqual(removeButtons.count, 4, "Strip held \(removeButtons.count) stickers, expected 4")
        XCTAssertFalse(fieldValue.contains("{{sticker:"), "Raw token leaked into the field: \(fieldValue)")
    }

    func testLastTabPersistsAcrossPanelOpens() {
        openPanel()
        app.buttons["Stickers"].tap()
        XCTAssertTrue(
            app.buttons["stickers.sprout.01_04_builder"].waitForExistence(timeout: 10),
            "Stickers tab did not open"
        )
        closePanel()
        openPanel()
        XCTAssertTrue(
            app.buttons["stickers.sprout.01_04_builder"].waitForExistence(timeout: 10),
            "Panel did not reopen on the persisted Stickers tab"
        )
        XCTAssertFalse(app.buttons["grinning face"].exists, "Panel reopened on Emoji, not the persisted tab")
    }
}
