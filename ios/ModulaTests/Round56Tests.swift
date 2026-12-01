import XCTest
@testable import Modula

final class Round56Tests: XCTestCase {
    private let london = TimeZone(identifier: "Europe/London")!

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = london
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testISOWeek() {
        let info = BoardWeekInfo.info(for: date(2026, 11, 30), timeZone: london)   // Monday
        XCTAssertEqual(info.week, 49)
        XCTAssertEqual(info.dayOfWeek, 1)
        XCTAssertEqual(info.weeksLeft, 4)
        XCTAssertEqual(BoardWeekInfo.info(for: date(2026, 12, 6), timeZone: london).dayOfWeek, 7) // Sunday
    }

    func testWeeksInYear() {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = london
        XCTAssertEqual(BoardWeekInfo.weeksInYear(2026, calendar: iso), 53)
        XCTAssertEqual(BoardWeekInfo.weeksInYear(2025, calendar: iso), 52)
    }

    func testDaysSince() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = london
        XCTAssertEqual(BoardDaysSince.days(since: date(2026, 11, 1), now: date(2026, 11, 30), calendar: c), 29)
        XCTAssertEqual(BoardDaysSince.days(since: date(2026, 12, 5), now: date(2026, 11, 30), calendar: c), 0)
    }

    func testKindsRegistered() {
        XCTAssertTrue(BoardWidgetKind.allCases.contains(.weekNumber))
        XCTAssertEqual(BoardWidgetKind.daysSince.category, .time)
    }
}
