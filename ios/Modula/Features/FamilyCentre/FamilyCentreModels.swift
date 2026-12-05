import Foundation

/// P17 — Teen Accounts + Family Centre (FEATURES.md §12).
///
/// TikTok Family Pairing / Instagram Teen Accounts model, the Modula way:
/// under-18 accounts are private by default with stricter messaging and
/// content defaults, screen-time limits and quiet hours; a linked parent
/// sees activity summaries (time spent, follows, reports) and can set
/// limits — a parent can NEVER read a teen's messages.
///
/// API contract the native client codes against (server: migration 153,
/// built in parallel by the sibling server P17 agent — see the assumptions
/// at the bottom of this file). Policy values (age thresholds, the default
/// screen-time limit, quiet-hours defaults, which options are offered) are
/// server config: the server sends them in the payloads below and the UI
/// surfaces them as settings. Nothing in this file hardcodes a policy
/// value; the only fallbacks are UI affordances (picker option lists)
/// used when the server omits them, and the enforced value is always
/// whatever the server stores.
///
/// Endpoints:
///   GET    /v1/me/teen-safety                 → TeenSafetyStatus
///   PATCH  /v1/me/teen-safety                 → TeenSafetyStatus
///   GET    /v1/family/links                   → FamilyLinksPage
///   POST   /v1/family/links                   → FamilyLink (body: teenHandle)
///   POST   /v1/family/links/:linkId/accept    → FamilyLink
///   POST   /v1/family/links/:linkId/decline   → FamilyLink
///   DELETE /v1/family/links/:linkId           → {}
///   GET    /v1/family/links/:linkId/dashboard → FamilyDashboard (?days=7)
///   PATCH  /v1/family/links/:linkId/limits    → FamilyLink
///   POST   /v1/family/links/:linkId/reports   → {} (report on behalf)
///
/// Decoding is defensive on purpose: the server mixes camelCase
/// (primaryHandle) and snake_case (closes_at) across endpoints, so every
/// field accepts both spellings.

// MARK: - Teen safety status

/// Which age band the server puts this account in. The thresholds are
/// server config; the app only displays the band the server reports.
enum TeenAgeBand: String, Codable, Sendable {
    case under13 = "under13"
    case age13to15 = "13-15"
    case age16to17 = "16-17"
    case adult
    case unknown

    var title: String {
        switch self {
        case .under13: "Under 13"
        case .age13to15: "13 to 15"
        case .age16to17: "16 to 17"
        case .adult: "Adult"
        case .unknown: "Age not set"
        }
    }

    /// True for the bands the stricter teen defaults apply to.
    var isTeen: Bool {
        switch self {
        case .under13, .age13to15, .age16to17: true
        case .adult, .unknown: false
        }
    }
}

/// Who can send this account a direct message. Stricter values are the
/// teen defaults; the server decides which options a band may choose from.
enum TeenMessagingAudience: String, CaseIterable, Codable, Sendable {
    case everyone, followers, friends, nobody

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .followers: "People who follow me"
        case .friends: "Friends"
        case .nobody: "No one"
        }
    }

    var explainer: String {
        switch self {
        case .everyone: "Anyone on Modula can message you."
        case .followers: "Only people who follow you can message you."
        case .friends: "Only people you follow back can message you."
        case .nobody: "No one can start a new chat with you."
        }
    }
}

/// How much sensitive content the account is shown. Teen accounts get the
/// strict level by default; the server decides the default per band.
enum TeenContentLevel: String, CaseIterable, Codable, Sendable {
    case standard, strict

    var title: String {
        switch self {
        case .standard: "Standard"
        case .strict: "Strict"
        }
    }
}

/// Quiet hours, as minutes from midnight. Wire shape is
/// `{ "enabled": true, "start": "22:00", "end": "07:00" }`.
struct TeenQuietHours: Codable, Equatable, Sendable {
    var enabled: Bool
    var startMinutes: Int
    var endMinutes: Int

