import Foundation
import Observation

// MARK: - Moliboo Presence S2: care reflection (DESIGN §1.3, §7 row S2)
//
// S1 gave the companion an idle life driven by the clock and Focus. S2 wires
// that life to REAL state: the server bonding domain (MOLIBOO-BONDING-01,
// migration 115). The figure's energy — bounce height, blink rate, breath
// rate, willingness to initiate a Play beat, and a subtle stage dim — derives
// from the bonding state the server computes from care history. Nothing here
// invents a care state: when the server has not answered (no revealed
// companion, no instance id, request failed), the profile is `.neutral`,
// which is exactly S1's behaviour.
//
// A neglected companion is QUIETER, never sad: this file has no expression,
// no sad face and no guilt copy. The care panel keeps telling the truth
// numerically from the local care store, exactly as before; the server
// bonding state only moves the figure. Identity is untouched: nothing here
// reads or writes name, face, body, colours or the certificate.
//
// CLIENT/SERVER FIT (verified 2026-12-09 against modula-latest
// services/greenfield-api/src/app/register-moliboo-bonding-routes.ts and
// src/domains/moliboo-bonding/service.ts):
//   GET  /v1/me/moliboos/:instanceId/bonding
//        → { instanceId, currentStreak, longestStreak, totalCareDays,
//            totalCareActions, lastCareDate, bondLevel }
//        Bond level is derived server-side from TOTAL care days:
//        1 = 0–6, 2 = 7–29, 3 = 30–89, 4 = 90+ (thresholds 7/30/90).
//   POST /v1/me/moliboos/:instanceId/care  { action: feed|play|groom|chat }
//        → { instanceId, action, performedAt, created, bonding: <state> }
//        Idempotent per UTC day per action. Both routes require the
//        moliboo:bonding capability (granted to every standard session).
// The instance id is the Genesis instance UUID: the server Genesis DTO
// already sends it as `instanceId`; S2 adds the matching parse to
// `MolibooGenesisCompanion`. Before S2 the native app had NO bonding
// client at all — the local `MolibooCareStore` is a separate, local-only
// system and stays exactly as it is.

// MARK: - Server care actions

/// The four care actions the server bonding domain records. Deliberately a
/// separate, smaller vocabulary than the local `MolibooCareAction` set:
/// only local actions with an honest server counterpart are ever recorded
/// (see `forLocalCareAction`); the rest stay local, as they always were.
enum MolibooServerCareAction: String, CaseIterable, Equatable, Sendable {
    case feed, play, groom, chat

    /// The server action a local care action honestly corresponds to, or
    /// nil when it has no counterpart. Bath IS grooming; cuddle, nap,
    /// dance and photo have no server action and are never recorded as
    /// something they are not.
    static func forLocalCareAction(_ action: MolibooCareAction) -> MolibooServerCareAction? {
        switch action {
        case .feed: return .feed
        case .play: return .play
        case .bath: return .groom
        case .cuddle, .nap, .dance, .photo: return nil
        }
    }
}

// MARK: - Bonding state (the server's derived truth)

/// The bonding state exactly as `GET .../bonding` returns it. Bond level
/// and streaks are computed by the server from care history on read; the
/// client stores the answer, it never recomputes a level for display.
struct MolibooBondingState: Equatable, Sendable {
    var instanceId: String
    var currentStreak: Int
    var longestStreak: Int
    /// Distinct UTC days with at least one care action.
    var totalCareDays: Int
    var totalCareActions: Int
    /// Most recent UTC care day, "YYYY-MM-DD", or nil when no care has
    /// ever been recorded.
    var lastCareDate: String?
    /// 1–4, derived server-side from total care days (thresholds 7/30/90).
    var bondLevel: Int
}

extension MolibooBondingState {
    init?(json: JSONValue) {
        guard let instanceId = json["instanceId"]?.string, !instanceId.isEmpty,
              let totalCareDays = json["totalCareDays"]?.int,
              let bondLevel = json["bondLevel"]?.int else { return nil }
        self.instanceId = instanceId
        self.currentStreak = json["currentStreak"]?.int ?? 0
        self.longestStreak = json["longestStreak"]?.int ?? 0
        self.totalCareDays = totalCareDays
        self.totalCareActions = json["totalCareActions"]?.int ?? 0
        self.lastCareDate = json["lastCareDate"]?.string
        self.bondLevel = min(4, max(1, bondLevel))
    }
}

