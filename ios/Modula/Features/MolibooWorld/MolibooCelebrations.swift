import Foundation
import Observation

// MARK: - Moliboo Presence S6 — Celebrations (DESIGN §5, §7 row S6)
//
// IDENTITY LINE: the Moliboo's name, face, body, colours and certificate
// are who it is and never change with mode, mood, version or venue. This
// file is the restraint engine and the milestone detectors AROUND that
// fixed point: it reads real state (Genesis birth date, the server
// bonding state, the governed-mission record, the server celebration
// ledger) and never writes to identity, appearance or the certificate.
//
// THE CATALOGUE (§5.1) — shipped in S6, each from its real source:
//   * Genesis anniversary — born date from the Genesis companion /
//     Certificate of Origin; once per year; the certificate is the card.
//   * Bond level up (1→2, 2→3, 3→4) — the server bonding state (S2).
//     At most three in a companion's whole life.
//   * First successful delegated task — the governed-mission record
//     (S5's pipeline): a mission whose status is "completed" AND whose
//     detail carries a completed execution.
//   * A user goal completed — joined once the goals domain existed
//     (modula-goals DESIGN §6.2, tracker step 4): the completion FACT
//     is the goal-scoped read (GET /v1/me/goals?status=completed,
//     server-computed completedAt, stamped once); the #421 events
//     ledger is used ONLY as the once-only celebrated marker
//     (celebration:goal-completed:<goalId>), never as the fact source.
// NOT shipped, honestly:
//   * First module installed — the install record is real
//     (GET /v1/modules/installed) but NOTHING in the server or the app
//     links an installation to the Moliboo gaining a usable capability
//     or permission, and §5.1's milestone is the capability, not the
//     download. Excluded until that link exists.
//   * The Genesis reveal itself is served by the existing reveal flow
//     (MolibooGenesisRevealView), which S6 wires to stamp revealed_at
//     via POST /v1/me/moliboo/genesis/reveal — it is not an
//     engine-queued celebration.
// Explicitly NOT milestones (§5.1): opening the app, login streaks,
// purchases, version updates. None is wired here.
//
// THE RESTRAINT ENGINE (§5.2):
//   * Once only, server-recorded: before showing, the recorded set is
//     read from GET /v1/me/moliboo/events; a milestone whose
//     celebration:<key> record exists is NEVER shown again. On show
//     (and again on dismiss, if the first write failed) the record is
//     POSTed with the per-milestone idempotency key.
//   * Offline honesty: if the events read fails, the celebration is
//     DEFERRED — never shown-and-lost. A celebration we cannot record
//     is a celebration we do not show.
//   * Seam-timed only: evaluation happens at the World-arrival seam
//     (and, by construction of the call sites, nowhere else). Never
//     over another surface, never mid-task.
//   * Suppressed under the Focus MODE (S3's suppressesCelebrations) and
//     under the user's Do Not Disturb: suppressed celebrations WAIT for
//     the next eligible seam — suppression never consumes them.
//   * One at a time: on collision the bigger milestone wins; the other
//     waits for the next seam. (§5.2 says the loser becomes a greeting
//     line; S4 is unbuilt, so waiting is the honest adaptation.)
//   * Free at rest: detectors run at seams only. No polling, no timers.

// MARK: - Milestones

