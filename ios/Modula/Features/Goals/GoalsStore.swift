import Foundation

// MARK: - Goal → mode suggestion (DESIGN §6.3; Presence §2.1, §2.4.2)
//
// Goal cards are the FIRST real caller of the S3 stage pre-selection
// seam. The mapping follows the modes' own grounding (Presence §2.1):
//   - Planner stands behind goals, plans, dates and next steps — the
//     default posture for opening a goal (DESIGN §6.3's routing).
//   - Coach stands behind commitments under live pressure: a streak
//     the user is keeping (streaks are Coach's ground) or a deadline
//     the user set that is near or past (deadlines are Coach's ground).
// A completed or archived goal is something to review and plan from,
// never something to be coached on — Planner.
//
// The suggestion is PRESENTATION STATE ONLY: it is handed to
// `MolibooModeStore.requestStagePreSelection` (the seam S3 shipped in
// PR #535), which lends the next stage visit its starting posture,
// visibly, with its source-citing reason line, reversible in one tap.
// Nothing here switches a mode, writes a conversation mode, or touches
// the home default — the user makes every switch (Presence §2.4.1).

enum GoalModeSuggestion {
    /// A live streak at or beyond this many days is Coach ground
    /// (Presence §3.1 uses the same ≥ 3 for a "streak alive" fact).
    static let coachStreakThreshold = 3
    /// A deadline this close (or past) is Coach ground.
    static let coachDeadlineWindowDays = 7

    static func suggestedMode(for goal: GoalDto, now: Date = Date()) -> MolibooMode {
        guard goal.status == .active else { return .planner }
        if goal.streakCurrentDays >= coachStreakThreshold { return .coach }
        if let deadline = goal.deadline {
            let days = Calendar.current.dateComponents([.day], from: now, to: deadline).day ?? Int.max
            if days <= coachDeadlineWindowDays { return .coach }
        }
        return .planner
    }

    /// The pre-selection handed to the S3 seam for this goal. The
    /// seam's own initializer builds the reason line from the source
    /// description: "Planner — because you opened your Lisbon goal".
    static func preSelection(for goal: GoalDto, now: Date = Date()) -> MolibooStagePreSelection {
        MolibooStagePreSelection(mode: suggestedMode(for: goal, now: now),
                                 referringSourceDescription: "your \(goal.title) goal")
    }

    /// Manual choice wins (Presence §2.4.1/§6.3): a pre-selection
    /// arriving mid-visit (the user returns from the goals sheet to a
    /// World visit already in progress) applies ONLY when the user
    /// has not already chosen a mode themselves in this visit.
    static func shouldApplyPreSelectionOnReturn(userChoseModeThisVisit: Bool,
                                                hasPendingPreSelection: Bool) -> Bool {
        hasPendingPreSelection && !userChoseModeThisVisit
    }
}

// MARK: - Amount + deadline presentation (DTO values only)

enum GoalAmountText {
    /// "42" for whole amounts, "42.5" otherwise — amounts are stored
    /// NUMERIC(14,2) server-side, so two decimals always suffice.
    static func format(_ amount: Double) -> String {
        if amount == amount.rounded() { return String(Int(amount)) }
        var text = String(format: "%.2f", amount)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// "16 of 100 km" — current/target in the goal's own unit.
    static func progressLine(for goal: GoalDto) -> String {
        "\(format(goal.currentAmount)) of \(format(goal.targetAmount)) \(goal.unit)"
    }
}

enum GoalDeadlineText {
    /// Honest deadline copy computed from `deadlineAt` at render time
    /// (never stored): "Overdue", "Due today", "Due tomorrow",
    /// "3 days left", or "Due Fri 12 Dec". Nil when no deadline.
    static func label(for goal: GoalDto, now: Date = Date()) -> String? {
        guard let deadline = goal.deadline else { return nil }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day],
                                           from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: deadline)).day ?? 0
        switch days {
        case ..<0: return "Overdue"
        case 0: return "Due today"
        case 1: return "Due tomorrow"
        case 2...6: return "\(days) days left"
        default:
            return "Due \(deadline.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))"
        }
    }
}