/// Pure bonding maths, kept in step with the server so tests can pin the
/// contract. The server remains the source of truth for the live level;
/// this mirror exists so the thresholds (7/30/90) are executable spec on
/// the client side too.
enum MolibooBondingMath {
    /// Bond level for a total care-day count: 1 = 0–6, 2 = 7–29,
    /// 3 = 30–89, 4 = 90+. Mirrors `bondLevelForTotalCareDays` in the
    /// server bonding service.
    static func bondLevel(totalCareDays: Int) -> Int {
        if totalCareDays >= 90 { return 4 }
        if totalCareDays >= 30 { return 3 }
        if totalCareDays >= 7 { return 2 }
        return 1
    }

    // Batch P: gregorian, UTC, POSIX and yyyy-MM-dd are all fixed,
    // so one calendar and formatter answer exactly as a fresh pair
    // did on every care and greeting check. Read-only after creation.
    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }()
    nonisolated(unsafe) private static let careDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = utcCalendar
        formatter.timeZone = utcCalendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// Whole UTC days between the last care day ("YYYY-MM-DD", a UTC
    /// calendar date by server contract) and today. Nil when there is no
    /// last care date or it cannot be parsed — callers treat nil as
    /// "no recent care", never as a guessed number.
    static func daysSinceLastCare(lastCareDate: String?, today: Date) -> Int? {
        guard let lastCareDate else { return nil }
        let calendar = utcCalendar
        guard let careDay = careDayFormatter.date(from: lastCareDate) else { return nil }
        let startOfToday = calendar.startOfDay(for: today)
        let days = calendar.dateComponents([.day], from: careDay, to: startOfToday).day
        return days.map { max(0, $0) }
    }
}

// MARK: - Care energy profile (bonding state → idle-life energy)

/// How lively the figure is, derived ONLY from the server bonding state.
/// Every output is a scale on S1's behaviour, so `.neutral` (no bonding
/// state) reproduces S1 exactly. Lower energy only ever QUIETS the figure:
/// smaller bounce, slower blink and breath, no self-initiated Play beats,
/// and a stage dim of at most 8.25 points — a little lower light, never a
/// grey punishment world, and never a sad expression (this type carries
/// no expression at all, by design).
struct MolibooCareEnergyProfile: Equatable, Sendable {
    /// Multiplier on the tap/ambient bounce height (S1: 30 pt at 1.0).
    var bounceScale: Double
    /// Multiplier on the Presence style's blink interval (higher = slower).
    var blinkIntervalScale: Double
    /// Multiplier on the emotion's breathing period (higher = slower).
    var breathPeriodScale: Double
    /// Whether the companion may start an ambient Play beat on its own.
    var mayInitiatePlay: Bool
    /// Extra black overlay opacity on the stage backdrop (0…0.0825).
    var stageDimAmount: Double

    /// No bonding state available: behave exactly as S1 did.
    static let neutral = MolibooCareEnergyProfile(
        bounceScale: 1, blinkIntervalScale: 1, breathPeriodScale: 1,
        mayInitiatePlay: true, stageDimAmount: 0)

    init(bonding: MolibooBondingState?, today: Date) {
        guard let bonding else { self = .neutral; return }
        // Recency of care is the main term: cared for today is full
        // energy; each quieter stretch steps down to a floor of 0.45 —
        // quieter, never still, never zero.
        let recency: Double
        if let days = MolibooBondingMath.daysSinceLastCare(lastCareDate: bonding.lastCareDate, today: today) {
            switch days {
            case 0: recency = 1.0
            case 1: recency = 0.9
            case 2: recency = 0.75
            case 3...6: recency = 0.6
            default: recency = 0.45
            }
        } else {
            recency = 0.45   // no care ever recorded (or an unparseable date)
        }
        // The bond itself lifts energy a little: a long-built bond
        // (levels 2–4) carries the companion through a quiet stretch
        // better than a brand-new one. +0.05 per level above 1, capped.
        let bondLift = 0.05 * Double(min(4, max(1, bonding.bondLevel)) - 1)
        let energy = min(1.0, recency + bondLift)
        self.init(bounceScale: energy,
                  blinkIntervalScale: 2 - energy,
                  breathPeriodScale: 1.5 - 0.5 * energy,
                  mayInitiatePlay: energy >= 0.7,
                  stageDimAmount: (1 - energy) * 0.15)
    }

