import XCTest
@testable import Modula

@MainActor
final class Round48Tests: XCTestCase {
    func testChecklistItemsParse() {
        XCTAssertEqual(BoardChecklistStore.items(from: " Milk \n\nRun\nCall mum\na\nb\nc"), ["Milk", "Run", "Call mum", "a", "b"])
        XCTAssertTrue(BoardChecklistStore.items(from: "  \n ").isEmpty)
    }

    func testChecklistToggleRoundTripsAndClearsDaily() {
        let today = Date()
        var raw = BoardChecklistStore.toggling(1, for: "w", in: "", daily: true, now: today)
        raw = BoardChecklistStore.toggling(3, for: "w", in: raw, daily: true, now: today)
        XCTAssertEqual(BoardChecklistStore.done("w", in: raw, daily: true, now: today), [1, 3])
        raw = BoardChecklistStore.toggling(1, for: "w", in: raw, daily: true, now: today)
        XCTAssertEqual(BoardChecklistStore.done("w", in: raw, daily: true, now: today), [3])
        let tomorrow = today.addingTimeInterval(86_400 * 1.5)
        XCTAssertTrue(BoardChecklistStore.done("w", in: raw, daily: true, now: tomorrow).isEmpty)
        XCTAssertEqual(BoardChecklistStore.done("w", in: raw, daily: false, now: tomorrow), [3])
    }

    func testDayLeftPhases() {
        let midnight = Calendar.current.startOfDay(for: .now)
        let early = BoardDayLeft.progress(at: midnight.addingTimeInterval(3 * 3600), startHour: 7, endHour: 23)
        XCTAssertEqual(early.phase, .before)
        let mid = BoardDayLeft.progress(at: midnight.addingTimeInterval(15 * 3600), startHour: 7, endHour: 23)
        XCTAssertEqual(mid.phase, .during)
        XCTAssertEqual(mid.fraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(BoardDayLeft.remainingText(mid.remaining), "8h")
        XCTAssertEqual(BoardDayLeft.progress(at: midnight.addingTimeInterval(23.5 * 3600), startHour: 7, endHour: 23).phase, .after)
    }

    func testNewKindsAreRegistered() {
        XCTAssertEqual(BoardWidgetKind.checklist.category, .productivity)
        XCTAssertEqual(BoardWidgetKind.dayLeft.category, .time)
        XCTAssertFalse(BoardWidgetKind.dayLeft.sizes.isEmpty)
    }
}
