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

// MARK: - Find 608: the second pinch must not jump

final class Find607608AnchoredZoomTests: XCTestCase {
    private let page = CGSize(width: 400, height: 800)

    private func assertAnchored(_ base: ModulaAnchoredZoom.Transform,
                                _ next: ModulaAnchoredZoom.Transform,
                                anchor: CGPoint, size: CGSize,
                                file: StaticString = #filePath, line: UInt = #line) {
        let content = ModulaAnchoredZoom.contentPoint(screen: anchor, transform: base, size: size)
        let landed = ModulaAnchoredZoom.screenPoint(content: content, transform: next, size: size)
        XCTAssertEqual(landed.x, anchor.x, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(landed.y, anchor.y, accuracy: 0.001, file: file, line: line)
    }

    func testFirstPinchKeepsThePointUnderTheFingers() {
        let anchor = CGPoint(x: 300, y: 600)
        let next = ModulaAnchoredZoom.pinch(base: .identity, magnification: 2,
                                            anchor: anchor, size: page, maximum: 4)
        XCTAssertEqual(next.scale, 2)
        XCTAssertEqual(next.offset, CGSize(width: -100, height: -200))
        assertAnchored(.identity, next, anchor: anchor, size: page)
    }

    /// The find itself: a second pinch on a committed, off-centre
    /// transform. At magnification 1 it is the base, exactly; as it
    /// travels, its own anchor stays put. Centre scaling with the old
    /// offset failed both.
    func testSecondPinchDoesNotJump() {
        let committed = ModulaAnchoredZoom.pinch(
            base: .identity, magnification: 2,
            anchor: CGPoint(x: 300, y: 600), size: page, maximum: 4)
        let anchor = CGPoint(x: 250, y: 500)
        XCTAssertEqual(
            ModulaAnchoredZoom.pinch(base: committed, magnification: 1,
                                     anchor: anchor, size: page, maximum: 4),
            committed)
        let next = ModulaAnchoredZoom.pinch(base: committed, magnification: 1.5,
                                            anchor: anchor, size: page, maximum: 4)
        XCTAssertEqual(next.scale, 3)
        XCTAssertEqual(next.offset, CGSize(width: -175, height: -350))
        assertAnchored(committed, next, anchor: anchor, size: page)
        // And back out again from there, still anchored.
        let back = ModulaAnchoredZoom.pinch(base: next, magnification: 0.5,
                                            anchor: anchor, size: page, maximum: 4)
        XCTAssertEqual(back.scale, 1.5)
        assertAnchored(next, back, anchor: anchor, size: page)
    }

    /// Clamp before translation: a wild magnification lands at the
    /// 4x anchor, not at an unclamped translation squeezed into the
    /// edges afterwards (which would be -600 here, not -300).
    func testScaleClampsBeforeTranslation() {
        let next = ModulaAnchoredZoom.pinch(
            base: .identity, magnification: 100,
            anchor: CGPoint(x: 300, y: 400), size: page, maximum: 4)
        XCTAssertEqual(next.scale, 4)
        XCTAssertEqual(next.offset.width, -300)
        assertAnchored(.identity, next, anchor: CGPoint(x: 300, y: 400), size: page)
        // Below 1x there is nowhere to be: identity, no stranded offset.
        let out = ModulaAnchoredZoom.pinch(
            base: .init(scale: 2, offset: CGSize(width: -100, height: -200)),
            magnification: 0.01, anchor: CGPoint(x: 300, y: 600),
            size: page, maximum: 4)
        XCTAssertEqual(out, .identity)
        XCTAssertEqual(ModulaAnchoredZoom.clampedScale(.nan, minimum: 1, maximum: 4), 1)
        XCTAssertEqual(
            ModulaAnchoredZoom.clampedOffset(CGSize(width: 999, height: -999), scale: 2, size: page),
            CGSize(width: 200, height: -400))
    }

    /// Buttons and double tap reach only what a pinch can: a centre
    /// step keeps the middle, a tapped point stays under the finger,
    /// and the ceiling is the gesture's ceiling.
    func testButtonAndDoubleTapZoomShareTheMaths() {
        let base = ModulaAnchoredZoom.Transform(scale: 2, offset: CGSize(width: -100, height: -200))
        let stepped = ModulaAnchoredZoom.zoom(base: base, to: 3, size: page, maximum: 4)
        XCTAssertEqual(stepped.offset, CGSize(width: -150, height: -300))
        assertAnchored(base, stepped, anchor: CGPoint(x: 200, y: 400), size: page)
        let tapped = ModulaAnchoredZoom.zoom(
            base: .identity, to: 2.2, anchor: CGPoint(x: 300, y: 600),
            size: page, maximum: 4)
        assertAnchored(.identity, tapped, anchor: CGPoint(x: 300, y: 600), size: page)
        XCTAssertEqual(ModulaAnchoredZoom.zoom(base: base, to: 99, size: page, maximum: 4).scale, 4)
        // An unlaid-out page scales without inventing a translation.
        XCTAssertEqual(
            ModulaAnchoredZoom.pinch(base: base, magnification: 1.5, anchor: .zero,
                                     size: .zero, maximum: 4).offset,
            base.offset)
    }

    func testLightTableAnchorMapsBackIntoOnePane() {
        let pane = CGSize(width: 200, height: 344)
        XCTAssertEqual(ModulaLightTableMath.imageSize(pane: pane),
                       CGSize(width: 200, height: 300))
        // Second pane, past the gap: the same pane point as its twin.
        XCTAssertEqual(
            ModulaLightTableMath.anchor(location: CGPoint(x: 258, y: 120), pane: pane,
                                        blinking: false, spacing: 8),
            CGPoint(x: 50, y: 120))
        XCTAssertEqual(
            ModulaLightTableMath.anchor(location: CGPoint(x: 50, y: 120), pane: pane,
                                        blinking: false, spacing: 8),
            CGPoint(x: 50, y: 120))
        // The title row and the gap clamp to the photo, never outside it.
        XCTAssertEqual(
            ModulaLightTableMath.anchor(location: CGPoint(x: 204, y: 999), pane: pane,
                                        blinking: false, spacing: 8).y,
            300)
        // Blink is one full pane: no second-pane subtraction.
        XCTAssertEqual(
            ModulaLightTableMath.anchor(location: CGPoint(x: 258, y: 120),
                                        pane: CGSize(width: 408, height: 344),
                                        blinking: true, spacing: 8).x,
            258)
    }
}
