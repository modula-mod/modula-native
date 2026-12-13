import XCTest
@testable import Modula

/// Together (2026-12-13): real facts only, rituals fenced by rest, a
/// keepsake shelf that invents no date, and a game with no RNG and no
/// fail state.
final class MolibooTogetherTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testCareTodayIsOnlyTodaysRealRecords() {
        var life = MolibooLifeState()
        life.lastUsed = ["bath": date(2026, 12, 13, 9),
                         "feed": date(2026, 12, 12, 9),
                         "dance": date(2026, 12, 13, 18)]
        XCTAssertEqual(MolibooTogetherFacts.careToday(life: life, now: date(2026, 12, 13), calendar: calendar),
                       [.bath, .dance])
        XCTAssertTrue(MolibooTogetherFacts.careToday(life: MolibooLifeState(), now: date(2026, 12, 13),
                                                     calendar: calendar).isEmpty)
    }

    func testTeaseIsSilenceWithoutCareAndNeverGuilt() {
        XCTAssertNil(MolibooTogetherFacts.tease(careToday: []))
        for action in MolibooCareAction.allCases {
            let line = MolibooTogetherFacts.tease(careToday: [action]) ?? ""
            XCTAssertFalse(line.isEmpty, action.rawValue)
            for banned in ["miss", "forgot", "sad", "jealous", "streak", "decay", "buy"] {
                XCTAssertFalse(line.lowercased().contains(banned), line)
            }
        }
    }

    func testRitualsYieldToRest() {
        XCTAssertEqual(MolibooTinyRitual.offered(period: .morning, quiet: false, focusPosture: false, resting: false),
                       .morningStretch)
        XCTAssertEqual(MolibooTinyRitual.offered(period: .night, quiet: false, focusPosture: false, resting: false),
                       .nightBreathing)
        for period in MolibooTimeOfDay.allCases {
            XCTAssertNil(MolibooTinyRitual.offered(period: period, quiet: true, focusPosture: false, resting: false))
            XCTAssertNil(MolibooTinyRitual.offered(period: period, quiet: false, focusPosture: true, resting: false))
            XCTAssertNil(MolibooTinyRitual.offered(period: period, quiet: false, focusPosture: false, resting: true))
        }
    }

    func testDaysAndAnniversariesFromRealGenesisOnly() {
        XCTAssertNil(MolibooTogetherFacts.daysTogether(bornAt: nil, now: date(2026, 12, 13), calendar: calendar))
        XCTAssertNil(MolibooTogetherFacts.daysTogether(bornAt: date(2027, 1, 1), now: date(2026, 12, 13), calendar: calendar))
        XCTAssertEqual(MolibooTogetherFacts.daysTogether(bornAt: date(2026, 12, 3), now: date(2026, 12, 13), calendar: calendar), 10)
        // 29 February keeps 28 February in a non-leap year, as celebrations state.
        let leap = MolibooTogetherFacts.anniversary(bornAt: date(2024, 2, 29), years: 1, calendar: calendar)
        XCTAssertEqual(leap.map { calendar.dateComponents([.year, .month, .day], from: $0) },
                       DateComponents(year: 2025, month: 2, day: 28))
        let next = MolibooTogetherFacts.nextAnniversary(bornAt: date(2025, 12, 13), now: date(2026, 12, 13), calendar: calendar)
        XCTAssertEqual(next?.years, 2, "today is here, not next")
    }

    func testKeepsakesInventNothing() {
        XCTAssertTrue(MolibooKeepsakeShelf.build(
            personalName: nil, bornAt: nil, certificateID: nil, certificateIssuedAt: nil,
            totalCareDays: nil, wornNames: [], now: date(2026, 12, 13)).isEmpty)

        let shelf = MolibooKeepsakeShelf.build(
            personalName: "Luna", bornAt: date(2024, 12, 1), certificateID: "MLB-CERT-1",
            certificateIssuedAt: nil, totalCareDays: 30, wornNames: ["Scarf"],
            now: date(2026, 12, 13))
        XCTAssertEqual(shelf.map(\.id),
                       ["genesis", "anniversary-1", "anniversary-2", "certificate", "named",
                        "care-1", "care-7", "care-30", "look-now"])
        // No known date, no shown date.
        XCTAssertNil(shelf.first { $0.id == "named" }?.date)
        XCTAssertNil(shelf.first { $0.id == "certificate" }?.date)
        XCTAssertNil(shelf.first { $0.id == "care-30" }?.date)
        XCTAssertNotNil(shelf.first { $0.id == "genesis" }?.date)
        // A threshold not reached is not a keepsake; an unknown total claims none.
        XCTAssertFalse(shelf.contains { $0.id == "care-90" })
        XCTAssertTrue(MolibooKeepsakeShelf.build(
            personalName: nil, bornAt: nil, certificateID: nil, certificateIssuedAt: nil,
            totalCareDays: nil, wornNames: [], now: date(2026, 12, 13)).isEmpty)
    }

    func testSparkleGameIsDeterministicAndCannotBeLost() {
        XCTAssertEqual((0..<9).map(MolibooSparkleGame.target), MolibooSparkleGame.positions)
        XCTAssertEqual(Set(MolibooSparkleGame.positions), Set(0..<9))
        XCTAssertEqual(MolibooSparkleGame.target(round: 9), MolibooSparkleGame.target(round: 0))
        XCTAssertEqual(MolibooSparkleGame.distance(0, 8), 4)
        for guess in 0..<9 {
            let hint = MolibooSparkleGame.hint(guess: guess, target: 4).lowercased()
            for banned in ["lost", "fail", "wrong", "game over", "prize"] {
                XCTAssertFalse(hint.contains(banned), hint)
            }
        }
    }

    func testPhotoPosesAreRealRigClips() {
        XCTAssertEqual(MolibooPhotoPose.allCases.map(\.rawValue), ["smile", "laugh", "shy", "sleepy"])
    }
}
