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
        case .safety(let nested):
            SafetySettingsHost(route: nested)
        case .camera(let nested):
            CameraSettingsHost(route: nested)
        case .gestures, .finder, .sharing, .keyboard, .photos, .focus:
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

struct NotificationSettingsHost: View {
    let route: NotificationSettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Notifications",
                    subtitle: "Push authorization and category delivery.",
                    symbol: "bell"
                )
                NotificationStackGraphic()
                SettingsGroup(title: "Categories") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Push", subtitle: "Permission, categories and quiet hours", symbol: "iphone.radiowaves.left.and.right") {
                            app.navigation.open(.settings(.notifications(.push)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Social", subtitle: "Reactions, comments, follows", symbol: "heart") {
                            app.navigation.open(.settings(.notifications(.social)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Modules", subtitle: "Updates and activity", symbol: "shippingbox") {
                            app.navigation.open(.settings(.notifications(.modules)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Quiet Hours", subtitle: "Delivery window", symbol: "moon.zzz") {
                            app.navigation.open(.settings(.notifications(.quietHours)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Digests", subtitle: "Weekly and morning summaries", symbol: "envelope.open") {
                            app.navigation.open(.settings(.digests(.root)))
                        }
                    }
                }
                SettingsAPIFootnote(text: "Notification permission comes from iOS. Push categories and quiet hours sync to your account.")
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settings.notifications")
        case .push:
            PushNotificationSettingsView()
        case .social:
            NotificationCategoriesView(scope: .social)
        case .modules:
            NotificationCategoriesView(scope: .modules)
        case .quietHours:
            QuietHoursSettingsView()
        }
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
        case .security:
            // Security Center: sign-in methods, recovery, devices and this iPhone's lock in one hierarchy.
            SettingsSecurityCenter()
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
        case .module(let id, let section):
            InstalledModuleSettings(moduleID: id, section: section)
        }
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

struct DataStorageHost: View {
    let route: DataSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @State private var usage: StorageUsageSnapshot?
    @State private var cleared = false
    @State private var confirmingClearCache = false
    @State private var clearingCache = false

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Data & Storage",
                    subtitle: "Measured usage, cache, and your data export.",
                    symbol: "internaldrive"
                )
                SettingsGroup(title: "On this device") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Storage", subtitle: "Measured local usage", symbol: "externaldrive") {
                            app.navigation.open(.settings(.dataStorage(.storage)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Storage & Downloads", subtitle: "Packages and shared runtimes", symbol: "square.stack.3d.up") {
                            app.navigation.open(.settings(.dataStorage(.packages)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Cache", subtitle: "Clear rebuildable cache", symbol: "xmark.bin") {
                            app.navigation.open(.settings(.dataStorage(.cache)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Downloads", subtitle: "Downloaded content", symbol: "arrow.down.to.line") {
                            app.navigation.open(.settings(.dataStorage(.downloads)))
                        }
                    }
                }
                DeviceSettingsBackupGroup()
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
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Data & Storage")
            .navigationBarTitleDisplayMode(.inline)
        case .packages:
            PackageStorageDownloadsView(accountID: app.catalogue.accountID)
        case .storage:
            ModulaStorageOverview(usage: usage) {
                usage = await Task.detached(priority: .utility) { StorageUsageSnapshot.measure() }.value
            }
            .navigationTitle("Storage")
            .navigationBarTitleDisplayMode(.inline)
            // Walking the cache folders can take a while; measure off the main thread.
            .task { usage = await Task.detached(priority: .utility) { StorageUsageSnapshot.measure() }.value }
        case .cache:
            Form {
                Text("Clears cached network responses only. Account sessions, drafts and offline module data are kept.")
                    .foregroundStyle(.secondary)
                Button("Clear Cache", role: .destructive) {
                    confirmingClearCache = true
                    HapticEngine.shared.play(.warning)
                }
                .disabled(clearingCache)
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
                        }
                    }
                } message: {
                    Text("Images and temporary files will download again when needed.")
                }
                if cleared {
                    Text("Cache cleared.")
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Cache")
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

private struct DownloadedPackageRow: Identifiable, Sendable {
    let id: String
    let version: String
    let isGame: Bool
    let bytes: Int64
    let runtimeDigest: String?
}

private struct PackageStorageSnapshot: Sendable {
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

private struct PackageStorageDownloadsView: View {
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
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Storage & Downloads", subtitle: "Measured optional content on this device.", symbol: "square.stack.3d.up")
            ShellSceneImage(scene: .storageCloud)
                .scaledToFit()
                .frame(height: 120)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            if let usage {
                SettingsGroup(title: "Usage") {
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
        .modulaSoftScrollEdge()
        .navigationTitle("Storage & Downloads")
        .navigationBarTitleDisplayMode(.inline)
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
            case .root, .text:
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
                if route == .root {
                    Section {
                        Button { app.navigation.open(.settings(.accessibility(.motion))) } label: {
                            LabeledContent { Text(reduceMotion ? "Reduced" : "Full") } label: { Label("Motion", systemImage: "figure.walk.motion") }
                        }
                        LabeledContent { Text(reduceTransparency ? "On" : "Off") } label: { Label("Reduce Transparency", systemImage: "square.on.square.intersection.dashed") }
                        Button { app.navigation.open(.settings(.accessibility(.contrast))) } label: {
                            LabeledContent { Text(contrast == .increased ? "Increased" : "Standard") } label: { Label("Contrast", systemImage: "circle.lefthalf.filled") }
                        }
                    } header: { Text("Vision & motion") } footer: {
                        Text("With Reduce Motion on, Moliboos hold a still pose and screens fade instead of sliding. With Reduce Transparency on, glass surfaces become solid so text stays readable.")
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
            case .contrast:
                Section {
                    LabeledContent("System contrast", value: contrast == .increased ? "Increased" : "Standard")
                    LabeledContent("Reduce Transparency", value: reduceTransparency ? "On" : "Off")
                } footer: {
                    Text("Increase Contrast in iOS Settings is respected. Appearance › Contrast & Transparency can raise contrast further without disabling system settings.")
                }
            case .motion:
                Section {
                    LabeledContent("Reduce Motion", value: reduceMotion ? "On" : "Off")
                } footer: {
                    Text("Modula never overrides Reduce Motion. Motion Personality only applies when the system allows motion; otherwise animations become simple fades.")
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle(route == .root ? "Accessibility" : settingsDisplayTitle(route.rawValue))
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
                    AboutPerformanceSection()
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
            case .privacy, .terms:
                EmptyView() // Rendered by LegalDocumentView above.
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
struct ModulaStorageOverview: View {
    let usage: StorageUsageSnapshot?
    var refresh: () async -> Void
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
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if let usage {
                    ringCard(usage)
                } else {
                    ProgressView("Measuring storage…")
                        .frame(maxWidth: .infinity, minHeight: 200)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: false)
                }
                premiumCard
                quickActions
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 40)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .refreshable { await refresh() }
        .onAppear { appeared = true }
    }

    private var header: some View {
        ModulaPageTitle(title: "Storage", subtitle: "More room for what matters.", spacing: 4) {
            Image("SceneStorageCloud")
                .resizable().scaledToFit()
                .frame(width: 130, height: 100)
                .accessibilityHidden(true)
        }
        .padding(.top, 8)
    }

    private func ringCard(_ u: StorageUsageSnapshot) -> some View {
        let parts = slices(u)
        let total = max(u.totalBytes, 1)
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
                        Text(fmt(u.totalBytes)).font(.title3.bold().monospacedDigit()).minimumScaleFactor(0.6).lineLimit(1)
                        Text("used by Modula").font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(18)
                }
                .frame(width: 140, height: 140)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.9), value: appeared)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Modula uses \(fmt(u.totalBytes)) on this device")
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
            if let totalDevice = u.deviceTotalBytes, let free = u.deviceAvailableBytes {
                Divider()
                Label("\(fmt(free)) free of \(fmt(totalDevice)) on this iPhone", systemImage: "iphone")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: false, specular: true)
    }

    private var premiumCard: some View {
        Button {
            app.navigation.open(.settings(.premium(.root)))
            HapticEngine.shared.play(.navigation)
        } label: {
            HStack(spacing: 12) {
                Image("SceneStorageCloud").resizable().scaledToFit().frame(width: 72).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("MODULA PREMIUM").font(.caption2.weight(.bold)).foregroundStyle(app.appearance.liveAccent)
                    Text("More room. More freedom.").font(.headline)
                    Text("Horizon adds unlimited modules and exclusive scenes.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(minHeight: 96)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: true, tint: app.appearance.liveAccent.opacity(0.18), specular: true)
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Manage space").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            action("Clear cache", "Free cached images and responses", "sparkles", .green) { app.navigation.open(.settings(.dataStorage(.cache))) }
            action("Downloads", "Media saved for offline", "arrow.down.circle.fill", .blue) { app.navigation.open(.settings(.dataStorage(.downloads))) }
            action("Packages & runtimes", "Optional module content", "square.stack.3d.up.fill", .purple) { app.navigation.open(.settings(.dataStorage(.packages))) }
            action("Export your data", "Download a copy of your account", "square.and.arrow.up.fill", .pink) { app.navigation.open(.settings(.dataStorage(.export))) }
        }
    }

    private func action(_ title: String, _ subtitle: String, _ symbol: String, _ tint: Color, _ run: @escaping () -> Void) -> some View {
        Button {
            run()
            HapticEngine.shared.play(.navigation)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(minHeight: 64)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
    }
}


/// Last-launch timings recorded on this device by `ModulaPerf` (never uploaded).
private struct AboutPerformanceSection: View {
    private let d = UserDefaults.standard
    /// Same keys as Settings → Battery / Feed, surfaced here as speed switches.
    @AppStorage("settings.battery.reduceMotionExtra") private var reduceEffects = false
    @AppStorage("settings.feed.showReplies") private var expandThreads = true
    @State private var imageCacheBytes: Int64?
    @AppStorage(ModulaGlassSettings.glassBubblesKey) private var glassBubbles = false

    var body: some View {
        Section {
            #if DEBUG
            LabeledContent("Build type", value: "Debug (slower)")
            #else
            LabeledContent("Build type", value: "Release (optimised)")
            #endif
            row("First frame", key: "modula.perf.firstFrame")
            row("Ready", key: "modula.perf.gateReady")
            row("Home feed", key: "modula.perf.firstFeedRow")
            if d.object(forKey: "modula.perf.launchFrames") != nil {
                let frames = d.integer(forKey: "modula.perf.launchFrames")
                let hitches = d.integer(forKey: "modula.perf.launchHitches")
                LabeledContent("Dropped frames (first 12 s)", value: "\(hitches) of \(frames)")
            }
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
            .task {
                imageCacheBytes = await Task.detached(priority: .utility) { ModulaImageDiskCache.byteCount() }.value
            }
        } header: { Text("Performance") } footer: {
            Text("Timings are measured on this device on the last launch, from process start, and stay on your phone.")
        }
    }

    @ViewBuilder
    private func row(_ title: String, key: String) -> some View {
        if d.object(forKey: key) != nil {
            LabeledContent(title, value: "\(d.integer(forKey: key)) ms")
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
