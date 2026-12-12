import Foundation

/// Goals domain (modula-goals DESIGN.md §§2–3, §7; server contract
/// shipped in production at migration tip 175, commit 8832137c):
/// personal goals owned by the caller's personal actor only. Progress
/// is a SERVER fact, never a client assertion: `currentAmount`,
/// `progressPercent`, `progressUpdatedAt`, `streakCurrentDays`,
/// `status` and `completedAt` are computed by the server from the
/// recorded progress history and appear in NO request body this client
/// can build — the request builders below are the fence, and the route
/// schemas reject smuggled fields besides (`additionalProperties:
/// false`). Progress is recorded as signed amount entries
/// (`amountDelta`) against an immutable `targetAmount` in a named
/// `unit`; a binary goal is simply `targetAmount: 1, unit: "times"`.
/// There is deliberately NO complete endpoint: completion is a fact
/// the server derives when recorded progress reaches the target.
///
/// Models are hand-written against the shipped server contract
/// (`packages/api-contracts/src/goals.ts` in modula-latest), following
/// `GreenfieldClient+CompanyPages.swift` conventions: every call goes
/// through `authenticatedJSON` and decodes from `JSONValue`.
///
/// Contract (register-goals-routes.ts):
/// - `POST /v1/me/goals` `{idempotencyKey?, title, unit?, targetAmount,
///   deadlineAt?}` → `{goal}` (201, or 200 on idempotent replay).
/// - `GET /v1/me/goals?status&cursor&limit` → CursorPage `{items,
///   nextCursor, hasMore}`; status: active (default) | completed |
///   archived | all. Soft-deleted goals are never listed.
/// - `GET /v1/me/goals/:goalId` → `{goal, recentProgress}` (latest 20).
/// - `PATCH /v1/me/goals/:goalId` `{expectedVersion, title?,
///   deadlineAt?}` — title/deadline ONLY; target and unit are
///   immutable in v1.
/// - `POST /v1/me/goals/:goalId/progress` `{amountDelta, note?,
///   idempotencyKey?}` → `{goal, entry, created}`; may complete the
///   goal — the response goal carries the derived completion.
/// - `POST /v1/me/goals/:goalId/archive` `{expectedVersion}` → `{goal}`.
/// - `DELETE /v1/me/goals/:goalId?expectedVersion=` → `{deleted: true}`
///   (soft-delete tombstone; the id is thereafter NOT_FOUND).

// MARK: - Status + list filter (§2.2)

enum GoalStatus: String, CaseIterable, Equatable, Hashable, Sendable {
    case active, completed, archived
}

/// The list endpoint's `status` query values (§2.2): the three stored
/// statuses plus `all`. The default segment is Active.
enum GoalListFilter: String, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case active, completed, archived, all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .active: "Active"
        case .completed: "Completed"
        case .archived: "Archived"
        case .all: "All"
        }
    }

    /// The exact wire value for the `status` query parameter.
    var queryValue: String { rawValue }
}

// MARK: - DTOs (§2.1 — field-for-field with api-contracts goals.ts)

struct GoalDto: Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var idempotencyKey: String?
    var title: String
    /// Display label only (e.g. "km", "pages", "times"); never math.
    var unit: String
    /// > 0, set at create, immutable in v1.
    var targetAmount: Double
    /// SERVER-computed: sum of progress entries, clamped at 0.
    var currentAmount: Double
    /// SERVER-computed: floor(100 * current / target), capped at 100.
    var progressPercent: Int
    /// SERVER-computed: max(entry.recordedAt), or null before progress.
    var progressUpdatedAt: String?
    var deadlineAt: String?
    var status: GoalStatus
    /// Stamped exactly once, at the active → completed flip.
    var completedAt: String?
    /// SERVER-computed from entry history in the actor's timezone.
    var streakCurrentDays: Int
    /// SERVER-computed history (find 58): distinct local days with
    /// positive progress and the longest run ever. A miss ends the
    /// current streak; it never erases these. 0 from an older server
    /// that does not send them yet, and the UI then shows nothing.
    var progressDays: Int = 0
    var streakLongestDays: Int = 0
    /// Optimistic-concurrency revision, as drafts.
    var version: Int
    var createdAt: String
    var updatedAt: String

    var deadline: Date? { GoalISODate.parse(deadlineAt) }
    var completedDate: Date? { GoalISODate.parse(completedAt) }
    var progressUpdatedDate: Date? { GoalISODate.parse(progressUpdatedAt) }

    static func from(_ value: JSONValue) -> GoalDto? {
        guard let id = value["id"]?.string,
              let title = value["title"]?.string,
              let statusRaw = value["status"]?.string,
              let status = GoalStatus(rawValue: statusRaw) else { return nil }
        return GoalDto(
            id: id,
            idempotencyKey: value["idempotencyKey"]?.string,
            title: title,
            unit: value["unit"]?.string ?? "times",
            targetAmount: value["targetAmount"]?.number ?? 0,
            currentAmount: value["currentAmount"]?.number ?? 0,
            progressPercent: value["progressPercent"]?.int ?? 0,
            progressUpdatedAt: value["progressUpdatedAt"]?.string,
            deadlineAt: value["deadlineAt"]?.string,
            status: status,
            completedAt: value["completedAt"]?.string,
            streakCurrentDays: value["streakCurrentDays"]?.int ?? 0,
            progressDays: value["progressDays"]?.int ?? 0,
            streakLongestDays: value["streakLongestDays"]?.int ?? 0,
            version: value["version"]?.int ?? 1,
            createdAt: value["createdAt"]?.string ?? "",
            updatedAt: value["updatedAt"]?.string ?? ""
        )
    }
}

