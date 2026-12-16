import Foundation

/// P17 — Teen Accounts + Family Centre (FEATURES.md §12).
///
/// TikTok Family Pairing / Instagram Teen Accounts model, the Modula way:
/// under-18 accounts are private by default with stricter messaging and
/// content defaults, screen-time limits and quiet hours; a linked parent
/// sees activity summaries (time spent, follows, reports) and can set
/// limits — a parent can NEVER read a teen's messages.
///
/// Canonical contract: server PR modula-mod/modula-latest #370, head
/// 872582e2. The server wins: every route, field and enum below is the
/// server's shape, confirmed against the live implementation
/// (`packages/api-contracts/src/teen-safety.ts`,
/// `services/greenfield-api/src/app/register-teen-safety-routes.ts`).
/// Policy values (age thresholds, the default screen-time limit,
/// quiet-hours defaults, the 2-parent cap) come from
/// `GET /v1/safety/capabilities` — the client never hardcodes them.
/// The only fallbacks are UI affordances used when the server omits a
/// field, and they match the server's own defaults.
///
/// Endpoints:
///   GET    /v1/safety/capabilities                              → TeenSafetyCapabilities
///   POST   /v1/accounts/me/date-of-birth   {dateOfBirth}        → TeenAge (set once)
///   GET    /v1/accounts/me/age                                  → TeenAge
///   GET    /v1/safety/me/settings                               → TeenSafetySettings
///   PATCH  /v1/safety/me/settings          (flat settings body) → TeenSafetySettings
///   GET    /v1/family-centre/links                             → {asParent, asTeen}
///   POST   /v1/family-centre/links        {teenHandle}          → FamilyLink
///   POST   /v1/family-centre/links/:linkId/accept               → FamilyLink
///   POST   /v1/family-centre/links/:linkId/decline              → FamilyLink
///   POST   /v1/family-centre/links/:linkId/revoke               → FamilyLink
///   GET    /v1/family-centre/children                           → {items: FamilyChild[]}
///   GET    /v1/family-centre/children/:teenActorId/summary      → FamilyChildSummary
///   PATCH  /v1/family-centre/children/:teenActorId/limits       → TeenSafetySettings
///   POST   /v1/family-centre/children/:teenActorId/allow-public-profile {allowed}
///                                                              → TeenSafetySettings
///   GET    /v1/profiles/:handle            (resolve a handle)  → ModulaProfileDto.id
///   POST   /v1/reports                    (real target)         → ReportDto
///
/// Decoding is defensive on purpose: the server mixes camelCase
/// (primaryHandle) and snake_case (closes_at) across endpoints, so every
/// field accepts both spellings. Responses arrive unwrapped from the
/// success envelope; decoders still tolerate a `data` wrapper.

// MARK: - Age

/// Which age group the server puts this account in. Derived server-side
/// from the stored date of birth — never computed client-side.
/// Under 16 → young-teen; 16–17 → teen; 18+ → adult.
enum TeenAgeGroup: String, Codable, Sendable {
    case adult
    case teen
    case youngTeen = "young-teen"
    case unknown

    var title: String {
        switch self {
        case .adult: "Adult"
        case .teen: "16 to 17"
        case .youngTeen: "Under 16"
        case .unknown: "Age not set"
        }
    }

    /// True for the groups the stricter teen defaults apply to.
    var isTeen: Bool {
        switch self {
        case .teen, .youngTeen: true
        case .adult, .unknown: false
        }
    }
}

/// `GET /v1/accounts/me/age` — the source of truth for age. The date of
/// birth itself is returned only to the owner, never to a parent.
struct TeenAge: Sendable {
    var ageGroup: TeenAgeGroup
    var dateOfBirthSet: Bool
    /// "YYYY-MM-DD", owner only; nil when not set.
    var dateOfBirth: String?
}

// MARK: - Capabilities

