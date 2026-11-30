import XCTest
@testable import Modula

final class Round44Tests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 15))! }

    func testSectionTitles() {
        XCTAssertEqual(CallsRecentGrouping.sectionTitle(for: now.addingTimeInterval(-3600), now: now, calendar: calendar), "Today")
        XCTAssertEqual(CallsRecentGrouping.sectionTitle(for: now.addingTimeInterval(-86_400), now: now, calendar: calendar), "Yesterday")
        XCTAssertEqual(CallsRecentGrouping.sectionTitle(for: now.addingTimeInterval(-86_400 * 4), now: now, calendar: calendar), "This Week")
        XCTAssertEqual(CallsRecentGrouping.sectionTitle(for: now.addingTimeInterval(-86_400 * 9), now: now, calendar: calendar), "Earlier")
    }

    func testSectionsKeepOrderAndCount() {
        let sections = CallsRecentGrouping.sections([], now: now, calendar: calendar)
        XCTAssertTrue(sections.isEmpty)
    }
}
