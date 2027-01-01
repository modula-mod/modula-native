import SwiftUI

// MARK: - Notification categories (`/v1/accounts/me/notification-preferences`)

/// Loads and patches the server notification preferences. The worker checks these
/// before creating each notification, so a switched-off type is never created.
@MainActor @Observable
final class NotificationPreferencesModel {
    /// Above navigation and account-bound, like the push model
    /// (audit S03): Social and Modules edit one server row, and a
    /// pending toggle survives leaving either page.
    static let shared = NotificationPreferencesModel()
    static let path = "/v1/accounts/me/notification-preferences"

    private(set) var values: [String: JSONValue] = [:]
    /// True only after a server state was actually loaded — a failed
    /// first load never leaves the toggles editable on defaults.
    private(set) var loaded = false
    private(set) var accountID: String?
    var error: String?

    private var confirmedValues: [String: JSONValue] = [:]
    private var pendingPatch: [String: JSONValue] = [:]
    private var inFlightPatch: [String: JSONValue]?
    private var flushTask: Task<Void, Never>?
    /// Token of the flush that owns the in-flight slot. Binding a
    /// different account revokes it, so a late flush from the previous
    /// account can neither mutate this account's state nor clear the
    /// ownership of a flush this account started meanwhile.
    private var flushOwner: UUID?
    private var flushing: Bool { flushOwner != nil }
    private var transport: SettingsTransport?

    var unsynced: Bool { !pendingPatch.isEmpty || inFlightPatch != nil }

    func bool(_ key: String, default fallback: Bool = true) -> Bool {
        if case .bool(let value)? = values[key] { return value }
        return fallback
    }

    private func bind(accountID: String?) {
        guard self.accountID != accountID else { return }
        flushTask?.cancel(); flushTask = nil
        values = [:]; confirmedValues = [:]; loaded = false; error = nil
        pendingPatch = [:]; inFlightPatch = nil; flushOwner = nil
        self.accountID = accountID
    }

    func load(transport: @escaping SettingsTransport, accountID: String?) async {
        bind(accountID: accountID)
        self.transport = transport
        guard accountID != nil else { return }
        do {
            try await fetchConfirmed()
            if pendingPatch.isEmpty { error = nil } else { await flush() }
        } catch {
            self.error = loaded
                ? "Couldn’t refresh notification settings. What you see may not be the latest."
                : "Couldn’t load notification settings. Pull to try again."
        }
    }

    private func fetchConfirmed() async throws {
        guard let transport else { return }
        let account = accountID
        let value = try await transport("GET", Self.path, nil)
        guard account == accountID, case .object(let object) = value else { return }
        if let old = confirmedValues["version"]?.int, let new = object["version"]?.int, new < old {
            recompute(); return
        }
        confirmedValues = object
        loaded = true
        recompute()
    }

    /// Optimistic toggle; rapid toggles coalesce (~400 ms) into one
    /// PATCH, and the intent is kept until the server confirms it.
    func set(_ patch: [String: JSONValue], transport: @escaping SettingsTransport, accountID: String?) {
        bind(accountID: accountID)
        self.transport = transport
        guard loaded else { return }
        pendingPatch = SettingsPatch.merging(pendingPatch, patch)
        recompute()
        scheduleFlush()
    }

    func flushNow() async {
        flushTask?.cancel(); flushTask = nil
        await flush()
    }

