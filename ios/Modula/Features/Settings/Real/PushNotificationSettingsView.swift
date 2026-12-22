import SwiftUI
import UserNotifications

// MARK: - Preferences model (`/v1/push/preferences`)

@MainActor @Observable
final class PushPreferencesModel {
    /// One model above navigation (audit S03): the Push page and the
    /// dedicated Quiet Hours page edit the same store, and a change
    /// waiting out its debounce must survive leaving either page.
    /// Account-bound — binding a different account drops every trace
    /// of the previous one rather than showing or sending it.
    static let shared = PushPreferencesModel()

    private(set) var preferences: PushPreferences?
    private(set) var loading = false
    private(set) var accountID: String?
    var error: String?

    /// Last server-confirmed preferences. What the UI shows is always
    /// this, overlaid with the in-flight PATCH and then the pending
    /// one, so a refresh or a late response can never visually revert
    /// a toggle the member just flipped.
    private var confirmed: PushPreferences?
    private var pendingBody: [String: JSONValue] = [:]
    private var inFlightBody: [String: JSONValue]?
    private var flushTask: Task<Void, Never>?
    /// Token of the flush that owns the in-flight slot. Binding a
    /// different account revokes it, so a late flush from the previous
    /// account can neither mutate this account's state nor clear the
    /// ownership of a flush this account started meanwhile.
    private var flushOwner: UUID?
    private var flushing: Bool { flushOwner != nil }
    private var transport: SettingsTransport?
    /// Injectable so tests never mirror into the real defaults.
    var defaults: UserDefaults = .standard

    var unsynced: Bool { !pendingBody.isEmpty || inFlightBody != nil }

    private func bind(accountID: String?) {
        guard self.accountID != accountID else { return }
        flushTask?.cancel(); flushTask = nil
        confirmed = nil; preferences = nil; error = nil
        pendingBody = [:]; inFlightBody = nil; flushOwner = nil
        self.accountID = accountID
    }

    func load(transport: @escaping SettingsTransport, accountID: String?) async {
        bind(accountID: accountID)
        self.transport = transport
        guard accountID != nil else { return }
        loading = true
        defer { loading = false }
        do {
            // A refresh never cancels or clears a pending change; it
            // updates the confirmed state underneath it, then tries
            // to sync what is still waiting.
            try await fetchConfirmed()
            if pendingBody.isEmpty { error = nil } else { await flush() }
        } catch {
            self.error = confirmed == nil
                ? Self.message(error, fallback: "Couldn’t load push settings.")
                : "Couldn’t refresh push settings. What you see may not be the latest."
        }
    }

    private func fetchConfirmed() async throws {
        guard let transport else { return }
        let account = accountID
        let value = try await transport("GET", PushAPI.preferences, nil)
        guard account == accountID else { return }
        let decoded = try GreenfieldValueDecoder.decode(PushPreferences.self, from: value)
        // A GET that started before a PATCH landed can answer with the
        // older version; confirmed state never moves backwards.
        if confirmed == nil || decoded.version >= confirmed!.version {
            confirmed = decoded
            QuietHoursWindow.mirror(decoded.quietHours, defaults: defaults)
        }
        recompute()
    }

    /// Records a change optimistically and coalesces rapid toggles
    /// (~400 ms) into one PATCH. The intent stays in `pendingBody`
    /// until the server confirms it — failure keeps it, visibly
    /// unsynced, instead of snapping the toggles back.
    func patch(_ body: [String: JSONValue], transport: @escaping SettingsTransport, accountID: String?) {
        bind(accountID: accountID)
        self.transport = transport
        guard confirmed != nil else { return }
        pendingBody = SettingsPatch.merging(pendingBody, body)
        recompute()
        scheduleFlush()
    }

