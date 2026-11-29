import XCTest
@testable import Modula

/// Round 4: feed / stories / profile / Discover / Community / Search.
final class Round4SocialTests: XCTestCase {
    // MARK: Story viewer prefetch

    private func story(_ id: String, kind: StoryKind = .image, withMedia: Bool = true) -> StoryItem {
        let media = withMedia ? MediaResource(id: "m-\(id)", kind: kind == .video ? .video : .image, url: URL(string: "https://example.invalid/\(id).jpg")) : nil
        return StoryItem(id: id, author: MessagingFixtures.me, createdAt: Date(), expiresAt: nil, kind: kind, media: media,
                         text: nil, background: nil, seen: false, isOwn: false, viewerCount: nil)
    }

    func testStoryPrefetchTakesTheNextTwoPhotosOnly() {
        let items = [story("a"), story("b"), story("t", kind: .text, withMedia: false), story("v", kind: .video), story("c"), story("d")]
        XCTAssertEqual(StoryPrefetchPlan.upcomingImages(in: items, after: 0).map(\.id), ["b", "c"])
        XCTAssertEqual(StoryPrefetchPlan.upcomingImages(in: items, after: 4).map(\.id), ["d"])
        XCTAssertTrue(StoryPrefetchPlan.upcomingImages(in: items, after: 5).isEmpty, "last item: nothing ahead")
        XCTAssertTrue(StoryPrefetchPlan.upcomingImages(in: items, after: 99).isEmpty, "out of range never traps")
    }
}