/// `GET /v1/safety/capabilities` — thresholds and copy for the whole
/// feature. Fallbacks in the decoder match the server's own defaults.
struct TeenSafetyCapabilities: Sendable {
    var enabled: Bool
    var teenAge: Int
    var youngTeenAge: Int
    var defaultDailyScreenTimeMinutes: Int
    var quietHoursStart: Int
    var quietHoursEnd: Int
    var maxParentsPerTeen: Int
    var parentCanSee: [String]
    var parentCannotSee: [String]

    static let serverDefaults = TeenSafetyCapabilities(
        enabled: true, teenAge: 18, youngTeenAge: 16,
        defaultDailyScreenTimeMinutes: 60,
        quietHoursStart: 22, quietHoursEnd: 7,
        maxParentsPerTeen: 2,
        parentCanSee: ["time spent", "follows", "reports"],
        parentCannotSee: ["DM content", "message text", "message counts", "call content"]
    )
}

// MARK: - Teen safety settings

/// Who can send this account a direct message. Exactly three modes exist
/// on the server — there is no everyone / followers / friends / nobody.
enum TeenMessagingMode: String, CaseIterable, Codable, Sendable {
    case followedOnly = "followed-only"
    case parentsOnly = "parents-only"
    case off

    var title: String {
        switch self {
        case .followedOnly: "People you follow"
        case .parentsOnly: "Parents only"
        case .off: "No one"
        }
    }

    var explainer: String {
        switch self {
        case .followedOnly: "Only accounts you follow — and your linked parents — can message you."
        case .parentsOnly: "Only your linked parents can message you."
        case .off: "No one can start a new chat with you."
        }
    }
}

/// Quiet hours as whole-hour numbers (0–23), never "22:00" strings.
/// The time zone is displayed, never edited.
struct TeenQuietHours: Codable, Equatable, Sendable {
    var enabled: Bool
    var startHour: Int
    var endHour: Int
    var timeZone: String?

    var display: String {
        "\(FamilyCentreFormatting.clockHour(startHour)) – \(FamilyCentreFormatting.clockHour(endHour))"
    }
}

/// `TeenSafetySettingsDto` — everything the server knows about an
/// account's teen safety state. `dailyScreenTimeMinutes` is always a
/// number here: the server reports the stored limit, or its configured
/// default when no limit is stored. Sending null clears the stored
/// limit back to the default.
struct TeenSafetySettings: Sendable {
    var actorId: String
    var ageGroup: TeenAgeGroup
    var dailyScreenTimeMinutes: Int
    /// True when a linked parent manages these limits. The whole limits
    /// section then renders read-only as "Set by your parent" — there
    /// are no per-key locks.
    var limitsSetByParent: Bool
    var quietHoursEnabled: Bool
    var quietHoursStart: Int
    var quietHoursEnd: Int
    var quietHoursTimeZone: String?
    var quietHoursActiveNow: Bool
    var messagingMode: TeenMessagingMode
    var sensitiveContentLimited: Bool
    var downloadsEnabled: Bool
    /// Granted by a parent, only meaningful for 16–17; under-16 accounts
    /// are never public.
    var allowPublicProfile: Bool
    var allowPublicProfileGrantedByActorId: String?
    var updatedAt: Date?

    var quietHours: TeenQuietHours {
        TeenQuietHours(
            enabled: quietHoursEnabled,
            startHour: quietHoursStart,
            endHour: quietHoursEnd,
            timeZone: quietHoursTimeZone
        )
    }
}

// MARK: - Family links

/// A profile as the Family Centre shows it: handle, display name,
/// avatar — never a plain-string handle.
struct FamilyProfile: Identifiable, Sendable {
    var actorId: String
    var handle: String
    var displayName: String
    var avatarUrl: String?

    var id: String { actorId }

    var title: String { displayName.isEmpty ? "@\(handle)" : displayName }
}

enum FamilyLinkStatus: String, Codable, Sendable {
    case pending, active, declined, revoked

    var title: String {
        switch self {
        case .pending: "Invite pending"
        case .active: "Linked"
        case .declined: "Declined"
        case .revoked: "Unlinked"
        }
    }
}

