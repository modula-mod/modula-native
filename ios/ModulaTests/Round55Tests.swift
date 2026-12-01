import XCTest
@testable import Modula

final class Round55Tests: XCTestCase {
    private func entry(_ path: String, _ date: Date, title: String? = nil) -> ModulaBrowserHistory.Entry {
        ModulaBrowserHistory.Entry(url: URL(string: "https://example.com/\(path)")!, title: title, visitedAt: date)
    }

    func testSectionsGroupByDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
        let entries = [
            entry("a", now.addingTimeInterval(-60)),
            entry("b", now.addingTimeInterval(-86_400)),
            entry("c", now.addingTimeInterval(-86_400 * 5)),
            entry("d", now.addingTimeInterval(-86_400 * 6)),
        ]
        let sections = ModulaBrowserHistory.sections(entries, now: now, calendar: calendar)
        XCTAssertEqual(sections.map(\.title), ["Today", "Yesterday", "Earlier"])
        XCTAssertEqual(sections.last?.entries.count, 2)
        XCTAssertEqual(ModulaBrowserHistory.sections([entries[2]], now: now, calendar: calendar).map(\.title), ["Earlier"])
    }

    func testDisplayTitleFallsBackToHost() {
        XCTAssertEqual(entry("x", .now).displayTitle, "example.com")
        XCTAssertEqual(entry("x", .now, title: "").displayTitle, "example.com")
        XCTAssertEqual(entry("x", .now, title: "Docs").displayTitle, "Docs")
    }
}
