import XCTest
import SwiftUI
import MediaPlayer
@testable import Modula

final class Round19Tests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testEdgeBlurRampsFromFullToZeroWithNoHardEdge() {
        for index in 0..<ModulaEdgeBlurRamp.layers {
            let stops = ModulaEdgeBlurRamp.layerStops(index)
            XCTAssertEqual(stops.first?.opacity, 1)
            XCTAssertEqual(stops.first?.location, 0)
            XCTAssertEqual(stops.last?.opacity ?? 1, 0, accuracy: 0.0001)
            XCTAssertEqual(stops.last?.location ?? 0, ModulaEdgeBlurRamp.reach[index], accuracy: 0.0001)
            // Monotonic and smooth: no step bigger than a quarter of the range between samples.
            for (a, b) in zip(stops, stops.dropFirst()) {
                XCTAssertLessThanOrEqual(b.opacity, a.opacity)
                XCTAssertLessThan(a.opacity - b.opacity, 0.25)
            }
        }
        XCTAssertEqual(ModulaEdgeBlurRamp.reach, ModulaEdgeBlurRamp.reach.sorted(by: >), "each layer reaches less far in")
        XCTAssertEqual(ModulaEdgeBlurRamp.tintStops.last?.opacity ?? 1, 0, accuracy: 0.0001)
        XCTAssertEqual(ModulaEdgeBlurRamp.solidStops.last?.opacity, 0)
        XCTAssertEqual(ModulaEdgeBlurRamp.smoothstep(-1), 0)
        XCTAssertEqual(ModulaEdgeBlurRamp.smoothstep(2), 1)
    }

    func testBoardEdgesAndWallpaperTone() {
        XCTAssertNil(BoardWallpaper.edgeTint("none"))
        XCTAssertNotNil(BoardWallpaper.edgeTint("spectral"))
        XCTAssertNotNil(BoardWallpaper.edgeTint("mesh.nebula"))
        XCTAssertNotNil(BoardWallpaper.edgeTint("aurora"))
        XCTAssertGreaterThan(BoardEdges.bottomClearance(safeBottom: 80, pages: 2), BoardEdges.bottomClearance(safeBottom: 80, pages: 1),
                             "room for the page dots so labels never sit under them")
    }

    func testNewWidgetKindsAndUngatedSources() {
        XCTAssertEqual(BoardWidgetKind.sticky.defaultSize, .small)
        XCTAssertEqual(BoardWidgetKind.nextEvent.defaultSize, .medium)
        XCTAssertEqual(BoardWidgetKind.sticky.category, .productivity)
        XCTAssertEqual(BoardWidgetKind.nextEvent.category, .time)
        XCTAssertTrue(BoardWidgetKind.weather.isGated)
        XCTAssertFalse(BoardWidgetKind.photos.isGated)
        XCTAssertFalse(BoardWidgetKind.nowPlaying.isGated)
        XCTAssertEqual(BoardStickyPaper.tilt(for: "abc"), BoardStickyPaper.tilt(for: "abc"))
        for id in ["a", "bb", "widget-123", ""] { XCTAssertLessThanOrEqual(abs(BoardStickyPaper.tilt(for: id)), 1.6) }
    }

    func testMemoriesPickSameDayInEarlierYears() {
        let now = date(2026, 11, 30)
        let dates = [date(2026, 11, 30), date(2025, 12, 2), date(2023, 11, 30), date(2024, 6, 1)]
        let pick = BoardMemories.pick(dates, now: now, calendar: calendar)
        XCTAssertEqual(pick?.index, 2, "exact day wins over two days off, and this year never counts")
        XCTAssertEqual(pick?.yearsAgo, 3)
        XCTAssertNil(BoardMemories.pick([date(2024, 6, 1)], now: now, calendar: calendar))
        XCTAssertEqual(BoardMemories.caption(yearsAgo: 1), "1 year ago")
        XCTAssertEqual(BoardMemories.caption(yearsAgo: 4), "4 years ago")
        XCTAssertEqual(pick?.distance, 0)
        // A photo two days off is this week, never "On this day".
        let near = BoardMemories.pick([date(2025, 12, 2)], now: now, calendar: calendar)
        XCTAssertEqual(near?.distance, 2)
        XCTAssertEqual(BoardMemories.heading(distance: 0), "On this day")
        XCTAssertEqual(BoardMemories.heading(distance: 2), "This week")
        XCTAssertEqual(BoardNowPlayingModel.access(for: .denied), .denied)
        XCTAssertEqual(BoardNowPlayingModel.access(for: .notDetermined), .unknown)
        XCTAssertEqual(BoardNowPlayingModel.access(for: .authorized), .granted)
    }

    func testNextEventPickingAndRelativeTime() {
        let now = date(2026, 11, 30, 9, 0)
        typealias U = BoardCalendarModel.Upcoming
        let allDay = U(title: "Holiday", start: date(2026, 11, 30, 0), end: date(2026, 12, 1, 0), isAllDay: true, calendarColor: .red, location: nil)
        let standup = U(title: "Standup", start: date(2026, 11, 30, 9, 30), end: date(2026, 11, 30, 9, 45), isAllDay: false, calendarColor: .blue, location: nil)
        let past = U(title: "Gym", start: date(2026, 11, 30, 7), end: date(2026, 11, 30, 8), isAllDay: false, calendarColor: .green, location: nil)
        XCTAssertEqual(BoardCalendarModel.pickNext([allDay, standup, past], now: now)?.title, "Standup")
        XCTAssertEqual(BoardCalendarModel.pickNext([allDay, past], now: now)?.title, "Holiday")
        XCTAssertNil(BoardCalendarModel.pickNext([past], now: now))
        XCTAssertEqual(BoardCalendarModel.relative(standup, now: now, calendar: calendar), "in 30 min")
        XCTAssertEqual(BoardCalendarModel.relative(allDay, now: now, calendar: calendar), "Today")
        let later = U(title: "Lunch", start: date(2026, 11, 30, 12), end: date(2026, 11, 30, 13), isAllDay: false, calendarColor: .blue, location: nil)
        XCTAssertEqual(BoardCalendarModel.relative(later, now: now, calendar: calendar), "in 3 h")
        let tomorrow = U(title: "Call", start: date(2026, 12, 1, 9), end: date(2026, 12, 1, 10), isAllDay: false, calendarColor: .blue, location: nil)
        XCTAssertTrue(BoardCalendarModel.relative(tomorrow, now: now, calendar: calendar).hasPrefix("Tomorrow"))
    }
}