    /// Page-leave flush: send what the debounce is still holding now.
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
        while !pendingBody.isEmpty, let current = confirmed, account == accountID, flushOwner == owner {
            inFlightBody = pendingBody
            pendingBody = [:]
            recompute()
            var payload = inFlightBody!
            payload["expectedVersion"] = .number(Double(current.version))
            do {
                let value = try await transport("PATCH", PushAPI.preferences, .object(payload))
                guard account == accountID, flushOwner == owner else { return }
                let decoded = try GreenfieldValueDecoder.decode(PushPreferences.self, from: value)
                inFlightBody = nil
                if confirmed == nil || decoded.version >= confirmed!.version {
                    confirmed = decoded
                    QuietHoursWindow.mirror(decoded.quietHours, defaults: defaults)
                }
                error = nil
                recompute()
            } catch {
                guard account == accountID, flushOwner == owner else { return }
                // The failed intent goes back under anything newer the
                // member changed while it was in flight.
                pendingBody = SettingsPatch.merging(inFlightBody ?? [:], pendingBody)
                inFlightBody = nil
                recompute()
                if SettingsPatch.isConflict(error), conflicts < SettingsPatch.conflictRetries {
                    conflicts += 1
                    // Someone else saved first. The server PATCH is
                    // partial, so refetch and re-apply only this
                    // member's named keys onto the fresher state.
                    if (try? await fetchConfirmed()) != nil { continue }
                }
                self.error = SettingsPatch.isConflict(error)
                    ? SettingsPatch.unsyncedMessage
                    : Self.message(error, fallback: SettingsPatch.unsyncedMessage)
                return
            }
        }
    }

    private func recompute() {
        guard var result = confirmed else { preferences = nil; return }
        if let inFlightBody { Self.apply(inFlightBody, to: &result) }
        Self.apply(pendingBody, to: &result)
        preferences = result
    }

    /// One Quiet Hours edit names only the subkey that changed
    /// (review of #581). Sending an enabled+start+end snapshot would
    /// let a 409 re-apply erase another device's fresher start or end
    /// with this iPhone's stale copy; the server PATCH is partial per
    /// quiet-hours subfield, and omitting the manual fields and the
    /// saved zone leaves a live Do Not Disturb and the zone alone
    /// (audit S04). Adopting this iPhone's zone is its own button.
    nonisolated static func quietHoursPatch(enabled: Bool) -> [String: JSONValue] {
        ["quietHours": .object(["enabled": .bool(enabled)])]
    }

    nonisolated static func quietHoursPatch(start: String) -> [String: JSONValue] {
        ["quietHours": .object(["start": .string(start)])]
    }

    nonisolated static func quietHoursPatch(end: String) -> [String: JSONValue] {
        ["quietHours": .object(["end": .string(end)])]
    }

    /// Overlays a partial PATCH body on confirmed preferences, the
    /// same way the server would apply it.
    nonisolated static func apply(_ body: [String: JSONValue], to prefs: inout PushPreferences) {
        if let enabled = body["enabled"]?.bool { prefs.enabled = enabled }
        if case .object(let categories)? = body["categories"] {
            for (key, value) in categories { if let flag = value.bool { prefs.categories[key] = flag } }
        }
        if case .object(let quiet)? = body["quietHours"] {
            if let value = quiet["enabled"]?.bool { prefs.quietHours.enabled = value }
            if let value = quiet["start"]?.string { prefs.quietHours.start = value }
            if let value = quiet["end"]?.string { prefs.quietHours.end = value }
            if let value = quiet["timezone"]?.string { prefs.quietHours.timezone = value }
            if let value = quiet["manualActive"]?.bool { prefs.quietHours.manualActive = value }
            if let value = quiet["manualUntil"] { prefs.quietHours.manualUntil = value.string }
        }
    }

    static func message(_ error: Error, fallback: String) -> String {
        if case APIError.rejected(404, _)? = error as? APIError { return "Push isn’t available on this server yet." }
        return SettingsRemoteError.message(error, fallback: fallback)
    }
}

// MARK: - Settings › Notifications › Push

