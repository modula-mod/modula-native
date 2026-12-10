import XCTest
@testable import Modula

/// Moliboo Presence S4 — the greeting (Presence DESIGN §3; modula-goals
/// DESIGN §6.1): the pure line selector over real snapshots (S2's
/// server bonding state + the shipped goals DTOs + the device-recorded
/// last arrival), the silence rule, the precedence order, and the
/// frequency ledger.
///
/// Fixtures are built through `GoalDto.from` with the shipped server
/// contract's field names (api-contracts goals.ts §2.1), exactly as
/// GoalsTests does — the selector is tested against the real DTO
/// shapes, not stand-ins.
///
/// UNEXECUTED: written on the VPS, which has no Swift toolchain. They
/// are owed a run in the Thu/Fri Mac session together with the
/// compile-check (recorded in the Mac session pack, §7 second wave).
final class MolibooPresenceS4Tests: XCTestCase {

    // MARK: - Fixtures

    /// Fixed "now" for every test: Thursday 10 December 2026, midday UTC.
    private var now: Date { GoalISODate.parse("2026-12-10T12:00:00.000Z")! }

    private func date(_ iso: String) -> Date { GoalISODate.parse(iso)! }

    private func goal(id: String = "goal_1",
                      title: String = "Lisbon",
                      unit: String = "times",
                      target: Double = 4,
                      current: Double = 1,
                      percent: Int = 25,
                      progressUpdatedAt: String? = nil,
                      deadlineAt: String? = nil,
                      status: String = "active",
                      completedAt: String? = nil,
                      streak: Int = 0,
                      updatedAt: String = "2026-12-01T10:00:00.000Z") throws -> GoalDto {
        try XCTUnwrap(GoalDto.from(.object([
            "id": .string(id),
            "idempotencyKey": .string("goal-create-abc"),
            "title": .string(title),
            "unit": .string(unit),
            "targetAmount": .number(target),
            "currentAmount": .number(current),
            "progressPercent": .number(Double(percent)),
            "progressUpdatedAt": progressUpdatedAt.map(JSONValue.string) ?? .null,
            "deadlineAt": deadlineAt.map(JSONValue.string) ?? .null,
            "status": .string(status),
            "completedAt": completedAt.map(JSONValue.string) ?? .null,
            "streakCurrentDays": .number(Double(streak)),
            "version": .number(3),
            "createdAt": .string("2026-12-01T10:00:00.000Z"),
            "updatedAt": .string(updatedAt),
        ])))
    }

    private func bonding(totalCareDays: Int,
                         lastCareDate: String?,
                         bondLevel: Int) -> MolibooBondingState {
        MolibooBondingState(instanceId: "instance-1",
                            currentStreak: 3,
                            longestStreak: 9,
                            totalCareDays: totalCareDays,
                            totalCareActions: totalCareDays * 2,
                            lastCareDate: lastCareDate,
                            bondLevel: bondLevel)
    }

    private func input(bonding: MolibooBondingState? = nil,
                       active: [GoalDto]? = [],
                       completed: [GoalDto]? = [],
                       celebrated: Set<String>? = [],
                       lastArrival: Date? = nil) -> MolibooGreetingInput {
        MolibooGreetingInput(bonding: bonding,
                             activeGoals: active,
                             completedGoals: completed,
                             celebratedGoalIDs: celebrated,
                             lastArrivalAt: lastArrival,
                             now: now)
    }

    // MARK: - Silence (§3.2 — no true line, no line)

    func testSilenceWhenNoSignalsAtAll() {
        let result = MolibooGreetingSelector.line(for: input())
        XCTAssertNil(result)
        XCTAssertTrue(MolibooGreetingSelector.candidates(for: input()).isEmpty)
    }

    func testSilenceWhenGoalsExistButNothingTrueToSay() throws {
        // A real goal, honestly inert: no deadline, streak below the
        // threshold, progress last moved ten days ago. Care exists
        // but was five days ago and is below every milestone.
        let inert = try goal(progressUpdatedAt: "2026-11-30T10:00:00.000Z", streak: 1)
        let care = bonding(totalCareDays: 5, lastCareDate: "2026-12-05", bondLevel: 1)
        XCTAssertNil(MolibooGreetingSelector.line(for: input(bonding: care, active: [inert])))
    }

    func testSilenceWhenSourcesFailedToLoad() {
        // Every read failed (nil, not empty): nothing may be
        // approximated from nothing.
        let failed = MolibooGreetingInput(bonding: nil, activeGoals: nil, completedGoals: nil,
                                          celebratedGoalIDs: nil, lastArrivalAt: nil, now: now)
        XCTAssertNil(MolibooGreetingSelector.line(for: failed))
    }

