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
        // Tap the tab by identifier, not label: when the panel reopens on the
        // persisted GIFs tab, the GIFs empty state shows a label-only "Emoji"
        // alternative button, so the label query matches two buttons.
        app.buttons["composer.panel.emoji"].tap()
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

    func testFarCategoryJumpScrollsGrid() {
        openPanel()
        // "Symbols" is the last section: before the fix the tap moved the highlight
        // but the grid never scrolled (ScrollViewReader no-ops on unmaterialised rows).
        app.buttons["Symbols"].tap()
        XCTAssertTrue(app.buttons["Symbols"].isSelected, "Symbols category did not become selected")
        XCTAssertTrue(
            app.staticTexts["Symbols"].waitForExistence(timeout: 10),
            "Grid did not jump to the Symbols section"
        )
    }

    func testHighlightFollowsScroll() {
        openPanel()
        // Drag the grid up from just below the search field, three times: the Smileys
        // section alone is ~750 pt tall, so one drag leaves the highlight correctly
        // on Smileys — only a genuinely deep scroll moves it past that section.
        let field = app.textFields["Search emoji or words like “love”"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Emoji search field missing")
        let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 5.0))
        for _ in 0..<3 {
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -500)))
        }
        sleep(1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "chat-panel-highlight-after-scroll"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(
            app.buttons["Smileys & people"].isSelected,
            "Highlight stayed on Smileys & people after a deep scroll"
        )
    }

    func testSearchMorphShowsSuggestedAndCancels() {
        openPanel()
        let field = app.textFields["Search emoji or words like “love”"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Emoji search field missing")
        field.tap()
        field.typeText("love")
        // The search itself proves the field took focus; Cancel proves the morph.
        XCTAssertTrue(
            app.staticTexts["Suggested"].waitForExistence(timeout: 5),
            "Search results did not appear"
        )
        XCTAssertTrue(
            app.buttons["Cancel"].waitForExistence(timeout: 5),
            "Cancel did not morph in on search focus"
        )
        app.buttons["Cancel"].tap()
        XCTAssertFalse(app.staticTexts["Suggested"].exists, "Suggested results still present after Cancel")
        XCTAssertFalse(app.buttons["Cancel"].exists, "Cancel still present after Cancel")
    }

    func testPlusOpensExtensionsEmptyState() {
        openPanel()
        app.buttons["Panel extensions"].tap()
        XCTAssertTrue(
            app.staticTexts["Panel extensions"].waitForExistence(timeout: 5),
            "Extensions sheet title missing"
        )
        XCTAssertTrue(
            app.staticTexts["No extensions yet — modules can add tabs to this panel."].waitForExistence(timeout: 5),
            "Extensions empty state did not appear"
        )
        let sheetShot = XCTAttachment(screenshot: app.screenshot())
        sheetShot.name = "chat-panel-extensions-sheet"
        sheetShot.lifetime = .keepAlways
        add(sheetShot)
        app.buttons["composer.panel.extensions.done"].tap()
        XCTAssertTrue(
            app.buttons["Emoji"].waitForExistence(timeout: 5),
            "Panel tabs missing after closing extensions"
        )
    }

    func testCategoryBarsTransparentScreenshotProof() {
        // The bars carry no pill background on any tab: the icons float on the panel.
        // Transparency itself is proven by the screenshots (reviewed by eye); the test
        // pins that every tab's category controls still exist and are hittable.
        openPanel()
        XCTAssertTrue(app.buttons["Symbols"].waitForExistence(timeout: 10), "Emoji category bar missing")
        var shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "chat-panel-category-emoji"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["Stickers"].tap()
        XCTAssertTrue(app.buttons["Sprout"].waitForExistence(timeout: 10), "Sticker section row missing")
        shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "chat-panel-category-stickers"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["GIFs"].tap()
        XCTAssertTrue(app.buttons["Trending"].waitForExistence(timeout: 10), "GIF category chips missing")
        shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "chat-panel-category-gifs"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testChatAttachTrayShowsWorkingOptionsOnly() {
        // The + in the field pill opens the shared attach tray. Only options with a
        // working chat path are offered: GIF and Sticker open the panel; Voice note is
        // handled inside the composer when voice notes are enabled. Photos, Camera,
        // Poll, Location and File have no chat path and must not appear as dead tiles.
        // (The panel is closed in setUp, so the field pill is showing.)
        app.buttons["Add attachment"].tap()
        // Tiles carry the composer's own `composer.attach.<id>` identifier.
        XCTAssertTrue(
            app.buttons["composer.attach.gif"].waitForExistence(timeout: 10),
            "GIF tile missing from the chat attach tray"
        )
        XCTAssertTrue(
            app.buttons["composer.attach.sticker"].exists,
            "Sticker tile missing from the chat attach tray"
        )
        for dead in ["photos", "camera", "poll", "location", "file"] {
            XCTAssertFalse(
                app.buttons["composer.attach.\(dead)"].exists,
                "Chat attach tray shows a dead tile: \(dead)"
            )
        }
        let trayShot = XCTAttachment(screenshot: app.screenshot())
        trayShot.name = "chat-attach-tray"
        trayShot.lifetime = .keepAlways
        add(trayShot)
        app.buttons["Close attachments"].tap()
        XCTAssertTrue(
            app.buttons["Add attachment"].waitForExistence(timeout: 5),
            "Attach tray did not close"
        )
    }
}
