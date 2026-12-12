import XCTest
@testable import Modula

/// Goals domain, native step 2 (modula-goals DESIGN §§2–3, §7):
/// DTO decoding against the shipped server contract (incl. the
/// completed/streak fields), list filtering wire values, the
/// record-progress request shape (per-entry idempotency key present,
/// NO percent field ever sent), the goal → suggested-mode mapping
/// wired through the S3 pre-selection seam, and the honest
/// empty-state logic.
///
/// UNEXECUTED: written on the VPS, which has no Swift toolchain.
/// They are owed a run in the Thu/Fri Mac session together with the
/// compile-check (recorded in the Mac session pack, §7 second wave).
final class GoalsTests: XCTestCase {

    // MARK: - Fixtures (the contract's field names, goals.ts §2.1)

    private func goalJSON(id: String = "goal_1",
                          title: String = "Lisbon",
                          unit: String = "times",
                          target: Double = 4,
                          current: Double = 1,
                          percent: Int = 25,
                          progressUpdatedAt: String? = "2026-12-09T23:28:45.188Z",
                          deadlineAt: String? = nil,
                          status: String = "active",
                          completedAt: String? = nil,
                          streak: Int = 0,
                          version: Int = 3) -> JSONValue {
        .object([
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
            "version": .number(Double(version)),
            "createdAt": .string("2026-12-01T10:00:00.000Z"),
            "updatedAt": .string("2026-12-09T23:28:45.188Z"),
        ])
    }

    private func goal(status: String = "active",
                      completedAt: String? = nil,
                      streak: Int = 0,
                      deadlineAt: String? = nil,
                      percent: Int = 25,
                      current: Double = 1) throws -> GoalDto {
        try XCTUnwrap(GoalDto.from(goalJSON(current: current, percent: percent,
                                            deadlineAt: deadlineAt, status: status,
                                            completedAt: completedAt, streak: streak)))
    }

    // MARK: - DTO decoding (§2.1)

    func testGoalDtoDecodesEveryContractField() throws {
        let dto = try goal()
        XCTAssertEqual(dto.id, "goal_1")
        XCTAssertEqual(dto.idempotencyKey, "goal-create-abc")
        XCTAssertEqual(dto.title, "Lisbon")
        XCTAssertEqual(dto.unit, "times")
        XCTAssertEqual(dto.targetAmount, 4)
        XCTAssertEqual(dto.currentAmount, 1)
        XCTAssertEqual(dto.progressPercent, 25)
        XCTAssertEqual(dto.progressUpdatedAt, "2026-12-09T23:28:45.188Z")
        XCTAssertNotNil(dto.progressUpdatedDate)
        XCTAssertNil(dto.deadlineAt)
        XCTAssertEqual(dto.status, .active)
        XCTAssertNil(dto.completedAt)
        XCTAssertEqual(dto.streakCurrentDays, 0)
        XCTAssertEqual(dto.version, 3)
        XCTAssertEqual(dto.createdAt, "2026-12-01T10:00:00.000Z")
        XCTAssertEqual(dto.updatedAt, "2026-12-09T23:28:45.188Z")
    }

    func testGoalDtoDecodesCompletedAndStreakFields() throws {
        let dto = try goal(status: "completed",
                           completedAt: "2026-12-09T23:28:45.188Z",
                           streak: 5, percent: 100, current: 4)
        XCTAssertEqual(dto.status, .completed)
        XCTAssertEqual(dto.completedAt, "2026-12-09T23:28:45.188Z")
        XCTAssertNotNil(dto.completedDate)
        XCTAssertEqual(dto.streakCurrentDays, 5)
        XCTAssertEqual(dto.progressPercent, 100)
    }

    func testGoalDtoDecodesArchivedStatus() throws {
        XCTAssertEqual(try goal(status: "archived").status, .archived)
    }

    func testGoalDtoRejectsUnknownStatusAndMissingIdentity() {
        XCTAssertNil(GoalDto.from(goalJSON(status: "paused")),
                     "An unknown status must fail decoding, never be silently relabelled.")
        var broken = goalJSON()
        if case .object(var fields) = broken {
            fields.removeValue(forKey: "id")
            broken = .object(fields)
        }
        XCTAssertNil(GoalDto.from(broken))
    }

