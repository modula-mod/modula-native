import Foundation
import Observation

// MARK: - Moliboo Presence S4 — The greeting (DESIGN §3, §7 row S4)
//
// On arriving at World, under the greeting, the companion offers AT
// MOST ONE line, and only when the line is true, specific, and built
// from a structured fact the pipeline actually read (§3.1). The
// greeting's data reach is care + goals ONLY (DECIDED §8.5): the care
// facts come from S2's server bonding state, the goal facts from the
// shipped goals domain (modula-goals DESIGN §6.1, server live at
// migration tip 175, native client PR #539). There is deliberately no
// calendar/reminders source in v1.
//
// THE SILENCE RULE (§3.2): if no signal supports a true line, the
// greeting is SILENCE — this file returns nil, the view renders
// nothing, and there is no filler, no recycled line dressed as fresh,
// and no statistic computed from data the user never gave Modula.
// Every number in every line below is copied from a DTO or the
// bonding state — never recomputed, never rounded into theatre.
//
// PRECEDENCE (§3.1 + modula-goals DESIGN §6.1): deadline first, then
// milestone, then care, then ambience. Within a class, the
// most-recently-changed fact wins; remaining ties break on the
// subject's id, so selection is deterministic. The goal classes sit
// between milestone and care in this implementation's documented
// order: deadline → completion milestone → bond milestone →
// progress moved → streak alive → care today → absence. Exactly one
// line is ever selected — two lines is a dashboard; one line is a
// companion.
//
// SUPPRESSION (§3.3): the line never appears in the Focus MODE (S3's
// `suppressesProactiveGreeting`) or while the user's Focus is Do Not
// Disturb / quiet hours are active. The store applies the composed
// suppression the view passes in; suppressed arrivals consume
// nothing.
//
// FREQUENCY (§3.3): at most one NEW line per arrival (by construction
// — one evaluation per arrival) and at most `maxLinesPerDay` distinct
// lines per day, enforced by the ledger below. A line already shown
// today is not re-shown today.
//
// IDENTITY LINE (§6): nothing here reads or writes the companion's
// name, face, body, colours or certificate, and nothing here switches
// a mode. The greeting may point at a goal or the care panel; it
// never changes the companion's posture.

// MARK: - The line

/// One selected greeting line: the sentence, what tapping it opens
/// (§3.3 — the thing it is about, never an upsell), and a stable key
/// identifying the FACT it was built from, for the frequency ledger.
/// A genuinely new fact (a new progress timestamp, a new completion)
/// is a new key; the same fact re-derived is the same key.
struct MolibooGreetingLine: Equatable, Sendable {
    enum Target: Equatable, Sendable {
        case goal(String)
        case care
        case none
    }

    var text: String
    var target: Target
    var key: String
}

// MARK: - Inputs (snapshots of real reads only)

/// Everything the selector may look at. Each source is optional in
/// the honest way: a nil source means its read FAILED or was never
/// available, and that source then contributes nothing (§3.2 — the
/// line is absent, never approximated). An empty array is a
/// successful read that found nothing.
struct MolibooGreetingInput: Equatable, Sendable {
    /// S2's server bonding state, or nil when no state has loaded.
    var bonding: MolibooBondingState?
    /// Active goals from the goals list read (status=active).
    var activeGoals: [GoalDto]?
    /// Completed goals from the goals list read (status=completed).
    /// NOT assumed completedAt-ordered (the list orders by
    /// updated_at — modula-goals tracker, step-1 reviewer follow-up
    /// #1): the selector sorts by the DTOs' own completedAt.
    var completedGoals: [GoalDto]?
    /// Goal ids whose `celebration:goal-completed:<goalId>` marker
    /// already exists in the #421 celebration ledger — i.e. goals
    /// whose completion has already been celebrated and must not be
    /// greeted as fresh. Nil when the ledger read failed: completion
    /// candidates are then excluded entirely, because "not yet
    /// celebrated" would be unverifiable.
    var celebratedGoalIDs: Set<String>?
    /// The previous World arrival recorded on this device, or nil on
    /// the first arrival ever. Absence and since-last-arrival facts
    /// are derived from it; nil means neither fact exists yet.
    var lastArrivalAt: Date?
    var now: Date
}

