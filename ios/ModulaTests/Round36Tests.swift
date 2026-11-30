import XCTest
import SwiftUI
@testable import Modula

@MainActor
final class Round36Tests: XCTestCase {
    func testGlyphs() {
        XCTAssertEqual(InboxRowPreview.glyph(for: "hello there"), .none)
        XCTAssertEqual(InboxRowPreview.glyph(for: "look https://example.com/page"), .link)
        XCTAssertEqual(InboxRowPreview.glyph(for: "https://example.com/cat.jpg"), .photo)
        XCTAssertEqual(InboxRowPreview.glyph(for: "https://example.com/clip.mp4"), .video)
    }

    func testTypingCaptionOneToOne() {
        XCTAssertEqual(InboxRowPreview.typingCaption([], isGroup: false), "typing…")
    }

    func testMutedBadgeIsGrey() {
        XCTAssertNotEqual(InboxRowPreview.badgeTint(muted: true, theme: .blue, accent: .red), .blue)
        XCTAssertEqual(InboxRowPreview.badgeTint(muted: false, theme: .blue, accent: .red), .blue)
        XCTAssertEqual(InboxRowPreview.badgeTint(muted: false, theme: nil, accent: .red), .red)
    }
}