    private func scheduleFlush() {
        guard !flushing else { return }
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    private func flush() async {
        guard !flushing, let transport else { return }
        let owner = UUID()
        flushOwner = owner
        defer { if flushOwner == owner { flushOwner = nil } }
        let account = accountID
        var conflicts = 0
        while !pendingPatch.isEmpty, loaded, account == accountID, flushOwner == owner {
            inFlightPatch = pendingPatch
            pendingPatch = [:]
            recompute()
            var payload = inFlightPatch!
            // Scalar keys only from these pages; the server applies
            // them partially and 409s a stale expectedVersion.
            if let version = confirmedValues["version"]?.int {
                payload["expectedVersion"] = .number(Double(version))
            }
            do {
                let value = try await transport("PATCH", Self.path, .object(payload))
                guard account == accountID, flushOwner == owner else { return }
                inFlightPatch = nil
                if case .object(let object) = value {
                    // Same guard as a GET: a PATCH answer older than
                    // the confirmed state (a fresher load landed
                    // while it was in flight) never moves it backwards.
                    if let old = confirmedValues["version"]?.int, let new = object["version"]?.int, new < old {
                        // Keep the fresher confirmed state.
                    } else {
                        confirmedValues = object; loaded = true
                    }
                }
                error = nil
                recompute()
            } catch {
                guard account == accountID, flushOwner == owner else { return }
                pendingPatch = SettingsPatch.merging(inFlightPatch ?? [:], pendingPatch)
                inFlightPatch = nil
                recompute()
                if SettingsPatch.isConflict(error), conflicts < SettingsPatch.conflictRetries {
                    conflicts += 1
                    if (try? await fetchConfirmed()) != nil { continue }
                }
                self.error = SettingsPatch.isConflict(error)
                    ? SettingsPatch.unsyncedMessage
                    : SettingsRemoteError.message(error, fallback: SettingsPatch.unsyncedMessage)
                return
            }
        }
    }

    private func recompute() {
        var result = confirmedValues
        if let inFlightPatch { result = SettingsPatch.merging(result, inFlightPatch) }
        values = SettingsPatch.merging(result, pendingPatch)
    }
}

/// One server notification switch and, where the worker requires it,
/// the switch that must also be on. Keys are the explicit boolean
/// fields `NotificationPreferencesService.patch` accepts in server
/// main; fields without a consistent native row today
/// (bundle style, frequency and digest mode have no worker
/// consumer found; channel/category maps are enforced only on
/// some server paths, and DIMON has a gate but no producer found)
/// deliberately have no row.
/// Per-module preferences have no row either: the worker can honour
/// `modulePreferences`, but no server producer in main sends a
/// `moduleId`, so a per-module switch would change nothing today.
struct NotificationPreferenceRow: Equatable, Sendable, Identifiable {
    struct Requirement: Equatable, Sendable {
        let key: String
        let title: String
        let fallback: Bool
    }

    let key: String
    let title: String
    let detail: String
    let fallback: Bool
    let requirement: Requirement?

    var id: String { key }

    init(_ key: String, _ title: String, _ detail: String, fallback: Bool = true,
         requirement: Requirement? = nil) {
        self.key = key
        self.title = title
        self.detail = detail
        self.fallback = fallback
        self.requirement = requirement
    }

    /// The worker creates a reaction only with Likes *and* Reactions
    /// on, and an extension notification only with Module activity
    /// *and* Extensions on (`notifications/social.ts`). A missing
    /// parent key reads as that parent's server default.
    func dependencySatisfied(values: [String: JSONValue]) -> Bool {
        guard let requirement else { return true }
        return values[requirement.key]?.bool ?? requirement.fallback
    }

    /// Copy never hides the dependency, and never implies the stored
    /// child choice was cleared: toggling a parent sends only the
    /// parent key, so the child value is still there afterwards.
    func detail(dependencySatisfied: Bool) -> String {
        guard let requirement else { return detail }
        return dependencySatisfied
            ? "\(detail). Needs \(requirement.title) on too."
            : "\(detail). \(requirement.title) is off, so these are not created. Your \(title) choice is kept for when you turn \(requirement.title) back on."
    }

    static let social: [NotificationPreferenceRow] = [
        .init("followEnabled", "New followers", "When someone follows you"),
        .init("likeEnabled", "Likes", "When someone likes your post"),
        .init("reactionEnabled", "Reactions", "When someone reacts to your post",
              requirement: .init(key: "likeEnabled", title: "Likes", fallback: true)),
        .init("commentEnabled", "Comments", "Comments on your posts"),
        .init("replyEnabled", "Replies", "Replies to your comments"),
        .init("mentionEnabled", "Mentions", "When someone mentions you"),
        .init("repostEnabled", "Reposts", "When your post is reposted"),
        .init("quoteEnabled", "Quotes", "When your post is quoted"),
        // Worker `notifications/live.ts`: the live.started fan-out
        // skips followers whose live_enabled is off.
        .init("liveEnabled", "Live", "When someone you follow goes live"),
    ]