    func testProgressEntryDtoDecodesSignedDeltaAndNote() throws {
        let entry = try XCTUnwrap(GoalProgressEntryDto.from(.object([
            "id": .string("gpe_1"),
            "goalId": .string("goal_1"),
            "amountDelta": .number(-2.5),
            "note": .string("Mis-tap"),
            "recordedAt": .string("2026-12-09T23:28:45.188Z"),
        ])))
        XCTAssertEqual(entry.amountDelta, -2.5, "Negative deltas are corrections and must survive decoding.")
        XCTAssertEqual(entry.note, "Mis-tap")
        XCTAssertNotNil(entry.recordedDate)
    }

    func testGoalPageDecodesCursorShape() throws {
        let page = GoalPage.from(.object([
            "items": .array([goalJSON(), goalJSON(id: "goal_2")]),
            "nextCursor": .string("2026-12-09T23:28:45.188Z|goal_2"),
            "hasMore": .bool(true),
        ]))
        XCTAssertEqual(page.items.map(\.id), ["goal_1", "goal_2"])
        XCTAssertEqual(page.nextCursor, "2026-12-09T23:28:45.188Z|goal_2")
        XCTAssertTrue(page.hasMore)

        let last = GoalPage.from(.object([
            "items": .array([]), "nextCursor": .null, "hasMore": .bool(false),
        ]))
        XCTAssertTrue(last.items.isEmpty)
        XCTAssertNil(last.nextCursor)
        XCTAssertFalse(last.hasMore)
    }

    func testGoalDetailDecodesGoalPlusRecentProgress() throws {
        let detail = try XCTUnwrap(GoalDetail.from(.object([
            "goal": goalJSON(),
            "recentProgress": .array([.object([
                "id": .string("gpe_1"), "goalId": .string("goal_1"),
                "amountDelta": .number(1), "note": .null,
                "recordedAt": .string("2026-12-09T23:28:45.188Z"),
            ])]),
        ])))
        XCTAssertEqual(detail.goal.id, "goal_1")
        XCTAssertEqual(detail.recentProgress.count, 1)
        XCTAssertNil(detail.recentProgress.first?.note)
    }

    func testRecordProgressOutcomeDecodesCreatedFlag() throws {
        let outcome = try XCTUnwrap(RecordGoalProgressOutcome.from(.object([
            "goal": goalJSON(current: 4, percent: 100,
                             status: "completed", completedAt: "2026-12-09T23:28:45.188Z"),
            "entry": .object([
                "id": .string("gpe_9"), "goalId": .string("goal_1"),
                "amountDelta": .number(3), "note": .null,
                "recordedAt": .string("2026-12-09T23:28:45.188Z"),
            ]),
            "created": .bool(true),
        ])))
        XCTAssertTrue(outcome.created)
        XCTAssertEqual(outcome.goal.status, .completed,
                       "Completion arrives IN the progress response — the client never asserts it.")
        XCTAssertNotNil(outcome.goal.completedAt)
        XCTAssertEqual(outcome.entry?.id, "gpe_9")
    }

    // MARK: - List filtering (§2.2)

    func testListFilterWireValuesMatchTheServerQuery() {
        XCTAssertEqual(GoalListFilter.active.queryValue, "active")
        XCTAssertEqual(GoalListFilter.completed.queryValue, "completed")
        XCTAssertEqual(GoalListFilter.archived.queryValue, "archived")
        XCTAssertEqual(GoalListFilter.all.queryValue, "all")
        XCTAssertEqual(GoalListFilter.allCases.count, 4)
    }

    // MARK: - Record-progress request shape (§3.1 — the fence)

    func testRecordProgressBodyCarriesDeltaNoteAndIdempotencyKeyOnly() throws {
        let body = GoalRequestBodies.recordProgress(amountDelta: 2.5, note: "Morning run",
                                                    idempotencyKey: "goal-progress-key-1")
        guard case .object(let fields) = body else { return XCTFail("Body must be an object") }
        XCTAssertEqual(fields["amountDelta"], .number(2.5))
        XCTAssertEqual(fields["note"], .string("Morning run"))
        XCTAssertEqual(fields["idempotencyKey"], .string("goal-progress-key-1"),
                       "Every progress entry carries its per-intent idempotency key.")
        XCTAssertEqual(Set(fields.keys), ["amountDelta", "note", "idempotencyKey"])
    }

