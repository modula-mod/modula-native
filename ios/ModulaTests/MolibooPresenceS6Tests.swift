import XCTest
@testable import Modula

/// Moliboo Presence S6 (DESIGN §5, §7 row S6): celebrations — the
/// milestone detectors (each pinned to its real source), the restraint
/// engine (once-only against the server-recorded set, suppression
/// under Focus mode / Do Not Disturb WITHOUT consumption, seam-only
/// firing, collision ordering, offline deferral) and the anniversary
/// window.
///
/// UNEXECUTED: written on the VPS, which has no Xcode. They are owed a
/// run in the Thu/Fri Mac session together with the compile-check.
/// NOTE for that session: the anniversary and bond cases are written
/// against injected dates / fixture bonding states — the "aged
/// fixtures" the DESIGN asks to plan ahead; a lived-in account is NOT
/// required to run them.
final class MolibooPresenceS6Tests: XCTestCase {

    // MARK: - Fixtures

    private var gregorian: Calendar { Calendar(identifier: .gregorian) }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year; components.month = month; components.day = day
        components.hour = 12
        return gregorian.date(from: components)!
    }

    private func bonding(level: Int, careDays: Int) -> MolibooBondingState {
        MolibooBondingState(instanceId: "instance-1", currentStreak: 3, longestStreak: 12,
                            totalCareDays: careDays, totalCareActions: careDays * 2,
                            lastCareDate: "2026-12-09", bondLevel: level)
    }

    private let anniversary = MolibooMilestone.genesisAnniversary(years: 1, anniversaryYear: 2026,
                                                                  bornAt: Date(timeIntervalSince1970: 1_767_225_600),
                                                                  registryID: "MLB-GEN-000001", companionName: "Pip")
    private let bond3 = MolibooMilestone.bondLevelUp(level: 3, totalCareDays: 30, companionName: "Pip")
    private let task = MolibooMilestone.firstDelegatedTask(objective: "Find my five most recently updated Vault Notes.", companionName: "Pip")

    // MARK: - Anniversary detector truth (§5.1: born date, once per year)

    func testAnniversaryFiresOnTheDay() {
        let born = date(2025, 12, 9)
        let found = MolibooAnniversaryDetector.candidate(bornAt: born, now: date(2026, 12, 9), calendar: gregorian)
        XCTAssertEqual(found?.years, 1)
        XCTAssertEqual(found?.anniversaryYear, 2026)
    }

    func testAnniversaryDoesNotFireInTheBirthYear() {
        let born = date(2026, 12, 9)
        XCTAssertNil(MolibooAnniversaryDetector.candidate(bornAt: born, now: date(2026, 12, 9), calendar: gregorian),
                     "The birth day itself is the reveal's moment, not an anniversary.")
    }

    func testAnniversaryWindowEdges() {
        let born = date(2025, 12, 9)
        XCTAssertNil(MolibooAnniversaryDetector.candidate(bornAt: born, now: date(2026, 12, 8), calendar: gregorian),
                     "The day before is not the anniversary.")
        XCTAssertNotNil(MolibooAnniversaryDetector.candidate(bornAt: born, now: date(2026, 12, 15), calendar: gregorian),
                        "Six days after is still inside the grace window (celebrations wait for seams).")
        XCTAssertNil(MolibooAnniversaryDetector.candidate(bornAt: born, now: date(2026, 12, 16), calendar: gregorian),
                     "Seven days after, this year's window has closed — unrecorded, it lapses to next year.")
    }

    func testAnniversaryGraceWindowSpillsOverNewYear() {
        let born = date(2025, 12, 30)
        let found = MolibooAnniversaryDetector.candidate(bornAt: born, now: date(2027, 1, 3), calendar: gregorian)
        XCTAssertEqual(found?.years, 1)
        XCTAssertEqual(found?.anniversaryYear, 2026, "The key belongs to the anniversary's year, not the viewing year.")
    }

    func testAnniversaryCountsWholeYears() {
        let born = date(2023, 6, 1)
        let found = MolibooAnniversaryDetector.candidate(bornAt: born, now: date(2026, 6, 1), calendar: gregorian)
        XCTAssertEqual(found?.years, 3)
    }

    func testLeapDayBirthCelebratesOn28FebruaryInNonLeapYears() {
        let born = date(2028, 2, 29)
        XCTAssertNotNil(MolibooAnniversaryDetector.candidate(bornAt: born, now: date(2029, 2, 28), calendar: gregorian))
        XCTAssertNotNil(MolibooAnniversaryDetector.candidate(bornAt: born, now: date(2032, 2, 29), calendar: gregorian),
                        "In a leap year the real day returns.")
        XCTAssertNotNil(MolibooAnniversaryDetector.candidate(bornAt: born, now: date(2029, 3, 1), calendar: gregorian),
                        "1 March 2029 is inside the six-day grace window after the 28 February celebration day.")
        XCTAssertNil(MolibooAnniversaryDetector.candidate(bornAt: born, now: date(2029, 3, 7), calendar: gregorian),
                     "Seven days after the 28 February celebration day, the grace window has closed.")
    }

    func testAnniversaryKeyCarriesTheYear() {
        XCTAssertEqual(anniversary.idempotencyKey, "celebration:anniversary-2026")
        XCTAssertTrue(anniversary.eventType.hasPrefix("celebration:"))
    }

    // MARK: - Bond detector truth (§5.1: server bonding state, levels 2–4 only)

    func testBondLevelOneIsNotAMilestone() {
        XCTAssertNil(MolibooBondDetector.candidate(bonding: bonding(level: 1, careDays: 6), companionName: "Pip"),
                     "Level 1 is the starting bond — being born, not levelling up.")
    }

    func testBondDetectorReportsTheCurrentLevelAndItsCareDays() {
        let found = MolibooBondDetector.candidate(bonding: bonding(level: 3, careDays: 30), companionName: "Pip")
        XCTAssertEqual(found, .bondLevelUp(level: 3, totalCareDays: 30, companionName: "Pip"))
        XCTAssertEqual(found?.idempotencyKey, "celebration:bond-level-3")
    }

    func testBondDetectorCoversExactlyLevelsTwoToFour() {
        for level in 2...4 {
            XCTAssertNotNil(MolibooBondDetector.candidate(bonding: bonding(level: level, careDays: 90), companionName: "Pip"))
        }
        XCTAssertEqual(MolibooBondDetector.candidate(bonding: bonding(level: 4, careDays: 90), companionName: "Pip")?.idempotencyKey,
                       "celebration:bond-level-4", "At most three bond celebrations exist in a lifetime: levels 2, 3 and 4.")
    }

    // MARK: - Delegated-task detector truth (§5.1: completed + executed)

    func testOnlyCompletedMissionsAreTaskCandidates() {
        let summaries = [
            MolibooMissionSummary(id: "m1", objective: "a", status: "completed"),
            MolibooMissionSummary(id: "m2", objective: "b", status: "running"),
            MolibooMissionSummary(id: "m3", objective: "c", status: "failed"),
            MolibooMissionSummary(id: "m4", objective: "d", status: "blocked"),
        ]
        XCTAssertEqual(MolibooDelegatedTaskDetector.completedSummaries(summaries).map(\.id), ["m1"])
    }

    func testACompletedMissionWithoutAnExecutionIsNotATaskDone() {
        XCTAssertNil(MolibooDelegatedTaskDetector.candidate(objective: "x", hasCompletedExecution: false, companionName: "Pip"),
                     "Status alone is not enough: the task must have actually executed, end to end.")
        XCTAssertEqual(MolibooDelegatedTaskDetector.candidate(objective: "x", hasCompletedExecution: true, companionName: "Pip"),
                       .firstDelegatedTask(objective: "x", companionName: "Pip"))
        XCTAssertEqual(task.idempotencyKey, "celebration:first-delegated-task")
    }

    // MARK: - Once-only against the recorded set (§5.2)

    func testARecordedMilestoneIsNeverShownAgain() {
        let outcome = MolibooCelebrationEngine.evaluate(candidates: [bond3],
                                                        recordedKeys: ["celebration:bond-level-3"],
                                                        suppressed: false, seam: .worldArrival)
        XCTAssertEqual(outcome, .none)
    }

    func testAnUnrecordedMilestoneIsPresented() {
        let outcome = MolibooCelebrationEngine.evaluate(candidates: [bond3],
                                                        recordedKeys: [],
                                                        suppressed: false, seam: .worldArrival)
        XCTAssertEqual(outcome, .present(bond3, waiting: []))
    }

    // MARK: - Suppression waits, never consumes (§5.2)

    func testSuppressionUnderFocusOrDoNotDisturbWaitsWithoutConsuming() {
        let suppressed = MolibooCelebrationEngine.evaluate(candidates: [bond3],
                                                           recordedKeys: [],
                                                           suppressed: true, seam: .worldArrival)
        XCTAssertEqual(suppressed, .suppressed(pendingCount: 1))
        // The same evaluation with suppression lifted presents the very
        // same milestone: suppression recorded nothing, consumed nothing.
        let lifted = MolibooCelebrationEngine.evaluate(candidates: [bond3],
                                                       recordedKeys: [],
                                                       suppressed: false, seam: .worldArrival)
        XCTAssertEqual(lifted, .present(bond3, waiting: []))
    }

    // MARK: - Seam-only firing (§5.2)

    func testCelebrationsNeverFireAwayFromTheWorldArrivalSeam() {
        let outcome = MolibooCelebrationEngine.evaluate(candidates: [anniversary, bond3, task],
                                                        recordedKeys: [],
                                                        suppressed: false, seam: .otherSurface)
        XCTAssertEqual(outcome, .notAtSeam)
    }

    // MARK: - Collision ordering (§5.2: one at a time, the bigger wins)

    func testOnCollisionTheBiggerMilestoneWinsAndTheOtherWaits() {
        let outcome = MolibooCelebrationEngine.evaluate(candidates: [task, bond3, anniversary],
                                                        recordedKeys: [],
                                                        suppressed: false, seam: .worldArrival)
        XCTAssertEqual(outcome, .present(anniversary, waiting: [bond3, task]),
                       "Anniversary (certificate, once a year) beats bond, which beats the first task; both losers wait for the next seam.")
        // Next seam, with the winner now recorded, the next in line presents.
        let next = MolibooCelebrationEngine.evaluate(candidates: [task, bond3, anniversary],
                                                     recordedKeys: [anniversary.idempotencyKey],
                                                     suppressed: false, seam: .worldArrival)
        XCTAssertEqual(next, .present(bond3, waiting: [task]))
    }

    // MARK: - Offline deferral (§5.2: never show-and-lose)

    func testWhenTheLedgerIsUnreachableTheCelebrationDefers() {
        let outcome = MolibooCelebrationEngine.evaluate(candidates: [bond3],
                                                        recordedKeys: nil,
                                                        suppressed: false, seam: .worldArrival)
        XCTAssertEqual(outcome, .deferredEventsUnavailable,
                       "No ledger read, no celebration: a milestone we cannot record is never shown.")
    }

    // MARK: - Copy truthfulness (§5.2: the consequence states only what is true)

    func testConsequenceSentencesStateOnlyVerifiedFacts() {
        XCTAssertTrue(bond3.consequence.contains("level 3"))
        XCTAssertTrue(bond3.consequence.contains("30 days of care"),
                      "The bond consequence is the level and the care-days fact — bond levels unlock nothing concrete, and the copy must not invent an unlock.")
        XCTAssertFalse(bond3.consequence.lowercased().contains("unlock"))
        XCTAssertTrue(anniversary.consequence.contains("MLB-GEN-000001"),
                      "The anniversary consequence names the unchanged registry ID from the certificate's own data.")
        XCTAssertTrue(task.consequence.contains("Vault Notes"))
        XCTAssertEqual(task.headline, "First task, done")
    }

    func testEveryMilestoneIsCelebrationFenced() {
        for milestone in [anniversary, bond3, task] {
            XCTAssertTrue(milestone.idempotencyKey.hasPrefix("celebration:"))
            XCTAssertTrue(milestone.eventType.hasPrefix("celebration:"),
                          "The server fence (PR #421) rejects anything outside the celebration: namespace.")
        }
    }

    // MARK: - Goal-completed detector (modula-goals DESIGN §6.2, tracker step 4)
    //
    // The completion FACT is the goal-scoped read (server status +
    // server completedAt on the DTO); the #421 ledger supplies ONLY
    // the celebrated marker. The server list orders by updated_at
    // DESC, not completedAt, so pending order is computed here.

    private func completedGoal(id: String,
                               title: String = "Lisbon",
                               completedAt: String? = "2026-12-05T10:00:00.000Z",
                               updatedAt: String = "2026-12-05T10:00:00.000Z",
                               status: GoalStatus = .completed) -> GoalDto {
        GoalDto(id: id, idempotencyKey: nil, title: title, unit: "km",
                targetAmount: 100, currentAmount: 100, progressPercent: 100,
                progressUpdatedAt: "2026-12-05T09:00:00.000Z", deadlineAt: nil,
                status: status, completedAt: completedAt, streakCurrentDays: 0,
                version: 2, createdAt: "2026-11-01T10:00:00.000Z", updatedAt: updatedAt)
    }

    private func goalMilestone(id: String = "goal_1", completedAt: Date) -> MolibooMilestone {
        .goalCompleted(goalID: id, title: "Lisbon", currentAmount: 100, targetAmount: 100,
                       unit: "km", completedAt: completedAt, companionName: "Pip")
    }

    func testGoalMarkerKeyShape() {
        XCTAssertEqual(MolibooGoalCompletionDetector.markerKey(for: "goal_42"),
                       "celebration:goal-completed:goal_42")
        let milestone = goalMilestone(id: "goal_42", completedAt: date(2026, 12, 5))
        XCTAssertEqual(milestone.idempotencyKey, "celebration:goal-completed:goal_42",
                       "The marker key is goalId-scoped, exactly as DESIGN §6.2 fixes it.")
        XCTAssertEqual(milestone.eventType, "celebration:goal-completed")
        XCTAssertTrue(milestone.idempotencyKey.hasPrefix("celebration:"))
        XCTAssertTrue(milestone.eventType.hasPrefix("celebration:"))
    }

    func testGoalCandidatePayloadCopiesDtoFacts() {
        let goal = completedGoal(id: "goal_7", title: "Marathon")
        let found = MolibooGoalCompletionDetector.candidates(completed: [goal], recordedKeys: [], companionName: "Pip")
        XCTAssertEqual(found, [.goalCompleted(goalID: "goal_7", title: "Marathon", currentAmount: 100,
                                              targetAmount: 100, unit: "km",
                                              completedAt: GoalISODate.parse("2026-12-05T10:00:00.000Z")!,
                                              companionName: "Pip")],
                       "The milestone carries the DTO's own title, amounts, unit and completedAt — nothing recomputed.")
    }

    func testGoalWithMarkerIsNotPending() {
        let goal = completedGoal(id: "goal_1")
        let recorded: Set<String> = ["celebration:goal-completed:goal_1"]
        XCTAssertEqual(MolibooGoalCompletionDetector.pendingGoals(completed: [goal], recordedKeys: recorded), [],
                       "A goal already celebrated (marker in the ledger) never celebrates again — on any device.")
        XCTAssertEqual(MolibooGoalCompletionDetector.candidates(completed: [goal], recordedKeys: recorded, companionName: "Pip"), [])
    }

    func testGoalWithoutCompletedAtIsNotPending() {
        let unstamped = completedGoal(id: "goal_1", completedAt: nil)
        XCTAssertEqual(MolibooGoalCompletionDetector.pendingGoals(completed: [unstamped], recordedKeys: []), [],
                       "No server completedAt, no completion fact, no celebration.")
        let active = completedGoal(id: "goal_2", status: .active)
        XCTAssertEqual(MolibooGoalCompletionDetector.pendingGoals(completed: [active], recordedKeys: []), [],
                       "An active goal is never pending, whatever its other fields say.")
    }

    func testPendingGoalsSortOldestFirstAcrossPatchReorderedList() {
        // The completed list arrives updated_at DESC: goal_b was
        // PATCHed on 9 December (title edit), so it sits FIRST in the
        // list even though it completed LATER than goal_a.
        let patchedLater = completedGoal(id: "goal_b", completedAt: "2026-12-08T10:00:00.000Z",
                                         updatedAt: "2026-12-09T10:00:00.000Z")
        let completedEarlier = completedGoal(id: "goal_a", completedAt: "2026-12-05T10:00:00.000Z",
                                             updatedAt: "2026-12-05T10:00:00.000Z")
        let pending = MolibooGoalCompletionDetector.pendingGoals(completed: [patchedLater, completedEarlier],
                                                                 recordedKeys: [])
        XCTAssertEqual(pending.map(\.id), ["goal_a", "goal_b"],
                       "Pending order is completedAt oldest-first, computed client-side — a later PATCH must not let a goal jump the queue.")
        let candidates = MolibooGoalCompletionDetector.candidates(completed: [patchedLater, completedEarlier],
                                                                  recordedKeys: [], companionName: "Pip")
        XCTAssertEqual(candidates.map(\.idempotencyKey),
                       ["celebration:goal-completed:goal_a", "celebration:goal-completed:goal_b"])
    }

    func testMultipleGoalCompletionsPresentOldestFirst() {
        let older = goalMilestone(id: "goal_a", completedAt: date(2026, 12, 5))
        let newer = goalMilestone(id: "goal_b", completedAt: date(2026, 12, 8))
        let outcome = MolibooCelebrationEngine.evaluate(candidates: [newer, older],
                                                        recordedKeys: [],
                                                        suppressed: false, seam: .worldArrival)
        XCTAssertEqual(outcome, .present(older, waiting: [newer]),
                       "Even handed in list order, the engine presents the oldest completion first; the newer waits for the next seam.")
    }

    func testFailedLedgerReadDefersGoalCelebration() {
        let outcome = MolibooCelebrationEngine.evaluate(candidates: [goalMilestone(completedAt: date(2026, 12, 5))],
                                                        recordedKeys: nil,
                                                        suppressed: false, seam: .worldArrival)
        XCTAssertEqual(outcome, .deferredEventsUnavailable,
                       "Offline / ledger-unreadable: the goal celebration is deferred, never shown-and-lost.")
    }

    func testSuppressionDoesNotConsumeGoalCelebration() {
        let goal = completedGoal(id: "goal_1")
        let candidates = MolibooGoalCompletionDetector.candidates(completed: [goal], recordedKeys: [], companionName: "Pip")
        let suppressed = MolibooCelebrationEngine.evaluate(candidates: candidates,
                                                           recordedKeys: [],
                                                           suppressed: true, seam: .worldArrival)
        XCTAssertEqual(suppressed, .suppressed(pendingCount: 1),
                       "Focus mode / Do Not Disturb suppresses the celebration at this seam.")
        // Suppression wrote no marker: with the SAME recorded set the
        // goal is still pending, and once suppression lifts the very
        // same milestone presents.
        XCTAssertEqual(MolibooGoalCompletionDetector.pendingGoals(completed: [goal], recordedKeys: []).map(\.id),
                       ["goal_1"], "A suppressed milestone is not marked celebrated.")
        let lifted = MolibooCelebrationEngine.evaluate(candidates: candidates,
                                                       recordedKeys: [],
                                                       suppressed: false, seam: .worldArrival)
        XCTAssertEqual(lifted, .present(candidates[0], waiting: []))
    }

    func testGoalCelebrationCollisionOrdering() {
        let goal = goalMilestone(completedAt: date(2026, 12, 5))
        let vsAnniversary = MolibooCelebrationEngine.evaluate(candidates: [goal, anniversary],
                                                              recordedKeys: [],
                                                              suppressed: false, seam: .worldArrival)
        XCTAssertEqual(vsAnniversary, .present(anniversary, waiting: [goal]),
                       "The anniversary (once a year, certificate) is bigger; the goal waits.")
        let vsBond = MolibooCelebrationEngine.evaluate(candidates: [goal, bond3],
                                                       recordedKeys: [],
                                                       suppressed: false, seam: .worldArrival)
        XCTAssertEqual(vsBond, .present(bond3, waiting: [goal]),
                       "A bond level up (at most three in a life) is bigger; the goal waits.")
        let vsTask = MolibooCelebrationEngine.evaluate(candidates: [task, goal],
                                                       recordedKeys: [],
                                                       suppressed: false, seam: .worldArrival)
        XCTAssertEqual(vsTask, .present(goal, waiting: [task]),
                       "A goal the user set and finished is bigger than the first delegated task; the task waits.")
    }

    func testGoalConsequenceStatesOnlyServerFacts() {
        let milestone = goalMilestone(completedAt: date(2026, 12, 5))
        XCTAssertEqual(milestone.headline, "Goal complete: Lisbon")
        XCTAssertTrue(milestone.consequence.contains("100 of 100 km"),
                      "The consequence states the DTO's own final amounts in the goal's own unit.")
        XCTAssertTrue(milestone.consequence.contains("5 December 2026"),
                      "The consequence states the server-stamped completion date.")
        XCTAssertTrue(milestone.consequence.contains("Lisbon"))
    }

    // MARK: - World arrival order (Focus restored before either check)
    //
    // Regression for the cold-open bug verified in code on main
    // f14460b7 (2026-12-10): MolibooWorldView ran the celebration
    // check before restoring the visit mode, and its mode state starts
    // at Companion — so with Focus saved and Do Not Disturb / quiet
    // hours off, a pending goal milestone presented and was recorded
    // on show instead of waiting. The greeting already ran after the
    // restore. This drives the real entry point the view now uses
    // (MolibooWorldArrival.run) with the real mode store and the real
    // celebration store over an in-memory ledger, so presentation and
    // record-on-show are the production code, not a reimplementation.

    /// The server ledger in miniature: recorded keys, idempotent record.
    private actor ArrivalLedger {
        private(set) var keys: Set<String> = []
        func recordedKeys() -> Set<String> { keys }
        func record(_ milestone: MolibooMilestone) { keys.insert(milestone.idempotencyKey) }
    }

    @MainActor
    func testWorldArrivalSavedFocusColdOpenWaitsThenCompanionCelebratesOnce() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MolibooPresenceS6Tests.arrival.\(UUID().uuidString)"))
        let modeStore = MolibooModeStore(defaults: defaults)
        let conversationID = "world.pip"
        let goal = completedGoal(id: "goal_focus")
        let ledger = ArrivalLedger()

        // A fresh celebration store per cold open, exactly as the view
        // creates one per World appearance flow; the ledger persists.
        @MainActor func coldOpen(doNotDisturbOrQuiet: Bool = false) async -> (mode: MolibooMode?, presented: MolibooMilestone?, greetingSuppressed: Bool?) {
            let store = MolibooCelebrationStore(
                fetchRecordedKeys: { await ledger.recordedKeys() },
                recordMilestone: { await ledger.record($0) },
                fetchCompletedGoals: { [goal] },
                fetchFirstCompletedTask: { _ in nil })
            var appliedMode: MolibooMode?
            var greetingSuppressed: Bool?
            await MolibooWorldArrival.run(
                isResident: true,
                modeStore: modeStore,
                conversationID: conversationID,
                doNotDisturbOrQuiet: { doNotDisturbOrQuiet },
                applyVisit: { appliedMode = $0.mode },
                evaluateCelebration: { suppressed in
                    XCTAssertNotNil(appliedMode, "The visit mode must be applied before the celebration check.")
                    await store.evaluateAtWorldArrival(companion: MolibooGenesisCompanion(registryID: "MLB-GEN-S6", instanceId: nil, characterID: nil, characterNumber: nil, characterKey: nil, characterName: nil, familyID: nil, familyLabel: nil, name: "Luna", bornAt: nil, origin: nil, bond: nil, transferable: false, status: nil, dna: nil, embeddedCertificate: nil, revealIsNew: nil), bonding: nil,
                                                       hasOriginCertificate: false,
                                                       suppressed: suppressed)
                },
                evaluateGreeting: { suppressed in
                    XCTAssertNotNil(appliedMode, "The visit mode must be applied before the greeting check.")
                    greetingSuppressed = suppressed
                })
            return (appliedMode, store.presented, greetingSuppressed)
        }

        // Focus saved, pending goal milestone, Do Not Disturb and
        // quiet hours OFF (the bug case: saved Focus is the only thing
        // that may suppress), cold open: nothing shows, nothing marked.
        modeStore.userChose(.focus, forConversation: conversationID)
        let focusVisit = await coldOpen()
        XCTAssertEqual(focusVisit.mode, .focus, "The saved Focus is the visit mode.")
        XCTAssertNil(focusVisit.presented, "No celebration may show under saved Focus.")
        XCTAssertEqual(focusVisit.greetingSuppressed, true, "The greeting is suppressed by the same resolved Focus.")
        var keys = await ledger.recordedKeys()
        XCTAssertEqual(keys, [], "A suppressed milestone is never marked celebrated.")

        // Companion, but Do Not Disturb / quiet hours on: still
        // suppressed through the same entry point, still unconsumed.
        modeStore.userChose(.companion, forConversation: conversationID)
        let dndVisit = await coldOpen(doNotDisturbOrQuiet: true)
        XCTAssertNil(dndVisit.presented, "No celebration may show under Do Not Disturb / quiet hours.")
        XCTAssertEqual(dndVisit.greetingSuppressed, true)
        keys = await ledger.recordedKeys()
        XCTAssertEqual(keys, [], "Do Not Disturb suppression marks nothing either.")

        // Re-enter in Companion with Do Not Disturb off: the
        // celebration presents, once, and its marker is recorded.
        let companionVisit = await coldOpen()
        XCTAssertEqual(companionVisit.mode, .companion)
        XCTAssertEqual(companionVisit.presented?.idempotencyKey, "celebration:goal-completed:goal_focus",
                       "The waiting goal milestone presents at the next eligible arrival.")
        XCTAssertEqual(companionVisit.greetingSuppressed, false)
        keys = await ledger.recordedKeys()
        XCTAssertEqual(keys, ["celebration:goal-completed:goal_focus"])

        // And never again: a further Companion cold open shows nothing
        // and the ledger is unchanged.
        let repeatVisit = await coldOpen()
        XCTAssertNil(repeatVisit.presented, "Once only: a recorded celebration never repeats.")
        keys = await ledger.recordedKeys()
        XCTAssertEqual(keys, ["celebration:goal-completed:goal_focus"])
    }

    @MainActor
    func testWorldArrivalWithoutResidentConsumesNoPreSelection() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MolibooPresenceS6Tests.unresolved.\(UUID().uuidString)"))
        let modeStore = MolibooModeStore(defaults: defaults)
        modeStore.requestStagePreSelection(MolibooStagePreSelection(mode: .planner, referringSourceDescription: "your Lisbon goal"))
        var applied = false, checked = false
        await MolibooWorldArrival.run(
            isResident: false, modeStore: modeStore, conversationID: "world",
            doNotDisturbOrQuiet: { false },
            applyVisit: { _ in applied = true },
            evaluateCelebration: { _ in checked = true },
            evaluateGreeting: { _ in checked = true })
        XCTAssertFalse(applied); XCTAssertFalse(checked)
        XCTAssertEqual(modeStore.pendingStagePreSelection()?.mode, .planner,
                       "failed/not-born arrival consumes nothing; the pre-selection waits")
        var visit: MolibooWorldArrival.Visit?
        await MolibooWorldArrival.run(
            isResident: true, modeStore: modeStore, conversationID: "world",
            doNotDisturbOrQuiet: { false },
            applyVisit: { visit = $0 },
            evaluateCelebration: { _ in }, evaluateGreeting: { _ in })
        XCTAssertEqual(visit?.mode, .planner)
        XCTAssertNil(modeStore.pendingStagePreSelection(), "a real visit consumes it once")
    }
}