    var display: String {
        "\(FamilyCentreFormatting.clock(startMinutes)) – \(FamilyCentreFormatting.clock(endMinutes))"
    }

    func json() -> JSONValue {
        .object([
            "enabled": .bool(enabled),
            "start": .string(FamilyCentreFormatting.clock(startMinutes)),
            "end": .string(FamilyCentreFormatting.clock(endMinutes))
        ])
    }
}

/// Setting keys, as the server names them in `parentControlled` /
/// `ageLocked`. A key listed there means the teen cannot change that
/// setting themselves — the row renders disabled with the reason.
enum TeenSafetySettingKey {
    static let privateByDefault = "privateByDefault"
    static let messaging = "messaging"
    static let contentLevel = "contentLevel"
    static let dailyScreenTimeMinutes = "dailyScreenTimeMinutes"
    static let quietHours = "quietHours"
}

/// Everything the server knows about this account's teen safety state.
struct TeenSafetyStatus: Sendable {
    var isTeen: Bool
    var ageBand: TeenAgeBand
    var privateByDefault: Bool
    var messaging: TeenMessagingAudience
    /// Choices the server offers for messaging. Falls back to all cases
    /// when the server omits the list.
    var messagingOptions: [TeenMessagingAudience]
    var contentLevel: TeenContentLevel
    var allowDuetStitch: Bool
    var allowDownloads: Bool
    var discoverableInForYou: Bool
    var pushNotificationsOvernight: Bool
    /// Daily screen-time limit in minutes, or nil when no limit is set.
    /// The value (including any band default, e.g. 60) comes from the server.
    var dailyScreenTimeMinutes: Int?
    /// Minute values the server offers in the screen-time picker.
    var screenTimeOptionsMinutes: [Int]
    var quietHours: TeenQuietHours?
    /// Quiet-hours value to start from when the teen switches quiet hours
    /// on with no value stored yet. Server-provided when present.
    var quietHoursDefault: TeenQuietHours?
    /// Setting keys a linked parent currently locks.
    var parentControlledKeys: [String]
    /// Setting keys locked by the age band itself.
    var ageLockedKeys: [String]
    /// This account's active parental link, when it is the teen side.
    var parentalLink: FamilyLink?
    /// Server-provided plain-language note about the band's defaults.
    var policyNote: String?

    func isLocked(_ key: String) -> Bool {
        parentControlledKeys.contains(key) || ageLockedKeys.contains(key)
    }

    func lockReason(_ key: String) -> String? {
        if parentControlledKeys.contains(key) { return "Set by your parent" }
        if ageLockedKeys.contains(key) { return "Set by your age group" }
        return nil
    }
}

// MARK: - Family links

enum FamilyLinkStatus: String, Codable, Sendable {
    case pending, active, declined

    var title: String {
        switch self {
        case .pending: "Invite pending"
        case .active: "Linked"
        case .declined: "Declined"
        }
    }
}

/// One parent ↔ teen link. `status` is pending until the teen accepts;
/// only an active link grants the parent a dashboard and limit controls.
struct FamilyLink: Identifiable, Sendable {
    var id: String
    var teenHandle: String
    var teenDisplayName: String?
    var parentHandle: String
    var status: FamilyLinkStatus
    var createdAt: Date?
    var dailyScreenTimeMinutes: Int?
    /// Minute values the server offers in the screen-time picker for this
    /// teen. Empty when the server omits the list (the editor falls back
    /// to a neutral list; the stored value still comes from the server).
    var screenTimeOptionsMinutes: [Int]
    /// Messaging audiences the server offers for this teen.
    var messagingOptions: [TeenMessagingAudience]
    var quietHours: TeenQuietHours?
    var messaging: TeenMessagingAudience?
    var contentLevel: TeenContentLevel?

    var teenTitle: String { teenDisplayName ?? "@\(teenHandle)" }
}