    func testSilenceWhenCompletedGoalAlreadyCelebrated() throws {
        let done = try goal(status: "completed", completedAt: "2026-12-10T08:30:00.000Z",
                            percent: 100, current: 4)
        let result = MolibooGreetingSelector.line(for: input(
            completed: [done], celebrated: ["goal_1"],
            lastArrival: date("2026-12-09T09:00:00.000Z")))
        XCTAssertNil(result)
    }

    func testSilenceWhenCelebrationLedgerUnavailable() throws {
        // "Not yet celebrated" is unverifiable when the ledger read
        // failed, so the completion line must not fire.
        let done = try goal(status: "completed", completedAt: "2026-12-10T08:30:00.000Z",
                            percent: 100, current: 4)
        let result = MolibooGreetingSelector.line(for: input(
            completed: [done], celebrated: nil,
            lastArrival: date("2026-12-09T09:00:00.000Z")))
        XCTAssertNil(result)
    }

    func testSilenceWhenCompletionPredatesLastArrival() throws {
        let done = try goal(status: "completed", completedAt: "2026-12-08T08:30:00.000Z",
                            percent: 100, current: 4)
        let result = MolibooGreetingSelector.line(for: input(
            completed: [done], celebrated: [],
            lastArrival: date("2026-12-09T09:00:00.000Z")))
        XCTAssertNil(result)
    }

    func testSilenceWhenCompletedGoalHasNoServerCompletedAt() throws {
        // A completed status with no server completedAt stamp is not
        // a verifiable completion fact — no line.
        let done = try goal(status: "completed", completedAt: nil, percent: 100, current: 4)
        let result = MolibooGreetingSelector.line(for: input(
            completed: [done], celebrated: [],
            lastArrival: date("2026-12-09T09:00:00.000Z")))
        XCTAssertNil(result)
    }

    func testSilenceWhenDeadlineBeyondWindow() throws {
        let far = try goal(deadlineAt: "2026-12-20T18:00:00.000Z")
        XCTAssertNil(MolibooGreetingSelector.line(for: input(active: [far])))
    }

    func testSilenceWhenStreakBelowThreshold() throws {
        let almost = try goal(streak: 2)
        XCTAssertNil(MolibooGreetingSelector.line(for: input(active: [almost])))
    }

    func testSilenceWhenAbsenceBelowThreshold() {
        XCTAssertNil(MolibooGreetingSelector.line(for: input(
            lastArrival: date("2026-12-08T12:00:00.000Z"))))
    }

    // MARK: - Deadline lines (§6.1: within 7 days, percent < 100)