    func testNoRequestBodyCanCarryAServerFact() throws {
        // progressPercent, currentAmount, status, completedAt and
        // streakCurrentDays appear in NO input type (§2.1): a body
        // carrying any of them is a client asserting a fact.
        let forbidden: Set<String> = ["progressPercent", "currentAmount", "status",
                                      "completedAt", "streakCurrentDays", "progressUpdatedAt",
                                      "recordedAt"]
        let bodies: [JSONValue] = [
            GoalRequestBodies.create(title: "Lisbon", unit: "times", targetAmount: 4,
                                     deadlineAt: nil, idempotencyKey: "k"),
            GoalRequestBodies.update(title: "Lisbon", deadlineAt: nil, clearDeadline: false,
                                     expectedVersion: 2),
            GoalRequestBodies.recordProgress(amountDelta: 1, note: nil, idempotencyKey: "k"),
            GoalRequestBodies.archive(expectedVersion: 2),
        ]
        for body in bodies {
            guard case .object(let fields) = body else { return XCTFail("Body must be an object") }
            XCTAssertTrue(forbidden.isDisjoint(with: Set(fields.keys)),
                          "Forbidden server-fact keys in \(fields.keys)")
        }
    }

    func testCreateBodyOmitsUnitAndDeadlineWhenUnset() throws {
        let body = GoalRequestBodies.create(title: "Read", unit: nil, targetAmount: 12,
                                            deadlineAt: nil, idempotencyKey: "goal-create-1")
        guard case .object(let fields) = body else { return XCTFail("Body must be an object") }
        XCTAssertNil(fields["unit"], "An unset unit is omitted — the server default applies.")
        XCTAssertNil(fields["deadlineAt"])
        XCTAssertEqual(fields["idempotencyKey"], .string("goal-create-1"))
    }

    func testUpdateBodyIsTitleDeadlineAndVersionOnly() throws {
        let body = GoalRequestBodies.update(title: nil, deadlineAt: nil, clearDeadline: true,
                                            expectedVersion: 7)
        guard case .object(let fields) = body else { return XCTFail("Body must be an object") }
        XCTAssertEqual(fields["expectedVersion"], .number(7))
        XCTAssertEqual(fields["deadlineAt"], .null, "Clearing a deadline is an explicit null.")
        XCTAssertNil(fields["title"], "An unchanged title is omitted.")
        XCTAssertNil(fields["targetAmount"], "Target is immutable in v1 — never in an update body.")
        XCTAssertNil(fields["unit"], "Unit is immutable in v1 — never in an update body.")
    }

    func testIdempotencyKeysAreUniquePerIntentAndNamespaced() {
        let a = GoalIdempotency.newProgressKey()
        let b = GoalIdempotency.newProgressKey()
        XCTAssertNotEqual(a, b, "Each intent mints a fresh key; reuse happens only across retries of one intent.")
        XCTAssertTrue(a.hasPrefix("goal-progress-"))
        XCTAssertTrue(GoalIdempotency.newCreateKey().hasPrefix("goal-create-"))
        XCTAssertLessThanOrEqual(a.count, 200, "The server caps idempotency keys at 200 chars.")
    }

    // MARK: - Suggestion mapping (§6.3 through the S3 seam)

    func testPlainActiveGoalSuggestsPlanner() throws {
        let dto = try goal()
        XCTAssertEqual(GoalModeSuggestion.suggestedMode(for: dto, now: Date()), .planner)
    }

    func testLiveStreakSuggestsCoach() throws {
        let dto = try goal(streak: GoalModeSuggestion.coachStreakThreshold)
        XCTAssertEqual(GoalModeSuggestion.suggestedMode(for: dto, now: Date()), .coach,
                       "Streaks are Coach's ground (§2.1): it holds the user to their own streak.")
    }