struct PushNotificationSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model = PushPreferencesModel.shared
    @AppStorage(ModulaToastCenter.inAppBannersKey) private var inAppBanners = true
    #if DEBUG
    @AppStorage(PushFeatureFlags.debugOverrideKey) private var debugPushEnabled = false
    #endif

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Push Notifications",
                subtitle: "Replies, messages and requests, even when modula is closed.",
                symbol: "bell.badge", showsTitle: false)
            permissionCard
            inAppGroup
            #if DEBUG
            // Signing-profile and registration facts are developer
            // diagnostics; a release build shows permission and choices.
            readinessGroup
            #endif
            if app.push.flagEnabled {
                if let prefs = model.accountID == app.auth.account?.accountId ? model.preferences : nil {
                    deliveryGroup(prefs)
                    categoriesGroup(prefs)
                    quietHoursGroup(prefs)
                } else if model.loading {
                    ModulaSkeletonCards(cards: 3)
                }
                if let error = model.error {
                    ModulaNotice(
                        tone: .error,
                        message: error,
                        actionTitle: "Try Again",
                        action: { Task { await reload() } }
                    )
                }
            } else {
                SettingsAPIFootnote(text: "Push delivery is switched off in this build until the modula push service is live. In-app Activity keeps working.")
            }
            #if DEBUG
            SettingsGroup(title: "Developer", subtitle: "Debug builds only. Turns on registration with /v1/push/devices.") {
                SettingsToggleCard {
                    Toggle("Enable push (pre-release)", isOn: $debugPushEnabled)
                        .accessibilityIdentifier("settings.push.debugFlag")
                }
            }
            #endif
        }
        .navigationTitle("Push")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.notifications.push")
        .task(id: app.auth.account?.accountId) { await reload() }
        .modulaRefreshable { await reload() }
        .onDisappear { Task { await model.flushNow() } }
        #if DEBUG
        .onChange(of: debugPushEnabled) { _, _ in Task { await reload() } }
        #endif
    }

    private func reload() async {
        await app.push.refreshAuthorization()
        guard app.push.flagEnabled, app.auth.isSignedIn else { return }
        await model.load(transport: app.client.settingsTransport, accountID: app.auth.account?.accountId)
    }

    // MARK: Permission

    @ViewBuilder
    private var permissionCard: some View {
        SettingsGroup(title: "This iPhone") {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                HStack(spacing: ModulaSpacing.sm) {
                    Image(systemName: statusSymbol)
                        .font(.title3)
                        .foregroundStyle(.primary)
                        .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? 0 : statusSymbol.hashValue)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                        Text(statusTitle).modulaType(.headline, shrinks: true)
                        Text(statusDetail).modulaType(.caption, color: .secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings.push.status")
                if !app.auth.isSignedIn {
                    ModulaButton(title: "Sign In", symbol: "person.crop.circle") {
                        app.navigation.open(.auth(.login))
                    }
                } else {
                  switch app.push.authorization {
                case .notDetermined:
                    ModulaButton(title: "Turn On Notifications", symbol: "bell.badge") {
                        app.push.noteMoment(.settings)
                    }
                    .disabled(!app.push.flagEnabled || !app.auth.isSignedIn)
                case .denied:
                    ModulaButton(title: "Open iOS Settings", symbol: "gear") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                default:
                    EmptyView()
                  }
                }
            }
            .padding(.vertical, ModulaSpacing.sm)
        }
    }

    // MARK: Readiness (#38) — only what this iPhone can know

    private var readinessGroup: some View {
        let readiness = PushReadiness(
            authorizationTitle: statusTitle,
            flagEnabled: app.push.flagEnabled,
            signing: PushReadiness.signingFromEmbeddedProfile(),
            registration: app.push.registration
        )
        return SettingsGroup(
            title: "Push readiness",
            subtitle: "What this iPhone can check. It can't confirm that a notification will arrive."
        ) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(readiness.rows, id: \.label) { row in
                    HStack(alignment: .firstTextBaseline, spacing: ModulaSpacing.sm) {
                        Image(systemName: row.ok ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(row.ok ? AnyShapeStyle(Color(uiColor: .systemGreen)) : AnyShapeStyle(.secondary))
                            .accessibilityHidden(true)
                        Text(row.label).font(.subheadline)
                        Spacer(minLength: 12)
                        Text(row.value).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }
                    .frame(minHeight: 44)
                    .accessibilityElement(children: .combine)
                }
                Text("Delivery isn't checked here. Only modula's servers know whether a notification was sent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, ModulaSpacing.xs)
            }
            .accessibilityIdentifier("settings.push.readiness")
        }
    }

    private var statusSymbol: String {
        switch app.push.authorization {
        case .authorized, .provisional, .ephemeral: "bell.badge.fill"
        case .denied: "bell.slash"
        default: "bell"
        }
    }

    private var statusTitle: String {
        switch app.push.authorization {
        case .authorized: "Allowed"
        case .provisional: "Delivered quietly"
        case .ephemeral: "Allowed for this session"
        case .denied: "Off in iOS Settings"
        case .notDetermined: "Not turned on"
        @unknown default: "Unknown"
        }
    }

    private var statusDetail: String {
        switch app.push.registration {
        case .registered: return "This device is registered for push."
        case .registering: return "Registering this device…"
        case .failed(let message): return message
        case .unavailable: return "Push isn’t live in this build yet."
        case .idle:
            return app.push.authorization == .denied
                ? "Turn notifications on for modula in iOS Settings."
                : "modula asks iOS only after you choose to turn them on."
        }
    }

    // MARK: Groups

    /// Device-local, and said so: this iPhone's island only. Errors,
    /// refresh and confirmations are the app answering you, so the
    /// switch gates notifications alone.
    private var inAppGroup: some View {
        SettingsGroup(title: "In modula", subtitle: "Saved on this iPhone only, never synced.") {
            SettingsToggleCard {
                Toggle(isOn: $inAppBanners) {
                    rowLabel("Notification banners", "Messages and alerts from the Dynamic Island while you are in modula", "bell")
                }
                .accessibilityIdentifier("settings.push.inAppBanners")
            }
        }
    }


    private func deliveryGroup(_ prefs: PushPreferences) -> some View {
        SettingsGroup(title: "Delivery") {
            SettingsToggleCard {
                Toggle(isOn: Binding(
                    get: { prefs.enabled },
                    set: { value in save(["enabled": .bool(value)]) }
                )) {
                    rowLabel("Push notifications", "All push from modula on this account", "bell")
                }
                .accessibilityIdentifier("settings.push.enabled")
            }
        }
    }

    private func categoriesGroup(_ prefs: PushPreferences) -> some View {
        SettingsGroup(title: "Notify me about", subtitle: "Synced to your account on every device. Activity in the app is unaffected.") {
            SettingsToggleCard {
                ForEach(Array(PushCategoryKey.allCases.enumerated()), id: \.element) { index, key in
                    if index > 0 { SettingsDivider() }
                    Toggle(isOn: Binding(
                        get: { prefs.categories[key.rawValue] ?? true },
                        set: { value in
                            save(["categories": .object([key.rawValue: .bool(value)])])
                        }
                    )) {
                        rowLabel(key.title, key.detail, key.symbol)
                    }
                    .accessibilityIdentifier("settings.push.category.\(key.rawValue)")
                }
            }
            .disabled(!prefs.enabled)
            .opacity(prefs.enabled ? 1 : 0.55)
        }
    }

    private func quietHoursGroup(_ prefs: PushPreferences) -> some View {
        SettingsGroup(
            title: "Quiet Hours",
            subtitle: "Push that arrives during this window is held and delivered when it ends. Digests and the Activity badge follow the same window — this is the one Quiet Hours setting. Times use \(prefs.quietHours.timezone)."
        ) {
            SettingsToggleCard {
                Toggle(isOn: Binding(
                    get: { prefs.quietHours.enabled },
                    set: { value in save(PushPreferencesModel.quietHoursPatch(enabled: value)) }
                )) {
                    rowLabel("Quiet hours", "Hold push overnight", "moon.zzz")
                }
                .accessibilityIdentifier("settings.push.quietHours")
                if prefs.quietHours.enabled {
                    SettingsDivider()
                    DatePicker("From", selection: timeBinding(prefs.quietHours.start) { clock in save(PushPreferencesModel.quietHoursPatch(start: clock)) }, displayedComponents: .hourAndMinute)
                    SettingsDivider()
                    DatePicker("Until", selection: timeBinding(prefs.quietHours.end) { clock in save(PushPreferencesModel.quietHoursPatch(end: clock)) }, displayedComponents: .hourAndMinute)
                }
                if prefs.quietHours.timezone != TimeZone.current.identifier {
                    SettingsDivider()
                    Button("Use this iPhone’s time zone (\(TimeZone.current.identifier))") {
                        save(["quietHours": .object(["timezone": .string(TimeZone.current.identifier)])])
                    }
                    .accessibilityIdentifier("settings.push.quietHours.useDeviceTimeZone")
                }
            }
            .disabled(!prefs.enabled)
        }
    }

    private func rowLabel(_ title: String, _ detail: String, _ symbol: String) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: symbol)
                .foregroundStyle(.primary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func save(_ body: [String: JSONValue]) {
        HapticEngine.shared.play(.selection)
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

// MARK: - Soft pre-prompt

/// Shown only when a real feature needs it (never on launch),
/// before the system prompt — X find 468. It names what will and
/// will not happen, shows clearly labelled examples from the
/// categories Modula really sends, and gives Continue and Not now
/// the same weight. It does not look like the iOS prompt, pre-tick
/// a category, or argue with a refusal: Not now is recorded by the
/// policy and Modula does not ask again until the person returns
/// to Settings themselves.
struct PushPrePromptSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    Text("Notifications on this iPhone")
                        .font(.title2.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Continue and iOS shows its own prompt. Nothing is allowed until you choose there, and you can change your mind in iOS Settings at any time.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Text("Examples")
                        .font(.headline)
                    Text("The kinds of thing modula can notify you about. These are examples, not your activity, and choosing here ticks no category — categories and quiet hours live in Settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(PushPrePromptExample.all) { example in
                        HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                            Image(systemName: example.symbol)
                                .foregroundStyle(.primary)
                                .frame(width: 28)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                Text("EXAMPLE")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                                Text(example.title).font(.body.weight(.semibold))
                                Text(example.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(ModulaSpacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(example.accessibilityLabel)
                        .accessibilityIdentifier("push.prePrompt.example.\(example.id)")
                    }
                }

                Text("Not now leaves this iPhone without modula notifications. Everything is still in the app, and modula will not ask again on its own — Settings has this whenever you want it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                choices
            }
            .padding(.horizontal, ModulaSpacing.lg)
            .padding(.top, ModulaSpacing.xl)
            .padding(.bottom, ModulaSpacing.md)
        }
        .interactiveDismissDisabled(false)
        .accessibilityIdentifier("push.prePrompt")
    }

    /// The same style, size and weight for both answers, side by
    /// side until Dynamic Type needs them stacked.
    @ViewBuilder
    private var choices: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: ModulaSpacing.sm) { continueButton; notNowButton }
        } else {
            HStack(spacing: ModulaSpacing.sm) { continueButton; notNowButton }
        }
    }

    private var continueButton: some View {
        choice("Continue") { Task { await app.push.requestPermission() } }
            .accessibilityIdentifier("push.prePrompt.allow")
    }

    private var notNowButton: some View {
        choice("Not now") { app.push.dismissPrePrompt() }
            .accessibilityIdentifier("push.prePrompt.notNow")
    }

    private func choice(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
                .overlay {
                    RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.3), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
    }
}


