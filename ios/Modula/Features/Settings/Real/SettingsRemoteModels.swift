import Foundation

// Typed models for the settings endpoints added in settings-backend-v2.

struct AppPreferencesResponse: Decodable, Sendable, Equatable {
    struct Digests: Decodable, Sendable, Equatable {
        struct Delivery: Decodable, Sendable, Equatable, Identifiable {
            var id: String { "\(kind)-\(period)" }
            let kind: String
            let period: String
            let outcome: String
            let at: String
        }
        struct Schedule: Decodable, Sendable, Equatable {
            let morning: String
            let weekly: String
        }
        let deliveryEmail: String?
        let emailVerified: Bool
        let weeklyEnabled: Bool
        let morningEnabled: Bool
        let timeZone: String
        let schedule: Schedule
        let recent: [Delivery]
    }
    let preferences: [String: JSONValue]
    let version: Int
    let digests: Digests
}

struct RelationshipListResponse: Decodable, Sendable, Equatable {
    struct Item: Decodable, Sendable, Equatable, Identifiable {
        var id: String { profileId }
        let profileId: String
        let actorId: String
        let handle: String
        let displayName: String
        let avatarUrl: String?
        let since: String
    }
    let items: [Item]
}

struct CreatorInsightsResponse: Decodable, Sendable, Equatable {
    struct Totals: Decodable, Sendable, Equatable {
        let likes: Int, reactions: Int, comments: Int, shares: Int, saves: Int
        let newFollowers: Int, posts: Int, storyViews: Int, followers: Int
        let postViews: Int = 0, profileViews: Int = 0, reach: Int = 0
        var engagement: Int { likes + reactions + comments + shares + saves }
    }
    struct Point: Decodable, Sendable, Equatable, Identifiable {
        var id: String { date }
        let date: String
        let likes: Int, reactions: Int, comments: Int, shares: Int, saves: Int
        let newFollowers: Int, posts: Int, storyViews: Int
        let postViews: Int = 0, profileViews: Int = 0, reach: Int = 0
        var engagement: Int { likes + reactions + comments + shares + saves }
        var day: Date { CreatorInsightsResponse.dayFormatter.date(from: date) ?? .distantPast }
    }
    struct TopPost: Decodable, Sendable, Equatable, Identifiable {
        var id: String { postId }
        let postId: String
        let kind: String
        let excerpt: String
        let createdAt: String
        let likes: Int, reactions: Int, replies: Int, reposts: Int, shares: Int, saves: Int
        let views: Int = 0
        var interactions: Int { likes + reactions + replies + reposts + shares + saves }
    }
    let days: Int
    let generatedAt: String
    let totals: Totals
    let series: [Point]
    let topPosts: [TopPost]
    let notTracked: [String]
    /// First day any view was recorded for this author. Null until the
    /// first view lands; series before this date are untracked, not zero.
    let viewTrackingSince: String? = nil

    nonisolated(unsafe) static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// Change between the first and second half of the window, as a fraction. Nil when there's no baseline.
    nonisolated static func trend(_ values: [Int]) -> Double? {
        guard values.count >= 2 else { return nil }
        let half = values.count / 2
        let before = values.prefix(half).reduce(0, +)
        let after = values.suffix(values.count - half).reduce(0, +)
        guard before > 0 else { return nil }
        return Double(after - before) / Double(before)
    }
}

struct PayoutsLedgerResponse: Decodable, Sendable, Equatable {
    struct Balance: Decodable, Sendable, Equatable, Identifiable {
        var id: String { currency }
        let currency: String
        let amountMinor: Int
    }
    struct Entry: Decodable, Sendable, Equatable, Identifiable {
        var id: String { entryId }
        let entryId: String
        let kind: String
        let amountMinor: Int
        let currency: String
        let description: String
        let occurredAt: String
    }
    let provider: String?
    let payoutsEnabled: Bool
    let reason: String?
    let balances: [Balance]
    let entries: [Entry]
}

struct InvoicesResponse: Decodable, Sendable, Equatable {
    struct Invoice: Decodable, Sendable, Equatable, Identifiable {
        var id: String { invoiceId }
        let invoiceId: String
        let number: String
        let state: String
        let description: String
        let totalMinor: Int
        let currency: String
        let issuedAt: String
        let paidAt: String?
    }
    let provider: String?
    let items: [Invoice]
}

struct DeletionStatusResponse: Decodable, Sendable, Equatable {
    struct Request: Decodable, Sendable, Equatable {
        let requestId: String
        let state: String
        let requestedAt: String
        let scheduledFor: String?
        let cancellable: Bool
    }
    let request: Request?
    let gracePeriodDays: Int
}

enum SettingsMoney {
    /// Formats minor units (pence, cents) for a currency code.
    nonisolated static func format(minor: Int, currency: String, locale: Locale = .current) -> String {
        let digits = ["JPY", "KRW", "ISK"].contains(currency.uppercased()) ? 0 : 2
        let value = Decimal(minor) / pow(10, digits)
        return value.formatted(.currency(code: currency).locale(locale))
    }
}

enum SettingsISODate {
    nonisolated static func parse(_ value: String?) -> Date? {
        guard let value else { return nil }
        return ModulaISODate.parse(value)  // shared cached formatters
    }
}

enum SettingsRemoteError {
    /// Short, member-facing text for a failed settings request.
    nonisolated static func message(_ error: Error, fallback: String) -> String {
        if case APIError.rejected(_, let code) = error {
            switch code {
            case "RATE_LIMITED": return "Too many attempts. Try again in a few minutes."
            case "VALIDATION_FAILED": return "That didn’t look right. Check it and try again."
            case "STEP_UP_REQUIRED", "FORBIDDEN": return "Confirm it’s you first."
            case "CONFLICT": return "That can’t be done right now."
            case "UNAUTHENTICATED": return "Sign in again to continue."
            default: break
            }
        }
        return fallback
    }
}

// MARK: - Durable settings saves (audit S03)

/// Transport for the settings preference models, injectable so refresh,
/// conflict and failure behaviour is testable without a network.
typealias SettingsTransport = @MainActor (String, String, JSONValue?) async throws -> JSONValue

extension GreenfieldClient {
    nonisolated var settingsTransport: SettingsTransport {
        let transport: SettingsTransport = { method, path, body in
            try await self.authenticatedJSON(method, path: path, body: body)
        }
        return transport
    }
}

enum SettingsPatch {
    /// Merges `incoming` over `base`, key by key. Nested objects merge
    /// per key too, so a categories or quiet-hours change never drops a
    /// sibling change that is still waiting to sync; the newer value
    /// wins only for the exact key it names. Every settings endpoint
    /// here is a partial PATCH on the server (verified in modula-latest:
    /// push preferences, notification preferences scalars, and the
    /// app-preferences merge), so a merged intent can be re-applied
    /// onto a fresher server state after a refresh or a 409.
    nonisolated static func merging(_ base: [String: JSONValue], _ incoming: [String: JSONValue]) -> [String: JSONValue] {
        var result = base
        for (key, value) in incoming {
            if case .object(let existing)? = result[key], case .object(let next) = value {
                result[key] = .object(merging(existing, next))
            } else {
                result[key] = value
            }
        }
        return result
    }

    nonisolated static func isConflict(_ error: Error) -> Bool {
        if case APIError.rejected(409, _)? = error as? APIError { return true }
        return false
    }

    /// Bounded 409 retries: refetch and re-apply the same intent, but
    /// never loop forever against a server that keeps moving.
    static let conflictRetries = 3
    static let unsyncedMessage = "Couldn’t save yet — your change is kept here and is not synced. Check your connection and try again."
}
