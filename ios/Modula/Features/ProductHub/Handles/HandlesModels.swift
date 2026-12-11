import Foundation

// MARK: - Handles v1 (Product Hub) — server truth only
//
// Design: product-hub-overhaul HANDLES-AUDIT-DESIGN §2. The server is the
// only authority for status and rarity: this file parses its answers and
// names them for humans, and deliberately contains NO rarity scoring of
// its own. If the endpoints are not on the server yet (404), the screen
// says so — it never grades a name on the phone and dresses the guess up
// as a server answer.
//
// Contract (all signed-in, one exact handle per request, no browsing):
//   POST   /v1/handles/check                  {handle}
//   GET    /v1/me/handle-watchlist
//   PUT    /v1/me/handle-watchlist/:handle
//   DELETE /v1/me/handle-watchlist/:handle
// Claim stays the existing POST /v1/accounts/me/handle; there is no
// buying, selling, price, hold or transfer anywhere in v1.

enum HandleStatus: String, Equatable, Sendable {
    case invalid, claimed, blocked, reserved, available

    var title: String {
        switch self {
        case .invalid: "Invalid"
        case .claimed: "Claimed"
        case .blocked: "Blocked"
        case .reserved: "Reserved"
        case .available: "Available"
        }
    }

    var symbol: String {
        switch self {
        case .invalid: "exclamationmark.circle.fill"
        case .claimed: "person.crop.circle.fill"
        case .blocked: "nosign"
        case .reserved: "lock.circle.fill"
        case .available: "checkmark.circle.fill"
        }
    }
}

enum HandleRarityTier: String, Equatable, Sendable {
    case common, rare, epic, legend

    /// The server may spell the tier "Legend" or "legend"; both are the
    /// same answer. Anything else is not a tier we may invent copy for.
    nonisolated static func parse(_ raw: String?) -> HandleRarityTier? {
        guard let raw else { return nil }
        return HandleRarityTier(rawValue: raw.lowercased())
    }

    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .common: "circle.fill"
        case .rare: "diamond.fill"
        case .epic: "sparkles"
        case .legend: "crown.fill"
        }
    }
}

/// One line of the server's working, e.g. `{code: "length", points: 80}`.
struct HandleRarityFactor: Equatable, Sendable, Identifiable {
    let code: String
    let points: Int
    var id: String { code }

    /// Plain language for the codes the v1 design names. An unknown code
    /// is shown humanised rather than hidden — the breakdown must still
    /// add up in front of the person reading it.
    var label: String {
        switch code {
        case "length": "Length"
        case "letters_only": "Letters only"
        case "digits_only": "Digits only"
        case "mixed", "mixed_letters_digits", "letters_and_digits": "Letters and digits mixed"
        case "trailing_digits", "trailing_digit_run": "Numbers at the end"
        case "separator", "separators": "Separators"
        case "all_same", "all_same_character": "All the same character"
        case "sequence", "full_sequence": "A full sequence"
        case "palindrome": "Reads the same backwards"
        case "repeated_unit", "repeat", "repeated": "A repeated pattern"
        case "pattern_cap", "pattern_capped": "Pattern limit"
        default:
            code.replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
                .capitalized
        }
    }

    var pointsLabel: String { points > 0 ? "+\(points)" : "\(points)" }
}

struct HandleRarity: Equatable, Sendable {
    let tier: HandleRarityTier
    let score: Int
    let rarityVersion: Int?
    let factors: [HandleRarityFactor]
}

/// A server answer about one exact handle. Carries no owner identity of
/// any kind — the design forbids it, and the parser would drop it anyway.
struct HandleResult: Equatable, Sendable, Identifiable {
    let handle: String
    let status: HandleStatus
    let reasonCode: String?
    let isCurrent: Bool
    var watching: Bool
    /// Only ever present for `.available` (enforced at parse, below).
    let rarity: HandleRarity?
    let addedAt: String?

    var id: String { handle }

    /// The one true sentence for this status. Colour and icon accompany
    /// it in the UI; they never carry the meaning alone.
    var message: String {
        if isCurrent { return "This is you." }
        switch status {
        case .available:
            return "Nobody has this handle. Checking doesn’t hold it — it stays free until someone uses it."
        case .claimed:
            return "Someone has this handle."
        case .reserved:
            return reasonCode == "recently_released"
                ? "Recently released — held for a while."
                : "Held by Modula."
        case .blocked:
            // Never which rule or list entry matched.
            return "This handle isn’t allowed."
        case .invalid:
            return Self.invalidMessage(reasonCode: reasonCode)
        }
    }

