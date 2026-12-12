import XCTest
@testable import Modula

final class Round20Tests: XCTestCase {
    func testHeldRampKeepsFullStrengthThenEasesOut() {
        let base = ModulaEdgeBlurRamp.materialStops()
        XCTAssertEqual(ModulaEdgeBlurRamp.held(base, solid: 0), base, "no hold leaves the ramp untouched")
        let held = ModulaEdgeBlurRamp.held(base, solid: 0.45)
        XCTAssertEqual(held.first, ModulaEdgeBlurRamp.Stop(location: 0, opacity: 1))
        XCTAssertEqual(held[1].location, 0.45, accuracy: 0.0001)
        XCTAssertEqual(held[1].opacity, 1)
        XCTAssertEqual(held.last?.location ?? 0, 1, accuracy: 0.0001)
        XCTAssertEqual(held.last?.opacity ?? 1, 0, accuracy: 0.0001)
        for (a, b) in zip(held, held.dropFirst()) {
            XCTAssertLessThanOrEqual(a.location, b.location)
            XCTAssertLessThanOrEqual(b.opacity, a.opacity)
        }
        // Out-of-range holds are clamped, never producing locations past 1.
        XCTAssertTrue(ModulaEdgeBlurRamp.held(base, solid: 3).allSatisfy { $0.location <= 1.0001 })
    }

    func testSharedConstantsMovedOverUnchanged() {
        XCTAssertEqual(ModulaEdgeBlur.restingFade, 34)
        XCTAssertEqual(ModulaEdgeBlur.pinnedShelfExtent, 84)
    }
}