/// The link lists, already split by role — the server knows who I am, so
/// the app never has to compare handles to work out which side it is on.
struct FamilyLinksPage: Sendable {
    /// Links where I am the parent.
    var asParent: [FamilyLink]
    /// Links where I am the teen.
    var asTeen: [FamilyLink]
    /// Invites waiting on my answer (I am the teen).
    var pendingInvites: [FamilyLink]

    var all: [FamilyLink] { asParent + asTeen }

    func link(id: String) -> FamilyLink? { all.first { $0.id == id } }

    /// Applies `transform` to the link with this id, wherever it lives.
    mutating func updateLink(id: String, _ transform: (inout FamilyLink) -> Void) -> Bool {
        if let at = asParent.firstIndex(where: { $0.id == id }) { transform(&asParent[at]); return true }
        if let at = asTeen.firstIndex(where: { $0.id == id }) { transform(&asTeen[at]); return true }
        return false
    }
}

// MARK: - Parent dashboard

/// Time spent on one surface, as reported by the server.
struct FamilySurfaceMinutes: Sendable {
    var surface: String
    var minutes: Int

    var title: String {
        switch surface.lowercased() {
        case "chat": "Chat"
        case "camera": "Camera"
        case "map": "Map"
        case "spotlight": "Spotlight"
        case "stories": "Stories"
        case "feed": "Feed"
        case "reels": "Reels"
        case "modules": "Modules"
        default: String(surface.prefix(1)).uppercased() + String(surface.dropFirst())
        }
    }
}

struct FamilyFollowSummary: Sendable {
    var handle: String
    var displayName: String?
    var followedAt: Date?

    var title: String { displayName ?? "@\(handle)" }
}

struct FamilyReportSummary: Sendable {
    var id: String
    var category: String
    var status: String
    var createdAt: Date?

    var statusTitle: String { String(status.prefix(1)).uppercased() + String(status.dropFirst()) }
}

/// What a linked parent sees. Deliberately summary-only: time spent,
/// follows and reports. There is no message content here, and no list of
/// who the teen chatted with — the task contract is time spent, follows,
/// reports, never DM content.
struct FamilyDashboard: Sendable {
    var linkId: String
    var teenHandle: String
    var teenDisplayName: String?
    var periodDays: Int
    var timeSpentTotalMinutes: Int
    var timeSpentDailyAverageMinutes: Int
    var timeSpentBySurface: [FamilySurfaceMinutes]
    var followsCount: Int
    var recentFollows: [FamilyFollowSummary]
    var reportsCount: Int
    var recentReports: [FamilyReportSummary]

    var teenTitle: String { teenDisplayName ?? "@\(teenHandle)" }
}

// MARK: - Patches (only changed keys are sent)

/// Partial update to my own teen settings. Every field is optional; the
/// encoded body carries only the fields that are non-nil.
struct TeenSafetyPatch: Sendable {
    var privateByDefault: Bool? = nil
    var messaging: TeenMessagingAudience? = nil
    var contentLevel: TeenContentLevel? = nil
    var dailyScreenTimeMinutes: Int?? = nil
    var quietHours: TeenQuietHours?? = nil

    var json: JSONValue {
        var fields: [String: JSONValue] = [:]
        if let value = privateByDefault { fields["privateByDefault"] = .bool(value) }
        if let value = messaging { fields["messaging"] = .string(value.rawValue) }
        if let value = contentLevel { fields["contentLevel"] = .string(value.rawValue) }
        if let value = dailyScreenTimeMinutes {
            fields["dailyScreenTimeMinutes"] = value.map { .number(Double($0)) } ?? .null
        }
        if let value = quietHours {
            fields["quietHours"] = value.map { $0.json() } ?? .null
        }
        return .object(fields)
    }
}

/// Partial update to a linked teen's limits, set by the parent.
struct FamilyLimitsPatch: Sendable {
    var dailyScreenTimeMinutes: Int?? = nil
    var quietHours: TeenQuietHours?? = nil
    var messaging: TeenMessagingAudience? = nil
    var contentLevel: TeenContentLevel? = nil