    nonisolated static func invalidMessage(reasonCode: String?) -> String {
        switch reasonCode {
        case "too_short": "Handles need at least 3 characters."
        case "too_long": "Handles can be at most 30 characters."
        case "bad_characters": "Use lowercase letters or numbers, with dots, dashes or underscores in between."
        case "bad_separators": "Start and end with a letter or number, with one separator at a time."
        default: "That can’t be a handle. Use 3–30 lowercase letters or numbers."
        }
    }

    /// Claimed, reserved and available may be watched; blocked, invalid
    /// and your own current handle may not (design §2.5).
    var isWatchable: Bool {
        !isCurrent && (status == .claimed || status == .reserved || status == .available)
    }

    /// Parse one result object. `candidate`, when given, is the exact
    /// text that was asked about: an answer naming anything else is no
    /// answer, so a stale or crossed response can never land.
    nonisolated static func parse(_ value: JSONValue, candidate: String? = nil,
                                  watchingFallback: Bool = false) -> HandleResult? {
        guard let handle = value["handle"]?.string, !handle.isEmpty,
              candidate == nil || candidate == handle,
              let statusRaw = value["status"]?.string,
              let status = HandleStatus(rawValue: statusRaw.lowercased()) else { return nil }
        return HandleResult(
            handle: handle,
            status: status,
            reasonCode: value["reasonCode"]?.string,
            isCurrent: value["isCurrent"]?.bool ?? false,
            watching: value["watching"]?.bool ?? watchingFallback,
            // Rarity is dropped for every non-available status even if a
            // server sent it: we do not grade other people’s names or
            // paint targets on claimed handles (design §2.4).
            rarity: status == .available ? parseRarity(value["rarity"]) : nil,
            addedAt: value["addedAt"]?.string
        )
    }

    nonisolated static func parseRarity(_ value: JSONValue?) -> HandleRarity? {
        guard let value, value != .null,
              let tier = HandleRarityTier.parse(value["tier"]?.string),
              let score = value["score"]?.int else { return nil }
        let factors = (value["factors"]?.array ?? []).compactMap { factor -> HandleRarityFactor? in
            guard let code = factor["code"]?.string, !code.isEmpty,
                  let points = factor["points"]?.int else { return nil }
            return HandleRarityFactor(code: code, points: points)
        }
        return HandleRarity(tier: tier, score: score,
                            rarityVersion: value["rarityVersion"]?.int, factors: factors)
    }

    /// The watchlist read, with statuses the server resolved fresh.
    /// Accepts the list under `items` (the design’s word), `watchlist`,
    /// or as the bare array. A malformed row fails the whole read rather
    /// than silently shrinking someone’s watchlist; an absent list is
    /// also a failure, never a fake “nothing here”.
    nonisolated static func parseWatchlist(_ value: JSONValue) -> [HandleResult]? {
        guard let rows = value.array ?? value["items"]?.array ?? value["watchlist"]?.array else { return nil }
        var results: [HandleResult] = []
        for row in rows {
            guard let result = parse(row, watchingFallback: true) else { return nil }
            results.append(result)
        }
        return results
    }
}

/// What a failed Handles request actually means, kept distinct so the UI
/// never shows a fake status for any of them.
enum HandlesFailure: Equatable, Sendable {
    /// 404: the routes are not registered on this server build yet.
    /// The design’s check answers invalid input with a 200, so a 404
    /// here can only be the missing route.
    case notDeployed
    case rateLimited
    case signedOut
    case offline
    case watchlistFull
    case cooldown
    case failed

    nonisolated static func classify(_ error: Error) -> HandlesFailure {
        if error is URLError { return .offline }
        guard let api = error as? APIError else { return .failed }
        if api.isRouteNotFound { return .notDeployed }
        switch api {
        case .unauthenticated, .rejected(401, _):
            return .signedOut
        case .rejected(429, _), .rejected(_, "RATE_LIMITED"), .rejected(_, "TOO_MANY_REQUESTS"):
            return .rateLimited
        default:
            let code = api.code ?? ""
            if code.contains("COOLDOWN") { return .cooldown }
            if code.contains("WATCHLIST") && (code.contains("FULL") || code.contains("CAP") || code.contains("LIMIT")) {
                return .watchlistFull
            }
            return .failed
        }
    }

    var message: String {
        switch self {
        case .notDeployed: "Handles isn’t live on this server yet."
        case .rateLimited: "Too many checks for now. Try again in a bit — nothing was checked."
        case .signedOut: "Sign in to Modula to check handles."
        case .offline: "You’re offline, so Modula couldn’t check. No status is shown from memory."
        case .watchlistFull: "Your watchlist is full. Remove a handle to watch another."
        case .cooldown: "You can’t change your handle again yet. Your current handle is unchanged."
        case .failed: "Modula couldn’t answer that just now. Try again."
        }
    }
}
