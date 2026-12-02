import XCTest
@testable import Modula

/// Browser speed (glass morph): the entrance morph runs over the live web view
/// — a translucent glass veil whose strength peaks mid-morph and is zero at
/// rest — and grows out of the tapped link's frame, falling back to the card
/// centre when there is no tap origin. These tests pin the morph math; the
/// no-snapshot / live-page property is structural (no `takeSnapshot` call
/// remains in the browser) and is verified by the simulator timing runs.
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

    func testAnchorTracksTheTappedLink() {
        // Post frame centred at (100, 400) on a 400x800 card.
        let anchor = ModulaBrowserMorph.anchor(
            originFrame: CGRect(x: 50, y: 300, width: 100, height: 200),
            size: CGSize(width: 400, height: 800))
        XCTAssertEqual(anchor.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(anchor.y, 0.5, accuracy: 0.0001)
    }

    func testAnchorClampsAnOffCardOrigin() {
        let anchor = ModulaBrowserMorph.anchor(
            originFrame: CGRect(x: -500, y: 2000, width: 100, height: 100),
            size: CGSize(width: 400, height: 800))
        XCTAssertEqual(anchor.x, 0, accuracy: 0.0001)
        XCTAssertEqual(anchor.y, 1, accuracy: 0.0001)
    }

    func testAnchorFallsBackToCentreWithoutAnOrigin() {
        let anchor = ModulaBrowserMorph.anchor(originFrame: nil, size: CGSize(width: 400, height: 800))
        XCTAssertEqual(anchor.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(anchor.y, 0.5, accuracy: 0.0001)
    }

    func testAnchorFallsBackToCentreForDegenerateSize() {
        let anchor = ModulaBrowserMorph.anchor(
            originFrame: CGRect(x: 10, y: 10, width: 100, height: 100),
            size: .zero)
        XCTAssertEqual(anchor.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(anchor.y, 0.5, accuracy: 0.0001)
    }

    func testShouldMorphNeedsMotionTransparencyAndRealGlass() {
        XCTAssertTrue(ModulaBrowserMorph.shouldMorph(calm: false, reduceTransparency: false, lighterGlass: false))
        XCTAssertFalse(ModulaBrowserMorph.shouldMorph(calm: true, reduceTransparency: false, lighterGlass: false))
        XCTAssertFalse(ModulaBrowserMorph.shouldMorph(calm: false, reduceTransparency: true, lighterGlass: false))
        XCTAssertFalse(ModulaBrowserMorph.shouldMorph(calm: false, reduceTransparency: false, lighterGlass: true))
        XCTAssertFalse(ModulaBrowserMorph.shouldMorph(calm: true, reduceTransparency: true, lighterGlass: true))
    }
}
