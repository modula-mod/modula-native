import SwiftUI

// MARK: - Notification categories (`/v1/accounts/me/notification-preferences`)

/// Loads and patches the server notification preferences. The worker checks these
/// before creating each notification, so a switched-off type is never created.
@MainActor @Observable
final class NotificationPreferencesModel {
    private(set) var values: [String: JSONValue] = [:]
    private(set) var loaded = false
    var error: String?

    /// Last server-confirmed values; a failed flush reverts to these.
    private var confirmedValues: [String: JSONValue] = [:]
    /// Changes waiting for the debounce window, merged into one PATCH.
    private var pendingPatch: [String: JSONValue] = [:]
    private var flushTask: Task<Void, Never>?
    private var flushing = false
    /// Bumped by `load()` so a flush already in flight can't overwrite a
    /// fresher server state fetched by a pull-to-refresh.
    private var generation = 0

    func bool(_ key: String, default fallback: Bool = true) -> Bool {
        if case .bool(let value)? = values[key] { return value }
        return fallback
    }

    func load(client: GreenfieldClient) async {
        flushTask?.cancel()
        flushTask = nil
        pendingPatch = [:]
        generation += 1
        do {
            let value = try await client.authenticatedJSON("GET", path: "/v1/accounts/me/notification-preferences")
            if case .object(let object) = value { values = object; confirmedValues = object }
            error = nil
        } catch {
            self.error = "Couldn’t load notification settings. Pull to try again."
        }
        loaded = true
    }

    /// Optimistic toggle; rapid toggles are debounced (~400 ms) and coalesced
    /// into a single PATCH instead of one request per toggle.
    func set(_ patch: [String: JSONValue], client: GreenfieldClient) async {
        for (key, value) in patch { values[key] = value }
        for (key, value) in patch { pendingPatch[key] = value }
        if !flushing { scheduleFlush(client: client) }
    }

    private func scheduleFlush(client: GreenfieldClient) {
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.flush(client: client)
        }
    }

    private func flush(client: GreenfieldClient) async {
        guard !pendingPatch.isEmpty, !flushing else { return }
        flushing = true
        defer { flushing = false }
        let generationAtStart = generation
        let payload = pendingPatch
        pendingPatch = [:]
        do {
            let value = try await client.authenticatedJSON("PATCH", path: "/v1/accounts/me/notification-preferences", body: .object(payload))
            guard generationAtStart == generation else { return }
            if case .object(let object) = value { values = object; confirmedValues = object }
            error = nil
        } catch {
            guard generationAtStart == generation else { return }
            values = confirmedValues
            self.error = SettingsRemoteError.message(error, fallback: "Couldn’t save. Check your connection and try again.")
        }
        // A toggle that landed while this flush was in flight queued a new
        // pending change; send it after the debounce window.
        if !pendingPatch.isEmpty { scheduleFlush(client: client) }
    }
}

struct NotificationCategoriesView: View {
    enum Scope { case social, modules }
    let scope: Scope
    @Environment(AppEnvironment.self) private var app
    @State private var model = NotificationPreferencesModel()

