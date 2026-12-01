import XCTest
@testable import Modula

@MainActor
final class Round29Tests: XCTestCase {
    func testNewKindsRegistered() {
        XCTAssertTrue(BoardWidgetKind.allCases.contains(.dice))
        XCTAssertTrue(BoardWidgetKind.allCases.contains(.moonPhase))
        XCTAssertEqual(BoardWidgetKind.dice.category, .fun)
        XCTAssertEqual(BoardWidgetKind.moonPhase.defaultSize, .small)
        XCTAssertEqual(BoardWidgetKind.dice.title, "Dice")
    }

    func testDicePips() {
        for value in 1...6 { XCTAssertEqual(BoardDice.pips(value).count, value) }
        var rng = SystemRandomNumberGenerator()
        let rolled = BoardDice.roll(count: 2, using: &rng)
        XCTAssertEqual(rolled.count, 2)
        XCTAssertTrue(rolled.allSatisfy { (1...6).contains($0) })
    }

    func testMoonReferenceIsNew() {
        let f = BoardMoon.fraction(at: BoardMoon.referenceNewMoon)
        XCTAssertEqual(f, 0, accuracy: 0.001)
        XCTAssertEqual(BoardMoon.name(f), "New Moon")
        XCTAssertEqual(BoardMoon.illumination(0.5), 1, accuracy: 0.0001)
    }

    func testMoonHalfCycleIsFull() {
        let full = BoardMoon.referenceNewMoon.addingTimeInterval(BoardMoon.synodicDays * 86_400 / 2)
        let f = BoardMoon.fraction(at: full)
        XCTAssertEqual(f, 0.5, accuracy: 0.001)
        XCTAssertEqual(BoardMoon.name(f), "Full Moon")
        XCTAssertEqual(BoardMoon.daysToFull(f), 0)
        XCTAssertEqual(BoardMoon.daysToFull(0.25), 7)
    }

    func testMoonBeforeReferenceWraps() {
        let f = BoardMoon.fraction(at: BoardMoon.referenceNewMoon.addingTimeInterval(-86_400))
        XCTAssertTrue(f > 0.9 && f < 1)
    }
}