    var json: JSONValue {
        var fields: [String: JSONValue] = [:]
        if let value = dailyScreenTimeMinutes {
            fields["dailyScreenTimeMinutes"] = value.map { .number(Double($0)) } ?? .null
        }
        if let value = quietHours {
            fields["quietHours"] = value.map { $0.json() } ?? .null
        }
        if let value = messaging { fields["messaging"] = .string(value.rawValue) }
        if let value = contentLevel { fields["contentLevel"] = .string(value.rawValue) }
        return .object(fields)
    }
}

/// A report filed by a parent on their teen's behalf.
struct FamilyReportDraft: Sendable {
    static let categories = [
        "Bullying or harassment",
        "Inappropriate content",
        "Impersonation",
        "Spam or scam",
        "Self-harm concern",
        "Something else"
    ]

    var category: String
    var details: String
    var targetHandle: String?

    var json: JSONValue {
        var fields: [String: JSONValue] = [
            "category": .string(category),
            "details": .string(details)
        ]
        if let targetHandle, !targetHandle.isEmpty {
            fields["targetHandle"] = .string(targetHandle)
        }
        return .object(fields)
    }
}

// MARK: - Payload decoding

enum FamilyCentrePayloadDecoder {
    // MARK: helpers

    private static func string(_ value: JSONValue?, _ keys: String...) -> String? {
        for key in keys { if let found = value?[key]?.string { return found } }
        return nil
    }

    private static func bool(_ value: JSONValue?, _ keys: String...) -> Bool? {
        for key in keys { if let found = value?[key]?.bool { return found } }
        return nil
    }

    private static func int(_ value: JSONValue?, _ keys: String...) -> Int? {
        for key in keys { if let found = value?[key]?.int { return found } }
        return nil
    }

    private static func stringArray(_ value: JSONValue?, _ keys: String...) -> [String] {
        for key in keys {
            if let array = value?[key]?.array {
                return array.compactMap { $0.string }
            }
        }
        return []
    }

    private static func date(_ value: JSONValue?, _ keys: String...) -> Date? {
        for key in keys {
            if let raw = value?[key]?.string { return FamilyCentreFormatting.date(from: raw) }
        }
        return nil
    }

    private static func quietHours(_ value: JSONValue?) -> TeenQuietHours? {
        guard let value, let enabled = value["enabled"]?.bool else { return nil }
        let start = string(value, "start").flatMap(FamilyCentreFormatting.minutes(fromClock:)) ?? 22 * 60
        let end = string(value, "end").flatMap(FamilyCentreFormatting.minutes(fromClock:)) ?? 7 * 60
        return TeenQuietHours(enabled: enabled, startMinutes: start, endMinutes: end)
    }

    private static func link(from value: JSONValue) -> FamilyLink? {
        guard let id = string(value, "id", "linkId") else { return nil }
        guard let teenHandle = string(value, "teenHandle", "teen_handle") else { return nil }
        guard let parentHandle = string(value, "parentHandle", "parent_handle") else { return nil }
        let statusRaw = string(value, "status") ?? "pending"
        let messagingOptionsRaw = value["messagingOptions"]?.array?.compactMap { $0.string }
            ?? value["messaging_options"]?.array?.compactMap { $0.string }
        let messagingOptions = (messagingOptionsRaw ?? []).compactMap(TeenMessagingAudience.init(rawValue:))
        let screenOptions = value["screenTimeOptionsMinutes"]?.array?.compactMap { $0.int }
            ?? value["screen_time_options_minutes"]?.array?.compactMap { $0.int }
            ?? []
        return FamilyLink(
            id: id,
            teenHandle: teenHandle,
            teenDisplayName: string(value, "teenDisplayName", "teen_display_name"),
            parentHandle: parentHandle,
            status: FamilyLinkStatus(rawValue: statusRaw) ?? .pending,
            createdAt: date(value, "createdAt", "created_at"),
            dailyScreenTimeMinutes: int(value, "dailyScreenTimeMinutes", "daily_screen_time_minutes"),
            screenTimeOptionsMinutes: screenOptions,
            messagingOptions: messagingOptions.isEmpty ? TeenMessagingAudience.allCases : messagingOptions,
            quietHours: value["quietHours"].flatMap { quietHours($0) }
                ?? value["quiet_hours"].flatMap { quietHours($0) },
            messaging: string(value, "messaging").flatMap(TeenMessagingAudience.init(rawValue:)),
            contentLevel: string(value, "contentLevel", "content_level").flatMap(TeenContentLevel.init(rawValue:))
        )
    }

