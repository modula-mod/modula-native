import SwiftUI
import XCTest
@testable import Modula

@MainActor
final class ReadingCanvasLightTableTests: XCTestCase {
    // 475
    func testNestedCornersConcentricFloorAndSizeCap() {
        XCTAssertEqual(ModulaNestedCorners.radius(container: 28, inset: 12), 16)
        XCTAssertEqual(ModulaNestedCorners.radius(container: 28, inset: 40), ModulaNestedCorners.minimumRadius)
        XCTAssertEqual(ModulaNestedCorners.radius(container: 28, inset: 0, size: CGSize(width: 100, height: 20)), 10)
        let uneven = ModulaNestedCorners.radii(container: 28, insets: .init(topLeading: 8, topTrailing: 20, bottomLeading: 8, bottomTrailing: 20))
        XCTAssertEqual(uneven.topLeading, 20); XCTAssertEqual(uneven.topTrailing, 8)
        let uniform = ModulaNestedCorners.radii(container: 28, insets: .init(topLeading: 8, topTrailing: 20, bottomLeading: 8, bottomTrailing: 20), uniform: true)
        XCTAssertEqual(uniform.topLeading, 8); XCTAssertEqual(uniform.bottomTrailing, 8)
    }

    // 479: pure maths only. No simulator result here is device proof.
    func testSnapGuidesAndOneTickPerSet() {
        let dragged = CGRect(x: 100, y: 100, width: 80, height: 80)
        let guides = ModulaSnapGuides.alignments(dragged: dragged, others: [CGRect(x: 102, y: 300, width: 80, height: 80)])
        XCTAssertTrue(guides.contains { $0.axis == .vertical })
        XCTAssertTrue(ModulaSnapGuides.alignments(dragged: dragged, others: [CGRect(x: 400, y: 400, width: 50, height: 50)]).isEmpty)
        let set = Set(guides)
        XCTAssertTrue(ModulaSnapGuides.shouldTick(previous: [], current: set))
        XCTAssertFalse(ModulaSnapGuides.shouldTick(previous: set, current: set))
        XCTAssertFalse(ModulaSnapGuides.shouldTick(previous: set, current: []))
        // Same guides, differently labelled edges: still no second tick.
        let relabelled = Set(guides.map { ModulaAlignment(axis: $0.axis, position: $0.position, edge: "other") })
        XCTAssertFalse(ModulaSnapGuides.shouldTick(previous: set, current: relabelled))
        XCTAssertEqual(ModulaSnapGuides.feedback(for: .directTouch), .lightImpact)
        XCTAssertEqual(ModulaSnapGuides.feedback(for: .unknown), .visibleOnly)
        XCTAssertEqual(ModulaSnapGuides.feedback(for: .pencilOrTrackpad), .canvasAlignmentNeedsUIKitCanvas)
    }

    // 470
    func testNamedReadingViewsSaveOverDeleteAndNoSite() {
        let defaults = UserDefaults(suiteName: "reader.named.\(UUID().uuidString)")!
        let evening = ModulaNamedReadingView(name: "Evening", theme: "night", font: "serif", sizeStep: 2, lineSpacing: 0.65)
        ModulaReadingViewStore.save(evening, defaults)
        ModulaReadingViewStore.save(.init(name: "evening", theme: "paper", font: "sans", sizeStep: 0, lineSpacing: 0.42), defaults)
        XCTAssertEqual(ModulaReadingViewStore.load(defaults).count, 1)
        XCTAssertEqual(ModulaReadingViewStore.load(defaults).first?.theme, "paper")
        XCTAssertNil(ModulaReadingViewStore.cleanedName("   "))
        ModulaReadingViewStore.delete(name: "EVENING", defaults)
        XCTAssertTrue(ModulaReadingViewStore.load(defaults).isEmpty)
    }

    func testReaderPositionRetentionAndHash() {
        let defaults = UserDefaults(suiteName: "reader.pos.\(UUID().uuidString)")!
        let url = URL(string: "https://example.com/a/long-page#part")!
        ModulaReaderExactPosition.clearAll(defaults)
        ModulaReaderExactPosition.save(1234, for: url, defaults)
        XCTAssertEqual(ModulaReaderExactPosition.offset(for: url, defaults), 1234) // session
        XCTAssertNil(defaults.object(forKey: ModulaReaderExactPosition.key)) // retention off: nothing on disk
        let id = ModulaReaderExactPosition.pageID(url)!
        XCTAssertFalse(id.contains("example"))
        defaults.set(true, forKey: ModulaBrowserRetention.defaultsKey)
        ModulaReaderExactPosition.save(1234, for: url, defaults)
        XCTAssertNotNil(defaults.object(forKey: ModulaReaderExactPosition.key))
        ModulaReaderExactPosition.clearAll(defaults)
        XCTAssertNil(ModulaReaderExactPosition.offset(for: url, defaults))
    }

    func testSpokenHighlightClampsStaleRanges() {
        XCTAssertEqual(String(ModulaSpokenHighlight.attributed("hello world", range: NSRange(location: 6, length: 5)).characters), "hello world")
        XCTAssertEqual(String(ModulaSpokenHighlight.attributed("hi", range: NSRange(location: 50, length: 9)).characters), "hi")
    }

    // 483
    func testLightTablePairZoomPanAndAspectHonesty() {
        XCTAssertNil(ModulaLightTableMath.pair(count: 1, index: 0))
        XCTAssertEqual(ModulaLightTableMath.pair(count: 4, index: 3)?.0, 2)
        XCTAssertEqual(ModulaLightTableMath.pair(count: 4, index: 3)?.1, 3)
        XCTAssertEqual(ModulaLightTableMath.clampZoom(99), 5)
        XCTAssertEqual(ModulaLightTableMath.clampPan(CGSize(width: 500, height: 500), zoom: 1, pane: CGSize(width: 200, height: 200)), .zero)
        XCTAssertEqual(ModulaLightTableMath.clampPan(CGSize(width: 500, height: 0), zoom: 2, pane: CGSize(width: 200, height: 200)).width, 100)
        XCTAssertTrue(ModulaLightTableMath.aspectsDiffer(CGSize(width: 100, height: 100), CGSize(width: 160, height: 90)))
        XCTAssertFalse(ModulaLightTableMath.aspectsDiffer(nil, CGSize(width: 1, height: 1)))
        // Pan buttons: quarter-pane steps, same clamp as the drag.
        let pane = CGSize(width: 200, height: 200)
        XCTAssertEqual(ModulaLightTableMath.steppedPan(.zero, x: 1, y: 0, zoom: 2, pane: pane).width, 50)
        XCTAssertEqual(ModulaLightTableMath.steppedPan(.zero, x: 0, y: -1, zoom: 2, pane: pane).height, -50)
        XCTAssertEqual(ModulaLightTableMath.steppedPan(CGSize(width: 100, height: 0), x: 1, y: 0, zoom: 2, pane: pane).width, 100)
        XCTAssertEqual(ModulaLightTableMath.steppedPan(.zero, x: 1, y: 1, zoom: 1, pane: pane), .zero)
    }
}