    func testNearOrOverdueDeadlineSuggestsCoach() throws {
        let now = try XCTUnwrap(GoalISODate.parse("2026-12-10T12:00:00.000Z"))
        let near = try goal(deadlineAt: "2026-12-15T12:00:00.000Z")
        XCTAssertEqual(GoalModeSuggestion.suggestedMode(for: near, now: now), .coach)
        let overdue = try goal(deadlineAt: "2026-12-01T12:00:00.000Z")
        XCTAssertEqual(GoalModeSuggestion.suggestedMode(for: overdue, now: now), .coach)
        let far = try goal(deadlineAt: "2027-06-01T12:00:00.000Z")
        XCTAssertEqual(GoalModeSuggestion.suggestedMode(for: far, now: now), .planner)
    }

    func testCompletedOrArchivedGoalNeverSuggestsCoach() throws {
        let completed = try goal(status: "completed", completedAt: "2026-12-09T23:28:45.188Z",
                                 streak: 9, deadlineAt: "2026-12-01T12:00:00.000Z")
        XCTAssertEqual(GoalModeSuggestion.suggestedMode(for: completed, now: Date()), .planner,
                       "A finished goal is reviewed and planned from, never coached on.")
        let archived = try goal(status: "archived", streak: 9)
        XCTAssertEqual(GoalModeSuggestion.suggestedMode(for: archived, now: Date()), .planner)
    }

    func testPreSelectionCarriesModeAndSourceCitingReason() throws {
        let dto = try goal()
        let pre = GoalModeSuggestion.preSelection(for: dto, now: Date())
        XCTAssertEqual(pre.mode, .planner)
        XCTAssertEqual(pre.reasonLine, "Planner — because you opened your Lisbon goal",
                       "The seam builds the reason from the REAL referring source — the goal's own title.")
    }

    func testPreSelectionRoundTripsThroughTheS3SeamStore() throws {
        let suite = try XCTUnwrap(UserDefaults(suiteName: "GoalsTests.\(UUID().uuidString)"))
        let seam = MolibooModeStore(defaults: suite)
        let dto = try goal(streak: 4)
        seam.requestStagePreSelection(GoalModeSuggestion.preSelection(for: dto, now: Date()))
        let pending = try XCTUnwrap(seam.pendingStagePreSelection())
        XCTAssertEqual(pending.mode, .coach)
        XCTAssertTrue(pending.reasonLine.hasPrefix("Coach — because you opened your Lisbon goal"))
        // The seam lends the visit its starting posture only: it must
        // not write the home default or any conversation mode.
        XCTAssertEqual(seam.homeDefault, .companion)
        XCTAssertNil(seam.mode(forConversation: "world.pip"))
        seam.consumeStagePreSelection()
        XCTAssertNil(seam.pendingStagePreSelection())
    }

    func testManualChoiceThisVisitBeatsAPendingPreSelection() {
        XCTAssertFalse(GoalModeSuggestion.shouldApplyPreSelectionOnReturn(
            userChoseModeThisVisit: true, hasPendingPreSelection: true),
            "§2.4.1: a mode the user set manually in the current visit is never switched by a goal card.")
        XCTAssertTrue(GoalModeSuggestion.shouldApplyPreSelectionOnReturn(
            userChoseModeThisVisit: false, hasPendingPreSelection: true))
        XCTAssertFalse(GoalModeSuggestion.shouldApplyPreSelectionOnReturn(
            userChoseModeThisVisit: false, hasPendingPreSelection: false))
    }

    // MARK: - Empty-state logic (§7 — honest, never faked)

    func testEmptyStateOnlyAfterASuccessfulEmptyLoad() {
        XCTAssertTrue(GoalsListPresentation.showsEmptyState(goalCount: 0, hasLoaded: true, loadFailed: false))
        XCTAssertFalse(GoalsListPresentation.showsEmptyState(goalCount: 0, hasLoaded: false, loadFailed: false),
                       "Before any load, the surface is loading — not an empty account claim.")
        XCTAssertFalse(GoalsListPresentation.showsEmptyState(goalCount: 0, hasLoaded: true, loadFailed: true),
                       "A failed load must never masquerade as 'no goals'.")
        XCTAssertFalse(GoalsListPresentation.showsEmptyState(goalCount: 2, hasLoaded: true, loadFailed: false))
        XCTAssertEqual(GoalsListPresentation.emptyStateMessage,
                       "No goals yet. Set one and I'll keep track with you.")
    }