// MARK: - The selector (pure)

enum MolibooGreetingSelector {
    /// A deadline this many days out (or nearer, or past) qualifies
    /// (modula-goals DESIGN §6.1: within 7 days).
    static let deadlineWindowDays = 7
    /// Progress counts as "moved" within this window (§6.1: 48 hours).
    static let progressWindow: TimeInterval = 48 * 60 * 60
    /// A streak is "alive" at or beyond this many days (§6.1: ≥ 3;
    /// the same threshold Presence §3.1 and GoalModeSuggestion use).
    static let streakThreshold = 3
    /// An absence is worth naming at or beyond this many whole days.
    /// Below it, returning is ordinary and the greeting stays silent
    /// about it — absence is a fact, never a guilt lever (§3.1).
    static let absenceThresholdDays = 3
    /// The server bond thresholds (7/30/90 care days → levels 2/3/4),
    /// mirrored from `MolibooBondingMath` so a milestone is claimed
    /// only on the exact day-count that earns the level.
    static let bondMilestoneCareDays: Set<Int> = [7, 30, 90]

    /// A candidate line plus its ordering: precedence class first
    /// (lower wins), then the within-class key (lower wins — for
    /// deadlines the earliest deadline; for the recency classes the
    /// negated timestamp, so the most recently changed fact wins),
    /// then the fact key for full determinism.
    private struct Candidate {
        var line: MolibooGreetingLine
        var precedenceClass: Int
        var withinClassKey: Double
    }