/// Push readiness facts the phone itself can observe. Pure, so it is unit-testable.
struct PushReadiness: Equatable {
    enum Signing: Equatable { case allowsPush, noPush, unknown }

    struct Row: Equatable {
        let label: String
        let value: String
        let ok: Bool
    }

    var authorizationTitle: String
    var flagEnabled: Bool
    var signing: Signing
    var registration: PushNotificationController.RegistrationState

    var rows: [Row] {
        [
            Row(label: "iOS permission", value: authorizationTitle,
                ok: authorizationTitle == "Allowed" || authorizationTitle == "Delivered quietly" || authorizationTitle == "Allowed for this session"),
            Row(label: "Push in this build", value: flagEnabled ? "On" : "Off", ok: flagEnabled),
            Row(label: "Signing profile allows push", value: {
                switch signing {
                case .allowsPush: "Yes"
                case .noPush: "No"
                case .unknown: "Can't tell"
                }
            }(), ok: signing == .allowsPush),
            Row(label: "Registered with modula", value: {
                switch registration {
                case .registered: "Yes"
                case .registering: "In progress"
                case .failed: "Failed"
                case .unavailable: "Not available"
                case .idle: "Not yet"
                }
            }(), ok: registration == .registered),
        ]
    }

    /// Reads the installed provisioning profile (present in development builds only). It
    /// says whether push is permitted for this install; it never reads tokens or secrets.
    static func signingFromEmbeddedProfile(bundle: Bundle = .main) -> Signing {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return .unknown }
        return signing(fromProfileData: data)
    }

    static func signing(fromProfileData data: Data) -> Signing {
        data.range(of: Data("<key>aps-environment</key>".utf8)) != nil ? .allowsPush : .noPush
    }
}