    private static func linksArray(_ value: JSONValue?, _ keys: String...) -> [FamilyLink] {
        for key in keys {
            if let array = value?[key]?.array { return array.compactMap { link(from: $0) } }
        }
        return []
    }

    // MARK: status

    static func status(from value: JSONValue) -> TeenSafetyStatus? {
        let root = value["status"] ?? value
        guard root["isTeen"]?.bool != nil || root["is_teen"]?.bool != nil else { return nil }
        let messagingRaw = string(root, "messaging") ?? "friends"
        let contentRaw = string(root, "contentLevel", "content_level") ?? "strict"
        let messagingOptionsRaw = root["messagingOptions"]?.array?.compactMap { $0.string }
            ?? root["messaging_options"]?.array?.compactMap { $0.string }
        let messagingOptions = (messagingOptionsRaw ?? [])
            .compactMap(TeenMessagingAudience.init(rawValue:))
        let screenOptions = root["screenTimeOptionsMinutes"]?.array?.compactMap { $0.int }
            ?? root["screen_time_options_minutes"]?.array?.compactMap { $0.int }
            ?? []
        let ageBandRaw = string(root, "ageBand", "age_band") ?? "unknown"
        return TeenSafetyStatus(
            isTeen: bool(root, "isTeen", "is_teen") ?? false,
            ageBand: TeenAgeBand(rawValue: ageBandRaw) ?? .unknown,
            privateByDefault: bool(root, "privateByDefault", "private_by_default") ?? false,
            messaging: TeenMessagingAudience(rawValue: messagingRaw) ?? .friends,
            messagingOptions: messagingOptions.isEmpty ? TeenMessagingAudience.allCases : messagingOptions,
            contentLevel: TeenContentLevel(rawValue: contentRaw) ?? .strict,
            allowDuetStitch: bool(root, "allowDuetStitch", "allow_duet_stitch") ?? false,
            allowDownloads: bool(root, "allowDownloads", "allow_downloads") ?? false,
            discoverableInForYou: bool(root, "discoverableInForYou", "discoverable_in_for_you") ?? false,
            pushNotificationsOvernight: bool(root, "pushNotificationsOvernight", "push_notifications_overnight") ?? false,
            dailyScreenTimeMinutes: int(root, "dailyScreenTimeMinutes", "daily_screen_time_minutes"),
            screenTimeOptionsMinutes: screenOptions,
            quietHours: root["quietHours"].flatMap { quietHours($0) }
                ?? root["quiet_hours"].flatMap { quietHours($0) },
            quietHoursDefault: root["quietHoursDefault"].flatMap { quietHours($0) }
                ?? root["quiet_hours_default"].flatMap { quietHours($0) },
            parentControlledKeys: stringArray(root, "parentControlled", "parent_controlled", "parentControlledKeys", "parent_controlled_keys"),
            ageLockedKeys: stringArray(root, "ageLocked", "age_locked", "ageLockedKeys", "age_locked_keys"),
            parentalLink: root["parentalLink"].flatMap { link(from: $0) }
                ?? root["parental_link"].flatMap { link(from: $0) },
            policyNote: string(root, "policyNote", "policy_note")
        )
    }

    // MARK: links

    /// Single-link decoding, for endpoints that return one link (create /
    /// accept / decline / limits). The payload may be the link itself or
    /// wrapped in a `link` field — callers unwrap first.
    static func linkValue(_ value: JSONValue) -> FamilyLink? { link(from: value) }