    /// All qualifying lines, in precedence order. The store takes the
    /// first one the frequency ledger still allows today.
    static func candidates(for input: MolibooGreetingInput) -> [MolibooGreetingLine] {
        var found: [Candidate] = []
        let calendar = Calendar.current

        if let goals = input.activeGoals {
            for goal in goals where goal.status == .active {
                // 1 — Deadline (near or overdue, not yet complete).
                if let deadline = goal.deadline, goal.progressPercent < 100 {
                    let days = calendar.dateComponents(
                        [.day],
                        from: calendar.startOfDay(for: input.now),
                        to: calendar.startOfDay(for: deadline)).day ?? Int.max
                    if days <= deadlineWindowDays {
                        found.append(Candidate(
                            line: deadlineLine(goal: goal, deadline: deadline, daysUntil: days),
                            precedenceClass: 1,
                            withinClassKey: deadline.timeIntervalSince1970))
                    }
                }
                // 4 — Progress moved within the window.
                if let movedAt = goal.progressUpdatedDate,
                   movedAt <= input.now,
                   input.now.timeIntervalSince(movedAt) <= progressWindow {
                    found.append(Candidate(
                        line: progressLine(goal: goal, movedAt: movedAt, now: input.now, calendar: calendar),
                        precedenceClass: 4,
                        withinClassKey: -movedAt.timeIntervalSince1970))
                }
                // 5 — Streak alive.
                if goal.streakCurrentDays >= streakThreshold {
                    let updated = GoalISODate.parse(goal.updatedAt)?.timeIntervalSince1970 ?? 0
                    found.append(Candidate(
                        line: MolibooGreetingLine(
                            text: "Your \(goal.title) goal has a \(goal.streakCurrentDays)-day streak going.",
                            target: .goal(goal.id),
                            key: "goal-streak:\(goal.id):\(goal.streakCurrentDays)"),
                        precedenceClass: 5,
                        withinClassKey: -updated))
                }
            }
        }

        // 2 — Completion milestone: completed since the last arrival
        // and not yet celebrated. The completion fact is the server's:
        // status + completedAt off the DTO, never a client derivation
        // (modula-goals DESIGN §6.1/§6.2). If the celebration is
        // pending, the celebration wins when step 4's detector ships;
        // until then this line is the seam's honest surface, and once
        // the marker exists the line never fires for that goal again.
        if let completed = input.completedGoals,
           let celebrated = input.celebratedGoalIDs,
           let lastArrival = input.lastArrivalAt {
            for goal in completed where goal.status == .completed {
                guard let completedAt = goal.completedDate,
                      completedAt > lastArrival,
                      !celebrated.contains(goal.id) else { continue }
                found.append(Candidate(
                    line: MolibooGreetingLine(
                        text: "You finished your \(goal.title) goal — \(GoalAmountText.progressLine(for: goal)).",
                        target: .goal(goal.id),
                        key: "goal-completed:\(goal.id):\(goal.completedAt ?? "")"),
                    precedenceClass: 2,
                    withinClassKey: -completedAt.timeIntervalSince1970))
            }
        }

        if let bonding = input.bonding {
            let daysSinceCare = MolibooBondingMath.daysSinceLastCare(
                lastCareDate: bonding.lastCareDate, today: input.now)
            // 3 — Bond milestone: a threshold care-day count reached,
            // with care recorded today (the day it was reached). The
            // level stated is the server's own bondLevel.
            if daysSinceCare == 0,
               bondMilestoneCareDays.contains(bonding.totalCareDays),
               bonding.bondLevel >= 2,
               MolibooBondingMath.bondLevel(totalCareDays: bonding.totalCareDays) == bonding.bondLevel {
                found.append(Candidate(
                    line: MolibooGreetingLine(
                        text: "That's \(bonding.totalCareDays) days of looking after me. Level \(bonding.bondLevel) — I can feel it.",
                        target: .care,
                        key: "bond-milestone:\(bonding.bondLevel):\(bonding.totalCareDays)"),
                    precedenceClass: 3,
                    withinClassKey: 0))
            // 6 — Care today (the care class, §3.1's care row): care
            // was recorded today; the total is the server's count.
            } else if daysSinceCare == 0, bonding.totalCareDays >= 1 {
                let days = bonding.totalCareDays
                found.append(Candidate(
                    line: MolibooGreetingLine(
                        text: "You've looked after me today — that's \(days) \(days == 1 ? "day" : "days") of care so far.",
                        target: .care,
                        key: "care-today:\(bonding.lastCareDate ?? ""):\(days)"),
                    precedenceClass: 6,
                    withinClassKey: 0))
            }
        }

        // 7 — Ambience: return after a real absence. The fact is the
        // device-recorded previous arrival; the line states the
        // absence and nothing else — no invented summary of what
        // happened meanwhile (§3.1's example tease is NOT borrowed:
        // we do not summarise what we did not read).
        if let lastArrival = input.lastArrivalAt {
            let days = calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: lastArrival),
                to: calendar.startOfDay(for: input.now)).day ?? 0
            if days >= absenceThresholdDays {
                found.append(Candidate(
                    line: MolibooGreetingLine(
                        text: "It's been \(days) days since you were last here.",
                        target: .none,
                        key: "absence:\(MolibooGreetingLedger.dayString(lastArrival))"),
                    precedenceClass: 7,
                    withinClassKey: 0))
            }
        }

        return found
            .sorted {
                if $0.precedenceClass != $1.precedenceClass { return $0.precedenceClass < $1.precedenceClass }
                if $0.withinClassKey != $1.withinClassKey { return $0.withinClassKey < $1.withinClassKey }
                return $0.line.key < $1.line.key
            }
            .map(\.line)
    }

    /// The single selected line, or nil — silence (§3.2).
    static func line(for input: MolibooGreetingInput) -> MolibooGreetingLine? {
        candidates(for: input).first
    }

    // MARK: Line builders (values copied from the DTO, never recomputed)

    private static func deadlineLine(goal: GoalDto, deadline: Date, daysUntil: Int) -> MolibooGreetingLine {
        let when: String
        switch daysUntil {
        case ..<0: when = "is overdue"
        case 0: when = "is due today"
        case 1: when = "is due tomorrow"
        default:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_GB")
            formatter.dateFormat = "EEEE"
            when = "is due \(formatter.string(from: deadline))"
        }
        return MolibooGreetingLine(
            text: "Your \(goal.title) goal \(when) — \(goal.progressPercent)% there.",
            target: .goal(goal.id),
            key: "goal-deadline:\(goal.id):\(goal.deadlineAt ?? "")")
    }

    private static func progressLine(goal: GoalDto, movedAt: Date, now: Date, calendar: Calendar) -> MolibooGreetingLine {
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: movedAt),
            to: calendar.startOfDay(for: now)).day ?? 0
        let when = days <= 0 ? "today" : (days == 1 ? "yesterday" : "\(days) days ago")
        return MolibooGreetingLine(
            text: "Your \(goal.title) goal moved \(when) — \(goal.progressPercent)% now.",
            target: .goal(goal.id),
            key: "goal-progress:\(goal.id):\(goal.progressUpdatedAt ?? "")")
    }
}