/// One celebration-worthy milestone, built ONLY from a real source.
/// The payload carries exactly the facts the consequence sentence and
/// the real card are allowed to state — nothing else is claimable.
enum MolibooMilestone: Equatable, Sendable {
    /// Born date from the Genesis companion (the same date the
    /// Certificate of Origin records). `anniversaryYear` is the
    /// calendar year of this anniversary (the idempotency key's year).
    case genesisAnniversary(years: Int, anniversaryYear: Int, bornAt: Date, registryID: String, companionName: String)
    /// The server bonding state (S2): the CURRENT level and the total
    /// care days the server derived it from. Only levels 2–4 exist as
    /// milestones; reaching level 1 is being born, not levelling up.
    case bondLevelUp(level: Int, totalCareDays: Int, companionName: String)
    /// A governed mission (S5) whose status is "completed" and whose
    /// detail carries a completed execution. `objective` is the
    /// mission's own objective text; empty when the record carries
    /// none (the copy then states the fact without quoting one).
    case firstDelegatedTask(objective: String, companionName: String)
    /// A user goal the server says is completed (modula-goals DESIGN
    /// §6.2): every field is copied from the goal's own GoalDto — its
    /// title, its server-summed current/target amounts in its own
    /// unit, and its server-stamped completedAt. Nothing here is
    /// client-computed or client-asserted.
    case goalCompleted(goalID: String, title: String, currentAmount: Double, targetAmount: Double, unit: String, completedAt: Date, companionName: String)

    /// The server idempotency key (celebration namespace, §5.2). Once
    /// this key exists in GET /v1/me/moliboo/events, the milestone is
    /// never shown again.
    var idempotencyKey: String {
        switch self {
        case .genesisAnniversary(_, let year, _, _, _): return "celebration:anniversary-\(year)"
        case .bondLevelUp(let level, _, _): return "celebration:bond-level-\(level)"
        case .firstDelegatedTask: return "celebration:first-delegated-task"
        case .goalCompleted(let goalID, _, _, _, _, _, _): return "celebration:goal-completed:\(goalID)"
        }
    }

    /// The eventType written with the record (also celebration-fenced).
    var eventType: String {
        switch self {
        case .genesisAnniversary: return "celebration:genesis-anniversary"
        case .bondLevelUp: return "celebration:bond-level-up"
        case .firstDelegatedTask: return "celebration:first-delegated-task"
        case .goalCompleted: return "celebration:goal-completed"
        }
    }

    /// Collision order (§5.2: the bigger milestone wins). An anniversary
    /// happens once a year and carries the certificate; a bond level up
    /// happens at most three times in a life; a goal completion is a
    /// real user milestone but can recur as the user sets more goals;
    /// the first delegated task happens once. The Presence design does
    /// not rank goal-completed against the others, so it is placed by
    /// this bigger-first logic between bond and task (recorded in the
    /// step-4 PR body): anniversary > bond > goal > task. The existing
    /// relative order of the shipped milestones is unchanged.
    var priority: Int {
        switch self {
        case .genesisAnniversary: return 4
        case .bondLevelUp: return 3
        case .goalCompleted: return 2
        case .firstDelegatedTask: return 1
        }
    }

    /// Within one priority, the earlier fact wins: goal completions
    /// present oldest-first by their server completedAt (modula-goals
    /// DESIGN §6.2 detector contract). Other milestones carry no date
    /// ordering — at most one candidate of each exists per seam.
    var orderingDate: Date? {
        switch self {
        case .goalCompleted(_, _, _, _, _, let completedAt, _): return completedAt
        case .genesisAnniversary, .bondLevelUp, .firstDelegatedTask: return nil
        }
    }

    /// The one headline. Plain, en-GB, and only about the milestone.
    var headline: String {
        switch self {
        case .genesisAnniversary(let years, _, _, _, let name):
            return years == 1 ? "One year of \(name)" : "\(years) years of \(name)"
        case .bondLevelUp(let level, _, _):
            return "Bond level \(level)"
        case .firstDelegatedTask:
            return "First task, done"
        case .goalCompleted(_, let title, _, _, _, _, _):
            return "Goal complete: \(title)"
        }
    }