enum GoalHistoryText {
    /// Find 58, forgiveness without falsification. Shown only when the
    /// live streak line is not (current < 2): after a miss the card says
    /// what was actually built, from server-derived facts only. No grace
    /// or freeze day is claimed -- goals have no declared cadence, so the
    /// current streak stays truthful. Nil with no recorded progress, and
    /// nil against an older server that sends no history fields.
    static func label(for goal: GoalDto) -> String? {
        guard goal.progressDays > 0, goal.streakCurrentDays < 2 else { return nil }
        let days = goal.progressDays == 1 ? "1 day of progress" : "\(goal.progressDays) days of progress"
        guard goal.streakLongestDays >= 2 else { return days }
        return "\(days) · longest streak \(goal.streakLongestDays) days"
    }
}

// MARK: - Empty-state logic (no-fakes doctrine, DESIGN §7)

enum GoalsListPresentation {
    /// The honest empty state shows ONLY after a successful load that
    /// returned zero goals. Before any load, and after a failed load,
    /// the surface shows loading / the error truth instead — never an
    /// invitation that pretends the account has no goals, and never
    /// sample or placeholder goals.
    static func showsEmptyState(goalCount: Int, hasLoaded: Bool, loadFailed: Bool) -> Bool {
        hasLoaded && !loadFailed && goalCount == 0
    }

    static let emptyStateTitle = "No goals yet"
    static let emptyStateMessage = "No goals yet. Set one and I'll keep track with you."
}

// MARK: - Store

/// The goals surface's state: per-filter lists from the server, the
/// open goal's detail, and the mutations. Every fact rendered comes
/// from a DTO the server computed; a failed load keeps the last
/// fetched state and says so (DESIGN §7 offline truth) — nothing is
/// invented locally, and goal creation is never queued offline.
@MainActor @Observable
final class GoalsStore {
    private let client: GreenfieldClient

    private(set) var goalsByFilter: [GoalListFilter: [GoalDto]] = [:]
    private(set) var cursorsByFilter: [GoalListFilter: String?] = [:]
    private(set) var loadedFilters: Set<GoalListFilter> = []
    private(set) var failedFilters: Set<GoalListFilter> = []
    var isLoading = false
    var loadErrorMessage: String?

    private(set) var detail: GoalDetail?
    var isLoadingDetail = false

    /// ONE idempotency key per record-progress intent (DESIGN §7): a
    /// sheet presentation mints it, every retry of that intent reuses
    /// it, and a successful record clears it so the NEXT intent mints
    /// a fresh one.
    private(set) var pendingProgressKey: String?
    /// One key per create intent, same rule.
    private(set) var pendingCreateKey: String?

    init(client: GreenfieldClient) {
        self.client = client
    }

    func goals(for filter: GoalListFilter) -> [GoalDto] { goalsByFilter[filter] ?? [] }

    func hasLoaded(_ filter: GoalListFilter) -> Bool { loadedFilters.contains(filter) }
    func loadFailed(_ filter: GoalListFilter) -> Bool { failedFilters.contains(filter) }
    func hasMore(_ filter: GoalListFilter) -> Bool { (cursorsByFilter[filter] ?? nil) != nil }

    func showsEmptyState(for filter: GoalListFilter) -> Bool {
        GoalsListPresentation.showsEmptyState(goalCount: goals(for: filter).count,
                                              hasLoaded: hasLoaded(filter),
                                              loadFailed: loadFailed(filter))
    }

    // MARK: Loading

