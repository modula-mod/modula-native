import XCTest
@testable import Modula

@MainActor
final class Round30Tests: XCTestCase {
    func testRubberBandIsBoundedAndSigned() {
        XCTAssertEqual(ModulaBrowserSwipe.rubber(0), 0, accuracy: 0.001)
        XCTAssertGreaterThan(ModulaBrowserSwipe.rubber(70), 0)
        XCTAssertLessThan(ModulaBrowserSwipe.rubber(-70), 0)
        XCTAssertLessThan(ModulaBrowserSwipe.rubber(10_000), 28)
    }

    func testHintOpacityRamps() {
        XCTAssertEqual(ModulaBrowserSwipe.hintOpacity(20), 0)
        XCTAssertEqual(ModulaBrowserSwipe.hintOpacity(-70), 1)
        XCTAssertEqual(ModulaBrowserSwipe.hintOpacity(52.5), 0.5, accuracy: 0.001)
    }

    func testProgressSteps() {
        XCTAssertFalse(ModulaBrowserProgressStep.shouldPublish(old: 0.30, new: 0.31))
        XCTAssertTrue(ModulaBrowserProgressStep.shouldPublish(old: 0.30, new: 0.33))
        XCTAssertTrue(ModulaBrowserProgressStep.shouldPublish(old: 0.99, new: 1))
        XCTAssertFalse(ModulaBrowserProgressStep.shouldPublish(old: 1, new: 1))
        XCTAssertTrue(ModulaBrowserProgressStep.shouldPublish(old: 0.5, new: 0))
    }

    func testNeeds() {
        XCTAssertNil(MolibooNeed.top(hunger: 30, energy: 80, cleanliness: 80, mood: 80, asleep: false))
        XCTAssertEqual(MolibooNeed.top(hunger: 90, energy: 80, cleanliness: 80, mood: 80, asleep: false), .hungry)
        XCTAssertEqual(MolibooNeed.top(hunger: 70, energy: 5, cleanliness: 80, mood: 80, asleep: false), .sleepy)
        XCTAssertNil(MolibooNeed.top(hunger: 90, energy: 5, cleanliness: 5, mood: 5, asleep: true))
        XCTAssertEqual(MolibooNeed.top(hunger: 0, energy: 80, cleanliness: 80, mood: 10, asleep: false), .lonely)
    }
}