    /// The mandatory consequence sentence (§5.2): what is now true in
    /// the world, stated only from the milestone's own verified facts.
    /// Bond levels unlock nothing concrete in Modula today, so the bond
    /// sentence claims the level and the care-days fact — no invented
    /// unlocks.
    var consequence: String {
        switch self {
        case .genesisAnniversary(_, _, let bornAt, let registryID, let name):
            return "\(name) was born on \(Self.dayString(bornAt)). The Certificate of Origin still records the same registry ID — \(registryID) — unchanged."
        case .bondLevelUp(let level, let careDays, let name):
            return "Your bond with \(name) has reached level \(level). That is \(careDays) \(careDays == 1 ? "day" : "days") of care recorded so far."
        case .firstDelegatedTask(let objective, let name):
            let trimmed = objective.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "\(name) completed a delegated task end to end for the first time. The mission record shows a completed execution."
            }
            return "\(name) completed a delegated task end to end for the first time: “\(trimmed)”."
        case .goalCompleted(_, let title, let current, let target, let unit, let completedAt, _):
            return "You reached \(GoalAmountText.format(current)) of \(GoalAmountText.format(target)) \(unit). Your \(title) goal was completed on \(Self.dayString(completedAt))."
        }
    }

    /// "9 December 2025" — en-GB, no weekday claims.
    static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "d MMMM yyyy"
        return formatter.string(from: date)
    }
}

// MARK: - Detectors (pure; each reads ONE real source)

/// Genesis anniversary (§5.1): the born date's month/day, in a later
/// year than the birth year. The window is the anniversary day plus a
/// six-day grace — celebrations wait for seams (§5.2), and a user who
/// does not open World in that week simply misses this year's; the
/// milestone is not consumed by the window closing (no record is
/// written), and next year carries a new key.
enum MolibooAnniversaryDetector {
    static let graceDays = 6

    /// The anniversary candidate for `now`, or nil when today is not in
    /// any anniversary window. A companion born on 29 February
    /// celebrates on 28 February in non-leap years (a stated rule, not
    /// a calendar accident).
    static func candidate(bornAt: Date, now: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> (years: Int, anniversaryYear: Int)? {
        let birth = calendar.dateComponents([.year, .month, .day], from: bornAt)
        guard let birthYear = birth.year, let month = birth.month, let day = birth.day else { return nil }
        let thisYear = calendar.component(.year, from: now)
        let today = calendar.startOfDay(for: now)
        // This year's anniversary, plus last year's when its grace
        // window spills over the New Year (born 30 December, say).
        for year in [thisYear, thisYear - 1] {
            let years = year - birthYear
            guard years >= 1 else { continue }
            var dayOfMonth = day
            if month == 2, day == 29, !isLeapYear(year) { dayOfMonth = 28 }
            var components = DateComponents()
            components.year = year; components.month = month; components.day = dayOfMonth
            guard let anniversaryDay = calendar.date(from: components) else { continue }
            // Round-trip check: a constructed date that drifted (e.g.
            // 31 April) is not this companion's anniversary.
            let roundTrip = calendar.dateComponents([.month, .day], from: anniversaryDay)
            guard roundTrip.month == month, roundTrip.day == dayOfMonth else { continue }
            let windowEnd = calendar.date(byAdding: .day, value: graceDays, to: anniversaryDay) ?? anniversaryDay
            if today >= calendar.startOfDay(for: anniversaryDay), today <= calendar.startOfDay(for: windowEnd) {
                return (years: years, anniversaryYear: year)
            }
        }
        return nil
    }

    static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }
}

/// Bond level up (§5.1): from S2's server bonding state. The candidate
/// is the CURRENT level only — a companion already at level 3 whose
/// level-2 celebration was never recorded is celebrated for level 3,
/// the level that is actually true now; the level-2 moment is
/// subsumed, never backdated.
enum MolibooBondDetector {
    static func candidate(bonding: MolibooBondingState, companionName: String) -> MolibooMilestone? {
        guard bonding.bondLevel >= 2 else { return nil }
        return .bondLevelUp(level: bonding.bondLevel, totalCareDays: bonding.totalCareDays, companionName: companionName)
    }
}

