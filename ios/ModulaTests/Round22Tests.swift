import XCTest
@testable import Modula

@MainActor
final class Round22Tests: XCTestCase {
    func testAvatarInitialsFromName() {
        XCTAssertEqual(ModulaAvatar.initials(from: "Ada Lovelace"), "AL")
        XCTAssertEqual(ModulaAvatar.initials(from: "pip"), "P")
        XCTAssertEqual(ModulaAvatar.initials(from: "@andy.k"), "AK")
        XCTAssertEqual(ModulaAvatar.initials(from: "   "), "?")
        XCTAssertEqual(ModulaAvatar.initials(from: "Grace Brewster Hopper"), "GB", "at most two letters")
    }

    func testCloseButtonDefaultsToGlassAndEnvironmentDismiss() {
        let close = ModulaCloseButton()
        XCTAssertEqual(close.title, "Close")
        XCTAssertEqual(close.size, 44)
        XCTAssertEqual(close.style, .glass)
        XCTAssertNil(close.action, "no action means the environment dismiss is used")
        XCTAssertNil(close.identifier, "no generic identifier shadows a caller's own")
    }

    func testCloseButtonNeverBalloonsAndKeepsAFingerSizedTarget() {
        // 2026-12-14 phone video: interactive glass ballooned the
        // sidebar X on press and swallowed taps. The glass is static,
        // the only press motion is a small shrink, and Reduce Motion
        // removes even that.
        XCTAssertFalse(ModulaCloseButtonMetrics.glassIsInteractive)
        XCTAssertEqual(ModulaCloseButtonMetrics.scale(isPressed: false, reduceMotion: false), 1)
        XCTAssertLessThan(ModulaCloseButtonMetrics.scale(isPressed: true, reduceMotion: false), 1)
        XCTAssertGreaterThan(ModulaCloseButtonMetrics.scale(isPressed: true, reduceMotion: false), 0.9,
                             "Subtle, not a collapse")
        XCTAssertEqual(ModulaCloseButtonMetrics.scale(isPressed: true, reduceMotion: true), 1)
        XCTAssertEqual(ModulaCloseButtonMetrics.hitTarget(visualSize: 28), 44)
        XCTAssertEqual(ModulaCloseButtonMetrics.hitTarget(visualSize: 44), 44)
        XCTAssertEqual(ModulaCloseButtonMetrics.hitTarget(visualSize: 46), 46)
    }

    func testClearFieldButtonRunsItsAction() {
        var cleared = false
        let button = ModulaClearFieldButton(isVisible: true, identifier: "x") { cleared = true }
        XCTAssertEqual(button.title, "Clear search")
        button.action()
        XCTAssertTrue(cleared)
    }

    func testFloatingPillCollapsesWithoutTitle() {
        let pill = ModulaFloatingPill(title: nil, symbol: "arrow.down", identifier: "messages.jumpToLatest") {}
        XCTAssertNil(pill.title)
        XCTAssertFalse(pill.prominent)
        let prominent = ModulaFloatingPill(title: "2 new messages", symbol: "arrow.down", prominent: true, identifier: "j") {}
        XCTAssertTrue(prominent.prominent)
    }

    func testSheetHandlePaddingIsConfigurable() {
        XCTAssertEqual(ModulaSheetHandle().bottomPadding, CGFloat(ModulaSpacing.xs))
        XCTAssertEqual(ModulaSheetHandle(topPadding: 0, bottomPadding: 0).topPadding, 0)
    }
}