    private init(bounceScale: Double, blinkIntervalScale: Double, breathPeriodScale: Double,
                 mayInitiatePlay: Bool, stageDimAmount: Double) {
        self.bounceScale = bounceScale
        self.blinkIntervalScale = blinkIntervalScale
        self.breathPeriodScale = breathPeriodScale
        self.mayInitiatePlay = mayInitiatePlay
        self.stageDimAmount = stageDimAmount
    }
}

// MARK: - Bonding API client

/// Thin client for the server bonding domain, in the same style as
/// `MolibooGenesisAPI`: every call goes through
/// `GreenfieldClient.authenticatedJSON` and inherits its envelope, refresh
/// and step-up contract. Nothing is cached or invented locally — a failed
/// read leaves the store's previous state (or neutral) standing.
struct MolibooBondingAPI: Sendable {
    let client: GreenfieldClient

    enum Path {
        static func bonding(_ instanceId: String) -> String { "/v1/me/moliboos/\(instanceId)/bonding" }
        static func care(_ instanceId: String) -> String { "/v1/me/moliboos/\(instanceId)/care" }
    }

    /// The derived bonding state for the companion, or nil when the
    /// payload shape is not the server's (never a locally built state).
    func bonding(instanceId: String) async throws -> MolibooBondingState? {
        let value = try await client.authenticatedJSON("GET", path: Path.bonding(instanceId))
        return MolibooBondingState(json: value)
    }

    /// Records one care action for the current UTC day (the server owns
    /// the date) and returns the bonding state the response carries, so
    /// the figure reflects the care in the same beat. Nil when the
    /// response carries no decodable bonding block.
    func recordCare(instanceId: String, action: MolibooServerCareAction) async throws -> MolibooBondingState? {
        let body: JSONValue = .object(["action": .string(action.rawValue)])
        let value = try await client.authenticatedJSON("POST", path: Path.care(instanceId), body: body)
        guard let bonding = value["bonding"] else { return nil }
        return MolibooBondingState(json: bonding)
    }
}

// MARK: - Bonding store

/// The World's bonding state: the last server answer, and the energy
/// profile derived from it. A failed load or record keeps the previous
/// state; no state at all means the neutral profile (S1 behaviour).
@MainActor @Observable
final class MolibooBondingStore {
    private let api: MolibooBondingAPI
    private(set) var state: MolibooBondingState?
    private(set) var loadedInstanceId: String?

    init(client: GreenfieldClient) {
        self.api = MolibooBondingAPI(client: client)
    }

    /// The figure's current energy. Recomputed on read so a day rollover
    /// (care yesterday is no longer care today) is reflected without a
    /// reload — the derivation is pure and cheap.
    var profile: MolibooCareEnergyProfile {
        MolibooCareEnergyProfile(bonding: state, today: Date())
    }

    func load(instanceId: String) async {
        guard loadedInstanceId != instanceId || state == nil else { return }
        do {
            if let fetched = try await api.bonding(instanceId: instanceId) {
                state = fetched
                loadedInstanceId = instanceId
            }
        } catch {
            // Unreachable server: the figure stays neutral. No error is
            // shown for ambience — the care panel's own truth is local
            // and unaffected.
        }
    }

    /// Records a care action server-side and adopts the bonding state
    /// the server returns. Failure leaves the current state standing.
    func recordCare(instanceId: String, action: MolibooServerCareAction) async {
        do {
            if let updated = try await api.recordCare(instanceId: instanceId, action: action) {
                state = updated
                loadedInstanceId = instanceId
            }
        } catch {
            // The local care action already happened truthfully in the
            // local store; the server record is retried implicitly by
            // the next action or load. Nothing is faked in the meantime.
        }
    }
}