/// One row of the governed-mission list (GET /v1/intelligence/missions),
/// reduced to what the first-task detector may claim.
struct MolibooMissionSummary: Equatable, Sendable {
    var id: String
    var objective: String
    var status: String
}

/// First successful delegated task (§5.1): a mission is a delegated
/// task the Moliboo actually did only when its status is "completed"
/// AND its detail carries a completed execution — a mission that
/// completed with nothing executed is not a task done end to end.
enum MolibooDelegatedTaskDetector {
    static func completedSummaries(_ summaries: [MolibooMissionSummary]) -> [MolibooMissionSummary] {
        summaries.filter { $0.status == "completed" }
    }

    static func candidate(objective: String, hasCompletedExecution: Bool, companionName: String) -> MolibooMilestone? {
        guard hasCompletedExecution else { return nil }
        return .firstDelegatedTask(objective: objective, companionName: companionName)
    }
}

/// Goal completed (§5.1; modula-goals DESIGN §6.2): the completion
/// FACT is the goal-scoped read — a goal whose DTO status is
/// completed and whose server completedAt is set. The events ledger
/// supplies ONLY the celebrated marker: a completed goal whose
/// celebration:goal-completed:<goalId> key is absent from the
/// recorded set is pending. The server list orders by updated_at
/// DESC, NOT completedAt (step-1 reviewer follow-up #1: a later PATCH
/// on a completed goal reorders the list), so pending goals are
/// sorted here, client-side, by completedAt OLDEST first — the list
/// order is never trusted for presentation order.
enum MolibooGoalCompletionDetector {
    /// The once-only celebrated marker key for one goal (DESIGN §6.2).
    static func markerKey(for goalID: String) -> String {
        "celebration:goal-completed:\(goalID)"
    }

    /// Completed, uncelebrated goals, oldest completion first; the
    /// goal id breaks completedAt ties so the order is deterministic.
    /// A goal with no completedAt is never pending: without the
    /// server's stamp there is no completion fact to celebrate.
    static func pendingGoals(completed: [GoalDto], recordedKeys: Set<String>) -> [GoalDto] {
        completed
            .filter { $0.status == .completed && $0.completedDate != nil && !recordedKeys.contains(markerKey(for: $0.id)) }
            .sorted {
                let a = $0.completedDate ?? .distantFuture
                let b = $1.completedDate ?? .distantFuture
                return a != b ? a < b : $0.id < $1.id
            }
    }

    /// Pending goals as milestones, in pending (oldest-first) order.
    /// Every payload field is copied from the goal's own DTO.
    static func candidates(completed: [GoalDto], recordedKeys: Set<String>, companionName: String) -> [MolibooMilestone] {
        pendingGoals(completed: completed, recordedKeys: recordedKeys).compactMap { goal in
            guard let completedAt = goal.completedDate else { return nil }
            return .goalCompleted(goalID: goal.id, title: goal.title, currentAmount: goal.currentAmount,
                                  targetAmount: goal.targetAmount, unit: goal.unit,
                                  completedAt: completedAt, companionName: companionName)
        }
    }
}

// MARK: - The restraint engine (pure decision; §5.2)

/// Where an evaluation is happening. Celebrations fire at the
/// World-arrival seam ONLY — any other context is not a seam, whatever
/// the candidates say.
enum MolibooCelebrationSeam: Equatable, Sendable {
    case worldArrival
    case otherSurface
}

enum MolibooCelebrationEngine {
    enum Outcome: Equatable, Sendable {
        /// The events ledger could not be read: show nothing, record
        /// nothing, retry at the next seam. Never show-and-lose.
        case deferredEventsUnavailable
        /// Not a seam: celebrations never fire here.
        case notAtSeam
        /// Suppressed (Focus mode / Do Not Disturb): the pending
        /// milestones WAIT, unconsumed, for the next eligible seam.
        case suppressed(pendingCount: Int)
        /// Show this one now; the rest wait for the next seam.
        case present(MolibooMilestone, waiting: [MolibooMilestone])
        /// Nothing pending.
        case none
    }