    /// Kept apart from the social rows, and named for the one thing
    /// it governs. Worker `notifications/create.ts` drops the
    /// in-app Activity mirror of an operator announcement when this
    /// is off; the announcement push is enqueued separately and
    /// follows Push settings, and announcement *messages* are the
    /// different `announcements` app preference in Digests.
    static let fromModula: [NotificationPreferenceRow] = [
        .init("adminAnnouncementEnabled", "Announcements in Activity",
              "modula operator announcements in Activity"),
    ]

    static let modules: [NotificationPreferenceRow] = [
        .init("moduleEventEnabled", "Module activity", "Updates from modules you use", fallback: false),
        .init("extensionEnabled", "Extensions", "Activity from installed extensions", fallback: false,
              requirement: .init(key: "moduleEventEnabled", title: "Module activity", fallback: false)),
        .init("connectorFailureEnabled", "Connector problems", "When a connected service stops syncing"),
        .init("aiCompletionEnabled", "Nodus results", "When a long Nodus task finishes"),
        .init("automationFailureEnabled", "Automation failures", "When an automation can’t run"),
    ]

    static var all: [NotificationPreferenceRow] { social + fromModula + modules }
}

struct NotificationCategoriesView: View {
    enum Scope { case social, modules }
    let scope: Scope
    @Environment(AppEnvironment.self) private var app
    @State private var model = NotificationPreferencesModel.shared

    private var rows: [NotificationPreferenceRow] {
        scope == .social ? NotificationPreferenceRow.social : NotificationPreferenceRow.modules
    }

    private var editable: Bool {
        model.loaded && model.accountID == app.auth.account?.accountId && app.auth.isSignedIn
    }

    @ViewBuilder
    private func toggleRow(_ row: NotificationPreferenceRow) -> some View {
        let satisfied = row.dependencySatisfied(values: model.values)
        Toggle(isOn: Binding(
            // The stored child value, even while its parent is off:
            // showing it as off would look like the choice was lost.
            get: { model.bool(row.key, default: row.fallback) },
            set: { value in
                HapticEngine.shared.play(.selection)
                // Only this key is sent, so a parent toggle can never
                // clear a child choice on the server.
                model.set([row.key: .bool(value)], transport: app.client.settingsTransport, accountID: app.auth.account?.accountId)
            }
        )) {
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text(row.title)
                Text(row.detail(dependencySatisfied: satisfied))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // SettingsToggleCard already gives 52 pt rows; this keeps the
        // target honest if that card ever tightens. No animation is
        // added, so Reduce Motion has nothing extra to suppress.
        .frame(minHeight: 44)
        .disabled(!satisfied)
        .accessibilityIdentifier("settings.notifications.\(row.key)")
        .accessibilityHint(satisfied ? "" : "Unavailable while \(row.requirement?.title ?? "the switch it needs") is off. Your choice is kept.")
    }

    var body: some View {
        SettingsScrollCanvas {
            // Nothing of a previous account renders before the task
            // below binds this one, exactly like the Push page: a
            // disabled toggle still shows the previous choices.
            if model.accountID == app.auth.account?.accountId {
                SettingsGroup(title: scope == .social ? "People" : "Modules", subtitle: "Saved to your account and applied on every device. A type that’s off is never created, so it won’t appear in Activity either.") {
                    SettingsToggleCard {
                        ForEach(rows) { row in toggleRow(row) }
                    }
                    .disabled(!editable)
                }
                if scope == .social {
                    SettingsGroup(title: "From modula", subtitle: "This is only the Activity entry. Announcement push follows Push settings, and announcement messages in In-Mail and email are under Digests.") {
                        SettingsToggleCard {
                            ForEach(NotificationPreferenceRow.fromModula) { row in toggleRow(row) }
                        }
                        .disabled(!editable)
                    }
                }
                if let error = model.error {
                    SettingsGroup(title: "") {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                            Text(error).font(.footnote).foregroundStyle(.red)
                            Button("Try Again") {
                                Task { await model.load(transport: app.client.settingsTransport, accountID: app.auth.account?.accountId) }
                            }
                        }
                    }
                }
            } else if !app.auth.isSignedIn {
                // Was a blank page: the account guard hid everything and
                // nothing explained why.
                SettingsGroup(title: "Your account") {
                    VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                        Text("Sign in to choose what reaches you. These choices are saved to your account and applied on every device.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ModulaButton(title: "Sign In", symbol: "person.crop.circle") {
                            app.navigation.open(.auth(.login))
                        }
                    }
                    .padding(.vertical, ModulaSpacing.xs)
                }
            } else {
                ModulaLoadingState(title: "Loading your choices…")
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle(scope == .social ? "Social" : "Modules")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.auth.account?.accountId) { if app.auth.isSignedIn { await model.load(transport: app.client.settingsTransport, accountID: app.auth.account?.accountId) } }
        .modulaRefreshable { await model.load(transport: app.client.settingsTransport, accountID: app.auth.account?.accountId) }
        .onDisappear { Task { await model.flushNow() } }
    }
}

// MARK: - Quiet hours

/// The canonical Quiet Hours window. It lives on the account in the
/// push-preferences store (`/v1/push/preferences`) — the one store the
/// server enforces for push delivery, digest holding and the badge
/// (modula-latest migration 161). The values kept in UserDefaults are a
/// read-only mirror of that store, written only by
/// `PushPreferencesModel` after a server-confirmed load or save, so the
/// app can apply the window offline (Activity badge) without a second,
/// divergent copy ever being edited locally.
struct QuietHoursWindow: Equatable, Sendable {
    var enabled: Bool
    var startMinutes: Int
    var endMinutes: Int
    /// Manual activation mirrored from the canonical store (Focus Do Not
    /// Disturb, server PR #408): the flag plus its optional end instant.
    /// Nil `manualUntil` with the flag set means "until I turn it off".
    var manualActive: Bool = false
    var manualUntil: Date? = nil
    /// The saved IANA zone the wall-clock window is in (audit S04).
    /// Nil only for a mirror written before this key existed, which
    /// keeps the old device-zone reading until the next server load.
    var timezoneIdentifier: String? = nil

