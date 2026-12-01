import XCTest
@testable import Modula

@MainActor
final class Round40Tests: XCTestCase {
    private var gregorian: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        c.firstWeekday = 2 // Monday
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        gregorian.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testNewKindsRegistered() {
        XCTAssertTrue(BoardWidgetKind.allCases.contains(.month))
        XCTAssertTrue(BoardWidgetKind.allCases.contains(.weekend))
        XCTAssertEqual(BoardWidgetKind.month.category, .time)
        XCTAssertEqual(BoardWidgetKind.month.defaultSize, .large)
        XCTAssertEqual(BoardWidgetKind.weekend.defaultSize, .small)
    }

    func testMonthGridNovember2026() {
        // 1 Nov 2026 is a Sunday: with Monday first there are 6 blanks before it.
        let grid = BoardMonth.build(for: date(2026, 11, 30), calendar: gregorian)
        XCTAssertEqual(grid.cells.count % 7, 0)
        XCTAssertEqual(grid.cells.prefix(6).allSatisfy { $0.day == nil }, true)
        XCTAssertEqual(grid.cells[6].day, 1)
        XCTAssertTrue(grid.cells[6].isWeekend)
        XCTAssertEqual(grid.cells.compactMap(\.day).count, 30)
        XCTAssertEqual(grid.cells.filter(\.isToday).map(\.day), [30])
        XCTAssertEqual(grid.weekdaySymbols.count, 7)
        let week = BoardMonth.currentWeek(in: grid)
        XCTAssertEqual(week.count, 7)
        XCTAssertTrue(week.contains { $0.isToday })
    }

    func testWeekendProgress() {
        // Monday noon: 12 of 120 hours done.
        let monday = BoardWeekend.progress(at: date(2026, 11, 30), calendar: gregorian)
        XCTAssertFalse(monday.isWeekend)
        XCTAssertEqual(monday.fraction, 0.1, accuracy: 0.01)
        XCTAssertEqual(monday.remaining, 108 * 3600, accuracy: 60)
        let saturday = BoardWeekend.progress(at: date(2026, 12, 5), calendar: gregorian)
        XCTAssertTrue(saturday.isWeekend)
        XCTAssertEqual(saturday.fraction, 1)
    }

    func testRemainingText() {
        XCTAssertEqual(BoardWeekend.remainingText(108 * 3600), "4d 12h")
        XCTAssertEqual(BoardWeekend.remainingText(48 * 3600), "2d")
        XCTAssertEqual(BoardWeekend.remainingText(5 * 3600), "5h")
        XCTAssertEqual(BoardWeekend.remainingText(30), "1m")
    }
}
