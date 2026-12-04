import XCTest
@testable import Modula

/// Browser speed (glass morph): the entrance morph runs over the live web view
/// — a translucent glass veil whose strength peaks mid-morph and is zero at
/// rest — and the card grows out of the tapped LINK's rect (resolved at tap
/// time from the finger's touch-down point), falling back to the post frame
/// and then to the open rect when there is no tap origin. These tests pin the
/// morph math; the no-snapshot / live-page property is structural (no
/// `takeSnapshot` call remains in the browser) and is verified by the
/// simulator timing runs.
@MainActor
final class BrowserGlassMorphTests: XCTestCase {
    func testVeilOpacityIsZeroAtRest() {
        XCTAssertEqual(ModulaBrowserMorph.veilOpacity(progress: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(ModulaBrowserMorph.veilOpacity(progress: 1), 0, accuracy: 0.0001)
    }

    func testVeilOpacityPeaksMidMorph() {
        XCTAssertEqual(ModulaBrowserMorph.veilOpacity(progress: 0.5), 1, accuracy: 0.0001)
        // Halfway between rest and the peak: sin(pi/4).
        XCTAssertEqual(ModulaBrowserMorph.veilOpacity(progress: 0.25), 0.7071, accuracy: 0.0001)
        XCTAssertEqual(ModulaBrowserMorph.veilOpacity(progress: 0.75), 0.7071, accuracy: 0.0001)
    }

    func testVeilOpacityRisesThenFalls() {
        let early = ModulaBrowserMorph.veilOpacity(progress: 0.2)
        let mid = ModulaBrowserMorph.veilOpacity(progress: 0.5)
        let late = ModulaBrowserMorph.veilOpacity(progress: 0.8)
        XCTAssertLessThan(early, mid)
        XCTAssertLessThan(late, mid)
        XCTAssertGreaterThan(early, 0)
        XCTAssertGreaterThan(late, 0)
    }

    func testVeilOpacityClampsOutOfRangeProgress() {
        XCTAssertEqual(ModulaBrowserMorph.veilOpacity(progress: -0.5), 0, accuracy: 0.0001)
        XCTAssertEqual(ModulaBrowserMorph.veilOpacity(progress: 1.5), 0, accuracy: 0.0001)
    }

    func testLinkRectCentresOnTheTap() {
        // Tap at (200, 500) inside a 400x400 post starting at (0, 300).
        guard let rect = ModulaBrowserMorph.linkRect(
            around: CGPoint(x: 200, y: 500),
            in: CGRect(x: 0, y: 300, width: 400, height: 400)) else {
            XCTFail("linkRect returned nil for a tap inside the post")
            return
        }
        XCTAssertEqual(rect.width, 260, accuracy: 0.0001)
        XCTAssertEqual(rect.height, 32, accuracy: 0.0001)
        XCTAssertEqual(rect.midX, 200, accuracy: 0.0001)
        XCTAssertEqual(rect.midY, 500, accuracy: 0.0001)
    }

    func testLinkRectClampsInsideThePostFrame() {
        // Tap at the post's bottom-right corner: the rect stays inside the post.
        let post = CGRect(x: 0, y: 300, width: 400, height: 400)
        guard let rect = ModulaBrowserMorph.linkRect(around: CGPoint(x: 395, y: 695), in: post) else {
            XCTFail("linkRect returned nil for a tap inside the post")
            return
        }
        XCTAssertEqual(rect.minX, 140, accuracy: 0.0001)
        XCTAssertEqual(rect.maxX, post.maxX, accuracy: 0.0001)
        XCTAssertEqual(rect.minY, post.maxY - 32, accuracy: 0.0001)
        XCTAssertEqual(rect.maxY, post.maxY, accuracy: 0.0001)
    }

    func testLinkRectReturnsNilForDegenerateGeometry() {
        XCTAssertNil(ModulaBrowserMorph.linkRect(around: CGPoint(x: 200, y: 500), in: .zero))
        XCTAssertNil(ModulaBrowserMorph.linkRect(
            around: CGPoint(x: 9999, y: 9999),
            in: CGRect(x: 0, y: 300, width: 400, height: 400)))
    }

    func testCardRectStartsAtTheLinkAndEndsOpen() {
        let start = CGRect(x: 70, y: 600, width: 260, height: 32)
        let end = CGRect(x: 0, y: 0, width: 400, height: 700)
        XCTAssertEqual(ModulaBrowserMorph.cardRect(progress: 0, from: start, to: end), start)
        XCTAssertEqual(ModulaBrowserMorph.cardRect(progress: 1, from: start, to: end), end)
        let mid = ModulaBrowserMorph.cardRect(progress: 0.5, from: start, to: end)
        XCTAssertEqual(mid.midX, 200, accuracy: 0.0001)
        XCTAssertEqual(mid.midY, 483, accuracy: 0.0001)
        XCTAssertEqual(mid.width, 330, accuracy: 0.0001)
        XCTAssertEqual(mid.height, 366, accuracy: 0.0001)
    }

    func testCardRectClampsProgress() {
        let start = CGRect(x: 70, y: 600, width: 260, height: 32)
        let end = CGRect(x: 0, y: 0, width: 400, height: 700)
        XCTAssertEqual(ModulaBrowserMorph.cardRect(progress: -1, from: start, to: end), start)
        XCTAssertEqual(ModulaBrowserMorph.cardRect(progress: 2, from: start, to: end), end)
    }

    func testBottomBarOpacityStaysHiddenWhileMorphing() {
        XCTAssertEqual(ModulaBrowserMorph.bottomBarOpacity(progress: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(ModulaBrowserMorph.bottomBarOpacity(progress: 0.5), 0, accuracy: 0.0001)
        XCTAssertEqual(ModulaBrowserMorph.bottomBarOpacity(progress: 0.85), 0, accuracy: 0.0001)
    }

    func testBottomBarOpacityFadesInAtTheEnd() {
        XCTAssertEqual(ModulaBrowserMorph.bottomBarOpacity(progress: 1), 1, accuracy: 0.0001)
        let mid = ModulaBrowserMorph.bottomBarOpacity(progress: 0.925)
        XCTAssertGreaterThan(mid, 0)
        XCTAssertLessThan(mid, 1)
    }

    func testShouldMorphNeedsMotionTransparencyAndRealGlass() {
        XCTAssertTrue(ModulaBrowserMorph.shouldMorph(calm: false, reduceTransparency: false, lighterGlass: false))
        XCTAssertFalse(ModulaBrowserMorph.shouldMorph(calm: true, reduceTransparency: false, lighterGlass: false))
        XCTAssertFalse(ModulaBrowserMorph.shouldMorph(calm: false, reduceTransparency: true, lighterGlass: false))
        XCTAssertFalse(ModulaBrowserMorph.shouldMorph(calm: false, reduceTransparency: false, lighterGlass: true))
        XCTAssertFalse(ModulaBrowserMorph.shouldMorph(calm: true, reduceTransparency: true, lighterGlass: true))
    }
}