    func load(filter: GoalListFilter) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await client.listGoals(filter: filter)
            goalsByFilter[filter] = page.items
            cursorsByFilter[filter] = page.nextCursor
            loadedFilters.insert(filter)
            failedFilters.remove(filter)
            loadErrorMessage = nil
        } catch {
            failedFilters.insert(filter)
            loadErrorMessage = "Couldn't load your goals. Pull to try again."
        }
    }

    func loadMore(filter: GoalListFilter) async {
        guard let cursor = cursorsByFilter[filter] ?? nil, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await client.listGoals(filter: filter, cursor: cursor)
            var existing = goalsByFilter[filter] ?? []
            let known = Set(existing.map(\.id))
            existing.append(contentsOf: page.items.filter { !known.contains($0.id) })
            goalsByFilter[filter] = existing
            cursorsByFilter[filter] = page.nextCursor
        } catch {
            loadErrorMessage = "Couldn't load more goals."
        }
    }

    func loadDetail(goalId: String) async {
        isLoadingDetail = true
        defer { isLoadingDetail = false }
        do {
            detail = try await client.goalDetail(goalId: goalId)
        } catch {
            detail = nil
        }
    }

    // MARK: Mutations (each adopts the server's returned DTO)

    /// Creates a goal with the pending create intent's key; success
    /// clears the intent so a later create is a new intent.
    func create(title: String, unit: String?, targetAmount: Double, deadline: Date?) async throws -> GoalDto {
        let key = pendingCreateKey ?? GoalIdempotency.newCreateKey()
        pendingCreateKey = key
        let goal = try await client.createGoal(
            title: title, unit: unit, targetAmount: targetAmount,
            deadlineAt: deadline.map(GoalISODate.string(from:)), idempotencyKey: key)
        pendingCreateKey = nil
        adopt(goal)
        return goal
    }

    func update(goal: GoalDto, title: String, deadline: Date?, clearDeadline: Bool) async throws -> GoalDto {
        let updated = try await client.updateGoal(
            goalId: goal.id,
            title: title == goal.title ? nil : title,
            deadlineAt: deadline.map(GoalISODate.string(from:)),
            clearDeadline: clearDeadline,
            expectedVersion: goal.version)
        adopt(updated)
        if detail?.goal.id == updated.id, let current = detail {
            detail = GoalDetail(goal: updated, recentProgress: current.recentProgress)
        }
        return updated
    }

    /// Records one progress entry under the pending intent's key.
    /// Retrying after a failure reuses the SAME key, so the server
    /// replays the original entry instead of double-counting.
    func recordProgress(goal: GoalDto, amountDelta: Double, note: String?) async throws -> RecordGoalProgressOutcome {
        let key = pendingProgressKey ?? GoalIdempotency.newProgressKey()
        pendingProgressKey = key
        let outcome = try await client.recordGoalProgress(
            goalId: goal.id, amountDelta: amountDelta, note: note, idempotencyKey: key)
        pendingProgressKey = nil
        adopt(outcome.goal)
        if detail?.goal.id == outcome.goal.id {
            await loadDetail(goalId: outcome.goal.id)
        }
        return outcome
    }

    /// A fresh progress intent (a new sheet presentation) mints its
    /// key up front; a dismissed sheet abandons the intent unused.
    func beginProgressIntent() {
        if pendingProgressKey == nil { pendingProgressKey = GoalIdempotency.newProgressKey() }
    }

    func abandonProgressIntent() { pendingProgressKey = nil }

    func archive(goal: GoalDto) async throws {
        let updated = try await client.archiveGoal(goalId: goal.id, expectedVersion: goal.version)
        adopt(updated)
    }

    func delete(goal: GoalDto) async throws {
        try await client.deleteGoal(goalId: goal.id, expectedVersion: goal.version)
        for filter in goalsByFilter.keys {
            goalsByFilter[filter]?.removeAll { $0.id == goal.id }
        }
        if detail?.goal.id == goal.id { detail = nil }
    }

    /// Adopts a server-returned goal into every loaded list it
    /// belongs in: replaced in place where present, and removed from
    /// lists its new status no longer matches (except `all`).
    private func adopt(_ goal: GoalDto) {
        for filter in goalsByFilter.keys {
            var list = goalsByFilter[filter] ?? []
            let matches = filter == .all || filter.rawValue == goal.status.rawValue
            if let index = list.firstIndex(where: { $0.id == goal.id }) {
                if matches { list[index] = goal } else { list.remove(at: index) }
            }
            goalsByFilter[filter] = list
        }
    }
}
