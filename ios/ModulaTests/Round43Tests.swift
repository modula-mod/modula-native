import XCTest
@testable import Modula

@MainActor
final class Round43Tests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        c.firstWeekday = 2
        return c
    }

    func testGridShapeAndCounts() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))! // Monday
        let dates = [
            now,
            now.addingTimeInterval(-3600),
            now.addingTimeInterval(-86_400 * 3),
            now.addingTimeInterval(-86_400 * 200), // outside the window
        ]
        let grid = ProfileActivity.build(dates: dates, now: now, calendar: calendar)
        XCTAssertEqual(grid.counts.count, ProfileActivity.weeks)
        XCTAssertTrue(grid.counts.allSatisfy { $0.count == 7 })
        XCTAssertEqual(grid.total, 3)
        XCTAssertEqual(grid.activeDays, 2)
        XCTAssertEqual(grid.maxPerDay, 2)
        // Today (Monday) is the first day of the last column.
        XCTAssertEqual(grid.counts[ProfileActivity.weeks - 1][0], 2)
    }

    func testLevels() {
        XCTAssertEqual(ProfileActivity.level(0, max: 5), 0)
        XCTAssertEqual(ProfileActivity.level(1, max: 4), 1)
        XCTAssertEqual(ProfileActivity.level(4, max: 4), 4)
        XCTAssertEqual(ProfileActivity.level(3, max: 0), 0)
    }

    func testWeekTotalsMatchDrawnCounts() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
        let grid = ProfileActivity.build(dates: [now, now.addingTimeInterval(-86_400 * 3), now.addingTimeInterval(-86_400 * 10)],
                                         now: now, calendar: calendar)
        XCTAssertEqual(grid.weekTotals.count, ProfileActivity.weeks)
        XCTAssertEqual(grid.weekTotals.reduce(0, +), grid.total)
        XCTAssertEqual(grid.weekTotals.last, 1)
    }

    func testMemoReturnsSameGrid() {
        let posts: [(id: String, createdAt: Date)] = [("a", .now), ("b", .now), ("c", .now.addingTimeInterval(-86_400))]
        let first = ProfileActivity.grid(for: "p1", posts: posts)
        let second = ProfileActivity.grid(for: "p1", posts: posts)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.total, 3)
    }
}
