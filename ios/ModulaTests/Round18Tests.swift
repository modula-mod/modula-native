import XCTest
@testable import Modula

final class Round18Tests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }

    private func at(_ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h))!
    }

    func testWeekBucketsPutTodayLastAndDropOlderDays() {
        let now = at(30, 9)
        let counts = ActivityWeekBuckets.counts([at(30, 1), at(30, 8), at(29), at(24), at(23), at(1)], now: now, calendar: calendar)
        XCTAssertEqual(counts, [1, 0, 0, 0, 0, 1, 2])
        XCTAssertTrue(ActivityWeekBuckets.isWorthShowing(counts))
        XCTAssertFalse(ActivityWeekBuckets.isWorthShowing([0, 0, 0, 0, 0, 0, 5]), "one busy day isn't a trend")
        XCTAssertFalse(ActivityWeekBuckets.isWorthShowing([0, 0, 0, 0, 0, 1, 1]))
        XCTAssertEqual(ActivityWeekBuckets.fraction(0, max: 4), 0.06, accuracy: 0.0001)
        XCTAssertEqual(ActivityWeekBuckets.fraction(2, max: 4), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ActivityWeekBuckets.fraction(3, max: 0), 0.06, accuracy: 0.0001)
    }

    func testSearchHintsWrapBothWays() {
        let count = DiscoverSearchHints.words.count
        XCTAssertEqual(DiscoverSearchHints.word(at: 0), "people")
        XCTAssertEqual(DiscoverSearchHints.word(at: count), "people")
        XCTAssertEqual(DiscoverSearchHints.word(at: -1), DiscoverSearchHints.words.last)
    }

    func testFinaleGreetingAndRecap() {
        XCTAssertEqual(OnboardingFinaleCopy.greeting(name: "  Andy "), "Welcome, Andy!")
        XCTAssertEqual(OnboardingFinaleCopy.greeting(name: nil), "Welcome to Modula!")
        XCTAssertEqual(OnboardingFinaleCopy.greeting(name: " "), "Welcome to Modula!")
        let answers = OnboardingAnswers()
        let rows = OnboardingFinaleCopy.recap(answers: answers, molibooName: "Pip")
        XCTAssertEqual(rows.map(\.text), ["Your Moliboo will be born with your account"], "A0: a catalogue name is never your Moliboo")
    }
}


final class ActivityCompactLayoutTests: XCTestCase {
    /// Andrei, 2026-12-17: Activity wasted vertical space — four items
    /// filled the phone. These pin the compact measures the views draw
    /// with, so the screen cannot quietly grow back: the old row chrome
    /// was a 46 pt avatar in 10 pt padding (66 pt before any text), the
    /// section header a 30 pt glass pill under 22 pt of top spacing, and
    /// the grouped-updates disclosure a full 44 pt glass pill.
    func testRowChromeIsCompact() {
        XCTAssertEqual(ActivityLayoutMetrics.rowAvatarSize, 40)
        XCTAssertEqual(ActivityLayoutMetrics.rowVerticalPadding, 6)
        XCTAssertEqual(ActivityLayoutMetrics.rowChromeHeight, 52)
        XCTAssertLessThan(ActivityLayoutMetrics.rowChromeHeight, 46 + 10 * 2,
                          "a row's chrome must stay under the old 66 pt")
    }

    func testTextIndentAlignsWithAvatarPlusSpacing() {
        XCTAssertEqual(ActivityLayoutMetrics.rowTextIndent,
                       ActivityLayoutMetrics.rowAvatarSize + ActivityLayoutMetrics.rowSpacing)
        XCTAssertEqual(ActivityLayoutMetrics.rowTextIndent, 50)
    }

    func testRequestsRowIsSlimmerThanTheOldCard() {
        XCTAssertEqual(ActivityLayoutMetrics.requestsAvatarSize, 36)
        XCTAssertEqual(ActivityLayoutMetrics.requestsRowVerticalPadding, 8)
        XCTAssertLessThan(ActivityLayoutMetrics.requestsAvatarSize + ActivityLayoutMetrics.requestsRowVerticalPadding * 2,
                          46 + 12 * 2, "the entry is a slim row now, not the tall card")
    }

    func testSectionHeaderAndDisclosureAreTextSized() {
        XCTAssertEqual(ActivityLayoutMetrics.sectionHeaderMinHeight, 28)
        XCTAssertLessThan(ActivityLayoutMetrics.sectionHeaderTopSpacing, 22)
        XCTAssertEqual(ActivityLayoutMetrics.expanderMinHeight, 32)
        XCTAssertLessThan(ActivityLayoutMetrics.expanderMinHeight,
                          GeneratedDesignContract.Layout.minimumTouchTarget,
                          "the disclosure is a text button, not a full-height pill")
        XCTAssertEqual(ActivityLayoutMetrics.toggleMinHeight, 30)
    }

    func testChipBarCompactHeightAndEveryFilterSurvives() {
        XCTAssertEqual(ModulaSegmentedControl<ActivityChip>.minimumHeight(compact: true, accessibilitySize: false), 32)
        XCTAssertEqual(ModulaSegmentedControl<ActivityChip>.minimumHeight(compact: false, accessibilitySize: false), 36)
        XCTAssertEqual(ActivityChip.allCases.map(\.title),
                       ["All", "Mentions", "Replies", "Follows", "Reactions", "Reposts", "Modules", "Moliboos"],
                       "compacting the bar must not drop a filter")
    }
}