// MARK: - Frequency ledger (§3.3)

/// Device-local record of the lines already shown, by day. Pure
/// decision (`canShow`) over the stored keys, so the cap is testable
/// without UserDefaults. The cap: a line is never re-shown the same
/// day, and at most `maxLinesPerDay` distinct lines are shown in a
/// day however much data exists.
struct MolibooGreetingLedger: Sendable {
    static let maxLinesPerDay = 3
    static let keyPrefix = "moliboo.greeting.shown."

    nonisolated(unsafe) private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// "2026-12-10" in the device's local calendar — the day the
    /// user is living, which is the day the cap counts.
    static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func canShow(shownKeysToday: [String], key: String) -> Bool {
        !shownKeysToday.contains(key) && shownKeysToday.count < maxLinesPerDay
    }

    func shownKeys(at date: Date) -> [String] {
        defaults.stringArray(forKey: Self.keyPrefix + Self.dayString(date)) ?? []
    }

    func canShow(key: String, at date: Date) -> Bool {
        Self.canShow(shownKeysToday: shownKeys(at: date), key: key)
    }

    func recordShown(key: String, at date: Date) {
        let storageKey = Self.keyPrefix + Self.dayString(date)
        var keys = shownKeys(at: date)
        guard !keys.contains(key) else { return }
        keys.append(key)
        defaults.set(keys, forKey: storageKey)
    }
}

// MARK: - Visit record (the absence fact's source)

/// Device-local record of World arrivals. The previous arrival is a
/// real, recorded fact about THIS device; nothing is inferred from
/// care dates or goal dates in its place.
struct MolibooGreetingVisitStore: Sendable {
    static let lastArrivalKey = "moliboo.greeting.lastWorldArrival"

    nonisolated(unsafe) private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func lastArrival() -> Date? {
        let raw = defaults.double(forKey: Self.lastArrivalKey)
        return raw > 0 ? Date(timeIntervalSince1970: raw) : nil
    }

    func recordArrival(_ date: Date) {
        defaults.set(date.timeIntervalSince1970, forKey: Self.lastArrivalKey)
    }
}

// MARK: - The store (the seam-facing coordinator)

/// Coordinates one World arrival's greeting: reads the real sources
/// (goals list reads + the celebration ledger, through the shipped
/// clients), runs the pure selector, applies the frequency ledger,
/// and records the arrival. Created per World appearance flow by the
/// view; all durable truth stays server-side — this store's only
/// persistence is the device-local ledger and visit record above.
///
/// Failure honesty: each read fails independently into nil, and a nil
/// source contributes nothing. A greeting built from a partial read
/// is still true — it is built only from the sources that answered.
@MainActor @Observable
final class MolibooGreetingStore {
    /// The line for this arrival, or nil — silence (§3.2).
    private(set) var line: MolibooGreetingLine?

    private let ledger = MolibooGreetingLedger()
    private let visits = MolibooGreetingVisitStore()

