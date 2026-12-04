import SwiftUI
import UserNotifications
import UIKit
import UniformTypeIdentifiers

struct SettingsCapabilityUnavailableView: View {
    let title: String
    let reason: String
    var symbol: String = "slash.circle"

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(reason)
        }
        .modulaSoftScrollEdge()
        .navigationTitle(title)
        .accessibilityIdentifier("settings.unavailable")
    }
}

struct SettingsDestinationHost: View {
    let route: SettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        destination
            .modulaSoftScrollEdge()
            // Forms/Lists: keep the last row (and footers) clear of the tab bar and floating buttons.
            .contentMargins(.bottom, SettingsInsets.bottom, for: .scrollContent)
            // Every Settings switch gives a light selection tick when flipped.
            .toggleStyle(SettingsHapticToggleStyle())
            .onAppear { SettingsRecents.record(route) }
    }

    @ViewBuilder
    private var destination: some View {
        switch route {
        case .root:
            SettingsView()
        case .account:
            AccountSettingsView(route: {
                if case .account(let nested) = route { return nested }
                return .root
            }())
        case .appearance(.appIcon):
            AppIconPickerView()
        case .appearance(.preview):
            AppearancePreviewScreen()
        case .appearance(.tabBar):
            CustomNavigationSettingsView()
        case .appearance(let focus):
            AppearanceSettingsView(focus: focus)
        case .personalisation(let nested):
            PersonalisationSettingsHost(route: nested)
        case .intelligence(let nested):
            IntelligenceSettingsHost(route: nested)
        case .moliboo:
            MolibooWorldView()
        case .premium(let nested):
            PremiumDestination(route: nested)
        case .chats(let nested):
            ChatsSettingsHost(route: nested)
        case .audio(let nested):
            AudioSettingsHost(route: nested)
        case .language(let nested):
            LanguageSettingsHost(route: nested)
        case .media(let nested):
            MediaSettingsHost(route: nested)
        case .feed(let nested):
            FeedSettingsHost(route: nested)
        case .battery, .network:
            BatteryNetworkSettingsPage()
        case .focus:
            // M3: Focus is a section of the merged Notifications screen.
            MergedNotificationsPage(focusAnchor: "notifications.focus")
        case .calls:
            CallsSettingsPage()
        case .safety(let nested):
            SafetySettingsHost(route: nested)
        case .camera(let nested):
            CameraSettingsHost(route: nested)
        case .gestures, .finder, .sharing, .keyboard, .photos:
            GeneralBehaviourSettingsPage()
        case .location(let nested):
            LocationSettingsHost(route: nested)
        case .widgets(let nested):
            WidgetsSettingsHost(route: nested)
        case .labs(let nested):
            LabsSettingsHost(route: nested)

        case .digests(let nested):
            DigestsSettingsHost(route: nested)
        case .help(let nested):
            HelpSettingsHost(route: nested)
        case .whatsNew(let nested):
            WhatsNewSettingsHost(route: nested)
        case .migration(let nested):
            MigrationSettingsHost(route: nested)
        case .creator(let nested):
            CreatorSettingsHost(route: nested)

        case .passkeys(let nested):
            PasskeysSettingsHost(route: nested)
        case .translate(let nested):
            TranslateSettingsHost(route: nested)
        case .qrCode(let nested):
            QRCodeSettingsHost(route: nested)
        case .family(let nested):
            FamilySettingsHost(route: nested)
        case .timeUnits(let nested):
            TimeUnitsSettingsHost(route: nested)

        case .connectors(let nested):
            ConnectorsSettingsHost(route: nested)
        case .integrations(let nested):
            IntegrationsSettingsHost(route: nested)
        case .monetisation(let nested):
            MonetisationSettingsHost(route: nested)
        case .notifications(let nested):
            NotificationSettingsHost(route: nested)
        case .privacy(let nested):
            PrivacySecurityHost(route: nested)
        case .modules(let nested):
            ModuleSettingsHost(route: nested)
        case .dataStorage(let nested):
            DataStorageHost(route: nested)
        case .accessibility(let nested):
            AccessibilitySettingsHost(route: nested)
        case .features(let nested):
            FeatureSettingsHost(route: nested)
        case .updates(let nested):
            UpdateSettingsHost(route: nested)
        case .developer(let nested):
            DeveloperSettingsHost(route: nested)
        case .about(let nested):
            AboutSettingsHost(route: nested)
        }
    }
}

// MARK: - Notifications

// MARK: - Notifications (M3: one merged screen)
//
// Push + Social + Modules + Quiet Hours + Digests + Focus on one screen.
// N1 reconcile (verified in code, not guessed): the two per-type lists bind
// DIFFERENT preferences — Push's "Notify me about" is push *delivery*
// (`/v1/push/preferences`, `PushPreferences.categories`) while Social/Modules
// is whether that activity type is *created* at all
// (`/v1/accounts/me/notification-preferences`, `followEnabled` etc.). So the
// merged screen keeps both groups with plain headers saying which is which:
// "In the app" (types that are created) vs "Push to this iPhone" (types that
// notify). Old sub-routes are aliases that land on their section.

struct NotificationSettingsHost: View {
    let route: NotificationSettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .root:
            MergedNotificationsPage(focusAnchor: nil)
        case .push:
            MergedNotificationsPage(focusAnchor: "notifications.push")
        case .social:
            MergedNotificationsPage(focusAnchor: "notifications.social")
        case .modules:
            MergedNotificationsPage(focusAnchor: "notifications.modules")
        case .quietHours:
            MergedNotificationsPage(focusAnchor: "notifications.quietHours")
        }
    }
}