    /// The whole restraint decision, with no side effects: given the
    /// detected candidates, the server's recorded keys (nil when the
    /// read failed), the suppression state and the seam, decide.
    /// Recording happens only as a consequence of `.present` (on show)
    /// and of dismissal — this function never consumes anything.
    static func evaluate(candidates: [MolibooMilestone],
                         recordedKeys: Set<String>?,
                         suppressed: Bool,
                         seam: MolibooCelebrationSeam) -> Outcome {
        guard seam == .worldArrival else { return .notAtSeam }
        guard let recordedKeys else { return .deferredEventsUnavailable }
        let pending = candidates.filter { !recordedKeys.contains($0.idempotencyKey) }
        guard !pending.isEmpty else { return .none }
        if suppressed { return .suppressed(pendingCount: pending.count) }
        // One at a time: biggest first; within one priority the
        // earlier fact wins (goal completions: oldest completedAt
        // first); key order breaks remaining ties so the choice is
        // deterministic. The rest wait for the next seam.
        let ordered = pending.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            if let a = $0.orderingDate, let b = $1.orderingDate, a != b { return a < b }
            return $0.idempotencyKey < $1.idempotencyKey
        }
        return .present(ordered[0], waiting: Array(ordered.dropFirst()))
    }
}

// MARK: - Server celebration ledger (PR #421, deployed)

/// Thin client for the celebration events endpoints, in the same style
/// as `MolibooGenesisAPI`: every call goes through
/// `GreenfieldClient.authenticatedJSON` and inherits its envelope,
/// refresh and step-up contract.
///
/// VERIFIED CONTRACT (register-moliboo-celebration-routes.ts +
/// domains/moliboo-celebrations/service.ts, PR #421):
///   POST /v1/me/moliboo/events  { eventType, idempotencyKey, … }
///        Both values MUST start with "celebration:" (service-layer
///        fence). 201 on first record, 200 on replay with the original
///        row — replaying a record is always safe.
///   GET  /v1/me/moliboo/events → { events: [ { eventId, eventType,
///        idempotencyKey, … } ] }, newest first, celebration-fenced.
struct MolibooCelebrationEventsAPI: Sendable {
    let client: GreenfieldClient

    enum Path {
        static let events = "/v1/me/moliboo/events"
    }

    /// The idempotency keys of every celebration already recorded for
    /// this account. Throws on any failure — the caller defers.
    func recordedKeys() async throws -> Set<String> {
        let value = try await client.authenticatedJSON("GET", path: Path.events)
        let events = value["events"]?.array ?? value.array ?? []
        return Set(events.compactMap { $0["idempotencyKey"]?.string })
    }

    /// Records one celebration. Idempotent server-side: calling this
    /// twice with the same milestone writes one row.
    func record(_ milestone: MolibooMilestone) async throws {
        let body: JSONValue = .object([
            "eventType": .string(milestone.eventType),
            "idempotencyKey": .string(milestone.idempotencyKey),
        ])
        _ = try await client.authenticatedJSON("POST", path: Path.events, body: body)
    }
}

/// The governed-mission read behind the first-delegated-task detector.
/// Uses the same endpoints S5's `NodusMissionClient` uses; the detail
/// decode reuses `NodusMissionDetail` so "completed execution" means
/// exactly what the chat surface means by it.
struct MolibooDelegatedTaskAPI: Sendable {
    let client: GreenfieldClient

    /// Detail fetches are bounded: the detector inspects at most this
    /// many completed missions per seam before giving up for the day.
    static let maxDetailFetches = 5