struct GoalProgressEntryDto: Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var goalId: String
    /// Signed; positive progress, negative = correction.
    var amountDelta: Double
    var note: String?
    /// Server timestamp, never client-supplied.
    var recordedAt: String

    var recordedDate: Date? { GoalISODate.parse(recordedAt) }

    static func from(_ value: JSONValue) -> GoalProgressEntryDto? {
        guard let id = value["id"]?.string,
              let goalId = value["goalId"]?.string,
              let amountDelta = value["amountDelta"]?.number else { return nil }
        return GoalProgressEntryDto(
            id: id,
            goalId: goalId,
            amountDelta: amountDelta,
            note: value["note"]?.string,
            recordedAt: value["recordedAt"]?.string ?? ""
        )
    }
}

/// One page of the list endpoint: the contracts `CursorPage<GoalDto>`.
struct GoalPage: Equatable, Sendable {
    var items: [GoalDto]
    var nextCursor: String?
    var hasMore: Bool

    static func from(_ value: JSONValue) -> GoalPage {
        GoalPage(
            items: (value["items"]?.array ?? []).compactMap(GoalDto.from),
            nextCursor: value["nextCursor"]?.string,
            hasMore: value["hasMore"]?.bool ?? false
        )
    }
}

/// The detail read: `{goal, recentProgress}`.
struct GoalDetail: Equatable, Sendable {
    var goal: GoalDto
    var recentProgress: [GoalProgressEntryDto]

    static func from(_ value: JSONValue) -> GoalDetail? {
        guard let goalValue = value["goal"], let goal = GoalDto.from(goalValue) else { return nil }
        return GoalDetail(
            goal: goal,
            recentProgress: (value["recentProgress"]?.array ?? []).compactMap(GoalProgressEntryDto.from)
        )
    }
}

/// The record-progress outcome: `{goal, entry, created}`. `created` is
/// false on an idempotent replay — the entry (and any completion it
/// caused) happened exactly once, on the first call.
struct RecordGoalProgressOutcome: Equatable, Sendable {
    var goal: GoalDto
    var entry: GoalProgressEntryDto?
    var created: Bool

    static func from(_ value: JSONValue) -> RecordGoalProgressOutcome? {
        guard let goalValue = value["goal"], let goal = GoalDto.from(goalValue) else { return nil }
        return RecordGoalProgressOutcome(
            goal: goal,
            entry: value["entry"].map(GoalProgressEntryDto.from) ?? nil,
            created: value["created"]?.bool ?? false
        )
    }
}

// MARK: - ISO dates

/// Server instants arrive as ISO-8601 with fractional seconds
/// (e.g. "2026-12-09T23:28:45.188Z"). Parsing tolerates both shapes;
/// formatting always emits the fractional form the route schemas
/// accept (maxLength 64).
enum GoalISODate {
    // Never mutated after creation; formatters are thread-safe for
    // parsing/formatting (same pattern as ModulaISODate).
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        return fractional.date(from: raw) ?? plain.date(from: raw)
    }

    static func string(from date: Date) -> String { fractional.string(from: date) }
}

// MARK: - Idempotency keys (§3.1)

/// Per-intent idempotency keys, generated client-side ONCE per user
/// intent and reused across retries of that intent, so a retried
/// create or record-progress never double-creates or double-counts.
/// The server caps keys at 200 chars; these are far under it.
enum GoalIdempotency {
    static func newCreateKey() -> String { "goal-create-\(UUID().uuidString)" }
    static func newProgressKey() -> String { "goal-progress-\(UUID().uuidString)" }
}

// MARK: - Request bodies (the fence — pure and testable)

/// The ONLY wire shapes this client can send. There is no
/// `progressPercent`, `currentAmount`, `status`, `completedAt` or
/// `streakCurrentDays` key in any of them — those are server facts,
/// and the route schemas reject them besides.
enum GoalRequestBodies {
    static func create(title: String, unit: String?, targetAmount: Double,
                       deadlineAt: String?, idempotencyKey: String) -> JSONValue {
        var body: [String: JSONValue] = [
            "title": .string(title),
            "targetAmount": .number(targetAmount),
            "idempotencyKey": .string(idempotencyKey),
        ]
        if let unit, !unit.isEmpty { body["unit"] = .string(unit) }
        if let deadlineAt { body["deadlineAt"] = .string(deadlineAt) }
        return .object(body)
    }

