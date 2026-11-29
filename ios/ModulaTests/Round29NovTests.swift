import UIKit
import XCTest
@testable import Modula

/// Round 29 Nov: Board packing/persistence, off-main comment media IO and other round fixes.
final class Round29NovTests: XCTestCase {
    // MARK: Board grid packer

    func testPackerPlacesSmallWidgetsSideBySideThenWraps() {
        let a = BoardWidget(id: "a", kind: .clock, size: .small)
        let b = BoardWidget(id: "b", kind: .notes, size: .small)
        let c = BoardWidget(id: "c", kind: .water, size: .medium)
        let packed = BoardGridPacker.pack([a, b, c])
        XCTAssertEqual(packed.slots["a"], .init(x: 0, y: 0, w: 2, h: 2))
        XCTAssertEqual(packed.slots["b"], .init(x: 2, y: 0, w: 2, h: 2))
        XCTAssertEqual(packed.slots["c"], .init(x: 0, y: 2, w: 4, h: 2))
        XCTAssertEqual(packed.rows, 4)
    }

    func testPackerBackfillsGapsLikeTheGreedySetVersion() {
        let tall = BoardWidget(id: "t", kind: .today, size: .tall)
        let small1 = BoardWidget(id: "s1", kind: .clock, size: .small)
        let small2 = BoardWidget(id: "s2", kind: .notes, size: .small)
        let packed = BoardGridPacker.pack([tall, small1, small2])
        XCTAssertEqual(packed.slots["t"], .init(x: 0, y: 0, w: 2, h: 4))
        XCTAssertEqual(packed.slots["s1"], .init(x: 2, y: 0, w: 2, h: 2))
        XCTAssertEqual(packed.slots["s2"], .init(x: 2, y: 2, w: 2, h: 2))
        XCTAssertEqual(packed.rows, 4)
    }

    func testPackerClampsWidgetsWiderThanTheGridInsteadOfTrapping() {
        let wide = BoardWidget(id: "w", kind: .water, size: .medium)
        let packed = BoardGridPacker.pack([wide], columns: 2)
        XCTAssertEqual(packed.slots["w"], .init(x: 0, y: 0, w: 2, h: 2))
    }

    func testPackerHandlesAnEmptyPage() {
        let packed = BoardGridPacker.pack([])
        XCTAssertTrue(packed.slots.isEmpty)
        XCTAssertEqual(packed.rows, 0)
    }

    // MARK: Comment media IO

    func testCommentMediaReadAndWriteRunOffTheMainActor() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("r29-\(UUID().uuidString).bin")
        let payload = Data((0..<4096).map { UInt8($0 & 0xFF) })
        await PostCommentsStore.writeOffMain(payload, to: url)
        let read = await PostCommentsStore.readOffMain(url)
        XCTAssertEqual(read, payload)
        try? FileManager.default.removeItem(at: url)
        let missing = await PostCommentsStore.readOffMain(url)
        XCTAssertNil(missing)
    }

    // MARK: Shared ISO-8601 parsing

    func testSharedISOParsingAcceptsFractionalAndPlainTimestamps() {
        let plain = GreenfieldTimestamp.parse("2026-11-29T19:47:00Z")
        let fractional = GreenfieldTimestamp.parse("2026-11-29T19:47:00.250Z")
        XCTAssertNotNil(plain)
        XCTAssertNotNil(fractional)
        XCTAssertEqual(fractional!.timeIntervalSince(plain!), 0.25, accuracy: 0.001)
        XCTAssertNil(GreenfieldTimestamp.parse("not a date"))
        XCTAssertNil(GreenfieldTimestamp.parse(nil))
        XCTAssertEqual(ModulaISODate.string(plain!), "2026-11-29T19:47:00Z")
    }

    // MARK: Story filters off the main actor

    @MainActor
    func testAsyncStoryFilterMatchesTheMainActorRenderAndThumbnailsCoverTheCatalog() async {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24), format: format).image { ctx in
            UIColor(red: 0.85, green: 0.12, blue: 0.2, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        let untouched = await StoryFilterEngine.applyAsync("none", to: image)
        XCTAssertTrue(untouched === image)
        let zero = await StoryFilterEngine.applyAsync("bw", to: image, intensity: 0)
        XCTAssertTrue(zero === image)
        let mono = await StoryFilterEngine.applyAsync("bw", to: image)
        XCTAssertFalse(mono === image)
        XCTAssertEqual(mono.size, image.size)
        let ids = StoryFilter.catalog.map(\.id)
        let thumbs = await StoryFilterEngine.thumbnails(for: image, filterIDs: ids)
        XCTAssertEqual(Set(thumbs.keys), Set(ids))
    }
}
