import XCTest
@testable import Modula

final class Round14Tests: XCTestCase {
    private let row = ["😂", "😮", "😍", "😢", "👏", "🔥", "🎉", "💯"]

    func testQuickReactionsLeadWithRecentPicksAndKeepEveryEmojiOnce() {
        XCTAssertEqual(StoryQuickReactionOrder.ordered(row, recentRaw: ""), row)
        var raw = ""
        raw = StoryQuickReactionOrder.recording("🔥", into: raw)
        raw = StoryQuickReactionOrder.recording("💯", into: raw)
        raw = StoryQuickReactionOrder.recording("🔥", into: raw)
        XCTAssertEqual(StoryQuickReactionOrder.decode(raw), ["🔥", "💯"])
        let ordered = StoryQuickReactionOrder.ordered(row, recentRaw: raw)
        XCTAssertEqual(Array(ordered.prefix(2)), ["🔥", "💯"])
        XCTAssertEqual(ordered.count, row.count)
        XCTAssertEqual(Set(ordered), Set(row))
    }

    func testQuickReactionHistoryIsCappedAndIgnoresUnknownEmoji() {
        var raw = ""
        for emoji in ["😂", "😮", "😍", "😢", "👏", "🦄"] {
            raw = StoryQuickReactionOrder.recording(emoji, into: raw)
        }
        XCTAssertEqual(StoryQuickReactionOrder.decode(raw).count, StoryQuickReactionOrder.maxRecent)
        let ordered = StoryQuickReactionOrder.ordered(row, recentRaw: raw)
        XCTAssertFalse(ordered.contains("🦄"), "only emoji in the row are shown")
        XCTAssertEqual(ordered.count, row.count)
    }
}