/// One parent ↔ teen link. `status` is pending until the teen accepts;
/// only an active link grants the parent a dashboard and limit controls.
struct FamilyLink: Identifiable, Sendable {
    var id: String
    var parent: FamilyProfile
    var teen: FamilyProfile
    var status: FamilyLinkStatus
    var requestedBy: String
    /// True when the parent's date of birth on file proves they are 18+.
    /// False when the parent has no date of birth on file — the link is
    /// still usable, but the teen is told the parent's age is unverified.
    var parentAgeVerified: Bool
    var createdAt: Date?
    var decidedAt: Date?
    var revokedAt: Date?

    var teenTitle: String { teen.title }
    var parentTitle: String { parent.title }
}

/// The link lists, already split by role — the server knows who I am, so
/// the app never has to compare handles to work out which side it is on.
/// There is no `pendingInvites` field on the wire: pending invites are
/// derived from the `asTeen` list (links awaiting the teen's decision).
struct FamilyLinksPage: Sendable {
    /// Links where I am the parent.
    var asParent: [FamilyLink]
    /// Links where I am the teen.
    var asTeen: [FamilyLink]

    /// Invites waiting on my answer (I am the teen, link still pending).
    var pendingInvites: [FamilyLink] {
        asTeen.filter { $0.status == .pending }
    }

    var all: [FamilyLink] { asParent + asTeen }

    func link(id: String) -> FamilyLink? { all.first { $0.id == id } }

    /// Applies `transform` to the link with this id, wherever it lives.
    mutating func updateLink(id: String, _ transform: (inout FamilyLink) -> Void) -> Bool {
        if let at = asParent.firstIndex(where: { $0.id == id }) { transform(&asParent[at]); return true }
        if let at = asTeen.firstIndex(where: { $0.id == id }) { transform(&asTeen[at]); return true }
        return false
    }
}

// MARK: - Children + parent dashboard

/// `FamilyChildDto` — one of the parent's linked teens.
struct FamilyChild: Identifiable, Sendable {
    var teen: FamilyProfile
    var ageGroup: TeenAgeGroup
    var linkId: String
    var linkedSince: Date?
    var settings: TeenSafetySettings

    var id: String { teen.actorId }
    var teenTitle: String { teen.title }
}

struct FamilySummaryScreenTime: Sendable {
    var todayMinutes: Int
    /// "This week" — today + the 7 prior days. The client labels the
    /// period "This week" and never restates the day count.
    var weekMinutes: Int
    var dailyLimitMinutes: Int
    var quietHours: TeenQuietHours
    var quietHoursActiveNow: Bool
}

struct FamilyFollowSummary: Sendable {
    var handle: String
    var displayName: String?
    var followedAt: Date?

    var title: String { displayName ?? "@\(handle)" }
}

struct FamilyReportSummary: Sendable {
    var id: String
    var targetType: String
    var category: String
    var status: String
    var createdAt: Date?

    var statusTitle: String { String(status.prefix(1)).uppercased() + String(status.dropFirst()) }
}

/// One bucket of the parent summary's reports.
struct FamilyReportBucket: Sendable {
    var count: Int
    var recent: [FamilyReportSummary]
}

/// `FamilyChildSummaryDto` — the parent dashboard for one teen.
/// Deliberately summary-only: time spent, follows and reports. There is
/// no message content here, and no list of who the teen chatted with.
/// There is no `days` parameter and no total / average / by-surface —
/// the dashboard shows today + week minutes only.
struct FamilyChildSummary: Sendable {
    var teen: FamilyProfile
    var ageGroup: TeenAgeGroup
    var screenTime: FamilySummaryScreenTime
    var followingCount: Int
    var followersCount: Int
    var recentFollows: [FamilyFollowSummary]
    var reportsFiledByTeen: FamilyReportBucket
    var reportsFiledAgainstTeen: FamilyReportBucket
    var reportsFiledOnBehalf: FamilyReportBucket
    var settings: TeenSafetySettings

    var teenTitle: String { teen.title }
}

// MARK: - Patches (only changed keys are sent)

