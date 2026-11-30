import XCTest
@testable import Modula

final class Round16Tests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testMoodLogSetsTogglesAndBuildsTheWeek() {
        let today = day(2026, 11, 30)
        var raw = BoardMoodLog.setting(.great, on: today, in: "", calendar: calendar)
        XCTAssertEqual(BoardMoodLog.decode(raw)["2026-11-30"], .great)
        raw = BoardMoodLog.setting(.low, on: day(2026, 11, 28), in: raw, calendar: calendar)
        let week = BoardMoodLog.week(raw, endingOn: today, calendar: calendar)
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.last?.mood, .great)
        XCTAssertEqual(week[4].mood, .low)
        XCTAssertNil(week[0].mood)
        // Tapping today's mood again clears it.
        raw = BoardMoodLog.setting(.great, on: today, in: raw, calendar: calendar)
        XCTAssertNil(BoardMoodLog.decode(raw)["2026-11-30"])
    }

    func testMoodLogKeepsAboutAMonth() {
        var raw = ""
        for offset in 0..<40 {
            raw = BoardMoodLog.setting(.good, on: calendar.date(byAdding: .day, value: offset, to: day(2026, 1, 1))!, in: raw, calendar: calendar)
        }
        XCTAssertEqual(BoardMoodLog.decode(raw).count, BoardMoodLog.keepDays)
        XCTAssertNil(BoardMoodLog.decode(raw)["2026-01-01"], "oldest days drop off first")
    }

    func testMoodMapsToA2DMolibooMood() {
        XCTAssertEqual(BoardMood.great.mascotMood, .celebrate)
        XCTAssertEqual(BoardMood.rough.mascotMood, .sad)
        XCTAssertFalse(BoardMood.allCases.contains { $0.companionLine.isEmpty })
    }

    func testTallyKeepsSeparateCountsPerWidgetAndDropsZero() {
        var raw = BoardTallyStore.setting("a", to: 3, in: "")
        raw = BoardTallyStore.setting("b", to: 7, in: raw)
        XCTAssertEqual(BoardTallyStore.count("a", in: raw), 3)
        XCTAssertEqual(BoardTallyStore.count("b", in: raw), 7)
        raw = BoardTallyStore.setting("a", to: 0, in: raw)
        XCTAssertEqual(BoardTallyStore.count("a", in: raw), 0)
        XCTAssertFalse(raw.contains("a="))
        XCTAssertEqual(BoardTallyStore.count("b", in: raw), 7)
    }

    func testNewBoardWidgetsAreListedWithSizesAndCategories() {
        XCTAssertTrue(BoardWidgetKind.allCases.contains(.mood))
        XCTAssertTrue(BoardWidgetKind.allCases.contains(.tally))
        XCTAssertEqual(BoardWidgetKind.mood.defaultSize, .medium)
        XCTAssertEqual(BoardWidgetKind.tally.defaultSize, .small)
        XCTAssertEqual(BoardWidgetKind.mood.category, .wellbeing)
        XCTAssertEqual(BoardWidgetKind.tally.category, .productivity)
        XCTAssertFalse(BoardWidgetKind.mood.isGated)
    }

    func testHapticSamplesAreUnique() {
        let ids = SettingsHapticsPreview.samples.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ids.count, 6)
    }

    func testCollapsedFadeOnlyWhenActive() {
        XCTAssertLessThan(PostCollapsedFade.fadeStart, 1)
        XCTAssertGreaterThan(PostCollapsedFade.endOpacity, 0)
    }
}