    func firstCompletedTask(companionName: String) async throws -> MolibooMilestone? {
        let value = try await client.authenticatedJSON("GET", path: "/v1/intelligence/missions")
        let items = value.array ?? value["items"]?.array ?? value["missions"]?.array ?? []
        let summaries: [MolibooMissionSummary] = items.compactMap { item in
            guard let id = item["id"]?.string ?? item["missionId"]?.string,
                  let status = item["status"]?.string else { return nil }
            return MolibooMissionSummary(id: id, objective: item["objective"]?.string ?? "", status: status)
        }
        for summary in MolibooDelegatedTaskDetector.completedSummaries(summaries).prefix(Self.maxDetailFetches) {
            let detailValue = try await client.authenticatedJSON("GET", path: "/v1/intelligence/missions/\(summary.id)")
            guard let detail = try? NodusMissionDetail(json: detailValue) else { continue }
            let objective = detail.objective.isEmpty ? summary.objective : detail.objective
            if let candidate = MolibooDelegatedTaskDetector.candidate(objective: objective,
                                                                      hasCompletedExecution: detail.completedExecution != nil,
                                                                      companionName: companionName) {
                return candidate
            }
        }
        return nil
    }
}

/// The goal-scoped completion read behind the goal detector
/// (modula-goals DESIGN §6.2): every page of
/// GET /v1/me/goals?status=completed, through the shipped goals
/// client. All pages are read because the list is updated_at-ordered:
/// the oldest uncelebrated completion may sit on any page, and
/// presenting a newer one first would break oldest-first.
struct MolibooGoalCompletionAPI: Sendable {
    let client: GreenfieldClient

    /// Page reads are bounded per seam, like the task detector's.
    static let maxPages = 10

    func completedGoals() async throws -> [GoalDto] {
        var all: [GoalDto] = []
        var cursor: String?
        for _ in 0..<Self.maxPages {
            let page = try await client.listGoals(filter: .completed, cursor: cursor, limit: 50)
            all.append(contentsOf: page.items)
            guard page.hasMore, let next = page.nextCursor else { break }
            cursor = next
        }
        return all
    }
}

// MARK: - Celebration store (the seam-facing coordinator)

/// Coordinates one World visit's celebration decision: reads the
/// ledger, runs the detectors over the visit's real inputs, applies
/// the restraint engine, and owns the presented milestone's record.
/// Created per World appearance flow by the view; all state here is
/// presentation state — the durable truth is the server's ledger.
@MainActor @Observable
final class MolibooCelebrationStore {
    // The store's four sources as closures, so the World-arrival
    // regression test can drive this exact store (presentation and
    // record-on-show included) against an in-memory ledger. The
    // production initialiser below wires the same three APIs as before.
    private let fetchRecordedKeys: @Sendable () async throws -> Set<String>
    private let recordMilestone: @Sendable (MolibooMilestone) async throws -> Void
    private let fetchCompletedGoals: @Sendable () async throws -> [GoalDto]
    private let fetchFirstCompletedTask: @Sendable (String) async throws -> MolibooMilestone?

    /// The milestone on screen now, if any. One at a time, always.
    private(set) var presented: MolibooMilestone?
    /// Whether `presented`'s record has been confirmed written.
    private var presentedRecorded = false

    init(client: GreenfieldClient) {
        let eventsAPI = MolibooCelebrationEventsAPI(client: client)
        let taskAPI = MolibooDelegatedTaskAPI(client: client)
        let goalAPI = MolibooGoalCompletionAPI(client: client)
        self.fetchRecordedKeys = { try await eventsAPI.recordedKeys() }
        self.recordMilestone = { try await eventsAPI.record($0) }
        self.fetchCompletedGoals = { try await goalAPI.completedGoals() }
        self.fetchFirstCompletedTask = { try await taskAPI.firstCompletedTask(companionName: $0) }
    }