/// Partial update to teen safety settings — the same flat body the
/// server accepts for both `PATCH /v1/safety/me/settings` (my own
/// account) and `PATCH /v1/family-centre/children/:teenActorId/limits`
/// (a parent updating a child). The server schema rejects any other
/// key (`additionalProperties: false`), so only these fields exist.
/// Quiet hours are flat fields here, not a nested object.
struct TeenSafetySettingsPatch: Sendable {
    /// nil clears the stored limit (the server then reports its default).
    /// Pass `.some(nil)` to clear, `.some(value)` to set.
    var dailyScreenTimeMinutes: Int?? = nil
    var quietHoursEnabled: Bool? = nil
    /// Whole-hour numbers, 0–23.
    var quietHoursStart: Int? = nil
    var quietHoursEnd: Int? = nil
    var messagingMode: TeenMessagingMode? = nil
    var sensitiveContentLimited: Bool? = nil
    var downloadsEnabled: Bool? = nil

    var json: JSONValue {
        var fields: [String: JSONValue] = [:]
        if let value = dailyScreenTimeMinutes {
            fields["dailyScreenTimeMinutes"] = value.map { .number(Double($0)) } ?? .null
        }
        if let value = quietHoursEnabled { fields["quietHoursEnabled"] = .bool(value) }
        if let value = quietHoursStart { fields["quietHoursStart"] = .number(Double(value)) }
        if let value = quietHoursEnd { fields["quietHoursEnd"] = .number(Double(value)) }
        if let value = messagingMode { fields["messagingMode"] = .string(value.rawValue) }
        if let value = sensitiveContentLimited { fields["sensitiveContentLimited"] = .bool(value) }
        if let value = downloadsEnabled { fields["downloadsEnabled"] = .bool(value) }
        return .object(fields)
    }
}

// MARK: - Reports

/// `POST /v1/reports`. `targetType` + `targetId` are required — a report
/// against a bare handle is not a report. The client resolves a handle
/// to a profile id first (`GET /v1/profiles/:handle`), then files with
/// `targetType: "profile"` and that profile id.
struct FamilyReportDraft: Sendable {
    /// The labels the sheet offers.
    static let categories = [
        "Bullying or harassment",
        "Impersonation",
        "Spam or scam",
        "Inappropriate content",
        "Self-harm concern",
        "Something else"
    ]

    /// Server categories: spam | harassment | impersonation |
    /// illegal-content | privacy | other.
    static func serverCategory(for label: String) -> String {
        switch label {
        case "Bullying or harassment": return "harassment"
        case "Impersonation": return "impersonation"
        case "Spam or scam": return "spam"
        default: return "other"
        }
    }

    var categoryLabel: String
    var details: String
    /// Always "profile" for a handle-resolved report.
    var targetType: String
    /// The profile id resolved from the handle — never the handle itself.
    var targetId: String
    /// Set when a parent files on behalf of a linked teen.
    var onBehalfOfActorId: String?

    var json: JSONValue {
        var fields: [String: JSONValue] = [
            "targetType": .string(targetType),
            "targetId": .string(targetId),
            "category": .string(Self.serverCategory(for: categoryLabel))
        ]
        if !details.isEmpty { fields["details"] = .string(details) }
        if let onBehalfOfActorId, !onBehalfOfActorId.isEmpty {
            fields["onBehalfOfActorId"] = .string(onBehalfOfActorId)
        }
        return .object(fields)
    }
}

// MARK: - Payload decoding

enum FamilyCentrePayloadDecoder {
    // MARK: helpers

    /// Responses arrive unwrapped from the success envelope; tolerate a
    /// `data` wrapper anyway.
    private static func unwrapped(_ value: JSONValue) -> JSONValue {
        value["data"] ?? value
    }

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

    private static func profile(from value: JSONValue?) -> FamilyProfile? {
        guard let value,
              let actorId = string(value, "actorId", "actor_id"),
              let handle = string(value, "handle") else { return nil }
        return FamilyProfile(
            actorId: actorId,
            handle: handle,
            displayName: string(value, "displayName", "display_name") ?? handle,
            avatarUrl: string(value, "avatarUrl", "avatar_url")
        )
    }