    /// Title/deadline ONLY (UpdateGoalInput — the type is the fence).
    /// A nil title omits the key; a nil deadline CLEARS it (explicit
    /// null), matching the contract's `deadlineAt?: string | null`.
    static func update(title: String?, deadlineAt: String?, clearDeadline: Bool,
                       expectedVersion: Int) -> JSONValue {
        var body: [String: JSONValue] = ["expectedVersion": .number(Double(expectedVersion))]
        if let title { body["title"] = .string(title) }
        if let deadlineAt { body["deadlineAt"] = .string(deadlineAt) }
        else if clearDeadline { body["deadlineAt"] = .null }
        return .object(body)
    }

    static func recordProgress(amountDelta: Double, note: String?,
                               idempotencyKey: String) -> JSONValue {
        var body: [String: JSONValue] = [
            "amountDelta": .number(amountDelta),
            "idempotencyKey": .string(idempotencyKey),
        ]
        if let note, !note.isEmpty { body["note"] = .string(note) }
        return .object(body)
    }

    static func archive(expectedVersion: Int) -> JSONValue {
        .object(["expectedVersion": .number(Double(expectedVersion))])
    }
}

// MARK: - Endpoints

extension GreenfieldClient {
    private static func goalPathComponent(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
    }

    /// Creates a goal. The caller supplies ONE idempotency key per
    /// create intent and reuses it across retries of that intent.
    func createGoal(title: String, unit: String?, targetAmount: Double,
                    deadlineAt: String?, idempotencyKey: String) async throws -> GoalDto {
        let value = try await authenticatedJSON(
            "POST",
            path: "/v1/me/goals",
            body: GoalRequestBodies.create(title: title, unit: unit, targetAmount: targetAmount,
                                           deadlineAt: deadlineAt, idempotencyKey: idempotencyKey)
        )
        guard let goalValue = value["goal"], let goal = GoalDto.from(goalValue) else {
            throw APIError.invalidResponse
        }
        return goal
    }

    /// One page of the caller's goals under `filter` (§2.2 ordering:
    /// updated_at DESC, goal_id DESC, opaque cursor).
    func listGoals(filter: GoalListFilter, cursor: String? = nil, limit: Int = 20) async throws -> GoalPage {
        var path = "/v1/me/goals?status=\(filter.queryValue)&limit=\(limit)"
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        let value = try await authenticatedJSON("GET", path: path)
        return GoalPage.from(value)
    }

    /// One goal plus its recent progress history (latest 20 entries).
    func goalDetail(goalId: String) async throws -> GoalDetail {
        let value = try await authenticatedJSON(
            "GET",
            path: "/v1/me/goals/\(Self.goalPathComponent(goalId))"
        )
        guard let detail = GoalDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    /// Title/deadline only, guarded by `expectedVersion` (a stale
    /// version is a server CONFLICT, surfaced untouched).
    func updateGoal(goalId: String, title: String?, deadlineAt: String?, clearDeadline: Bool,
                    expectedVersion: Int) async throws -> GoalDto {
        let value = try await authenticatedJSON(
            "PATCH",
            path: "/v1/me/goals/\(Self.goalPathComponent(goalId))",
            body: GoalRequestBodies.update(title: title, deadlineAt: deadlineAt,
                                           clearDeadline: clearDeadline, expectedVersion: expectedVersion)
        )
        guard let goalValue = value["goal"], let goal = GoalDto.from(goalValue) else {
            throw APIError.invalidResponse
        }
        return goal
    }

    /// Records ONE progress entry. The `idempotencyKey` is generated
    /// once per user intent by the caller and reused across retries —
    /// a replay returns the original entry with `created: false` and
    /// never double-counts. The returned goal may have just completed
    /// (status/completedAt are the server's derivation, §3.2).
    func recordGoalProgress(goalId: String, amountDelta: Double, note: String?,
                            idempotencyKey: String) async throws -> RecordGoalProgressOutcome {
        let value = try await authenticatedJSON(
            "POST",
            path: "/v1/me/goals/\(Self.goalPathComponent(goalId))/progress",
            body: GoalRequestBodies.recordProgress(amountDelta: amountDelta, note: note,
                                                   idempotencyKey: idempotencyKey)
        )
        guard let outcome = RecordGoalProgressOutcome.from(value) else {
            throw APIError.invalidResponse
        }
        return outcome
    }

    /// Archives an active or completed goal (a status, not a delete).
    func archiveGoal(goalId: String, expectedVersion: Int) async throws -> GoalDto {
        let value = try await authenticatedJSON(
            "POST",
            path: "/v1/me/goals/\(Self.goalPathComponent(goalId))/archive",
            body: GoalRequestBodies.archive(expectedVersion: expectedVersion)
        )
        guard let goalValue = value["goal"], let goal = GoalDto.from(goalValue) else {
            throw APIError.invalidResponse
        }
        return goal
    }

    /// Soft-deletes a goal (tombstone, §4), guarded by
    /// `expectedVersion` as a query parameter, as drafts' DELETE.
    func deleteGoal(goalId: String, expectedVersion: Int) async throws {
        let _: JSONValue = try await authenticatedJSON(
            "DELETE",
            path: "/v1/me/goals/\(Self.goalPathComponent(goalId))?expectedVersion=\(expectedVersion)"
        )
    }
}