    private var rows: [(key: String, title: String, detail: String, fallback: Bool)] {
        switch scope {
        case .social:
            [("followEnabled", "New followers", "When someone follows you", true),
             ("likeEnabled", "Likes", "When someone likes your post", true),
             ("reactionEnabled", "Reactions", "When someone reacts to your post", true),
             ("commentEnabled", "Comments", "Comments on your posts", true),
             ("replyEnabled", "Replies", "Replies to your comments", true),
             ("mentionEnabled", "Mentions", "When someone mentions you", true),
             ("repostEnabled", "Reposts", "When your post is reposted", true),
             ("quoteEnabled", "Quotes", "When your post is quoted", true)]
        case .modules:
            [("moduleEventEnabled", "Module activity", "Updates from modules you use", false),
             ("extensionEnabled", "Extensions", "Activity from installed extensions", false),
             ("connectorFailureEnabled", "Connector problems", "When a connected service stops syncing", true),
             ("aiCompletionEnabled", "Nodus results", "When a long Nodus task finishes", true),
             ("automationFailureEnabled", "Automation failures", "When an automation can’t run", true)]
        }
    }

    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "", subtitle: "Saved to your account and applied on every device. A type that’s off is never created, so it won’t appear in Activity either.") {
                SettingsToggleCard {
                    ForEach(rows, id: \.key) { row in
                        Toggle(isOn: Binding(
                            get: { model.bool(row.key, default: row.fallback) },
                            set: { value in
                                HapticEngine.shared.play(.selection)
                                Task { await model.set([row.key: .bool(value)], client: app.client) }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                Text(row.title)
                                Text(row.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .disabled(!model.loaded || !app.auth.isSignedIn)
            }
            if let error = model.error {
                SettingsGroup(title: "") {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
        }
        .tint(.primary)
        .modulaSoftScrollEdge()
        .navigationTitle(scope == .social ? "Social Notifications" : "Module Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task { if app.auth.isSignedIn { await model.load(client: app.client) } }
        .refreshable { await model.load(client: app.client) }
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

    static let enabledKey = "settings.quietHours.enabled"
    static let startKey = "settings.quietHours.start"
    static let endKey = "settings.quietHours.end"
    static let manualActiveKey = "settings.quietHours.manualActive"
    static let manualUntilKey = "settings.quietHours.manualUntil"

    /// Refreshes the local mirror from the canonical server store. Called
    /// only by `PushPreferencesModel`; no settings surface writes these
    /// keys directly any more.
    nonisolated static func mirror(_ quiet: PushPreferences.QuietHours, defaults: UserDefaults = .standard) {
        defaults.set(quiet.enabled, forKey: enabledKey)
        defaults.set(minutes(quiet.start) ?? 22 * 60, forKey: startKey)
        defaults.set(minutes(quiet.end) ?? 7 * 60, forKey: endKey)
        defaults.set(quiet.manualActive, forKey: manualActiveKey)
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
            manualUntil: (defaults.object(forKey: manualUntilKey) as? Double).map { Date(timeIntervalSince1970: $0) }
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
    nonisolated func isQuiet(at date: Date, calendar: Calendar = .current) -> Bool {
        contains(date, calendar: calendar) || manualActiveNow(date)
    }

    /// Parses the DTO's ISO8601 instants (the server emits fractional
    /// seconds; tolerate their absence).
    nonisolated static func isoDate(_ string: String?) -> Date? {
        guard let string else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        return ISO8601DateFormatter().date(from: string)
    }

    /// Encodes an instant the way the DTO carries it.
    nonisolated static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// True when `date` falls inside the window; windows may cross midnight.
    nonisolated func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled, startMinutes != endMinutes else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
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
    @State private var model = PushPreferencesModel()

    var body: some View {
        Form {
            if let prefs = model.preferences {
                Section {
                    Toggle("Quiet hours", isOn: Binding(
                        get: { prefs.quietHours.enabled },
                        set: { value in save(prefs) { $0.enabled = value } }
                    ))
                    if prefs.quietHours.enabled {
                        DatePicker("From", selection: timeBinding(prefs.quietHours.start) { clock in save(prefs) { $0.start = clock } }, displayedComponents: .hourAndMinute)
                        DatePicker("Until", selection: timeBinding(prefs.quietHours.end) { clock in save(prefs) { $0.end = clock } }, displayedComponents: .hourAndMinute)
                    }
                } footer: {
                    Text("While quiet hours are on, push is held and delivered when the window ends, no digest is emailed, and the Activity badge stays hidden — one window for everything, the same one as Settings → Notifications → Push. Saved to your account; times use \(prefs.quietHours.timezone).")
                }
            } else if model.loading {
                Section { ProgressView() }
            } else if !app.auth.isSignedIn {
                Section {
                    Text("Sign in to change quiet hours — the window is saved to your account.")
                        .foregroundStyle(.secondary)
                }
            }
            if let error = model.error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .tint(.primary)
        .modulaSoftScrollEdge()
        .navigationTitle("Quiet Hours")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(model.preferences == nil)
        .task { if app.auth.isSignedIn { await model.load(client: app.client) } }
        .refreshable { if app.auth.isSignedIn { await model.load(client: app.client) } }
    }

    private func save(_ prefs: PushPreferences, _ change: @escaping (inout PushPreferences.QuietHours) -> Void) {
        var quiet = prefs.quietHours
        change(&quiet)
        quiet.timezone = TimeZone.current.identifier
        let body: [String: JSONValue] = ["quietHours": .object([
            "enabled": .bool(quiet.enabled),
            "start": .string(quiet.start),
            "end": .string(quiet.end),
            "timezone": .string(quiet.timezone),
        ])]
        Task { await model.patch(body, apply: { $0.quietHours = quiet }, client: app.client) }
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
            SettingsGroup(title: "") {
                SettingsToggleCard {
                    Label("Report a post or profile from its ••• menu. Choose what happened and add context; reports are private.", systemImage: "exclamationmark.bubble")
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
        .refreshable { await load() }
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
        case "profile", "actor": "Profile"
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
