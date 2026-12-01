import XCTest
@testable import Modula

final class Round15Tests: XCTestCase {
    func testProfileStrengthCountsStepsAndSuggestsTheFirstMissing() {
        let empty = ProfileStrength.evaluate(hasAvatar: false, hasCover: false, bio: "  ", headline: nil, hasLink: false, postCount: 0)
        XCTAssertEqual(empty.percent, 0)
        XCTAssertEqual(empty.next, .photo)
        XCTAssertFalse(empty.isComplete)

        let half = ProfileStrength.evaluate(hasAvatar: true, hasCover: false, bio: "Designer", headline: " ", hasLink: true, postCount: 0)
        XCTAssertEqual(half.percent, 50)
        XCTAssertEqual(half.missing, [.cover, .headline, .firstPost])
        XCTAssertEqual(half.next, .cover)

        let full = ProfileStrength.evaluate(hasAvatar: true, hasCover: true, bio: "Hi", headline: "Builder", hasLink: true, postCount: 3)
        XCTAssertTrue(full.isComplete)
        XCTAssertEqual(full.percent, 100)
        XCTAssertNil(full.next)
    }

    func testPinnedGridBubbleUsesTheFirstLineAndCapsLength() {
        func preview(_ body: String) -> MessagePreview {
            MessagePreview(id: "m1", body: body, sentAt: Date(), senderID: "u1")
        }
        XCTAssertNil(MessagesPinnedGridPreference.bubbleText(nil))
        XCTAssertNil(MessagesPinnedGridPreference.bubbleText(preview("   ")))
        XCTAssertEqual(MessagesPinnedGridPreference.bubbleText(preview("See you soon\nbring snacks")), "See you soon")
        let long = String(repeating: "a", count: 60)
        let bubble = try? XCTUnwrap(MessagesPinnedGridPreference.bubbleText(preview(long)))
        XCTAssertEqual(bubble?.count, 40)
        XCTAssertEqual(bubble?.hasSuffix("…"), true)
    }

    @MainActor
    func testMutualsMemoOnlyRecomputesWhenTheListsChange() {
        let memo = ProfileMutualsMemo()
        let key = ProfileMutualsMemo.Key(mine: 2, mineLast: "a", theirs: 3, theirsFirst: "b", theirsLast: "c", viewer: "me")
        _ = memo.value(for: key) { [] }
        _ = memo.value(for: key) { [] }
        XCTAssertEqual(memo.computeCount, 1)
        let changed = ProfileMutualsMemo.Key(mine: 3, mineLast: "d", theirs: 3, theirsFirst: "b", theirsLast: "c", viewer: "me")
        _ = memo.value(for: changed) { [] }
        XCTAssertEqual(memo.computeCount, 2)
    }
}