    static let enabledKey = "settings.quietHours.enabled"
    static let startKey = "settings.quietHours.start"
    static let endKey = "settings.quietHours.end"
    static let manualActiveKey = "settings.quietHours.manualActive"
    static let manualUntilKey = "settings.quietHours.manualUntil"
    static let timezoneKey = "settings.quietHours.timezone"

    /// Refreshes the local mirror from the canonical server store. Called
    /// only by `PushPreferencesModel`; no settings surface writes these
    /// keys directly any more.
    nonisolated static func mirror(_ quiet: PushPreferences.QuietHours, defaults: UserDefaults = .standard) {
        defaults.set(quiet.enabled, forKey: enabledKey)
        defaults.set(minutes(quiet.start) ?? 22 * 60, forKey: startKey)
        defaults.set(minutes(quiet.end) ?? 7 * 60, forKey: endKey)
        defaults.set(quiet.manualActive, forKey: manualActiveKey)
        defaults.set(quiet.timezone, forKey: timezoneKey)
        if let until = isoDate(quiet.manualUntil) {
            defaults.set(until.timeIntervalSince1970, forKey: manualUntilKey)
        } else {
            defaults.removeObject(forKey: manualUntilKey)
        }
    }

    nonisolated static func stored(_ defaults: UserDefaults = .standard) -> QuietHoursWindow {
        QuietHoursWindow(
            enabled: defaults.bool(forKey: enabledKey),
            startMinutes: defaults.object(forKey: startKey) as? Int ?? 22 * 60,
            endMinutes: defaults.object(forKey: endKey) as? Int ?? 7 * 60,
            manualActive: defaults.bool(forKey: manualActiveKey),
            manualUntil: (defaults.object(forKey: manualUntilKey) as? Double).map { Date(timeIntervalSince1970: $0) },
            timezoneIdentifier: defaults.string(forKey: timezoneKey)
        )
    }

    /// True while a mirrored manual activation is in effect: the flag is
    /// set and its end instant (when it has one) has not passed. Mirrors
    /// the server's `manualQuietHoursActive` exactly.
    nonisolated func manualActiveNow(_ date: Date) -> Bool {
        manualActive && (manualUntil == nil || manualUntil! > date)
    }

    /// Quiet by either form of the one canonical store: inside the
    /// scheduled window, or under a live manual activation. This is the
    /// `activeNow` truth the badge suppression and the Focus dot share.
    nonisolated func isQuiet(at date: Date, calendar: Calendar? = nil) -> Bool {
        contains(date, calendar: calendar) || manualActiveNow(date)
    }

