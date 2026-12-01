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
        var answers = OnboardingAnswers()
        XCTAssertEqual(OnboardingFinaleCopy.recap(answers: answers, molibooName: nil).count, 0)
        answers.ageRange = "25–34"
        answers.source = "From a friend"
        let rows = OnboardingFinaleCopy.recap(answers: answers, molibooName: "Pip")
        XCTAssertEqual(rows.map(\.text), ["Pip is your Moliboo", "Age 25–34", "Found us on From a friend"])
    }
}