    func testDeadlineLineUsesServerPercent() throws {
        let goal = try goal(deadlineAt: "2026-12-12T18:00:00.000Z", percent: 82)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(active: [goal])))
        XCTAssertTrue(line.text.hasPrefix("Your Lisbon goal is due"))
        XCTAssertTrue(line.text.hasSuffix("— 82% there."))
        XCTAssertEqual(line.target, .goal("goal_1"))
    }

    func testOverdueDeadlineLine() throws {
        let goal = try goal(deadlineAt: "2026-12-09T18:00:00.000Z", percent: 40)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(active: [goal])))
        XCTAssertEqual(line.text, "Your Lisbon goal is overdue — 40% there.")
    }

    func testDeadlineAt100PercentIsNotALine() throws {
        // progressPercent 100 on a still-active goal is the server's
        // business to resolve; the greeting does not nag over it.
        let goal = try goal(deadlineAt: "2026-12-11T18:00:00.000Z", percent: 100, current: 4)
        XCTAssertNil(MolibooGreetingSelector.line(for: input(active: [goal])))
    }

    // MARK: - Progress-moved lines (§6.1: within 48 hours)

    func testProgressMovedTodayLine() throws {
        let goal = try goal(progressUpdatedAt: "2026-12-10T09:00:00.000Z", percent: 16)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(active: [goal])))
        XCTAssertEqual(line.text, "Your Lisbon goal moved today — 16% now.")
    }

    func testProgressMovedYesterdayLine() throws {
        let goal = try goal(progressUpdatedAt: "2026-12-09T13:00:00.000Z", percent: 16)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(active: [goal])))
        XCTAssertEqual(line.text, "Your Lisbon goal moved yesterday — 16% now.")
    }

    func testProgressOlderThan48HoursIsNotMoved() throws {
        let goal = try goal(progressUpdatedAt: "2026-12-08T11:00:00.000Z", percent: 16)
        XCTAssertNil(MolibooGreetingSelector.line(for: input(active: [goal])))
    }

    // MARK: - Streak line (§6.1: streakCurrentDays ≥ 3, server value)

    func testStreakLineUsesServerStreak() throws {
        let goal = try goal(streak: 5)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(active: [goal])))
        XCTAssertEqual(line.text, "Your Lisbon goal has a 5-day streak going.")
        XCTAssertEqual(line.key, "goal-streak:goal_1:5")
    }

    // MARK: - Completion line (server fact, §6.1/§6.2)

    func testCompletionLineUsesServerValuesNotClientComputation() throws {
        // The DTO's own numbers are the line's numbers: current and
        // target straight off the wire (100 of 100 km), and the gate
        // is the server's completedAt (after the last arrival) with
        // the server's streak (7) carried on the same DTO — the
        // selector derives neither the completion nor the amounts.
        let done = try goal(unit: "km", target: 100, current: 100, percent: 100,
                            status: "completed", completedAt: "2026-12-10T08:30:00.000Z",
                            streak: 7)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(
            completed: [done], celebrated: [],
            lastArrival: date("2026-12-09T09:00:00.000Z"))))
        XCTAssertEqual(line.text, "You finished your Lisbon goal — 100 of 100 km.")
        XCTAssertEqual(line.key, "goal-completed:goal_1:2026-12-10T08:30:00.000Z")
        XCTAssertEqual(line.target, .goal("goal_1"))
    }

    func testMostRecentCompletionWins() throws {
        let older = try goal(id: "goal_old", title: "Older", status: "completed",
                             completedAt: "2026-12-09T20:00:00.000Z", percent: 100, current: 4)
        let newer = try goal(id: "goal_new", title: "Newer", status: "completed",
                             completedAt: "2026-12-10T08:30:00.000Z", percent: 100, current: 4)
        // Deliberately unordered input: the completed list is NOT
        // completedAt-ordered (it orders by updated_at), so the
        // selector must sort by the DTOs' completedAt itself.
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(
            completed: [older, newer], celebrated: [],
            lastArrival: date("2026-12-09T09:00:00.000Z"))))
        XCTAssertEqual(line.target, .goal("goal_new"))
    }

    // MARK: - Care lines (S2 bonding state)

    func testBondMilestoneLineOnThresholdDay() throws {
        let care = bonding(totalCareDays: 30, lastCareDate: "2026-12-10", bondLevel: 3)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(bonding: care)))
        XCTAssertEqual(line.text, "That's 30 days of looking after me. Level 3 — I can feel it.")
        XCTAssertEqual(line.target, .care)
    }

    func testBondMilestoneRequiresCareToday() {
        // 30 care days but the last care was yesterday: the threshold
        // was not reached today, so no milestone line — and no
        // care-today line either.
        let care = bonding(totalCareDays: 30, lastCareDate: "2026-12-09", bondLevel: 3)
        XCTAssertNil(MolibooGreetingSelector.line(for: input(bonding: care)))
    }

    func testCareTodayLine() throws {
        let care = bonding(totalCareDays: 12, lastCareDate: "2026-12-10", bondLevel: 2)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(bonding: care)))
        XCTAssertEqual(line.text, "You've looked after me today — that's 12 days of care so far.")
    }

    // MARK: - Absence line (§3.1: a fact, not a guilt lever)

    func testAbsenceLine() throws {
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(
            lastArrival: date("2026-12-04T12:00:00.000Z"))))
        XCTAssertEqual(line.text, "It's been 6 days since you were last here.")
        XCTAssertEqual(line.target, .none)
    }

    // MARK: - Precedence (§3.1: deadline → milestone → care → ambience;
    //         within a class, most-recently-changed first)

    func testDeadlineBeatsStreakAndProgress() throws {
        let goal = try goal(progressUpdatedAt: "2026-12-10T09:00:00.000Z",
                            deadlineAt: "2026-12-12T18:00:00.000Z", percent: 82, streak: 9)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(active: [goal])))
        XCTAssertTrue(line.text.contains("is due"))
    }

    func testCompletionBeatsProgressMoved() throws {
        let moved = try goal(id: "goal_moved", progressUpdatedAt: "2026-12-10T09:00:00.000Z")
        let done = try goal(id: "goal_done", status: "completed",
                            completedAt: "2026-12-10T08:30:00.000Z", percent: 100, current: 4)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(
            active: [moved], completed: [done], celebrated: [],
            lastArrival: date("2026-12-09T09:00:00.000Z"))))
        XCTAssertEqual(line.target, .goal("goal_done"))
    }

    func testProgressBeatsStreakAcrossGoals() throws {
        let streaky = try goal(id: "goal_streak", streak: 9)
        let moved = try goal(id: "goal_moved", progressUpdatedAt: "2026-12-10T09:00:00.000Z")
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(active: [streaky, moved])))
        XCTAssertEqual(line.target, .goal("goal_moved"))
        XCTAssertTrue(line.text.contains("moved today"))
    }

    func testMostImminentDeadlineWins() throws {
        let later = try goal(id: "goal_later", title: "Later", deadlineAt: "2026-12-15T18:00:00.000Z")
        let sooner = try goal(id: "goal_sooner", title: "Sooner", deadlineAt: "2026-12-11T18:00:00.000Z")
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(active: [later, sooner])))
        XCTAssertEqual(line.target, .goal("goal_sooner"))
    }

    func testMostRecentProgressWins() throws {
        let earlier = try goal(id: "goal_a", progressUpdatedAt: "2026-12-09T20:00:00.000Z")
        let later = try goal(id: "goal_b", progressUpdatedAt: "2026-12-10T09:00:00.000Z")
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(active: [earlier, later])))
        XCTAssertEqual(line.target, .goal("goal_b"))
    }

    func testStreakBeatsCareToday() throws {
        let goal = try goal(streak: 4)
        let care = bonding(totalCareDays: 12, lastCareDate: "2026-12-10", bondLevel: 2)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(bonding: care, active: [goal])))
        XCTAssertTrue(line.text.contains("streak"))
    }

    func testCareBeatsAbsence() throws {
        let care = bonding(totalCareDays: 12, lastCareDate: "2026-12-10", bondLevel: 2)
        let line = try XCTUnwrap(MolibooGreetingSelector.line(for: input(
            bonding: care, lastArrival: date("2026-12-04T12:00:00.000Z"))))
        XCTAssertEqual(line.target, .care)
    }

    func testExactlyOneLineHoweverMuchIsTrue() throws {
        // Deadline + streak + progress + care milestone + absence
        // all true at once: the selector still yields one line.
        let goal = try goal(progressUpdatedAt: "2026-12-10T09:00:00.000Z",
                            deadlineAt: "2026-12-12T18:00:00.000Z", streak: 9)
        let care = bonding(totalCareDays: 30, lastCareDate: "2026-12-10", bondLevel: 3)
        let candidates = MolibooGreetingSelector.candidates(for: input(
            bonding: care, active: [goal], lastArrival: date("2026-12-04T12:00:00.000Z")))
        XCTAssertGreaterThan(candidates.count, 1)
        XCTAssertNotNil(MolibooGreetingSelector.line(for: input(
            bonding: care, active: [goal], lastArrival: date("2026-12-04T12:00:00.000Z"))))
        XCTAssertTrue(candidates[0].text.contains("is due"), "The deadline class leads.")
    }

    // MARK: - Frequency ledger (§3.3)

    func testLedgerBlocksSameLineTwiceInADay() {
        XCTAssertTrue(MolibooGreetingLedger.canShow(shownKeysToday: [], key: "k1"))
        XCTAssertFalse(MolibooGreetingLedger.canShow(shownKeysToday: ["k1"], key: "k1"))
    }

    func testLedgerCapsDistinctLinesPerDay() {
        let shown = ["k1", "k2", "k3"]
        XCTAssertFalse(MolibooGreetingLedger.canShow(shownKeysToday: shown, key: "k4"),
                       "At most \(MolibooGreetingLedger.maxLinesPerDay) distinct lines per day.")
        XCTAssertTrue(MolibooGreetingLedger.canShow(shownKeysToday: ["k1", "k2"], key: "k3"))
    }

    func testLedgerDayString() {
        XCTAssertEqual(MolibooGreetingLedger.dayString(date("2026-12-10T12:00:00.000Z"),
                                                       calendar: Calendar(identifier: .gregorian)),
                       "2026-12-10")
    }

    // MARK: - Visit record (the absence fact's source)

    func testVisitStoreRoundTrip() {
        let defaults = UserDefaults(suiteName: "s4-tests-\(UUID().uuidString)")!
        let store = MolibooGreetingVisitStore(defaults: defaults)
        XCTAssertNil(store.lastArrival())
        store.recordArrival(now)
        XCTAssertEqual(store.lastArrival(), now)
    }
}
