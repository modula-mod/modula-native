import XCTest
@testable import Modula

@MainActor
final class Round28Tests: XCTestCase {
    func testDaySymbols() {
        XCTAssertEqual(MessageDaySymbol.symbol(for: "Today 14:32"), "clock")
        XCTAssertEqual(MessageDaySymbol.symbol(for: "Yesterday 09:10"), "clock.arrow.circlepath")
        XCTAssertEqual(MessageDaySymbol.symbol(for: "Monday 18:00"), "calendar")
        XCTAssertEqual(MessageDaySymbol.symbol(for: "3 Nov 12:00"), "calendar")
    }

    func testTimelineLabelsMatchSymbols() {
        let now = Date()
        let label = MessageTimeline.label(for: now, now: now)
        XCTAssertEqual(MessageDaySymbol.symbol(for: label), "clock")
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        XCTAssertEqual(MessageDaySymbol.symbol(for: MessageTimeline.label(for: yesterday, now: now)), "clock.arrow.circlepath")
    }
}