    /// THE SEAM: arriving at World, after the visit's other inputs
    /// (Genesis, bonding, mode, Focus) have loaded. `suppressed` is
    /// the composed §3.3 state the view resolves (Focus mode, or the
    /// user's Do Not Disturb / quiet hours): a suppressed arrival
    /// shows nothing and consumes nothing, but the arrival itself is
    /// still recorded — the absence fact is about arrivals, not
    /// about lines shown.
    func evaluateAtWorldArrival(client: GreenfieldClient,
                                resident: MolibooGenesisCompanion?,
                                bonding: MolibooBondingState?,
                                suppressed: Bool,
                                now: Date = Date()) async {
        // A0 fix 2: no resident, no greeting, and nothing consumed —
        // not even the arrival stamp, so failed/not-born loses no line.
        guard resident != nil else { line = nil; return }
        // One greeting, one account: the binding is captured before
        // anything is read, threaded through the doors evaluation,
        // and re-checked before the goal reads are used and before
        // anything is recorded. Bonding arrived with this call, so a
        // switch mid-greeting aborts it rather than gating one
        // account's bonding by another account's doors or goals.
        guard let binding = await client.currentAccountBinding() else {
            line = nil; return
        }
        let previousArrival = visits.lastArrival()
        guard !suppressed else {
            if await client.isCurrent(binding) { visits.recordArrival(now) }
            line = nil; return
        }

        // Doors (187), fail closed: the server answers and audits.
        // ONLY an ordinary connectivity failure falls back, and only
        // to a still-fresh cached confirmation (the cache reads
        // stale as closed). An account change, an authentication
        // failure or a cancellation aborts the greeting; a rejection,
        // a missing route or an unreadable answer denies both doors
        // for this greeting without touching the cache fallback. A
        // closed source is not even read -- policy before retrieval,
        // not filtering after.
        let doorAccess: [MolibooDoorDomain: MolibooDoorAccess]
        do {
            doorAccess = try await MolibooDoorsAPI(client: client)
                .evaluate(
                    purpose: .greeting, domains: [.goals, .care],
                    expectedBinding: binding)
        } catch {
            switch MolibooDoorsFailure.classify(error) {
            case .accountChanged, .authentication, .cancelled:
                line = nil; return
            case .connectivity:
                guard await client.isCurrent(binding) else { line = nil; return }
                doorAccess = [
                    .goals: MolibooDoorsCache.access(.goals, purpose: .greeting),
                    .care: MolibooDoorsCache.access(.care, purpose: .greeting),
                ]
            case .other:
                doorAccess = [.goals: .denied, .care: .denied]
            }
        }
        guard await client.isCurrent(binding) else { line = nil; return }
        let goalsOpen = doorAccess[.goals] == .allowed
        let careOpen = doorAccess[.care] == .allowed

        let activeGoals: [GoalDto]?
        if goalsOpen {
            do { activeGoals = try await client.listGoals(filter: .active, limit: 50).items }
            catch { activeGoals = nil }
        } else { activeGoals = nil }
        let completedGoals: [GoalDto]?
        if goalsOpen {
            do { completedGoals = try await client.listGoals(filter: .completed, limit: 20).items }
            catch { completedGoals = nil }
        } else { completedGoals = nil }
        let celebratedGoalIDs: Set<String>?
        if goalsOpen { do {
            let keys = try await MolibooCelebrationEventsAPI(client: client).recordedKeys()
            celebratedGoalIDs = Set(keys.compactMap { key -> String? in
                let prefix = "celebration:goal-completed:"
                return key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : nil
            })
        } catch { celebratedGoalIDs = nil } } else { celebratedGoalIDs = nil }

        // The goal reads above are not binding-threaded; if the
        // account changed while they were in flight they may be the
        // next account's, so the whole greeting is dropped, and
        // nothing -- arrival or ledger -- is recorded for either.
        guard await client.isCurrent(binding) else { line = nil; return }
        visits.recordArrival(now)
        let input = MolibooGreetingInput(
            bonding: careOpen ? bonding : nil,
            activeGoals: activeGoals,
            completedGoals: completedGoals,
            celebratedGoalIDs: celebratedGoalIDs,
            lastArrivalAt: previousArrival,
            now: now)
        let chosen = MolibooGreetingSelector.candidates(for: input)
            .first { ledger.canShow(key: $0.key, at: now) }
        if let chosen { ledger.recordShown(key: chosen.key, at: now) }
        line = chosen
    }
}