    private static func settings(from value: JSONValue?) -> TeenSafetySettings? {
        guard let value else { return nil }
        let root = unwrapped(value)
        guard let actorId = string(root, "actorId", "actor_id") else { return nil }
        let ageGroupRaw = string(root, "ageGroup", "age_group") ?? "unknown"
        let defaults = TeenSafetyCapabilities.serverDefaults
        return TeenSafetySettings(
            actorId: actorId,
            ageGroup: TeenAgeGroup(rawValue: ageGroupRaw) ?? .unknown,
            dailyScreenTimeMinutes: int(root, "dailyScreenTimeMinutes", "daily_screen_time_minutes")
                ?? defaults.defaultDailyScreenTimeMinutes,
            limitsSetByParent: bool(root, "limitsSetByParent", "limits_set_by_parent") ?? false,
            quietHoursEnabled: bool(root, "quietHoursEnabled", "quiet_hours_enabled") ?? true,
            quietHoursStart: int(root, "quietHoursStart", "quiet_hours_start") ?? defaults.quietHoursStart,
            quietHoursEnd: int(root, "quietHoursEnd", "quiet_hours_end") ?? defaults.quietHoursEnd,
            quietHoursTimeZone: string(root, "quietHoursTimeZone", "quiet_hours_time_zone"),
            quietHoursActiveNow: bool(root, "quietHoursActiveNow", "quiet_hours_active_now") ?? false,
            messagingMode: string(root, "messagingMode", "messaging_mode")
                .flatMap(TeenMessagingMode.init(rawValue:)) ?? .followedOnly,
            sensitiveContentLimited: bool(root, "sensitiveContentLimited", "sensitive_content_limited") ?? true,
            downloadsEnabled: bool(root, "downloadsEnabled", "downloads_enabled") ?? false,
            allowPublicProfile: bool(root, "allowPublicProfile", "allow_public_profile") ?? false,
            allowPublicProfileGrantedByActorId: string(root, "allowPublicProfileGrantedByActorId", "allow_public_profile_granted_by_actor_id"),
            updatedAt: date(root, "updatedAt", "updated_at")
        )
    }

    private static func link(from value: JSONValue) -> FamilyLink? {
        let root = unwrapped(value)
        guard let id = string(root, "id", "linkId") else { return nil }
        guard let parent = profile(from: root["parent"]) else { return nil }
        guard let teen = profile(from: root["teen"]) else { return nil }
        let statusRaw = string(root, "status") ?? "pending"
        return FamilyLink(
            id: id,
            parent: parent,
            teen: teen,
            status: FamilyLinkStatus(rawValue: statusRaw) ?? .pending,
            requestedBy: string(root, "requestedBy", "requested_by") ?? "parent",
            parentAgeVerified: bool(root, "parentAgeVerified", "parent_age_verified") ?? false,
            createdAt: date(root, "createdAt", "created_at"),
            decidedAt: date(root, "decidedAt", "decided_at"),
            revokedAt: date(root, "revokedAt", "revoked_at")
        )
    }

    private static func linksArray(_ value: JSONValue?, _ keys: String...) -> [FamilyLink] {
        for key in keys {
            if let array = value?[key]?.array { return array.compactMap { link(from: $0) } }
        }
        return []
    }

    private static func reportBucket(from value: JSONValue?) -> FamilyReportBucket {
        guard let value else { return FamilyReportBucket(count: 0, recent: []) }
        let recent = (value["recent"]?.array ?? []).compactMap { item -> FamilyReportSummary? in
            guard let id = item["id"]?.string,
                  let category = item["category"]?.string else { return nil }
            return FamilyReportSummary(
                id: id,
                targetType: item["targetType"]?.string ?? item["target_type"]?.string ?? "",
                category: category,
                status: item["status"]?.string ?? "open",
                createdAt: item["createdAt"]?.string.flatMap(FamilyCentreFormatting.date(from:))
                    ?? item["created_at"]?.string.flatMap(FamilyCentreFormatting.date(from:))
            )
        }
        return FamilyReportBucket(count: value["count"]?.int ?? recent.count, recent: recent)
    }