    /// Parses the DTO's ISO8601 instants (the server emits fractional
    /// seconds; tolerate their absence).
    nonisolated static func isoDate(_ string: String?) -> Date? {
        // Fractional then plain, the shared cached pair.
        string.flatMap(ModulaISODate.parse)
    }

    /// Fractional output has no shared helper (ModulaISODate.string is
    /// the plain form), so this one is cached here. Read-only after.
    nonisolated(unsafe) private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// Encodes an instant the way the DTO carries it.
    nonisolated static func isoString(_ date: Date) -> String {
        fractionalFormatter.string(from: date)
    }

    /// True when `date` falls inside the window; windows may cross midnight.
    nonisolated func contains(_ date: Date, calendar: Calendar? = nil) -> Bool {
        guard enabled, startMinutes != endMinutes else { return false }
        // Evaluated in the saved zone, exactly as the server does, so
        // the badge and Focus dot agree with push delivery when this
        // iPhone is somewhere else. An explicit calendar (tests) and
        // a pre-timezone mirror keep their own reading.
        let effective: Calendar
        if let calendar {
            effective = calendar
        } else if let timezoneIdentifier, let zone = TimeZone(identifier: timezoneIdentifier) {
            var saved = Calendar(identifier: .gregorian)
            saved.timeZone = zone
            effective = saved
        } else {
            effective = .current
        }
        let parts = effective.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return startMinutes < endMinutes
            ? (minute >= startMinutes && minute < endMinutes)
            : (minute >= startMinutes || minute < endMinutes)
    }

    nonisolated static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    nonisolated static func minutes(_ clock: String) -> Int? {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return parts[0] * 60 + parts[1]
    }
}

/// The dedicated Quiet Hours page. It edits the same canonical
/// push-preferences store as Settings → Notifications → Push
/// (`PushPreferencesModel`), so the two surfaces can never disagree:
/// there is one window, and push delivery, digest holding and the
/// Activity badge all follow it. (This page talks to the preferences API
/// directly and is not gated on the client push flag — quiet hours also
/// govern digests and the badge, which work in Release today.)
struct QuietHoursSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var model = PushPreferencesModel.shared