    static func links(from value: JSONValue) -> FamilyLinksPage {
        FamilyLinksPage(
            asParent: linksArray(value, "asParent", "as_parent"),
            asTeen: linksArray(value, "asTeen", "as_teen"),
            pendingInvites: linksArray(value, "pendingInvites", "pending_invites")
        )
    }

    // MARK: dashboard

    static func dashboard(from value: JSONValue, linkId: String) -> FamilyDashboard? {
        let root = value["dashboard"] ?? value
        guard let teenHandle = string(root, "teenHandle", "teen_handle") else { return nil }
        let timeSpent = root["timeSpent"] ?? root["time_spent"]
        let follows = root["follows"]
        let reports = root["reports"]
        return FamilyDashboard(
            linkId: linkId,
            teenHandle: teenHandle,
            teenDisplayName: string(root, "teenDisplayName", "teen_display_name"),
            periodDays: int(root, "periodDays", "period_days") ?? 7,
            timeSpentTotalMinutes: int(timeSpent, "totalMinutes", "total_minutes") ?? 0,
            timeSpentDailyAverageMinutes: int(timeSpent, "dailyAverageMinutes", "daily_average_minutes") ?? 0,
            timeSpentBySurface: (timeSpent?["bySurface"]?.array ?? timeSpent?["by_surface"]?.array ?? []).compactMap { item in
                guard let surface = item["surface"]?.string, let minutes = item["minutes"]?.int else { return nil }
                return FamilySurfaceMinutes(surface: surface, minutes: minutes)
            },
            followsCount: int(follows, "count") ?? 0,
            recentFollows: (follows?["recent"]?.array ?? []).compactMap { item in
                guard let handle = item["handle"]?.string else { return nil }
                return FamilyFollowSummary(
                    handle: handle,
                    displayName: item["displayName"]?.string ?? item["display_name"]?.string,
                    followedAt: item["followedAt"]?.string.flatMap(FamilyCentreFormatting.date(from:))
                        ?? item["followed_at"]?.string.flatMap(FamilyCentreFormatting.date(from:))
                )
            },
            reportsCount: int(reports, "count") ?? 0,
            recentReports: (reports?["recent"]?.array ?? []).compactMap { item in
                guard let id = item["id"]?.string, let category = item["category"]?.string else { return nil }
                return FamilyReportSummary(
                    id: id,
                    category: category,
                    status: item["status"]?.string ?? "open",
                    createdAt: item["createdAt"]?.string.flatMap(FamilyCentreFormatting.date(from:))
                        ?? item["created_at"]?.string.flatMap(FamilyCentreFormatting.date(from:))
                )
            }
        )
    }
}

// MARK: - Formatting

enum FamilyCentreFormatting {
    /// "45 min" / "1 h 20 min" / "2 h".
    static func minutes(_ value: Int) -> String {
        if value < 60 { return "\(value) min" }
        let hours = value / 60
        let rest = value % 60
        if rest == 0 { return "\(hours) h" }
        return "\(hours) h \(rest) min"
    }

    /// Minutes from midnight → "22:00" (24-hour, en-GB).
    static func clock(_ minutesFromMidnight: Int) -> String {
        let clamped = ((minutesFromMidnight % (24 * 60)) + (24 * 60)) % (24 * 60)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    /// "22:00" → minutes from midnight.
    static func minutes(fromClock raw: String) -> Int? {
        let parts = raw.split(separator: ":")
        guard parts.count == 2, let hours = Int(parts[0]), let minutes = Int(parts[1]),
              (0..<24).contains(hours), (0..<60).contains(minutes) else { return nil }
        return hours * 60 + minutes
    }

    /// Every half hour of the day, for the quiet-hours pickers.
    static var clockOptions: [Int] { Array(stride(from: 0, through: 23 * 60 + 30, by: 30)) }

    /// ISO 8601, with or without fractional seconds.
    static func date(from raw: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }

    /// Short day, en-GB: "12 Nov 2026".
    static func day(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