    // MARK: - Presentation helpers (DTO values only)

    func testAmountFormattingTrimsHonestly() {
        XCTAssertEqual(GoalAmountText.format(42), "42")
        XCTAssertEqual(GoalAmountText.format(42.5), "42.5")
        XCTAssertEqual(GoalAmountText.format(42.55), "42.55")
        XCTAssertEqual(GoalAmountText.format(0), "0")
    }

    func testDeadlineLabels() throws {
        let now = try XCTUnwrap(GoalISODate.parse("2026-12-10T12:00:00.000Z"))
        XCTAssertNil(GoalDeadlineText.label(for: try goal(), now: now))
        XCTAssertEqual(GoalDeadlineText.label(for: try goal(deadlineAt: "2026-12-10T18:00:00.000Z"), now: now),
                       "Due today")
        XCTAssertEqual(GoalDeadlineText.label(for: try goal(deadlineAt: "2026-12-13T12:00:00.000Z"), now: now),
                       "3 days left")
        XCTAssertEqual(GoalDeadlineText.label(for: try goal(deadlineAt: "2026-12-01T12:00:00.000Z"), now: now),
                       "Overdue")
    }

    func testHistoryLabelSurvivesAMissWithoutInventingAGraceDay() throws {
        var dto = try goal(streak: 0)
        XCTAssertNil(GoalHistoryText.label(for: dto), "Older server / no progress: show nothing")
        dto.progressDays = 1; dto.streakLongestDays = 1
        XCTAssertEqual(GoalHistoryText.label(for: dto), "1 day of progress")
        dto.progressDays = 4; dto.streakLongestDays = 3
        XCTAssertEqual(GoalHistoryText.label(for: dto), "4 days of progress · longest streak 3 days")
        dto.streakCurrentDays = 2
        XCTAssertNil(GoalHistoryText.label(for: dto), "The live streak line owns that space")
    }

    // MARK: - Screen pass C — adoption and per-filter empty states

    func testCreatedGoalJoinsLoadedListsWithoutAReload() throws {
        let existing = try XCTUnwrap(GoalDto.from(goalJSON(id: "goal_1")))
        let created = try XCTUnwrap(GoalDto.from(goalJSON(id: "goal_2")))
        XCTAssertEqual(GoalsListAdoption.apply(created, to: .active, list: [existing]).map(\.id),
                       ["goal_2", "goal_1"])
        XCTAssertEqual(GoalsListAdoption.apply(created, to: .all, list: []).map(\.id), ["goal_2"])
        XCTAssertTrue(GoalsListAdoption.apply(created, to: .archived, list: []).isEmpty)
    }

    func testArchivingMovesAGoalBetweenLoadedLists() throws {
        let active = try XCTUnwrap(GoalDto.from(goalJSON(id: "goal_1")))
        let archived = try XCTUnwrap(GoalDto.from(goalJSON(id: "goal_1", status: "archived")))
        XCTAssertTrue(GoalsListAdoption.apply(archived, to: .active, list: [active]).isEmpty)
        XCTAssertEqual(GoalsListAdoption.apply(archived, to: .archived, list: []).map(\.id), ["goal_1"],
                       "An already-loaded Archived list gains it at once")
        XCTAssertEqual(GoalsListAdoption.apply(archived, to: .all, list: [active]).first?.status, .archived)
    }

    func testEmptyCompletedAndArchivedNeverClaimNoGoals() {
        XCTAssertEqual(GoalsListPresentation.emptyMessage(for: .active),
                       GoalsListPresentation.emptyStateMessage)
        XCTAssertTrue(GoalsListPresentation.emptyMessage(for: .completed).contains("No completed goals"))
        XCTAssertTrue(GoalsListPresentation.emptyMessage(for: .archived).contains("No archived goals"))
        XCTAssertTrue(GoalsListPresentation.offersCreate(for: .active))
        XCTAssertFalse(GoalsListPresentation.offersCreate(for: .completed))
        XCTAssertFalse(GoalsListPresentation.offersCreate(for: .archived))
    }
}