struct MergedNotificationsPage: View {
    let focusAnchor: String?
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pushModel = PushPreferencesModel()
    @State private var creationModel = NotificationPreferencesModel()
    @AppStorage("settings.focus.hideBadges") private var focusHideBadges = false
    @AppStorage("settings.focus.dimActivity") private var focusDimActivity = true
    @AppStorage("settings.focus.allowMentions") private var focusAllowMentions = true
    #if DEBUG
    @AppStorage(PushFeatureFlags.debugOverrideKey) private var debugPushEnabled = false
    #endif

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Notifications",
                subtitle: "What Modula creates, what it pushes to this iPhone, and when it stays quiet.",
                symbol: "bell"
            )
            pushPermissionGroup
            if app.push.flagEnabled {
                if let prefs = pushModel.preferences {
                    pushDeliveryGroup(prefs)
                    pushQuietHoursGroup(prefs)
                } else if pushModel.loading {
                    ModulaSkeletonCards(cards: 2)
                }
                if let error = pushModel.error {
                    ModulaNotice(
                        tone: .error,
                        message: error,
                        actionTitle: "Try Again",
                        action: { Task { await reloadPush() } }
                    )
                }
            } else {
                SettingsAPIFootnote(text: "Push delivery is switched off in this build until the Modula push service is live. In-app Activity keeps working.")
            }
            SettingsGroup(title: "In the app", subtitle: "Whether each kind of activity is created at all. A type that’s off never appears in Activity either.") {
                NotificationCategoryToggles(scope: .social, model: creationModel)
                SettingsDivider()
                NotificationCategoryToggles(scope: .modules, model: creationModel)
            }
            .settingsAnchor("notifications.social")
            AccountQuietHoursSection()
                .settingsAnchor("notifications.quietHours")
            DigestsSettingsSection()
                .settingsAnchor("notifications.digests")
            SettingsGroup(title: "During iOS Focus", subtitle: "What changes while an iOS Focus is on. To use these, add the Modula filter to a Focus: iOS Settings → Focus → choose a Focus → Add Filter → Modula.") {
                SettingsTileToggle(title: "Hide tab badges", symbol: "moon.fill", isOn: $focusHideBadges)
                SettingsDivider()
                SettingsTileToggle(title: "Dim Activity", symbol: "moon.stars.fill", isOn: $focusDimActivity)
                    .settingsAnchor("focus.dimActivity")
                SettingsDivider()
                SettingsTileToggle(title: "Still allow @mentions", symbol: "at.badge.plus", isOn: $focusAllowMentions)
            }
            .settingsAnchor("notifications.focus")
            #if DEBUG
            SettingsGroup(title: "Developer", subtitle: "Debug builds only. Turns on registration with /v1/push/devices.") {
                SettingsToggleCard {
                    Toggle("Enable push (pre-release)", isOn: $debugPushEnabled)
                        .accessibilityIdentifier("settings.push.debugFlag")
                }
            }
            #endif
            SettingsAPIFootnote(text: "Notification permission comes from iOS. Push categories and quiet hours sync to your account.")
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.notifications")
        .task {
            await reloadPush()
            if app.auth.isSignedIn { await creationModel.load(client: app.client) }
        }
        .modulaRefreshable {
            await reloadPush()
            await creationModel.load(client: app.client)
        }
        #if DEBUG
        .onChange(of: debugPushEnabled) { _, _ in Task { await reloadPush() } }
        #endif
        .task(id: focusAnchor) {
            if let focusAnchor { app.navigation.settingsFocusAnchor = focusAnchor }
        }
    }

    private func reloadPush() async {
        await app.push.refreshAuthorization()
        guard app.push.flagEnabled, app.auth.isSignedIn else { return }
        await pushModel.load(client: app.client)
    }

    // MARK: Push — this iPhone

    @ViewBuilder
    private var pushPermissionGroup: some View {
        SettingsGroup(title: "This iPhone") {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                HStack(spacing: ModulaSpacing.sm) {
                    Image(systemName: pushStatusSymbol)
                        .font(.title3)
                        .foregroundStyle(.primary)
                        .symbolEffect(.bounce, value: reduceMotion ? 0 : pushStatusSymbol.hashValue)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                        Text(pushStatusTitle).modulaType(.headline, shrinks: true)
                        Text(pushStatusDetail).modulaType(.caption, color: .secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings.push.status")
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
            .padding(.vertical, ModulaSpacing.sm)
        }
    }

    private var pushStatusSymbol: String {
        switch app.push.authorization {
        case .authorized, .provisional, .ephemeral: "bell.badge.fill"
        case .denied: "bell.slash"
        default: "bell"
        }
    }

    private var pushStatusTitle: String {
        switch app.push.authorization {
        case .authorized: "Allowed"
        case .provisional: "Delivered quietly"
        case .ephemeral: "Allowed for this session"
        case .denied: "Off in iOS Settings"
        case .notDetermined: "Not turned on"
        @unknown default: "Unknown"
        }
    }

    private var pushStatusDetail: String {
        switch app.push.registration {
        case .registered: return "This device is registered for push."
        case .registering: return "Registering this device…"
        case .failed(let message): return message
        case .unavailable: return "Push isn’t live in this build yet."
        case .idle:
            return app.push.authorization == .denied
                ? "Turn notifications on for Modula in iOS Settings."
                : "Modula asks iOS only after you choose to turn them on."
        }
    }

    // MARK: Push — delivery

    private func pushDeliveryGroup(_ prefs: PushPreferences) -> some View {
        SettingsGroup(title: "Push to this iPhone", subtitle: "Which kinds of activity reach you as push notifications. Synced to your account on every device. Activity in the app is unaffected.") {
            SettingsToggleCard {
                Toggle(isOn: Binding(
                    get: { prefs.enabled },
                    set: { value in savePush(["enabled": .bool(value)]) { $0.enabled = value } }
                )) {
                    pushRowLabel("Push notifications", "All push from Modula on this account", "bell")
                }
                .accessibilityIdentifier("settings.push.enabled")
                ForEach(Array(PushCategoryKey.allCases.enumerated()), id: \.element) { index, key in
                    if index > 0 { SettingsDivider() }
                    Toggle(isOn: Binding(
                        get: { prefs.categories[key.rawValue] ?? true },
                        set: { value in
                            savePush(["categories": .object([key.rawValue: .bool(value)])]) { $0.categories[key.rawValue] = value }
                        }
                    )) {
                        pushRowLabel(key.title, key.detail, key.symbol)
                    }
                    .accessibilityIdentifier("settings.push.category.\(key.rawValue)")
                }
            }
            .disabled(!prefs.enabled)
            .opacity(prefs.enabled ? 1 : 0.55)
        }
        .settingsAnchor("notifications.push")
    }

    private func pushQuietHoursGroup(_ prefs: PushPreferences) -> some View {
        SettingsGroup(
            title: "Quiet hours for push",
            subtitle: "Push that arrives during this window is held and delivered when it ends. Times use \(prefs.quietHours.timezone)."
        ) {
            SettingsToggleCard {
                Toggle(isOn: Binding(
                    get: { prefs.quietHours.enabled },
                    set: { value in savePushQuiet(prefs) { $0.enabled = value } }
                )) {
                    pushRowLabel("Quiet hours", "Hold push overnight", "moon.zzz")
                }
                .accessibilityIdentifier("settings.push.quietHours")
                if prefs.quietHours.enabled {
                    SettingsDivider()
                    DatePicker("From", selection: pushTimeBinding(prefs.quietHours.start) { clock in savePushQuiet(prefs) { $0.start = clock } }, displayedComponents: .hourAndMinute)
                    SettingsDivider()
                    DatePicker("Until", selection: pushTimeBinding(prefs.quietHours.end) { clock in savePushQuiet(prefs) { $0.end = clock } }, displayedComponents: .hourAndMinute)
                }
            }
            .disabled(!prefs.enabled)
        }
    }

    private func pushRowLabel(_ title: String, _ detail: String, _ symbol: String) -> some View {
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

    private func savePush(_ body: [String: JSONValue], apply: @escaping (inout PushPreferences) -> Void) {
        HapticEngine.shared.play(.selection)
        Task { await pushModel.patch(body, apply: apply, client: app.client) }
    }

    private func savePushQuiet(_ prefs: PushPreferences, _ change: @escaping (inout PushPreferences.QuietHours) -> Void) {
        var quiet = prefs.quietHours
        change(&quiet)
        quiet.timezone = TimeZone.current.identifier
        let body: [String: JSONValue] = ["quietHours": .object([
            "enabled": .bool(quiet.enabled),
            "start": .string(quiet.start),
            "end": .string(quiet.end),
            "timezone": .string(quiet.timezone),
        ])]
        savePush(body) { $0.quietHours = quiet }
    }

    private func pushTimeBinding(_ clock: String, set: @escaping (String) -> Void) -> Binding<Date> {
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

struct PushAuthorizationView: View {
    @State private var status: UNAuthorizationStatus = .notDetermined
    @State private var requesting = false

    var body: some View {
        Form {
            LabeledContent("Status", value: label)
                .accessibilityIdentifier("settings.push.status")
            if status == .denied {
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } else if status == .notDetermined {
                Text("Notifications haven’t been requested yet. iOS asks once; you can change it later in iOS Settings.")
                    .foregroundStyle(.secondary)
                Button {
                    Task {
                        requesting = true
                        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
                        requesting = false
                        await refresh()
                        AccessibilityNotification.Announcement("Notifications \(label.lowercased())").post()
                    }
                } label: {
                    if requesting { ProgressView() } else { Label("Allow Notifications", systemImage: "bell.badge") }
                }
                .disabled(requesting)
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Push")
        .task { await refresh() }
        .accessibilityIdentifier("settings.notifications.push")
    }

    private var label: String {
        switch status {
        case .authorized: "Allowed"
        case .denied: "Denied"
        case .provisional: "Provisional"
        case .ephemeral: "Ephemeral"
        case .notDetermined: "Not requested"
        @unknown default: "Unknown"
        }
    }

    private func refresh() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        status = settings.authorizationStatus
    }
}

// MARK: - Privacy & Security

struct PrivacySecurityHost: View {
    let route: PrivacySettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .securityDetail:
            // Detail screen for the sign-in security flows (passkeys, recovery
            // codes, two-factor, Sign in with Apple). Reached from the merged
            // Privacy & Security screen's "Sign-in & security" section.
            SettingsSecurityCenter()
        case .security:
            // M1 alias: Security Center is no longer a separate home
            // destination — it lands on the merged Privacy & Security screen.
            PrivacySafetySettingsPage()
        case .root, .privacy, .appLock, .biometrics:
            // One page: Privacy + App Lock + Face ID (old sub-routes land here).
            PrivacySafetySettingsPage()
        case .glassPrivacy:
            SettingsDesignedUnavailableCanvas(
                title: "Glass Privacy",
                subtitle: "Conversation privacy levels.",
                symbol: "bubble.left.and.bubble.right",
                tiles: [
                    ("Standard", "Normal chats", "bubble.left"),
                    ("Protected", "Extra barriers", "lock.shield"),
                    ("Vault", "Highest local protection", "lock.rectangle.stack"),
                    ("Forwarding", "Control resharing", "arrowshape.turn.up.right")
                ],
                previewRows: [
                    ("Default for new chats", "Choose a level", "slider.horizontal.3"),
                    ("Screen security", "App Switcher blur", "eye.slash")
                ],
                apiNote: SettingsRegistry.destination(for: .privacy(.glassPrivacy))?.unavailableReason
                    ?? "Protected Chat / Vault Chat are not cryptographically complete.",
                alternatives: [
                    ("App Lock", "Hide Modula behind Face ID or a passcode", "lock.fill", .privacy(.appLock))
                ]
            )
        case .blocked:
            RelationshipListView(kind: .blocked)
        }
    }
}

struct AppLockSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showsSetup = false
    @State private var showsChange = false
    @State private var confirmSignOutReset = false

    var body: some View {
        let lock = app.appLock
        Form {
            Section {
                Toggle("Enable App Lock", isOn: Binding(
                    get: { lock.enabled },
                    set: { value in
                        if value, (try? lock.setEnabled(true)) == nil {
                            showsSetup = true
                        } else if !value {
                            try? lock.setEnabled(false)
                            app.refreshLaunchState()
                        }
                    }
                ))
                .accessibilityIdentifier("settings.applock.enable")
            } footer: {
                Text("App Lock protects the already signed-in Modula app on this device. It does not replace account login.")
            }
            Section("Require Lock") {
                ForEach(AppLockInterval.allCases, id: \.self) { interval in
                    Button {
                        lock.setInterval(interval)
                    } label: {
                        HStack {
                            Text(interval.title)
                            Spacer()
                            if lock.settings.interval == interval {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                    .accessibilityAddTraits(lock.settings.interval == interval ? .isSelected : [])
                }
            }
            Section {
                Button("Change Passcode") { showsChange = true }
                Toggle("Use \(lock.biometricAvailability.kind.title)", isOn: Binding(
                    get: { lock.settings.biometricsEnabled },
                    set: { lock.setBiometricsEnabled($0) }
                ))
                .disabled(!lock.biometricAvailability.isUsable)
                Toggle("Privacy screen in App Switcher", isOn: Binding(
                    get: { lock.settings.hideInAppSwitcher },
                    set: { lock.setHideInAppSwitcher($0) }
                ))
            }
            Section {
                Button("Forgot Passcode? Sign Out and Reset App Lock", role: .destructive) {
                    confirmSignOutReset = true
                }
                .foregroundStyle(Color(uiColor: .systemRed))
            } footer: {
                Text("Forgot your passcode? Sign out to remove App Lock from this device, then sign back in. Drafts on this device are kept unless you discard them.")
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("App Lock")
        .sheet(isPresented: $showsSetup) {
            Group {
                NavigationStack {
                    PasscodeSetupView(title: "App Lock") { passcode in
                        try app.appLock.setPasscode(passcode)
                        try app.appLock.setEnabled(true)
                        app.refreshLaunchState()
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsChange) {
            Group {
                NavigationStack {
                    PasscodeSetupView(title: "Change Passcode") { passcode in
                        try app.appLock.setPasscode(passcode)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog("Sign out and reset App Lock?", isPresented: $confirmSignOutReset, titleVisibility: .visible) {
            Button("Sign Out and Reset", role: .destructive) {
                Task { await app.performSignOut(resetAppLock: true) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .accessibilityIdentifier("settings.privacy-security.app-lock")
    }
}

struct BiometricsSettingsView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let availability = app.appLock.biometricAvailability
        Form {
            LabeledContent("Status", value: availability.explanation)
            Toggle("Unlock with \(availability.kind.title)", isOn: Binding(
                get: { app.appLock.settings.biometricsEnabled },
                set: { app.appLock.setBiometricsEnabled($0) }
            ))
            .disabled(!availability.isUsable)
            Text("Biometric unlock falls back to your Modula passcode. Failed biometric attempts never open Home.")
                .foregroundStyle(.secondary)
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Face ID & Biometrics")
        .accessibilityIdentifier("settings.privacy-security.biometrics")
    }
}

// MARK: - Modules

struct ModuleSettingsHost: View {
    let route: ModuleSettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Modules",
                    subtitle: "Installed modules, updates, and HostBridge permissions.",
                    symbol: "shippingbox"
                )
                ModuleOrbitGraphic(installedCount: app.catalogue.installedIDs.count)
                SettingsGroup(title: "Manage") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Installed", subtitle: "On this account", symbol: "arrow.down.circle") {
                            app.navigation.open(.settings(.modules(.installed)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Updates", subtitle: "Catalogue versions", symbol: "arrow.triangle.2.circlepath") {
                            app.navigation.open(.settings(.modules(.updates)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Auto Updates", subtitle: "Update policy", symbol: "arrow.clockwise") {
                            app.navigation.open(.settings(.modules(.autoUpdates)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Permissions", subtitle: "HostBridge grants", symbol: "switch.2") {
                            app.navigation.open(.settings(.modules(.permissions)))
                        }
                    }
                }
                // Step I (§11.1/§11.2): Extensions live here, separate from the
                // per-module Settings pages (Step M). Do not merge the two.
                ModuleExtensionsSection()
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Modules")
            .navigationBarTitleDisplayMode(.inline)
        case .installed:
            ModuleInstalledList()
        case .updates:
            Form {
                ForEach(app.catalogue.products.filter { app.catalogue.installedIDs.contains($0.id) }) { product in
                    LabeledContent(product.name, value: product.latestVersion ?? "Unknown version")
                }
                if app.catalogue.installedIDs.isEmpty {
                    Text("No installed modules to update.")
                        .foregroundStyle(.secondary)
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Module Updates")
        case .autoUpdates:
            let dest = SettingsRegistry.destination(for: .modules(.autoUpdates))
            SettingsCapabilityUnavailableView(title: dest?.title ?? "Auto Updates", reason: dest?.unavailableReason ?? "", symbol: "arrow.clockwise")
        case .permissions:
            ModulePermissionsOverview()
        case .extensions:
            ModuleExtensionsView()
        case .module(let id, let section):
            InstalledModuleSettings(moduleID: id, section: section)
        }
    }
}

// MARK: - Extensions (Step I, §11.1/§11.2)
//
// One home for extension management: composer panel extensions (tabs modules
// add to the composer media panel) and browser extensions (per-site decisions).
// Until a module registers one, the section shows the honest empty state —
// no fake entries. This is NOT the per-module Settings section (Step M):
// Extensions = module-provided entries managed in one place; per-module
// Settings = each installed module's own page.

struct ModuleExtensionsSection: View {
    @Environment(AppEnvironment.self) private var app
    @State private var browserExtensions = ModulaBrowserExtensions.shared
    @State private var showsBrowserExtensions = false

    var body: some View {
        SettingsGroup(title: "Extensions", subtitle: "Tabs modules add to the composer panel, and browser extensions, in one place.") {
            VStack(spacing: 0) {
                let extensions = ModulaMediaPanelExtensionRegistry.extensions
                if extensions.isEmpty {
                    Text("No extensions yet — modules can add tabs to this panel.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                } else {
                    ForEach(Array(extensions.enumerated()), id: \.element.id) { index, ext in
                        if index > 0 { SettingsDivider() }
                        HStack(spacing: 12) {
                            SettingsIconTile(symbol: ext.systemImage)
                            Text(ext.title)
                            Spacer(minLength: 8)
                            Text("Composer panel").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 52)
                        .accessibilityElement(children: .combine)
                    }
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Browser extensions", subtitle: browserExtensions.enabled ? "Manage per-site decisions" : "Not available yet", symbol: "puzzlepiece.extension") {
                    showsBrowserExtensions = true
                }
                .accessibilityIdentifier("settings.modules.browserExtensions")
            }
        }
        .sheet(isPresented: $showsBrowserExtensions) {
            ModulaBrowserExtensionsView()
                .presentationDetents([.medium, .large])
                .modulaSheetStyle()
        }
        .task { await ModulaBrowserExtensions.shared.probeIfNeeded(client: app.client) }
    }
}

private struct ModuleInstalledList: View {
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        List {
            ForEach(visibleProducts) { product in
                Button {
                    app.navigation.open(.settings(.modules(.module(product.id, .general))))
                } label: {
                    HStack(spacing: 12) {
                        ModuleArtImage(source: product.presentation?.icon?.source.map(ModuleArtSource.remote)) {
                            Image(systemName: "shippingbox")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(product.name)
                            Text(versionLine(for: product))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("settings.modules.installed.\(product.id)")
            }
            if app.catalogue.installedIDs.isEmpty && app.runtime.manifests.isEmpty {
                Text("No modules are installed on this account.")
                    .foregroundStyle(.secondary)
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Installed")
    }

    /// Installed or bundled modules, alphabetical by name — the iOS
    /// pattern: real icon + name + installed version.
    private var visibleProducts: [CatalogueProduct] {
        app.catalogue.products
            .filter { app.catalogue.installedIDs.contains($0.id) || bundled($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func bundled(_ id: String) -> Bool {
        app.runtime.manifests.contains { $0.id == id }
    }

    private func versionLine(for product: CatalogueProduct) -> String {
        let manifest = app.runtime.manifests.first { $0.id == product.id }
        let accountID = app.runtime.accountID ?? app.catalogue.accountID
        let active = accountID.flatMap {
            ModuleArtifactStore().release(in: .active, accountID: $0, moduleId: product.id)?.version
        }
        let version = ModuleInstalledVersion.installed(activeReleaseVersion: active, manifestVersion: manifest?.version)
        var line = version ?? "Version unknown"
        if !app.catalogue.installedIDs.contains(product.id) {
            line += " · Bundled only"
        }
        return line
    }
}

private struct ModulePermissionsOverview: View {
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        List {
            ForEach(app.runtime.manifests, id: \.id) { manifest in
                Section(manifest.name) {
                    if manifest.permissions.isEmpty {
                        Text("This module declares no HostBridge permissions.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(manifest.permissions, id: \.self) { permission in
                            LabeledContent(permission, value: "Granted by manifest")
                        }
                    }
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Permissions")
    }
}

private struct InstalledModuleSettings: View {
    let moduleID: String
    let section: ModuleSettingsSection
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let product = app.catalogue.product(moduleID)
        let manifest = app.runtime.manifests.first { $0.id == moduleID }
        let accountID = app.runtime.accountID ?? app.catalogue.accountID
        // Installed version: the active cached release, falling back to the
        // bundled manifest. Never the catalogue's latest version — that
        // belongs on the Updates section only (Step M correctness fix: the
        // general section used to show `product.latestVersion` as "Version").
        let installedVersion: String? = {
            if let accountID,
               let release = ModuleArtifactStore().release(in: .active, accountID: accountID, moduleId: moduleID) {
                return release.version
            }
            return manifest?.version
        }()
        Form {
            switch section {
            case .general:
                LabeledContent("Name", value: product?.name ?? manifest?.name ?? moduleID)
                LabeledContent("Version", value: installedVersion ?? "—")
                LabeledContent("Installed", value: app.catalogue.installedIDs.contains(moduleID) ? "Yes" : "Bundled only")
                if manifest?.declaresSettings == true {
                    Button {
                        app.navigation.open(.settings(.modules(.module(moduleID, .settings))))
                    } label: {
                        HStack {
                            Text("Settings")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings.modules.settings-row")
                }
            case .permissions:
                if let manifest, !manifest.permissions.isEmpty {
                    ForEach(manifest.permissions, id: \.self) { permission in
                        VStack(alignment: .leading) {
                            Text(permission).font(.headline)
                            Text("This module asked for this access. Modula only allows what’s listed here.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("This module doesn’t ask for any special access.")
                        .foregroundStyle(.secondary)
                }
            case .data:
                Text("Data saved by this module isn’t removed when you clear the cache.")
                    .foregroundStyle(.secondary)
            case .updates:
                LabeledContent("Installed version", value: installedVersion ?? "Not installed")
                LabeledContent("Latest version", value: product?.latestVersion ?? "Not published")
            case .diagnostics:
                LabeledContent("Runtime", value: manifest?.runtime ?? "—")
                LabeledContent("Bridge", value: ModuleRuntimeController.bridgeVersion)
            case .about:
                Text(product?.description ?? "No description yet.")
            case .settings:
                if let manifest {
                    ModuleSettingsForm(
                        moduleID: moduleID,
                        manifest: manifest,
                        accountID: accountID
                    )
                } else {
                    Text("This module doesn't declare any settings.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .modulaSoftScrollEdge()
        .modulaCanvas()
        .navigationTitle(settingsDisplayTitle(section.rawValue))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Open") { app.navigation.open(.module(moduleID, localPath: nil)) }
                    Button("Product page") { app.navigation.open(.productHub(.module(moduleID, .overview))) }
                    if manifest?.declaresSettings == true {
                        Button("Settings") { app.navigation.open(.settings(.modules(.module(moduleID, .settings)))) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
        }
    }
}

// MARK: - Data & Storage

// MARK: - Data & Storage (Step A: one merged screen)
//
// The four-way split is gone: the merged screen holds the storage breakdown,
// packages & runtimes, cache clearing, downloads, backup and export.
// Sub-routes .storage / .packages / .cache are aliases that land on their
// section of this screen (via the search anchor mechanism); .downloads keeps
// the downloaded-files list as its detail, and .backup / .export stay detail
// destinations (honest unavailable canvas / export flow).
//
// Measurement reconcile (§8): the two snapshots measure DIFFERENT scopes and
// are shown labelled as such instead of forced into one number —
// StorageUsageSnapshot = Modula's own on-device footprint (caches, temporary
// files, app data, draft media, plus device free space); PackageStorageSnapshot
// = downloaded content (Modula Core, which is NOT optional, plus optional
// modules/games/runtimes/models/assets and temporary cache). "Temporary files"
// (tmp folder) and "Temporary cache" (URL + image disk cache) are different
// things and are labelled differently. Core vs optional stays visible.

struct DataStorageHost: View {
    let route: DataSettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .root:
            MergedDataStoragePage(focusAnchor: nil)
        case .storage:
            MergedDataStoragePage(focusAnchor: "dataStorage.storage")
        case .packages:
            MergedDataStoragePage(focusAnchor: "dataStorage.packages")
        case .cache:
            MergedDataStoragePage(focusAnchor: "dataStorage.cache")
        case .downloads:
            MediaDownloadsView()
        case .export:
            AccountDataExportView()
        case .backup:
            let dest = SettingsRegistry.destination(for: .dataStorage(route))
            SettingsCapabilityUnavailableView(title: dest?.title ?? "Unavailable", reason: dest?.unavailableReason ?? "", symbol: dest?.symbol ?? "slash.circle")
        }
    }
}

struct MergedDataStoragePage: View {
    let focusAnchor: String?
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var usage: StorageUsageSnapshot?
    @State private var cleared = false
    @State private var confirmingClearCache = false
    @State private var clearingCache = false

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Data & Storage",
                subtitle: "Measured usage, cache, downloads, and your data export.",
                symbol: "internaldrive"
            )
            if let usage {
                StorageRingCard(usage: usage)
                    .settingsAnchor("dataStorage.storage")
            } else {
                ProgressView("Measuring storage…")
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: false)
            }
            PackageStorageSections(accountID: app.catalogue.accountID)
                .settingsAnchor("dataStorage.packages")
            SettingsGroup(title: "Cache", subtitle: "Free up space by clearing rebuildable cache. Account sessions, drafts and offline module data are kept.") {
                VStack(spacing: 0) {
                    Button("Clear Cache", role: .destructive) {
                        confirmingClearCache = true
                        HapticEngine.shared.play(.warning)
                    }
                    .disabled(clearingCache)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if cleared {
                        SettingsDivider()
                        Text("Cache cleared.")
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                }
            }
            .settingsAnchor("dataStorage.cache")
            SettingsGroup(title: "Downloads", subtitle: "Photos, videos, audio and files you open from posts and messages, kept for offline viewing.") {
                SettingsNavigationRow(title: "Downloaded files", subtitle: "Open, share or delete", symbol: "arrow.down.to.line") {
                    app.navigation.open(.settings(.dataStorage(.downloads)))
                }
            }
            .settingsAnchor("dataStorage.downloads")
            SettingsGroup(title: "Account data") {
                VStack(spacing: 0) {
                    SettingsNavigationRow(title: "Backup", subtitle: "Account or module backup", symbol: "arrow.clockwise.icloud") {
                        app.navigation.open(.settings(.dataStorage(.backup)))
                    }
                    SettingsDivider()
                    SettingsNavigationRow(title: "Export", subtitle: "Account data export", symbol: "square.and.arrow.up") {
                        app.navigation.open(.settings(.dataStorage(.export)))
                    }
                }
            }
            DeviceSettingsBackupGroup()
            SettingsAPIFootnote(text: "Storage is measured on this device. Clearing the cache only removes network responses and cached images — they download again when needed.")
        }
        .navigationTitle("Data & Storage")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.data-storage")
        .task { await refreshUsage() }
        .task(id: focusAnchor) {
            if let focusAnchor { app.navigation.settingsFocusAnchor = focusAnchor }
        }
        .confirmationDialog("Clear cache?", isPresented: $confirmingClearCache, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) {
                clearingCache = true
                Task {
                    // Clear only the known rebuildable response cache.
                    await Task.detached(priority: .userInitiated) { StorageUsageSnapshot.clearCache() }.value
                    clearingCache = false
                    cleared = true
                    HapticEngine.shared.play(.confirmation)
                    AccessibilityNotification.Announcement("Cache cleared").post()
                    await refreshUsage()
                }
            }
        } message: {
            Text("Images and temporary files will download again when needed.")
        }
    }

    private func refreshUsage() async {
        usage = await Task.detached(priority: .utility) { StorageUsageSnapshot.measure() }.value
    }
}

struct StorageUsageSnapshot: Sendable {
    var caches: String
    var temporary: String
    var applicationSupport: String
    var draftMedia: String
    var cachesBytes: Int64 = 0
    var temporaryBytes: Int64 = 0
    var applicationSupportBytes: Int64 = 0
    var draftMediaBytes: Int64 = 0
    var deviceTotalBytes: Int64? = nil
    var deviceAvailableBytes: Int64? = nil
    var totalBytes: Int64 { cachesBytes + temporaryBytes + applicationSupportBytes + draftMediaBytes }

    static func measure() -> StorageUsageSnapshot {
        let fm = FileManager.default
        func bytes(of directory: FileManager.SearchPathDirectory) -> Int64 {
            guard let url = fm.urls(for: directory, in: .userDomainMask).first else { return 0 }
            return folderSize(url)
        }
        let caches = bytes(of: .cachesDirectory)
        let temp = folderSize(URL(fileURLWithPath: NSTemporaryDirectory()))
        let support = bytes(of: .applicationSupportDirectory)
        let drafts = DraftMediaStore().byteCount()
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let volume = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        return StorageUsageSnapshot(
            caches: byteCount(caches),
            temporary: byteCount(temp),
            applicationSupport: byteCount(support),
            draftMedia: byteCount(drafts),
            cachesBytes: caches,
            temporaryBytes: temp,
            applicationSupportBytes: support,
            draftMediaBytes: drafts,
            deviceTotalBytes: volume?.volumeTotalCapacity.map(Int64.init),
            deviceAvailableBytes: volume?.volumeAvailableCapacityForImportantUsage
        )
    }

    static func clearCache() {
        // Other Caches and tmp children may belong to a draft, an in-flight
        // transfer, or another subsystem. Only the URL response cache is known
        // to be rebuildable here.
        URLCache.shared.removeAllCachedResponses()
        ModulaImageDiskCache.clear()
    }

    private static func folderSize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    private static func byteCount(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

struct DownloadedPackageRow: Identifiable, Sendable {
    let id: String
    let version: String
    let isGame: Bool
    let bytes: Int64
    let runtimeDigest: String?
}

struct PackageStorageSnapshot: Sendable {
    let coreBytes: Int64
    let moduleBytes: Int64
    let gameBytes: Int64
    let runtimeBytes: Int64
    let modelBytes: Int64
    let assetBytes: Int64
    let temporaryBytes: Int64
    let packages: [DownloadedPackageRow]
    let runtimeDigests: [String]

    var optionalBytes: Int64 { moduleBytes + gameBytes + runtimeBytes + modelBytes + assetBytes + temporaryBytes }

    static func measure(accountID: String?) -> Self {
        let manager = FileManager.default
        let cache = ModuleArtifactStore()
        var packages: [DownloadedPackageRow] = []
        var moduleBytes: Int64 = 0
        var gameBytes: Int64 = 0
        if let accountID {
            let accountRoot = cache.moduleRoot(accountID: accountID, moduleId: "_").deletingLastPathComponent()
            if let modules = try? manager.contentsOfDirectory(at: accountRoot, includingPropertiesForKeys: [.isDirectoryKey]) {
                for module in modules {
                    guard let release = cache.release(in: .active, accountID: accountID, moduleId: module.lastPathComponent) else { continue }
                    let bytes = size(module)
                    let isGame = release.hostManifest.runtime == "web-game"
                    packages.append(DownloadedPackageRow(id: module.lastPathComponent, version: release.version,
                                                         isGame: isGame, bytes: bytes, runtimeDigest: release.runtimeSha256))
                    if isGame { gameBytes += bytes } else { moduleBytes += bytes }
                }
            }
        }
        let runtimeRoot = cache.root.appendingPathComponent("SharedWebRuntimes", isDirectory: true)
        let runtimeDigests = SharedWebRuntimeStore(moduleCacheRoot: cache.root).installedDigests()
        let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return Self(coreBytes: size(Bundle.main.bundleURL), moduleBytes: moduleBytes, gameBytes: gameBytes,
                    runtimeBytes: size(runtimeRoot),
                    modelBytes: support.map { size($0.appendingPathComponent("Modula/Packages/ModelData")) } ?? 0,
                    assetBytes: support.map { size($0.appendingPathComponent("Modula/Packages/AssetPacks")) } ?? 0,
                    temporaryBytes: Int64(URLCache.shared.currentDiskUsage) + ModulaImageDiskCache.byteCount(),
                    packages: packages.sorted { $0.id < $1.id }, runtimeDigests: runtimeDigests)
    }

    private static func size(_ url: URL) -> Int64 {
        let manager = FileManager.default
        guard let iterator = manager.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in iterator {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }
}

// MARK: - Downloads & packages sections (shared by the merged Data & Storage
// screen and the old Storage & Downloads destination, now an alias of it).

struct PackageStorageSections: View {
    let accountID: String?
    @Environment(AppEnvironment.self) private var app
    @AppStorage("settings.downloads.allowCellular") private var allowCellular = false
    @State private var usage: PackageStorageSnapshot?
    @State private var packageToRemove: DownloadedPackageRow?
    @State private var confirmingCacheClear = false
    @State private var confirmingReclaim = false
    @State private var errorMessage: String?
    @State private var refreshGeneration = 0

    private func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }

    var body: some View {
        Group {
            if let usage {
                SettingsGroup(title: "Downloads & packages", subtitle: "Measured optional content on this device. Modula Core is part of the app itself — it isn’t optional, and it isn’t counted in the optional total.") {
                    VStack(spacing: 0) {
                        LabeledContent("Modula Core", value: bytes(usage.coreBytes))
                        SettingsDivider()
                        LabeledContent("Modules", value: bytes(usage.moduleBytes))
                        SettingsDivider()
                        LabeledContent("Games", value: bytes(usage.gameBytes))
                        SettingsDivider()
                        LabeledContent("Shared Runtimes", value: bytes(usage.runtimeBytes))
                            .accessibilityIdentifier("storage.sharedRuntimeBytes")
                            .accessibilityValue(bytes(usage.runtimeBytes))
                        SettingsDivider()
                        LabeledContent("AI Models", value: bytes(usage.modelBytes))
                        SettingsDivider()
                        LabeledContent("Media & Assets", value: bytes(usage.assetBytes))
                        SettingsDivider()
                        LabeledContent("Temporary Cache", value: bytes(usage.temporaryBytes))
                        SettingsDivider()
                        LabeledContent("Total Optional Storage", value: bytes(usage.optionalBytes)).fontWeight(.semibold)
                    }
                    .labeledContentStyle(StorageUsageRowStyle())
                    .padding(.horizontal, ModulaSpacing.md)
                    .padding(.vertical, ModulaSpacing.xxs)
                }
                SettingsGroup(title: "Downloaded packages") {
                    if usage.packages.isEmpty {
                        Text("No downloaded modules or games for this account.").foregroundStyle(.secondary).padding(16)
                    } else {
                        ForEach(usage.packages) { package in
                            SettingsTileRow(title: package.id, subtitle: "Version \(package.version) · \(bytes(package.bytes))",
                                            symbol: package.isGame ? "gamecontroller.fill" : "shippingbox.fill") {
                                packageToRemove = package
                            }
                            if package.id != usage.packages.last?.id { SettingsDivider() }
                        }
                    }
                }
                SettingsGroup(title: "Shared runtimes") {
                    if usage.runtimeDigests.isEmpty {
                        Text("No shared web runtimes are downloaded.").foregroundStyle(.secondary).padding(16)
                    } else {
                        ForEach(usage.runtimeDigests, id: \.self) { digest in
                            let owners = usage.packages.filter { $0.runtimeDigest == digest }.count
                            LabeledContent(String(digest.prefix(12)) + "…", value: "\(owners) game\(owners == 1 ? "" : "s")")
                                .padding(14)
                        }
                    }
                }
                SettingsGroup(title: "Manage downloads") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Find optional content", subtitle: "Open Product Hub", symbol: "square.grid.2x2") {
                            app.navigation.open(.productHub(.featured))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Refresh storage", subtitle: "Measure downloads on this device", symbol: "arrow.clockwise") {
                            Task { await refresh() }
                        }
                        SettingsDivider()
                        Button("Remove unused dependencies", role: .destructive) { confirmingReclaim = true }
                            .padding(16)
                        SettingsDivider()
                        Button("Clear eligible temporary cache", role: .destructive) { confirmingCacheClear = true }
                            .padding(16)
                        SettingsDivider()
                        Toggle("Allow downloads over cellular", isOn: $allowCellular).padding(16)
                    }
                }
                Text("Removing a download keeps account records, game progress, documents and permission grants. Delete user data is a separate account action.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 14)
            } else {
                ProgressView("Measuring storage…")
            }
            if let errorMessage { Text(errorMessage).foregroundStyle(.red).font(.footnote) }
        }
        .task { await refresh() }
        .confirmationDialog("Remove downloaded package?", isPresented: Binding(get: { packageToRemove != nil }, set: { if !$0 { packageToRemove = nil } }), titleVisibility: .visible) {
            if let packageToRemove {
                Button("Remove \(packageToRemove.id) download", role: .destructive) { remove(packageToRemove) }
            }
        } message: { Text("Account records, progress and grants are kept. The package can download again when you choose to open it.") }
        .confirmationDialog("Remove unused dependencies?", isPresented: $confirmingReclaim, titleVisibility: .visible) {
            Button("Remove unused dependencies", role: .destructive) { reclaim() }
        } message: { Text("Runtimes needed by active, staged or rollback packages stay on this device.") }
        .confirmationDialog("Clear temporary cache?", isPresented: $confirmingCacheClear, titleVisibility: .visible) {
            Button("Clear temporary cache", role: .destructive) { clearTemporaryCache() }
        } message: { Text("Only rebuildable cache is removed. Account records and downloads are kept.") }
    }

    private func refresh() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        let measured = await Task.detached(priority: .utility) { PackageStorageSnapshot.measure(accountID: accountID) }.value
        guard generation == refreshGeneration else { return }
        usage = measured
    }

    private func remove(_ package: DownloadedPackageRow) {
        guard let accountID else { return }
        do {
            try ModuleArtifactStore().removeModule(accountID: accountID, moduleId: package.id)
            Task { await refresh() }
        } catch { errorMessage = error.localizedDescription }
    }

    private func reclaim() {
        do {
            _ = try SharedWebRuntimeStore(moduleCacheRoot: ModuleArtifactStore().root).reclaimUnused()
            Task { await refresh() }
        } catch { errorMessage = error.localizedDescription }
    }

    private func clearTemporaryCache() {
        URLCache.shared.removeAllCachedResponses()
        ModulaImageDiskCache.clear()
        Task { await refresh() }
    }
}

// MARK: - Accessibility / Features / Updates / Developer / About

struct AccessibilitySettingsHost: View {
    let route: AccessibilitySettingsRoute
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.openURL) private var openURL

    // Psychology: "status, then explanation, then the one place to change it" lowers decision cost; every row
    // shows the live system value (visibility of system status) and nothing here overrides an iOS setting.
    var body: some View {
        Form {
            switch route {
            case .root, .text, .motion, .contrast:
                // M2: Motion and Contrast are sections of this screen, not
                // destinations — .motion / .contrast land here (aliases).
                Section {
                    AccessibilityPreviewGraphic(
                        sample: "Modula text follows the system size you choose.",
                        scale: dynamicTypeSize.isAccessibilitySize ? 1.35 : 1
                    )
                    LabeledContent("Dynamic Type", value: dynamicTypeSize.settingsLabel)
                    LabeledContent("Bold Text", value: legibilityWeight == .bold ? "On" : "Off")
                    if route == .root {
                        Button { app.navigation.open(.settings(.appearance(.textSize))) } label: {
                            Label("Modula Text Size", systemImage: "textformat.size")
                        }
                        .foregroundStyle(.primary)
                    }
                } header: { Text("Text") } footer: {
                    Text("Modula follows the text size and Bold Text you set in iOS. Modula Text Size adds a small extra scale on top and never overrides Dynamic Type.")
                }
                .settingsAnchor("accessibility.text")
                if route != .text {
                    Section {
                        LabeledContent { Text(reduceMotion ? "Reduced" : "Full") } label: { Label("Motion", systemImage: "figure.walk.motion") }
                            .settingsAnchor("accessibility.motion")
                        LabeledContent { Text(reduceTransparency ? "On" : "Off") } label: { Label("Reduce Transparency", systemImage: "square.on.square.intersection.dashed") }
                        LabeledContent { Text(contrast == .increased ? "Increased" : "Standard") } label: { Label("Contrast", systemImage: "circle.lefthalf.filled") }
                            .settingsAnchor("accessibility.contrast")
                    } header: { Text("Vision & motion") } footer: {
                        Text("With Reduce Motion on, Moliboos hold a still pose and screens fade instead of sliding. Modula never overrides Reduce Motion. With Reduce Transparency on, glass surfaces become solid so text stays readable. Increase Contrast in iOS Settings is respected; Appearance › Contrast & Transparency can raise contrast further without disabling system settings.")
                    }
                    .foregroundStyle(.primary)
                    Section {
                        LabeledContent { Text(voiceOver ? "Running" : "Off") } label: { Label("VoiceOver", systemImage: "speaker.wave.2") }
                    } header: { Text("Screen reader") } footer: {
                        Text("Buttons, Moliboos and list rows have spoken labels, and long-press actions are also offered in the VoiceOver rotor.")
                    }
                    Section {
                        Button("Open iOS Accessibility Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    } footer: {
                        Text("These are system settings, so changing them affects every app on your iPhone.")
                    }
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle(route == .text ? settingsDisplayTitle(route.rawValue) : "Accessibility")
        .accessibilityIdentifier("settings.accessibility")
    }
}

struct FeatureSettingsHost: View {
    let route: FeatureSettingsRoute

    var body: some View {
        let flags: [FeatureFlag] = {
            switch route {
            case .root, .enabled: FeatureFlagRegistry.productionVisible
            case .experimental: FeatureFlagRegistry.experimentalVisible
            }
        }()
        List(flags) { flag in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(flag.title).font(.headline)
                    Spacer()
                    Text(flag.enabled ? "On" : "Off").foregroundStyle(.secondary)
                }
                Text(flag.detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle(route == .experimental ? "Experimental" : "Features")
    }
}

struct UpdateSettingsHost: View {
    let route: UpdateSettingsRoute

    var body: some View {
        Form {
            switch route {
            case .root, .channel, .stable:
                LabeledContent("Distribution", value: channelTitle)
                Text("Production iOS builds follow the App Store release channel. This client cannot switch or downgrade the installed binary.")
                    .foregroundStyle(.secondary)
            case .unstable:
                Text("Unstable channels are meaningful for internal and TestFlight builds only.")
                    .foregroundStyle(.secondary)
            case .versionLock:
                Text("Version Lock applies to modules, not to the Modula app itself. App updates are managed by the App Store.")
                    .foregroundStyle(.secondary)
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle(title)
    }

    private var title: String {
        switch route {
        case .root: "Updates"
        case .channel, .stable: "Update Channel"
        case .unstable: "Unstable Channel"
        case .versionLock: "Version Lock"
        }
    }

    private var channelTitle: String {
        #if DEBUG
        "Internal Debug"
        #else
        "App Store"
        #endif
    }
}

struct DeveloperSettingsHost: View {
    let route: DeveloperSettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        #if DEBUG
        switch route {
        case .root:
            Form {
                CommunityDeveloperEntry()
                CollectionDraftSyncDeveloperEntry()
                Button("Module Studio") { app.navigation.open(.developer(.studio)) }
                    .accessibilityIdentifier("developer.settings.studio")
                Button("Call Screens") { app.navigation.open(.developer(.callScreens)) }
                    .accessibilityIdentifier("developer.settings.callScreens")
                Button("Board") { app.navigation.open(.board) }
                Button("Runtime") { app.navigation.open(.settings(.developer(.runtime))) }
                Button("Modules") { app.navigation.open(.settings(.developer(.modules))) }
                Button("Network") { app.navigation.open(.settings(.developer(.network))) }
                Button("Feature Flags") { app.navigation.open(.settings(.developer(.featureFlags))) }
                Button("Environment") { app.navigation.open(.settings(.developer(.environment))) }
                Button("Components") { app.navigation.open(.settings(.developer(.components))) }
                Button("Diagnostics") { app.navigation.open(.settings(.developer(.diagnostics))) }
                Button("Local Intelligence") { app.navigation.open(.settings(.developer(.intelligence))) }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Developer")
        case .runtime, .diagnostics:
            RuntimeDiagnosticsView()
        case .intelligence:
            IntelligenceDiagnosticsView()
        case .nodus:
            NodusWorkspaceView()
        case .nodusChat:
            NodusChatView()
        case .nodusKnowledge:
            NodusKnowledgeView()
        case .nodusMemory:
            NodusMemoryView()
        case .nodusLearning:
            NodusLearningView()
        case .nodusModel:
            NodusModelDiagnosticsView()
        case .nodusSearch:
            NodusSearchSettingsView()
        case .modules:
            List(app.runtime.manifests, id: \.id) { manifest in
                LabeledContent(manifest.name, value: manifest.version)
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Developer Modules")
        case .network:
            Form {
                LabeledContent("API host", value: apiHost)
                Text("Tokens are never shown here.")
                    .foregroundStyle(.secondary)
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Network")
        case .featureFlags:
            FeatureSettingsHost(route: .root)
        case .environment:
            Form {
                LabeledContent("Bundle", value: Bundle.main.bundleIdentifier ?? "—")
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Environment")
        case .components:
            ComponentCatalogView()
        }
        #else
        SettingsCapabilityUnavailableView(
            title: "Developer",
            reason: "Developer settings are only available in internal builds.",
            symbol: "hammer"
        )
        #endif
    }

    private var apiHost: String {
        (Bundle.main.object(forInfoDictionaryKey: "ModulaAPIURL") as? String)
            .flatMap { URL(string: $0) }?
            .host ?? "unconfigured"
    }
}

struct AboutSettingsHost: View {
    let route: AboutSettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .privacy:
            // Native in-app document (owner decision: legal pages live in the app, not on the web).
            LegalDocumentView(document: .document(.privacy))
        case .terms:
            LegalDocumentView(document: .document(.terms))
        case .performance:
            PerformanceSettingsPage()
        case .root, .version, .licenses:
            aboutForm
        }
    }

    private var aboutForm: some View {
        Form {
            switch route {
            case .root, .version:
                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
                    LabeledContent("Name", value: "Modula")
                } header: { Text("This app") } footer: {
                    Text("Include the version and build when you contact support so we can find the right fix faster.")
                }
                if route == .root {
                    Section {
                        Button { app.navigation.open(.settings(.about(.privacy))) } label: { Label("Privacy Policy", systemImage: "hand.raised") }
                        Button { app.navigation.open(.settings(.about(.terms))) } label: { Label("Terms of Service", systemImage: "doc.text") }
                        Button { app.navigation.open(.settings(.about(.licenses))) } label: { Label("Open-source licenses", systemImage: "doc.plaintext") }
                    } header: { Text("Legal") } footer: {
                        Text("The Privacy Policy explains what Modula stores and why; the Terms explain the rules for using it. Both open inside the app.")
                    }
                    .foregroundStyle(.primary)
                    Section {
                        Button { app.navigation.open(.settings(.help(.status))) } label: { Label("Service Status", systemImage: "waveform.path.ecg") }
                        Button { app.navigation.open(.settings(.whatsNew(.root))) } label: { Label("What’s New", systemImage: "sparkles") }
                        Button { app.navigation.open(.settings(.help(.root))) } label: { Label("Help & Support", systemImage: "questionmark.circle") }
                    } header: { Text("Service") } footer: {
                        Text("Status shows live health from Modula’s servers, so you can tell whether a problem is on our side.")
                    }
                    .foregroundStyle(.primary)
                }
            case .licenses:
                Text("React Native, Hermes and CocoaPods components ship under their upstream licenses in the iOS workspace. Application source is Modula.")
            case .privacy, .terms, .performance:
                EmptyView() // Rendered by LegalDocumentView / PerformanceSettingsPage above.
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle(route == .root ? "About" : settingsDisplayTitle(route.rawValue))
        .accessibilityIdentifier("settings.about")
    }
}


/// Storage usage rows: full-contrast label, readable secondary value, 44pt rows (was low-contrast grey caption text).
private struct StorageUsageRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            configuration.label
                .font(.body)
                .foregroundStyle(.primary)
            Spacer(minLength: ModulaSpacing.xs)
            configuration.content
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: ModulaLayout.minimumTouch)
        .accessibilityElement(children: .combine)
    }
}


// MARK: - Storage overview (reference: ring chart, breakdown, quick actions, premium card)
//
// Every figure is measured on this device. There is no account cloud-storage endpoint, so the
// ring shows how Modula's own on-device footprint splits up, plus real device free space.
// MARK: - Storage overview (reference: ring chart, breakdown, quick actions, premium card)
//
// Every figure is measured on this device. There is no account cloud-storage endpoint, so the
// ring shows how Modula's own on-device footprint splits up, plus real device free space.
// Extracted from the old standalone Storage screen so the merged Data & Storage screen
// and any detail can share the same ring (same 0.9 s ease-out, same reduce-motion path).

struct StorageRingCard: View {
    let usage: StorageUsageSnapshot
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private struct Slice: Identifiable { let id: String; let title: String; let symbol: String; let color: Color; let bytes: Int64 }

    private func slices(_ u: StorageUsageSnapshot) -> [Slice] {
        [
            Slice(id: "support", title: "Modules & app data", symbol: "shippingbox.fill", color: app.appearance.liveAccent, bytes: u.applicationSupportBytes),
            Slice(id: "caches", title: "Cached media", symbol: "photo.fill", color: .blue, bytes: u.cachesBytes),
            Slice(id: "drafts", title: "Draft media", symbol: "doc.richtext.fill", color: .pink, bytes: u.draftMediaBytes),
            Slice(id: "temp", title: "Temporary", symbol: "clock.fill", color: .orange, bytes: u.temporaryBytes)
        ]
    }

    private func fmt(_ v: Int64) -> String { ByteCountFormatter.string(fromByteCount: v, countStyle: .file) }

    var body: some View {
        let parts = slices(usage)
        let total = max(usage.totalBytes, 1)
        var start = 0.0
        let arcs: [(Slice, Double, Double)] = parts.map { slice in
            let len = Double(slice.bytes) / Double(total)
            defer { start += len }
            return (slice, start, start + len)
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 16)
                    ForEach(arcs, id: \.0.id) { arc in
                        Circle()
                            .trim(from: arc.1, to: appeared || reduceMotion ? max(arc.1, arc.2 - 0.004) : arc.1)
                            .stroke(arc.0.color.gradient, style: StrokeStyle(lineWidth: 16, lineCap: .butt))
                            .rotationEffect(.degrees(-90))
                    }
                    VStack(spacing: 2) {
                        Text(fmt(usage.totalBytes)).font(.title3.bold().monospacedDigit()).minimumScaleFactor(0.6).lineLimit(1)
                        Text("used by Modula").font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(18)
                }
                .frame(width: 140, height: 140)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.9), value: appeared)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Modula uses \(fmt(usage.totalBytes)) on this device")
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(parts) { slice in
                        HStack(spacing: 8) {
                            Image(systemName: slice.symbol)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(slice.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            Text(slice.title).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 4)
                            Text(fmt(slice.bytes)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if let totalDevice = usage.deviceTotalBytes, let free = usage.deviceAvailableBytes {
                Divider()
                Label("\(fmt(free)) free of \(fmt(totalDevice)) on this iPhone", systemImage: "iphone")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: false, specular: true)
        .onAppear { appeared = true }
    }
}

/// Last-launch timings recorded on this device by `ModulaPerf` (never uploaded).
// MARK: - Performance (Step C: its own screen, moved out of About)
//
// Same keys and same behaviour as the old About section — Lighter effects,
// Auto-open reply threads, Glass message bubbles, Clear image cache — plus the
// last-launch timings. Timings count in on appear (staggered, static under
// Reduce Motion via the shared appear helper); toggles as before.

struct PerformanceSettingsPage: View {
    private let d = UserDefaults.standard
    /// Same keys as Settings → Battery / Feed, surfaced here as speed switches.
    @AppStorage("settings.battery.reduceMotionExtra") private var reduceEffects = false
    @AppStorage("settings.feed.showReplies") private var expandThreads = true
    @State private var imageCacheBytes: Int64?
    @AppStorage(ModulaGlassSettings.glassBubblesKey) private var glassBubbles = false

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Performance",
                subtitle: "How fast Modula feels on this iPhone — measured here, never uploaded.",
                symbol: "hare"
            )
            SettingsGroup(title: "Last launch") {
                VStack(spacing: 0) {
                    #if DEBUG
                    LabeledContent("Build type", value: "Debug (slower)")
                    #else
                    LabeledContent("Build type", value: "Release (optimised)")
                    #endif
                    timingRow("First frame", key: "modula.perf.firstFrame", delay: 0.05)
                    timingRow("Ready", key: "modula.perf.gateReady", delay: 0.10)
                    timingRow("Home feed", key: "modula.perf.firstFeedRow", delay: 0.15)
                    if d.object(forKey: "modula.perf.launchFrames") != nil {
                        let frames = d.integer(forKey: "modula.perf.launchFrames")
                        let hitches = d.integer(forKey: "modula.perf.launchHitches")
                        LabeledContent("Dropped frames (first 12 s)", value: "\(hitches) of \(frames)")
                            .modulaAppear(delay: 0.20)
                    }
                }
                .labeledContentStyle(StorageUsageRowStyle())
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.vertical, ModulaSpacing.xxs)
            }
            SettingsGroup(title: "Speed switches") {
                SettingsToggleCard {
                    Toggle(isOn: $reduceEffects) {
                        Label("Lighter effects", systemImage: "hare")
                    }
                    .accessibilityHint("Turns off scroll reveal and decorative motion for a faster feel")
                    Toggle(isOn: $expandThreads) {
                        Label("Auto-open reply threads", systemImage: "text.bubble")
                    }
                    .accessibilityHint("Off makes the comments sheet open with fewer requests")
                    Toggle(isOn: $glassBubbles) {
                        Label("Glass message bubbles", systemImage: "bubble.left")
                    }
                    .accessibilityHint("Off draws received messages with a flat fill, which scrolls faster")
                }
            }
            SettingsGroup(title: "Tools") {
                VStack(spacing: 0) {
                    Button {
                        let info = Bundle.main.infoDictionary
                        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
                        let build = info?["CFBundleVersion"] as? String ?? "?"
                        let device = UIDevice.current
                        UIPasteboard.general.string = "Modula \(version) (\(build)) · \(device.systemName) \(device.systemVersion)"
                        HapticEngine.shared.play(.confirmation)
                    } label: {
                        Label("Copy version info", systemImage: "doc.on.doc")
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    SettingsDivider()
                    Button {
                        ModulaImageDiskCache.clear()
                        imageCacheBytes = 0
                        HapticEngine.shared.play(.selection)
                    } label: {
                        LabeledContent {
                            Text(imageCacheBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                        } label: {
                            Label("Clear image cache", systemImage: "photo.stack")
                        }
                    }
                    .disabled(imageCacheBytes == 0)
                    .padding(16)
                }
            }
            SettingsAPIFootnote(text: "Timings are measured on this device on the last launch, from process start, and stay on your phone.")
        }
        .navigationTitle("Performance")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.performance")
        .task {
            imageCacheBytes = await Task.detached(priority: .utility) { ModulaImageDiskCache.byteCount() }.value
        }
    }

    @ViewBuilder
    private func timingRow(_ title: String, key: String, delay: Double) -> some View {
        if d.object(forKey: key) != nil {
            LabeledContent(title, value: "\(d.integer(forKey: key)) ms")
                .modulaAppear(delay: delay)
        }
    }
}



/// The last few settings pages opened, shown at the top of Settings. Local only.
enum SettingsRecents {
    static let key = "settings.recentRoutes"

    static func record(_ route: SettingsRoute) {
        guard route != .root, SettingsRegistry.destination(for: route) != nil else { return }
        let path = RouteSerializer.serialize(.settings(route))
        var list = UserDefaults.standard.stringArray(forKey: key) ?? []
        list.removeAll { $0 == path }
        list.insert(path, at: 0)
        UserDefaults.standard.set(Array(list.prefix(3)), forKey: key)
        var times = UserDefaults.standard.dictionary(forKey: key + ".times") as? [String: Double] ?? [:]
        times[path] = Date().timeIntervalSince1970
        times = times.filter { list.prefix(3).contains($0.key) }
        UserDefaults.standard.set(times, forKey: key + ".times")
    }

    static func openedLabel(_ route: SettingsRoute) -> String? {
        let path = RouteSerializer.serialize(.settings(route))
        guard let times = UserDefaults.standard.dictionary(forKey: key + ".times") as? [String: Double],
              let t = times[path] else { return nil }
        let date = Date(timeIntervalSince1970: t)
        if Date().timeIntervalSince(date) < 60 { return "Just now" }
        return date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
    }

    static func load() -> [SettingsDestination] {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap { path in
            guard case .settings(let route)? = RouteRegistry.parse(path) else { return nil }
            return SettingsRegistry.destination(for: route)
        }
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: key + ".times")
    }
}

struct SettingsRecentsCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app
    @State private var recents: [SettingsDestination] = []

    var body: some View {
        Group {
            if !recents.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Recently opened")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear") {
                            SettingsRecents.clear()
                            withAnimation(reduceMotion ? nil : .snappy) { recents = [] }
                        }
                        .font(.footnote.weight(.semibold))
                        .accessibilityIdentifier("settings.recents.clear")
                    }
                    .padding(.horizontal, 4)
                    TelegramSettingsCard {
                        ForEach(Array(recents.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { TelegramDivider() }
                            TelegramRow(title: item.title, symbol: item.symbol, tint: app.appearance.liveAccent, value: SettingsRecents.openedLabel(item.route)) {
                                app.navigation.open(.settings(item.route))
                            }
                        }
                    }
                }
                .accessibilityIdentifier("settings.recents")
            }
        }
        .onAppear { recents = SettingsRecents.load() }
    }
}


/// System switch plus a selection haptic when the value flips (Settings pages only).
struct SettingsHapticToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        SettingsAccentSwitch(configuration: configuration)
    }
}

/// App-wide switch: the app accent colour (the root `.tint(.primary)` made every switch black/white)
/// plus a selection tick on flip.
struct SettingsAccentSwitch: View {
    let configuration: ToggleStyleConfiguration
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    var body: some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(app?.appearance.liveAccent ?? .accentColor)
            .sensoryFeedback(.selection, trigger: configuration.isOn)
    }
}


// MARK: - Device settings backup (local only)

/// Exports this device's own preferences (Board layout, widgets, saved folders, Moliboo care, gestures, Calls and
/// browser choices…) as a .plist you can save to Files, and restores one. Allow-listed key prefixes only; anything
/// that looks like a credential is never included. Nothing is uploaded.
enum DeviceSettingsBackup {
    static let prefixes = ["board.", "saved.", "moliboo.", "calls.", "chat.", "display.", "community.", "messages.",
                           "browser.", "home.", "search.", "settings.", "reels.", "activity.", "composer."]
    private static let forbidden = ["token", "secret", "password", "auth", "session", "credential", "cookie", "passcode", "pin.code"]

    static func isAllowed(_ key: String) -> Bool {
        let k = key.lowercased()
        return prefixes.contains { k.hasPrefix($0) } && !forbidden.contains { k.contains($0) }
    }

    static func snapshot(_ defaults: UserDefaults = .standard) -> [String: Any] {
        defaults.dictionaryRepresentation().filter { isAllowed($0.key) }
    }

    static func exportFile() throws -> (url: URL, count: Int) {
        let values = snapshot()
        let payload: [String: Any] = ["format": "modula.device-settings", "version": 1, "exportedAt": Date(), "values": values]
        let data = try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0)
        let day = Date().formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Modula Settings \(day).plist")
        try data.write(to: url, options: .atomic)
        return (url, values.count)
    }

    /// Restores allow-listed keys from a file made by `exportFile`. Returns how many values were applied.
    static func restore(from url: URL, into defaults: UserDefaults = .standard) throws -> Int {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              root["format"] as? String == "modula.device-settings",
              let values = root["values"] as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        var applied = 0
        for (key, value) in values where isAllowed(key) {
            defaults.set(value, forKey: key); applied += 1
        }
        return applied
    }
}

struct DeviceSettingsBackupGroup: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var importing = false
    @State private var pendingURL: URL?
    @State private var status: String?
    @State private var keyCount = DeviceSettingsBackup.snapshot().count

    var body: some View {
        SettingsGroup(title: "This device", subtitle: "Your Board, widgets, folders, Moliboo care and gesture choices. Stays on your phone unless you share the file.") {
            VStack(spacing: 0) {
                SettingsNavigationRow(title: "Export Device Settings", subtitle: "\(keyCount) preferences · .plist file", symbol: "square.and.arrow.up.on.square") {
                    do {
                        let file = try DeviceSettingsBackup.exportFile()
                        HapticEngine.shared.play(.success)
                        PostSharing.presentSystemSheet(items: [file.url])
                        withAnimation(reduceMotion ? nil : .snappy) { status = "Exported \(file.count) preferences." }
                    } catch {
                        HapticEngine.shared.play(.failure)
                        withAnimation(reduceMotion ? nil : .snappy) { status = "Couldn’t create the export." }
                    }
                }
                .accessibilityIdentifier("settings.deviceBackup.export")
                SettingsDivider()
                SettingsNavigationRow(title: "Restore Device Settings", subtitle: "From a Modula Settings file", symbol: "square.and.arrow.down.on.square") {
                    importing = true
                }
                .accessibilityIdentifier("settings.deviceBackup.restore")
                if let status {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .xml]) { result in
            if case .success(let url) = result { pendingURL = url }
        }
        .confirmationDialog("Restore device settings?", isPresented: Binding(get: { pendingURL != nil }, set: { if !$0 { pendingURL = nil } }),
                            titleVisibility: .visible) {
            Button("Restore") {
                guard let url = pendingURL else { return }
                do {
                    let n = try DeviceSettingsBackup.restore(from: url)
                    HapticEngine.shared.play(.success)
                    withAnimation(reduceMotion ? nil : .snappy) { status = "Restored \(n) preferences. Some changes show after reopening Modula." }
                    keyCount = DeviceSettingsBackup.snapshot().count
                } catch {
                    HapticEngine.shared.play(.failure)
                    withAnimation(reduceMotion ? nil : .snappy) { status = "That file isn’t a Modula Settings export." }
                }
                pendingURL = nil
            }
            Button("Cancel", role: .cancel) { pendingURL = nil }
        } message: {
            Text("Matching preferences on this phone are replaced. Your account, messages and posts aren’t affected.")
        }
    }
}



// MARK: - Module Extensions (panel tabs + browser extensions)

/// Extensions section on the Modules screen (settings audit §11.1, panel
/// survey §7.5): composer panel extensions from installed modules, and the
/// browser extensions home. Per-account state is the source of truth: the
/// panel rows come from `GET /v1/modules/contributions` via
/// `PanelExtensionFeedStore`, and the on/off switch is the module-level
/// enable/disable — there is no per-contribution toggle endpoint yet (see
/// NATIVE-PLAN.md §6), so a tab can only be turned off with its module.
struct ModuleExtensionsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var feed = PanelExtensionFeedStore.shared
    @State private var browserExtensions = ModulaBrowserExtensions.shared
    @State private var installations: [ModuleInstallation] = []
    @State private var mutatingIDs: Set<String> = []
    @State private var loadFailed = false
    @State private var showingBrowserExtensions = false

    var body: some View {
        List {
            Section("Panel extensions") {
                if feed.panelContributions.isEmpty {
                    Text("No extensions yet — modules can add tabs to this panel.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(feed.panelContributions, id: \.extensionID) { contribution in
                        panelRow(contribution)
                    }
                }
            }
            Section("Browser extensions") {
                if browserExtensions.enabled {
                    Button("Browser extensions") { showingBrowserExtensions = true }
                        .accessibilityIdentifier("settings.modules.extensions.browser")
                } else {
                    Text("Browser extensions aren’t available.")
                        .foregroundStyle(.secondary)
                }
            }
            if loadFailed, feed.panelContributions.isEmpty {
                Section {
                    Text("Couldn’t load extensions.")
                        .foregroundStyle(.secondary)
                    Button("Retry") { Task { await refresh() } }
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Extensions")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.modules.extensions")
        .sheet(isPresented: $showingBrowserExtensions) {
            ModulaBrowserExtensionsView()
                .presentationDetents([.medium, .large])
                .modulaSheetStyle()
        }
        .task {
            await ModulaBrowserExtensions.shared.probeIfNeeded(client: app.client)
            await refresh()
        }
    }

    @ViewBuilder
    private func panelRow(_ contribution: ModuleContribution) -> some View {
        let installation = installations.first { $0.moduleId == contribution.moduleId }
        let isOn = installation?.isRunnable ?? false
        let isBusy = mutatingIDs.contains(contribution.moduleId)
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: Binding(
                get: { isOn },
                set: { _ in
                    HapticEngine.shared.play(.selection)
                    Task { await setModuleEnabled(contribution.moduleId, enabled: !isOn) }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(contribution.manifest["title"]?.string ?? contribution.id)
                        .font(.body.weight(.semibold))
                    Text([contribution.moduleId, contribution.version.map { "v\($0)" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(isBusy || installation == nil)
            Text(capabilitiesLine(contribution))
                .font(.caption)
                .foregroundStyle(.secondary)
            if !isOn, installation != nil {
                Text("Off — turn on the module to show this tab in the composer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func capabilitiesLine(_ contribution: ModuleContribution) -> String {
        let capabilities = contribution.manifest["capabilities"]?.array?.compactMap(\.string) ?? []
        var parts: [String] = []
        if capabilities.contains("composer.insertText") { parts.append("Can insert text into the composer") }
        if capabilities.contains("composer.insertMedia") { parts.append("Can insert media into the composer") }
        if parts.isEmpty { return "Cannot insert into the composer" }
        return parts.joined(separator: " · ")
    }

    private func refresh() async {
        do {
            try await feed.refresh(client: app.client)
            installations = try await app.client.installedModules()
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }

    private func setModuleEnabled(_ moduleID: String, enabled: Bool) async {
        guard !mutatingIDs.contains(moduleID) else { return }
        mutatingIDs.insert(moduleID)
        defer { mutatingIDs.remove(moduleID) }
        do {
            let key = "ios-\(enabled ? "enable" : "disable")-\(moduleID)-\(UUID().uuidString)"
            if enabled {
                try await app.client.enableModule(moduleID, idempotencyKey: key)
            } else {
                try await app.client.disableModule(moduleID, idempotencyKey: key)
            }
        } catch {
            // The refresh below restores the toggle to server state.
        }
        await refresh()
    }
}