    // MARK: capabilities / age

    static func capabilities(from value: JSONValue) -> TeenSafetyCapabilities {
        let root = unwrapped(value)
        let defaults = TeenSafetyCapabilities.serverDefaults
        return TeenSafetyCapabilities(
            enabled: bool(root, "enabled") ?? defaults.enabled,
            teenAge: int(root, "teenAge", "teen_age") ?? defaults.teenAge,
            youngTeenAge: int(root, "youngTeenAge", "young_teen_age") ?? defaults.youngTeenAge,
            defaultDailyScreenTimeMinutes: int(root, "defaultDailyScreenTimeMinutes", "default_daily_screen_time_minutes")
                ?? defaults.defaultDailyScreenTimeMinutes,
            quietHoursStart: root["quietHours"]?["start"]?.int ?? root["quiet_hours"]?["start"]?.int
                ?? int(root, "quietHoursStart", "quiet_hours_start") ?? defaults.quietHoursStart,
            quietHoursEnd: root["quietHours"]?["end"]?.int ?? root["quiet_hours"]?["end"]?.int
                ?? int(root, "quietHoursEnd", "quiet_hours_end") ?? defaults.quietHoursEnd,
            maxParentsPerTeen: int(root, "maxParentsPerTeen", "max_parents_per_teen") ?? defaults.maxParentsPerTeen,
            parentCanSee: stringArray(root, "parentCanSee", "parent_can_see"),
            parentCannotSee: stringArray(root, "parentCannotSee", "parent_cannot_see")
        )
    }

    static func age(from value: JSONValue) -> TeenAge? {
        let root = unwrapped(value)
        let ageGroupRaw = string(root, "ageGroup", "age_group") ?? "unknown"
        return TeenAge(
            ageGroup: TeenAgeGroup(rawValue: ageGroupRaw) ?? .unknown,
            dateOfBirthSet: bool(root, "dateOfBirthSet", "date_of_birth_set") ?? false,
            dateOfBirth: string(root, "dateOfBirth", "date_of_birth")
        )
    }

    // MARK: settings

    static func settingsValue(_ value: JSONValue) -> TeenSafetySettings? {
        settings(from: value)
    }

    // MARK: links

    /// Single-link decoding, for endpoints that return one link (create /
    /// accept / decline / revoke). The payload may be the link itself or
    /// wrapped in a `link` field — callers unwrap first.
    static func linkValue(_ value: JSONValue) -> FamilyLink? { link(from: value) }

    static func links(from value: JSONValue) -> FamilyLinksPage {
        let root = unwrapped(value)
        return FamilyLinksPage(
            asParent: linksArray(root, "asParent", "as_parent"),
            asTeen: linksArray(root, "asTeen", "as_teen")
        )
    }

    // MARK: children

    private static func child(from value: JSONValue) -> FamilyChild? {
        let root = unwrapped(value)
        guard let teen = profile(from: root["teen"]) else { return nil }
        guard let linkId = string(root, "linkId", "link_id") else { return nil }
        guard let childSettings = settings(from: root["settings"]) else { return nil }
        let ageGroupRaw = string(root, "ageGroup", "age_group")
        return FamilyChild(
            teen: teen,
            ageGroup: TeenAgeGroup(rawValue: ageGroupRaw ?? "") ?? childSettings.ageGroup,
            linkId: linkId,
            linkedSince: date(root, "linkedSince", "linked_since"),
            settings: childSettings
        )
    }

    static func children(from value: JSONValue) -> [FamilyChild] {
        let root = unwrapped(value)
        let items = root["items"]?.array ?? []
        return items.compactMap { child(from: $0) }
    }

    // MARK: summary