    var body: some View {
        // Was the last system Form in Settings: grey grouped background,
        // different insets, and the whole page disabled when signed out.
        SettingsScrollCanvas {
            if let prefs = model.accountID == app.auth.account?.accountId ? model.preferences : nil {
                SettingsHeroBanner(
                    title: "Quiet Hours",
                    subtitle: "Hold push notifications, digests and badges during your chosen window.",
                    symbol: "moon.fill",
                    showsTitle: false,
                    badge: prefs.quietHours.enabled ? "Scheduled" : "Off",
                    badgeSymbol: prefs.quietHours.enabled ? "moon.stars.fill" : "moon",
                    badgeTint: prefs.quietHours.enabled ? nil : .secondary
                )
                SettingsGroup(
                    title: "Quiet hours",
                    subtitle: "While quiet hours are on, push is held and delivered when the window ends, no digest is emailed, and the Activity badge stays hidden — one window for everything, the same one as Settings → Notifications → Push. Saved to your account; times use \(prefs.quietHours.timezone)."
                ) {
                    SettingsToggleCard {
                        Toggle("Quiet hours", isOn: Binding(
                            get: { prefs.quietHours.enabled },
                            set: { value in save(PushPreferencesModel.quietHoursPatch(enabled: value)) }
                        ))
                        .accessibilityIdentifier("settings.quietHours.enabled")
                        if prefs.quietHours.enabled {
                            SettingsDivider()
                            DatePicker("From", selection: timeBinding(prefs.quietHours.start) { clock in save(PushPreferencesModel.quietHoursPatch(start: clock)) }, displayedComponents: .hourAndMinute)
                            SettingsDivider()
                            DatePicker("Until", selection: timeBinding(prefs.quietHours.end) { clock in save(PushPreferencesModel.quietHoursPatch(end: clock)) }, displayedComponents: .hourAndMinute)
                        }
                        if prefs.quietHours.timezone != TimeZone.current.identifier {
                            Button("Use this iPhone’s time zone (\(TimeZone.current.identifier))") {
                                model.patch(["quietHours": .object(["timezone": .string(TimeZone.current.identifier)])], transport: app.client.settingsTransport, accountID: app.auth.account?.accountId)
                            }
                            .accessibilityIdentifier("settings.quietHours.useDeviceTimeZone")
                        }
                    }
                }
                SettingsGroup(title: "Related") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Push", subtitle: "Permission and categories", symbol: "iphone.radiowaves.left.and.right", action: {
                            app.navigation.open(.settings(.notifications(.push)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Digests", subtitle: "Weekly and morning summaries", symbol: "envelope.open", action: {
                            app.navigation.open(.settings(.digests(.root)))
                        }, style: .settingsTile)
                    }
                }
            } else if !app.auth.isSignedIn {
                SettingsGroup(title: "Your account") {
                    VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                        Text("Sign in to change quiet hours — the window is saved to your account.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ModulaButton(title: "Sign In", symbol: "person.crop.circle") {
                            app.navigation.open(.auth(.login))
                        }
                    }
                    .padding(.vertical, ModulaSpacing.xs)
                }
            } else if model.error == nil {
                ModulaLoadingState(title: "Loading quiet hours…")
            }
            if let error = model.error {
                ModulaNotice(tone: .error, message: error, actionTitle: "Try Again",
                             action: { Task { await model.load(transport: app.client.settingsTransport, accountID: app.auth.account?.accountId) } })
            }
        }
        .navigationTitle("Quiet Hours")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.quietHours")
        .task(id: app.auth.account?.accountId) { if app.auth.isSignedIn { await model.load(transport: app.client.settingsTransport, accountID: app.auth.account?.accountId) } }
        .modulaRefreshable { if app.auth.isSignedIn { await model.load(transport: app.client.settingsTransport, accountID: app.auth.account?.accountId) } }
        .onDisappear { Task { await model.flushNow() } }
    }

    private func save(_ body: [String: JSONValue]) {
        // Only the changed quiet-hours subkey is in `body`
        // (PushPreferencesModel.quietHoursPatch): no snapshot that
        // could erase another device, no device-zone restamp, and
        // the manual fields stay omitted.
        model.patch(body, transport: app.client.settingsTransport, accountID: app.auth.account?.accountId)
    }

    private func timeBinding(_ clock: String, set: @escaping (String) -> Void) -> Binding<Date> {
        Binding(
            get: {
                let minutes = QuietHoursWindow.minutes(clock) ?? 0
                return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                set(QuietHoursWindow.clock((parts.hour ?? 0) * 60 + (parts.minute ?? 0)))
            }
        )
    }
}

// MARK: - Reports (`/v1/reports/me`)

struct MyReportsView: View {
    struct Report: Decodable, Sendable, Identifiable, Equatable {
        let id: String
        let targetType: String
        let category: String
        let details: String?
        let status: String
        let resolution: String?
        let createdAt: String
    }
    struct ReportList: Decodable, Sendable { let items: [Report] }