    init(fetchRecordedKeys: @escaping @Sendable () async throws -> Set<String>,
         recordMilestone: @escaping @Sendable (MolibooMilestone) async throws -> Void,
         fetchCompletedGoals: @escaping @Sendable () async throws -> [GoalDto],
         fetchFirstCompletedTask: @escaping @Sendable (String) async throws -> MolibooMilestone?) {
        self.fetchRecordedKeys = fetchRecordedKeys
        self.recordMilestone = recordMilestone
        self.fetchCompletedGoals = fetchCompletedGoals
        self.fetchFirstCompletedTask = fetchFirstCompletedTask
    }

    /// THE SEAM: arriving at World. Callers pass the visit's real
    /// inputs (the revealed companion, the server bonding state,
    /// whether the origin certificate is in hand for the anniversary
    /// card, and the composed suppression state). Anything missing
    /// simply yields no candidate for its milestone — never a guess.
    func evaluateAtWorldArrival(companion: MolibooGenesisCompanion?,
                                bonding: MolibooBondingState?,
                                hasOriginCertificate: Bool,
                                suppressed: Bool,
                                now: Date = Date()) async {
        // A0 fix 2: no resident, no celebration — and nothing consumed.
        // Goal/first-task candidates must never present a pawprint
        // "Your Moliboo" or record on show while failed/not-born.
        guard let companion else { return }
        guard presented == nil else { return }
        let recorded: Set<String>?
        do {
            recorded = try await fetchRecordedKeys()
        } catch {
            recorded = nil // ledger unreachable → the engine defers
        }
        var candidates: [MolibooMilestone] = []
        if let recorded {
            if hasOriginCertificate, let bornAt = companion.bornAt,
               let anniversary = MolibooAnniversaryDetector.candidate(bornAt: bornAt, now: now) {
                candidates.append(.genesisAnniversary(years: anniversary.years,
                                                      anniversaryYear: anniversary.anniversaryYear,
                                                      bornAt: bornAt,
                                                      registryID: companion.registryID,
                                                      companionName: companion.displayName))
            }
            if let bonding, let bond = MolibooBondDetector.candidate(bonding: bonding, companionName: companion.displayName) {
                candidates.append(bond)
            }
            // Goal completions (DESIGN §6.2): the fact read is the
            // completed-goals list; the ledger read above supplies
            // only the celebrated markers. A failed goals read yields
            // no goal candidates — that source contributes nothing,
            // never an approximation (the greeting's posture, §3.2).
            if let goals = try? await fetchCompletedGoals() {
                candidates.append(contentsOf: MolibooGoalCompletionDetector.candidates(
                    completed: goals, recordedKeys: recorded,
                    companionName: companion.displayName))
            }
            // The mission read is the expensive detector: run it only
            // when its record is not already on the ledger.
            if !recorded.contains(MolibooMilestone.firstDelegatedTask(objective: "", companionName: "").idempotencyKey),
               let task = try? await fetchFirstCompletedTask(companion.displayName) {
                candidates.append(task)
            }
        }
        switch MolibooCelebrationEngine.evaluate(candidates: candidates,
                                                 recordedKeys: recorded,
                                                 suppressed: suppressed,
                                                 seam: .worldArrival) {
        case .present(let milestone, _):
            presented = milestone
            presentedRecorded = false
            await recordPresented() // record on show (§5.2)
        case .deferredEventsUnavailable, .notAtSeam, .suppressed, .none:
            break // wait for the next seam; nothing is consumed
        }
    }

    /// Dismissal (either honest exit): the milestone is recorded,
    /// never repeated. If the on-show record failed, this retries it;
    /// the server's idempotency makes the retry safe. The surface
    /// closes regardless — a celebration never blocks work (§5.2).
    func dismissPresented() async {
        guard presented != nil else { return }
        if !presentedRecorded { await recordPresented() }
        presented = nil
        presentedRecorded = false
    }

    private func recordPresented() async {
        guard let presented else { return }
        do {
            try await recordMilestone(presented)
            if self.presented == presented { presentedRecorded = true }
        } catch {
            // Left unrecorded on purpose: dismissal retries once, and
            // the next seam's ledger read is the final guard.
        }
    }
}