    static func summary(from value: JSONValue) -> FamilyChildSummary? {
        let root = unwrapped(value)
        guard let teen = profile(from: root["teen"]) else { return nil }
        guard let summarySettings = settings(from: root["settings"]) else { return nil }
        let ageGroupRaw = string(root, "ageGroup", "age_group")
        let time = root["screenTime"] ?? root["screen_time"]
        let quiet = time?["quietHours"] ?? time?["quiet_hours"]
        let follows = root["follows"]
        let reports = root["reports"]
        return FamilyChildSummary(
            teen: teen,
            ageGroup: TeenAgeGroup(rawValue: ageGroupRaw ?? "") ?? summarySettings.ageGroup,
            screenTime: FamilySummaryScreenTime(
                todayMinutes: int(time, "todayMinutes", "today_minutes") ?? 0,
                weekMinutes: int(time, "weekMinutes", "week_minutes") ?? 0,
                dailyLimitMinutes: int(time, "dailyLimitMinutes", "daily_limit_minutes")
                    ?? summarySettings.dailyScreenTimeMinutes,
                quietHours: TeenQuietHours(
                    enabled: bool(quiet, "enabled") ?? summarySettings.quietHoursEnabled,
                    startHour: int(quiet, "start") ?? summarySettings.quietHoursStart,
                    endHour: int(quiet, "end") ?? summarySettings.quietHoursEnd,
                    timeZone: string(quiet, "timeZone", "time_zone") ?? summarySettings.quietHoursTimeZone
                ),
                quietHoursActiveNow: bool(quiet, "activeNow", "active_now")
                    ?? summarySettings.quietHoursActiveNow
            ),
            followingCount: int(follows, "followingCount", "following_count") ?? 0,
            followersCount: int(follows, "followersCount", "followers_count") ?? 0,
            recentFollows: (follows?["recentFollows"]?.array ?? follows?["recent_follows"]?.array ?? []).compactMap { item in
                guard let handle = item["handle"]?.string else { return nil }
                return FamilyFollowSummary(
                    handle: handle,
                    displayName: item["displayName"]?.string ?? item["display_name"]?.string,
                    followedAt: item["followedAt"]?.string.flatMap(FamilyCentreFormatting.date(from:))
                        ?? item["followed_at"]?.string.flatMap(FamilyCentreFormatting.date(from:))
                )
            },
            reportsFiledByTeen: reportBucket(from: reports?["filedByTeen"] ?? reports?["filed_by_teen"]),
            reportsFiledAgainstTeen: reportBucket(from: reports?["filedAgainstTeen"] ?? reports?["filed_against_teen"]),
            reportsFiledOnBehalf: reportBucket(from: reports?["filedOnBehalf"] ?? reports?["filed_on_behalf"]),
            settings: summarySettings
        )
    }

    // MARK: profile resolution

    /// `GET /v1/profiles/:handle` returns a ModulaProfileDto whose `id`
    /// is the profile row id — exactly what a `targetType: "profile"`
    /// report expects as `targetId`.
    static func resolvedProfileId(from value: JSONValue) -> String? {
        let root = unwrapped(value)
        return string(root, "id")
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

    /// Whole hour (0–23) → "22:00" (24-hour, en-GB).
    static func clockHour(_ hour: Int) -> String {
        let clamped = ((hour % 24) + 24) % 24
        return String(format: "%02d:00", clamped)
    }

    /// Every whole hour of the day, for the quiet-hours pickers.
    static var hourOptions: [Int] { Array(0...23) }

    /// ISO 8601, with or without fractional seconds.
    static func date(from raw: String) -> Date? {
        // Fractional then plain, the shared cached pair; this allocated
        // a formatter (two on a plain date) per decoded family row.
        ModulaISODate.parse(raw)
    }

    /// Short day, en-GB: "12 Nov 2026". Deliberately uncached, like the
    /// date-of-birth formatter below: no time zone is set, so a cached
    /// copy could keep the zone the phone was in at first use.
    static func day(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    /// Date → "YYYY-MM-DD" for `POST /v1/accounts/me/date-of-birth`.
    static func dateOfBirthString(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