    @Environment(AppEnvironment.self) private var app
    @State private var reports: [Report]?
    @State private var error: String?

    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "How reporting works") {
                SettingsToggleCard {
                    Label("Report a post or identity from its ••• menu. Choose what happened and add context; reports are private.", systemImage: "exclamationmark.bubble")
                        .font(.subheadline)
            
                }
            }
            SettingsGroup(title: "Your reports") {
                SettingsToggleCard {
                    if let reports {
                        if reports.isEmpty {
                            Text("You haven’t reported anything.").foregroundStyle(.secondary)
                        }
                        ForEach(reports) { report in
                            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                                HStack {
                                    Text("\(Self.targetLabel(report.targetType)) · \(report.category.replacingOccurrences(of: "_", with: " ").capitalized)")
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Text(Self.statusLabel(report.status))
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, ModulaSpacing.xs).padding(.vertical, 3)
                                        .modulaGlass(in: Capsule(), interactive: false)
                                }
                                if let details = report.details, !details.isEmpty {
                                    Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Text(SettingsISODate.parse(report.createdAt)?.formatted(date: .abbreviated, time: .shortened) ?? "")
                                    .font(.caption2).foregroundStyle(.tertiary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } else if let error {
                        Text(error).foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
            
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Reporting")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .modulaRefreshable { await load() }
    }

    nonisolated static func statusLabel(_ status: String) -> String {
        switch status {
        case "open": "Received"
        case "reviewing": "In review"
        case "resolved": "Action taken"
        case "dismissed": "No action"
        default: status.capitalized
        }
    }

    nonisolated static func targetLabel(_ type: String) -> String {
        switch type {
        case "post": "Post"
        case "profile", "actor": "Identity"
        case "comment": "Comment"
        case "message": "Message"
        default: type.capitalized
        }
    }

    private func load() async {
        guard app.auth.isSignedIn else { reports = []; return }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/reports/me?limit=50")
            reports = try GreenfieldValueDecoder.decode(ReportList.self, from: value).items
            error = nil
        } catch {
            self.error = "Couldn’t load your reports."
        }
    }
}

// MARK: - Notification priority rules (find 30, `/v1/notifications/priority-rules`)

/// Every explicit correction this identity made, viewable and deletable.
/// These rules are the only personal input to priority -- no behavioural
/// signals are collected. On a server without the routes the section says
/// so plainly instead of showing an empty list that looks like truth.
struct NotificationPriorityRulesSection: View {
    struct Rule: Identifiable, Equatable, Sendable {
        let id: String
        let scopeLabel: String
        let action: String
        let snoozeUntil: Date?

        var actionLabel: String {
            switch action {
            case "digest": "Goes to your digest"
            case "always_interrupt": "Always interrupt (Focus and iOS still apply)"
            case "snooze": snoozeUntil.map { "Snoozed until \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Snoozed"
            default: action
            }
        }

        static func decode(_ value: JSONValue) -> [Rule] {
            guard case .array(let items)? = value["rules"] else { return [] }
            return items.compactMap { item in
                guard let id = item["id"]?.string, let label = item["scopeLabel"]?.string,
                      let action = item["action"]?.string else { return nil }
                return Rule(id: id, scopeLabel: label, action: action,
                            snoozeUntil: QuietHoursWindow.isoDate(item["snoozeUntil"]?.string))
            }
        }
    }

    @Environment(AppEnvironment.self) private var app
    @State private var rules: [Rule]?
    @State private var unavailable = false
    @State private var error: String?

    var body: some View {
        SettingsGroup(title: "Your notification rules", subtitle: "Corrections you made from Activity. Nothing else about your behaviour is used.") {
            SettingsToggleCard {
                if unavailable {
                    Text("Notification rules are not on this server yet.")
                        .foregroundStyle(.secondary)
                } else if let rules {
                    // A failed delete must be visible alongside the list it
                    // failed to change, not only when there is no list.
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                            .accessibilityIdentifier("settings.notificationRules.error")
                    }
                    if rules.isEmpty {
                        Text("No rules yet. Long-press a notification in Activity to snooze it, ask for fewer like it, or always be interrupted.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(rules) { rule in
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.scopeLabel).font(.subheadline.weight(.medium))
                                Text(rule.actionLabel).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button("Delete", role: .destructive) { Task { await delete(rule) } }
                                .font(.footnote.weight(.semibold))
                                .accessibilityLabel("Delete rule for \(rule.scopeLabel)")
                                .accessibilityIdentifier("settings.notificationRules.delete.\(rule.id)")
                        }
                    }
                } else if let error {
                    Text(error).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
        }
        .task(id: app.auth.account?.accountId) { await load() }
    }

    private func load() async {
        rules = nil; unavailable = false; error = nil
        guard app.auth.isSignedIn else { rules = []; return }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/notifications/priority-rules")
            rules = Rule.decode(value); unavailable = false; error = nil
        } catch APIError.routeNotFound {
            unavailable = true
        } catch {
            self.error = "Couldn't load your notification rules."
        }
    }

    private func delete(_ rule: Rule) async {
        do {
            let _: JSONValue = try await app.client.authenticatedJSON(
                "DELETE",
                path: "/v1/notifications/priority-rules/\(rule.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rule.id)")
            rules?.removeAll { $0.id == rule.id }
            error = nil
        } catch {
            self.error = "Couldn’t delete that rule."
        }
    }
}
