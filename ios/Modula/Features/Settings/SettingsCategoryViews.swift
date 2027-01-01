import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsCapabilityUnavailableView: View {
    let title: String
    let reason: String
    var symbol: String = "slash.circle"

    var body: some View {
        // Same canvas and card as every other Settings page: an unavailable
        // destination should read as part of the flow, not a system error
        // screen with different insets and a large title.
        SettingsScrollCanvas {
            SettingsGroup(title: "Not available in this version") {
                HStack(alignment: .top, spacing: 14) {
                    SettingsIconTile(symbol: symbol, size: 36)
                    Text(reason.isEmpty ? "This is not available yet. Nothing here is switched on behind the scenes." : reason)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, ModulaSpacing.sm)
                .accessibilityElement(children: .combine)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.unavailable")
    }
}

struct SettingsDestinationHost: View {
    let route: SettingsRoute
    @Environment(AppEnvironment.self) private var app
    @Environment(\.shellChromeMetrics) private var shellChromeMetrics

    var body: some View {
        destination
            // One opaque canvas for every destination, Form/List included;
            // pages already on SettingsScrollCanvas just get the same colour twice.
            .settingsFlowPage()
            .modulaSoftScrollEdge()
            // Forms/Lists: the shell metrics once -- dock, tab capsule,
            // acting pill and optical clearance at the live text size.
            // A fixed 120 pt here replaced RootView's real margin and
            // was short whenever the accessory dock showed (122 pt of
            // chrome before clearance), hiding the last row's label.
            .contentMargins(.bottom, shellChromeMetrics.reservedBottomHeight + shellChromeMetrics.opticalClearance, for: .scrollContent)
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
        case .appearance(.engagement):
            EngagementSettingsView()
        case .appearance(.postPresentation):
            PostPresentationSettingsView()
        case .appearance(let focus):
            AppearanceSettingsView(focus: focus)
        case .personalisation(let nested):
            PersonalisationSettingsHost(route: nested)
        case .intelligence(let nested):
            IntelligenceSettingsHost(route: nested)
        case .moliboo:
            // Erased: the World is a large home behind this large
            // switch (see MolibooWorldView type-erased boundaries).
            AnyView(MolibooWorldView())
        case .verification:
            VerificationSettingsView()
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
                    subtitle: "Push permission, what reaches you, and when it stays quiet.",
                    symbol: "bell", showsTitle: false)
                NotificationStackGraphic()
                SettingsGroup(title: "Delivery") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Push", subtitle: "Permission, categories and quiet hours", symbol: "iphone.radiowaves.left.and.right", action: {
                            app.navigation.open(.settings(.notifications(.push)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Social", subtitle: "Reactions, comments, follows", symbol: "heart", action: {
                            app.navigation.open(.settings(.notifications(.social)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Modules", subtitle: "Updates and activity", symbol: "shippingbox", action: {
                            app.navigation.open(.settings(.notifications(.modules)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Quiet Hours", subtitle: "Delivery window", symbol: "moon.zzz", action: {
                            app.navigation.open(.settings(.notifications(.quietHours)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Digests", subtitle: "Weekly and morning summaries", symbol: "envelope.open", action: {
                            app.navigation.open(.settings(.digests(.root)))
                        }, style: .settingsTile)
                    }
                }
                NotificationPriorityRulesSection()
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
                    ("App Lock", "Hide modula behind Face ID or a passcode", "lock.fill", .privacy(.appLock))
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
        SettingsScrollCanvas {
            SettingsGroup(title: "", subtitle: "App Lock protects the already signed-in modula app on this device. It does not replace account login.") {
                SettingsToggleCard {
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
            
                }
            }
            SettingsGroup(title: "Require lock", subtitle: "How soon modula asks again after you leave it.") {
                SettingsToggleCard {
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
            }
            SettingsGroup(title: "Passcode and Face ID") {
                SettingsToggleCard {
                    Button("Change passcode") { showsChange = true }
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
            }
            SettingsGroup(title: "", subtitle: "Forgot your passcode? Sign out to remove App Lock from this device, then sign back in. Drafts and collections on this device are deleted when you sign out; synced ones download again when you sign back in.") {
                SettingsToggleCard {
                    Button("Forgot Passcode? Sign Out and Reset App Lock", role: .destructive) {
                        confirmSignOutReset = true
                    }
                    .foregroundStyle(Color(uiColor: .systemRed))
            
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("App Lock")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsSetup) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        PasscodeSetupView(title: "App Lock") { passcode in
                            try app.appLock.setPasscode(passcode)
                            try app.appLock.setEnabled(true)
                            app.refreshLaunchState()
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsChange) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        PasscodeSetupView(title: "Change Passcode") { passcode in
                            try app.appLock.setPasscode(passcode)
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog("Sign out and reset App Lock?", isPresented: $confirmSignOutReset, titleVisibility: .visible) {
            Button("Sign Out and Reset", role: .destructive) {
                Task { await app.performSignOut() }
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
        SettingsScrollCanvas {
            SettingsGroup(title: "On this iPhone") {
                SettingsToggleCard {
                    LabeledContent("Status", value: availability.explanation)
                    Toggle("Unlock with \(availability.kind.title)", isOn: Binding(
                                    get: { app.appLock.settings.biometricsEnabled },
                                    set: { app.appLock.setBiometricsEnabled($0) }
                                ))
                                .disabled(!availability.isUsable)
                                Text("Biometric unlock falls back to your modula passcode. Failed biometric attempts never open Home.")
                                    .foregroundStyle(.secondary)
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Face ID & Biometrics")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.privacy-security.biometrics")
    }
}

// MARK: - Modules

// Product Hub overhaul B (2026-12-12). Settings is a door into the same
// truth the Hub renders, never a parallel implementation:
//   * Installed means an account installation for this identity. Code that
//     ships inside Modula is "Included with Modula", listed under its own
//     heading and never counted as installed — the old list merged the two,
//     so "0 installed" sat one tap from an apparently installed Vault Notes.
//   * Updates are the Hub's one update definition (your version older than
//     the published one), not every installed product beside its latest
//     version. There is no Auto Updates row: your version stays yours until
//     you choose otherwise (version doctrine, 2026-12-08).
//   * Permissions are never "granted by manifest". A manifest declares;
//     only the verified installation descriptor says what is granted, in
//     the detail page's human language, raw identifiers in Technical
//     details. No toggles: no revoke route exists.

/// The taxonomy, pure and tested. Counts are derived from exactly the
/// collections that render.
enum ModuleLibraryTaxonomy {
    static func installedIDs(productIDs: [String], installed: Set<String>) -> [String] {
        productIDs.filter { installed.contains($0) }
    }

    /// Bundled runtime code with no account installation. Installed always
    /// wins, so a product is in exactly one group.
    static func includedIDs(productIDs: [String], installed: Set<String>, bundled: Set<String>) -> [String] {
        productIDs.filter { bundled.contains($0) && !installed.contains($0) }
    }

    /// Loading is never 0, and a failed load is never "nothing here".
    static func countLine(loaded: Bool, failed: Bool, count: Int) -> String {
        if failed && !loaded { return "Couldn’t check just now" }
        guard loaded else { return "Checking…" }
        switch count {
        case 0: return "Nothing installed yet"
        case 1: return "1 installed for this identity"
        default: return "\(count) installed for this identity"
        }
    }

    /// Installation state in words — disabled and in-flight states are real
    /// server states, never flattened to "installed".
    static func stateLine(status: String?, yourVersion: String?, latestVersion: String?, updateOffered: Bool) -> String {
        switch status {
        case "installedDisabled", "disabled":
            return yourVersion.map { "Turned off · your version \($0)" } ?? "Turned off"
        case "installing", "resolving", "permissionReview": return "Installing…"
        case "enabling": return "Turning on…"
        case "disabling": return "Turning off…"
        case "updating": return "Updating…"
        case "uninstalling": return "Removing…"
        default:
            break
        }
        if updateOffered, let latestVersion {
            return yourVersion.map { "Your version \($0) · \(latestVersion) is available" }
                ?? "\(latestVersion) is available"
        }
        return yourVersion.map { "Your version \($0)" } ?? "Version unknown"
    }
}

struct ModuleSettingsHost: View {
    let route: ModuleSettingsRoute
    @Environment(AppEnvironment.self) private var app

    private var installedProducts: [CatalogueProduct] {
        let ids = Set(ModuleLibraryTaxonomy.installedIDs(
            productIDs: app.catalogue.products.map(\.id), installed: app.catalogue.installedIDs))
        return app.catalogue.products.filter { ids.contains($0.id) }
    }

    private var updatesSubtitle: String {
        guard app.catalogue.loaded else {
            return app.catalogue.error == nil ? "Checking…" : "Couldn’t check just now"
        }
        switch updateCount {
        case 0: return "Your versions are the latest offered"
        case 1: return "1 newer version is available"
        default: return "\(updateCount) newer versions are available"
        }
    }

    private var updateCount: Int {
        ProductHubCatalogue.updates(products: app.catalogue.products,
                                     installations: app.catalogue.installations).count
    }

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Modules",
                    subtitle: ModuleLibraryTaxonomy.countLine(
                        loaded: app.catalogue.loaded, failed: app.catalogue.error != nil,
                        count: installedProducts.count),
                    symbol: "shippingbox", showsTitle: false)
                SettingsGroup(title: "Manage") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Library", subtitle: "Yours, and what is included with modula", symbol: "square.stack", action: {
                            app.navigation.open(.settings(.modules(.installed)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Updates offered", subtitle: updatesSubtitle, symbol: "arrow.triangle.2.circlepath", action: {
                            app.navigation.open(.settings(.modules(.updates)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "What they can access", subtitle: "Verified permissions, in plain language", symbol: "switch.2", action: {
                            app.navigation.open(.settings(.modules(.permissions)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Extensions", subtitle: "Composer panel tabs from modules", symbol: "puzzlepiece.extension", action: {
                            app.navigation.open(.settings(.modules(.extensions)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Product Hub", subtitle: "Modules, Gubic games and more", symbol: "square.grid.2x2", action: {
                            app.navigation.open(.productHub(.collection(.featured)))
                        }, style: .settingsTile)
                    }
                }
                Text("Your version stays yours. modula offers updates here; it never upgrades a module behind your back, and you can always go back to a version you liked from the product page.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Modules")
            .navigationBarTitleDisplayMode(.inline)
            .task { if !app.catalogue.loaded { await app.catalogue.load() } }
        case .installed:
            ModuleInstalledList()
        case .updates:
            ModuleUpdatesList()
        case .autoUpdates:
            // Deep links to the old dead page land on the truth instead.
            ModuleUpdatesList()
        case .permissions:
            ModulePermissionsOverview()
        case .extensions:
            ModuleExtensionsView()
        case .module(let id, let section):
            InstalledModuleSettings(moduleID: id, section: section)
        }
    }
}

/// Installed-version resolution for Settings, Modules (Addition-1 Step M
/// correctness fix, adapted to main). The catalogue latest version is NEVER
/// an installed version: it belongs on the Updates section only. Main showed
/// product.latestVersion as "Version", so an out-of-date module read as
/// up to date. Order: the account installation (authoritative on main),
/// then the active verified cached release, then the bundled manifest.
enum ModuleInstalledVersion {
    static func installed(installationVersion: String?,
                          activeReleaseVersion: String?,
                          manifestVersion: String?) -> String? {
        for candidate in [installationVersion, activeReleaseVersion, manifestVersion] {
            if let candidate, !candidate.isEmpty { return candidate }
        }
        return nil
    }
}

extension AppEnvironment {
    /// See ModuleInstalledVersion. A bundled-only module reports its bundled
    /// manifest version and nothing else: a stale cached release or a gone
    /// installation must not speak for it. The cached release is read only
    /// when the account installation carries no version.
    func installedModuleVersion(moduleID: String, isInstalled: Bool, manifestVersion: String?) -> String? {
        guard isInstalled else {
            return ModuleInstalledVersion.installed(installationVersion: nil,
                                                    activeReleaseVersion: nil,
                                                    manifestVersion: manifestVersion)
        }
        let installation = catalogue.installations[moduleID]?.version
        let active = (installation?.isEmpty ?? true)
            ? moduleActivation.active(accountID: runtime.accountID ?? auth.account?.accountId,
                                      moduleId: moduleID)?.version
            : nil
        return ModuleInstalledVersion.installed(installationVersion: installation,
                                                activeReleaseVersion: active,
                                                manifestVersion: manifestVersion)
    }
}

/// One product row, everywhere in Settings: real artwork, name, kind and
/// state in words. Never a generic shipping box.
private struct ModuleLibraryRow: View {
    let product: CatalogueProduct
    let line: String
    let action: () -> Void

    private var kind: String {
        ProductHubKinds.singular(ProductHubKinds.normalize(product.productKind))
    }

    var body: some View {
        Button {
            ModulaFeedback.play(.tick)
            action()
        } label: {
            HStack(spacing: ModulaSpacing.md) {
                ProductArtwork(product: product, size: 48)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(product.name).font(.headline).foregroundStyle(.primary)
                    Text("\(kind) · \(line)")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, ModulaSpacing.xs)
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        // Find 668, reusing find 563's card details rather than a second
        // contract: the label was name and state only, so the kind the
        // row shows was never spoken. Name, kind and the decisive state
        // come first; publisher and the published description are the
        // same loaded fields the product page shows, read on demand.
        // Absent fields stay absent, and no trust is claimed beyond the
        // server trust level the Hub card already uses.
        .accessibilityLabel("\(product.name), \(kind), \(line)")
        .modifier(ModulaAccessibleCardDetails(
            publisher: product.publisherName.isEmpty ? nil
                : product.publisherName
                    + (ProductHubHonesty.isVerified(trust: product.trustLevel) ? ", verified publisher" : ""),
            summary: product.displayDescription.isEmpty ? nil : product.displayDescription))
    }
}

private struct ModuleInstalledList: View {
    @Environment(AppEnvironment.self) private var app

    private var bundledIDs: Set<String> { Set(app.runtime.manifests.map(\.id)) }
    private func products(_ ids: [String]) -> [CatalogueProduct] {
        let wanted = Set(ids)
        return app.catalogue.products.filter { wanted.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var yours: [CatalogueProduct] {
        products(ModuleLibraryTaxonomy.installedIDs(
            productIDs: app.catalogue.products.map(\.id), installed: app.catalogue.installedIDs))
    }
    private var included: [CatalogueProduct] {
        products(ModuleLibraryTaxonomy.includedIDs(
            productIDs: app.catalogue.products.map(\.id),
            installed: app.catalogue.installedIDs, bundled: bundledIDs))
    }

    var body: some View {
        SettingsScrollCanvas {
            if !app.catalogue.loaded && app.catalogue.error == nil {
                ModulaLoadingState(title: "Loading your library…")
            } else if !app.catalogue.loaded {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Text("Couldn’t load your library. Nothing here is guessed.")
                        .foregroundStyle(.secondary)
                    Button("Try again") { Task { await app.catalogue.load() } }
                }
            } else {
                SettingsGroup(title: "Yours") {
                    if yours.isEmpty {
                        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                            Text("Nothing is installed for this identity yet.")
                                .foregroundStyle(.secondary)
                            Button("Browse the Product Hub") {
                                app.navigation.open(.productHub(.collection(.featured)))
                            }
                        }
                    } else {
                        ForEach(yours) { product in
                            ModuleLibraryRow(product: product, line: stateLine(product)) {
                                app.navigation.open(.settings(.modules(.module(product.id, .general))))
                            }
                            .accessibilityIdentifier("settings.modules.installed.\(product.id)")
                        }
                    }
                }
                if !included.isEmpty {
                    SettingsGroup(title: "Included with modula",
                                  subtitle: "Ships inside modula. Not installed by you, and not counted above.") {
                        ForEach(included) { product in
                            ModuleLibraryRow(product: product, line: includedLine(product)) {
                                app.navigation.open(.settings(.modules(.module(product.id, .general))))
                            }
                            .accessibilityIdentifier("settings.modules.included.\(product.id)")
                        }
                    }
                }
                Text("Games in your Gubic library live with everything else of yours in the Product Hub.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Open Yours in the Product Hub") {
                    app.navigation.open(.productHub(.collection(.installed)))
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.inline)
        .task { if !app.catalogue.loaded { await app.catalogue.load() } }
    }

    private func stateLine(_ product: CatalogueProduct) -> String {
        let manifest = app.runtime.manifests.first { $0.id == product.id }
        return ModuleLibraryTaxonomy.stateLine(
            status: app.catalogue.installations[product.id]?.status,
            yourVersion: app.installedModuleVersion(moduleID: product.id, isInstalled: true,
                                                    manifestVersion: manifest?.version),
            latestVersion: product.latestVersion,
            updateOffered: ProductHubCatalogue.hasUpdate(product, installations: app.catalogue.installations))
    }

    private func includedLine(_ product: CatalogueProduct) -> String {
        let manifest = app.runtime.manifests.first { $0.id == product.id }
        return manifest.map { "Included · version \($0.version)" } ?? "Included"
    }
}

private struct ModuleUpdatesList: View {
    @Environment(AppEnvironment.self) private var app

    private var offered: [CatalogueProduct] {
        ProductHubCatalogue.updates(products: app.catalogue.products,
                                     installations: app.catalogue.installations)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        SettingsScrollCanvas {
            Text("An update is an offer. Stay on your version, update when you want, or go back — the product page shows what changed before any button.")
                .font(.subheadline).foregroundStyle(.secondary)
            if !app.catalogue.loaded && app.catalogue.error == nil {
                ModulaLoadingState(title: "Checking for updates…")
            } else if !app.catalogue.loaded {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Text("Couldn’t check for updates just now.").foregroundStyle(.secondary)
                    Button("Try again") { Task { await app.catalogue.load() } }
                }
            } else if offered.isEmpty {
                SettingsGroup(title: "Updates offered") {
                    Text(app.catalogue.installedIDs.isEmpty
                         ? "Nothing is installed for this identity, so there is nothing to update."
                         : "No newer versions are being offered. Your versions stay as they are.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, ModulaSpacing.sm)
                }
            } else {
                SettingsGroup(title: "Updates offered") {
                    ForEach(offered) { product in
                        ModuleLibraryRow(
                            product: product,
                            line: ModuleLibraryTaxonomy.stateLine(
                                status: app.catalogue.installations[product.id]?.status,
                                yourVersion: app.catalogue.installations[product.id]?.version,
                                latestVersion: product.latestVersion, updateOffered: true)) {
                            app.navigation.open(.productHub(.module(product.id, .whatsNew)))
                        }
                        .accessibilityIdentifier("settings.modules.update.\(product.id)")
                    }
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Updates offered")
        .navigationBarTitleDisplayMode(.inline)
        .task { if !app.catalogue.loaded { await app.catalogue.load() } }
    }
}

/// Installed products first, included code named as included. Grant state is
/// fetched per product on its own page, so this list never asserts a grant
/// it has not verified.
private struct ModulePermissionsOverview: View {
    @Environment(AppEnvironment.self) private var app

    private var yours: [CatalogueProduct] {
        app.catalogue.products.filter { app.catalogue.installedIDs.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var included: [CatalogueProduct] {
        let bundled = Set(app.runtime.manifests.map(\.id))
        let ids = Set(ModuleLibraryTaxonomy.includedIDs(
            productIDs: app.catalogue.products.map(\.id),
            installed: app.catalogue.installedIDs, bundled: bundled))
        return app.catalogue.products.filter { ids.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        SettingsScrollCanvas {
            if !app.catalogue.loaded && app.catalogue.error == nil {
                ModulaLoadingState(title: "Loading…")
            } else if !app.catalogue.loaded {
                // Fail-closed (review #613.1): a failed load is never a
                // permissions all-clear.
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Text("Couldn’t load what they can access. Nothing here is guessed.")
                        .foregroundStyle(.secondary)
                    Button("Try again") { Task { await app.catalogue.load() } }
                }
            } else {
                SettingsGroup(title: "Yours") {
                    if yours.isEmpty {
                        Text("Nothing is installed for this identity, so nothing holds permissions from you.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(yours) { product in
                        ModuleLibraryRow(product: product, line: "See what you allowed") {
                            app.navigation.open(.settings(.modules(.module(product.id, .permissions))))
                        }
                    }
                }
                if !included.isEmpty {
                    SettingsGroup(title: "Included with modula",
                                  subtitle: "Declared access for code that ships inside modula. Declared is not granted.") {
                        ForEach(included) { product in
                            ModuleLibraryRow(product: product, line: "Included · declared access") {
                                app.navigation.open(.settings(.modules(.module(product.id, .permissions))))
                            }
                        }
                    }
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("What they can access")
        .navigationBarTitleDisplayMode(.inline)
        .task { if !app.catalogue.loaded { await app.catalogue.load() } }
    }
}

/// The detail page's permission truth, reused: listing declarations (or the
/// bundled manifest's, labelled declared), human groups, verified grants
/// fail-closed, identifiers only in Technical details.
private struct ModulePermissionsDetail: View {
    let moduleID: String
    @Environment(AppEnvironment.self) private var app
    @State private var grants: [String]?
    @State private var grantsFailed = false
    @State private var checking = true

    private var installed: Bool { app.catalogue.installedIDs.contains(moduleID) }
    /// The published listing fetch failed, so any declarations below are
    /// only the local or bundled-manifest fallback (review #613.2).
    private var listingFailed: Bool { app.catalogue.listingFailed.contains(moduleID) }
    private var declared: [ModuleListing.Permission] {
        let server = app.catalogue.listings[moduleID]?.permissions ?? []
        if !server.isEmpty { return server }
        let local = app.catalogue.requestedLocalPermissions(moduleID)
        if !local.isEmpty { return local }
        return (app.runtime.manifests.first { $0.id == moduleID }?.permissions ?? [])
            .map { ModuleListing.Permission(permission: $0, risk: "unknown", reason: "") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            if checking {
                // Nothing is asserted until the catalogue, the listing and
                // (for an installation) the grants have all been asked.
                ModulaLoadingState(title: "Checking what this can access…")
            } else if !app.catalogue.loaded {
                Text("Couldn’t load what this can access. Nothing here is guessed.")
                    .foregroundStyle(.secondary)
                Button("Try again") { Task { await load() } }
            } else if declared.isEmpty {
                if listingFailed {
                    Text("Couldn’t verify what this product declares — the published listing could not be loaded, so this is not an all-clear.")
                        .foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                } else {
                    Text("This product declares no permissions.").foregroundStyle(.secondary)
                }
            } else {
                if listingFailed {
                    Text("Couldn’t load the published listing, so this shows the declarations already on this iPhone. They may not be the whole list.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Text(summaryLine).font(.subheadline).foregroundStyle(.secondary)
                if listingFailed || (installed && (grantsFailed || grants == nil)) {
                    Button("Try verifying again") { Task { await load() } }
                }
                ForEach(ProductHubPermissionLanguage.groups(declared)) { group in
                    HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                        Image(systemName: group.symbol)
                            .foregroundStyle(group.hasHighRisk ? Color.red : Color.secondary)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(group.title).font(.subheadline.weight(.semibold))
                            Text(group.line).font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if group.hasHighRisk {
                                // Words, not red alone (VoiceOver, colour vision).
                                Text("Includes high-risk access.")
                                    .font(.caption.weight(.semibold)).foregroundStyle(.red)
                            }
                            if let line = groupLine(group) {
                                Text(line).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                DisclosureGroup("Technical details") {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        ForEach(declared) { permission in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(permission.permission).font(.caption.monospaced())
                                if !permission.reason.isEmpty {
                                    Text(permission.reason).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.top, ModulaSpacing.xs)
                }
                .font(.subheadline)
                Text("There is no switch here because modula cannot yet revoke one permission on its own. Removing the product from its page ends all of it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .task(id: moduleID) { await load() }
    }

    private var summaryLine: String {
        // The detail page's fail-closed summary, reused: a failed retry
        // over verified grants is labelled last verified, never plain
        // current truth (review #613.3).
        switch ProductHubPermissionLanguage.grantSummary(
            installed: installed, declared: declared.map(\.permission),
            verifiedGrants: grants, failed: grantsFailed) {
        case .notInstalled:
            return "Included with modula, or not installed for this identity. This is what it declares — a declaration grants nothing."
        case .checking:
            return "Checking which permissions are granted…"
        case .unverified:
            return "Couldn’t verify which permissions are granted for this installation."
        case .allGranted(let lastVerifiedOnly):
            return lastVerifiedOnly
                ? "Couldn’t verify just now. Last verified: every declared permission was granted."
                : "Every declared permission is currently granted."
        case .partial(let missing, let total, let lastVerifiedOnly):
            return lastVerifiedOnly
                ? "Couldn’t verify just now. Last verified: \(missing) of \(total) declared permissions were not granted."
                : "\(missing) of \(total) declared permissions are not granted."
        }
    }

    private func groupLine(_ group: ProductHubPermissionLanguage.Group) -> String? {
        guard installed, let grants else { return nil }
        let granted = group.permissions.filter { grants.contains($0.permission) }.count
        let state: String
        if granted == group.permissions.count { state = "Granted" }
        else if granted == 0 { state = "Not granted" }
        else { state = "\(granted) of \(group.permissions.count) granted" }
        return grantsFailed ? "Last verified: \(state)" : state
    }

    private func load() async {
        checking = true
        grantsFailed = false
        // Catalogue first (review #613.3): on a cold deep link the parent
        // loads it concurrently, and deciding installed before it lands
        // skipped the grant fetch for good. load() dedupes in flight, so
        // this awaits that same load rather than starting another.
        if !app.catalogue.loaded { await app.catalogue.load() }
        guard app.catalogue.loaded else { checking = false; return }
        await app.catalogue.loadListing(moduleID)
        if installed {
            do { grants = try await app.client.grantedModulePermissions(moduleID) }
            catch { grantsFailed = true }
        }
        checking = false
    }
}

private struct InstalledModuleSettings: View {
    let moduleID: String
    let section: ModuleSettingsSection
    @Environment(AppEnvironment.self) private var app
    /// X find 831, slice only: whether Technical details was left open.
    /// One Boolean, no identity or record data; the permissions and
    /// security disclosures deliberately do not persist.
    @AppStorage("settings.module.technicalDetailsExpanded") private var technicalDetailsExpanded = false

    var body: some View {
        let product = app.catalogue.product(moduleID)
        let manifest = app.runtime.manifests.first { $0.id == moduleID }
        let installed = app.catalogue.installedIDs.contains(moduleID)
        // Step M: never the catalogue latest version (see ModuleInstalledVersion).
        let yourVersion = app.installedModuleVersion(moduleID: moduleID, isInstalled: installed,
                                                     manifestVersion: manifest?.version)
        SettingsScrollCanvas {
            switch section {
            case .general:
                if let product {
                    HStack(spacing: ModulaSpacing.md) {
                        ProductArtwork(product: product, size: 64)
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(product.name).font(.title3.bold())
                            Text(installed
                                 ? ModuleLibraryTaxonomy.stateLine(
                                    status: app.catalogue.installations[moduleID]?.status,
                                    yourVersion: yourVersion, latestVersion: product.latestVersion,
                                    updateOffered: ProductHubCatalogue.hasUpdate(
                                        product, installations: app.catalogue.installations))
                                 : "Included with modula · not installed for this identity")
                                .font(.subheadline).foregroundStyle(.secondary)
                            if !product.publisherName.isEmpty {
                                Text(product.publisherName).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                SettingsGroup(title: "") {
                    VStack(spacing: 0) {
                        if installed, app.catalogue.installations[moduleID]?.isRunnable == true {
                            ModulaListRow(title: "Open", subtitle: nil, symbol: "arrow.up.forward.app", action: {
                                app.navigation.open(.module(moduleID, localPath: nil))
                            }, style: .settingsTile)
                            SettingsDivider()
                        }
                        ModulaListRow(title: "Product page", subtitle: "Versions, what changed, and removing it", symbol: "square.grid.2x2", action: {
                            app.navigation.open(.productHub(.module(moduleID, .overview)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "What it can access", subtitle: nil, symbol: "switch.2", action: {
                            app.navigation.open(.settings(.modules(.module(moduleID, .permissions))))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Data", subtitle: nil, symbol: "tray.full", action: {
                            app.navigation.open(.settings(.modules(.module(moduleID, .data))))
                        }, style: .settingsTile)
                    }
                }
                DisclosureGroup("Technical details", isExpanded: $technicalDetailsExpanded) {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        LabeledContent("Identifier", value: moduleID)
                        LabeledContent("Runtime", value: manifest?.runtime ?? "—")
                        LabeledContent("Bridge", value: ModuleRuntimeController.bridgeVersion)
                    }
                    .padding(.top, ModulaSpacing.xs)
                }
                .font(.subheadline)
            case .permissions:
                SettingsGroup(title: "Access") {
                    ModulePermissionsDetail(moduleID: moduleID)
                        .padding(.vertical, ModulaSpacing.sm)
                }
            case .data:
                SettingsGroup(title: "Its data", subtitle: "Clearing the cache on this iPhone never removes data this product stores in your account.") {
                    VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                        Text("Removing the product from its page asks whether to keep or delete its data, where the server offers that choice.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ModulaListRow(title: "Product page", subtitle: "Removing it, and the data choice", symbol: "square.grid.2x2", action: {
                            app.navigation.open(.productHub(.module(moduleID, .overview)))
                        }, style: .settingsTile)
                    }
                    .padding(.vertical, ModulaSpacing.xs)
                }
            case .updates:
                SettingsGroup(title: "Versions", subtitle: "Staying is a real choice. Your version stays yours until you choose another.") {
                    VStack(spacing: 0) {
                        SettingsToggleCard {
                            LabeledContent("Your version", value: installed ? (yourVersion ?? "Version unknown") : "Not installed")
                            LabeledContent("Latest offered", value: product?.latestVersion ?? "Not published")
                        }
                        SettingsDivider()
                        ModulaListRow(title: "See versions", subtitle: "What changed, and going back", symbol: "clock.arrow.circlepath", action: {
                            app.navigation.open(.productHub(.module(moduleID, .versionHistory)))
                        }, style: .settingsTile)
                    }
                }
            case .diagnostics:
                SettingsGroup(title: "Technical details") {
                    SettingsToggleCard {
                        LabeledContent("Identifier", value: moduleID)
                        LabeledContent("Runtime", value: manifest?.runtime ?? "—")
                        LabeledContent("Bridge", value: ModuleRuntimeController.bridgeVersion)
                    }
                }
            case .about:
                SettingsGroup(title: "About this product") {
                    Text(product?.displayDescription ?? manifest?.name ?? "No description was published.")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, ModulaSpacing.sm)
                }
            }
        }
        .modulaSoftScrollEdge()
        .modulaCanvas()
        .navigationTitle(section == .general
                         ? (product?.name ?? manifest?.name ?? "Module")
                         : settingsDisplayTitle(section.rawValue))
        .navigationBarTitleDisplayMode(.inline)
        .task { if !app.catalogue.loaded { await app.catalogue.load() } }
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
                    symbol: "internaldrive", showsTitle: false)
                SettingsGroup(title: "On this device") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Storage", subtitle: "Measured local usage", symbol: "externaldrive", action: {
                            app.navigation.open(.settings(.dataStorage(.storage)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Storage & Downloads", subtitle: "Packages and shared runtimes", symbol: "square.stack.3d.up", action: {
                            app.navigation.open(.settings(.dataStorage(.packages)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Cache", subtitle: "Clear rebuildable cache", symbol: "xmark.bin", action: {
                            app.navigation.open(.settings(.dataStorage(.cache)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Downloads", subtitle: "Downloaded content", symbol: "arrow.down.to.line", action: {
                            app.navigation.open(.settings(.dataStorage(.downloads)))
                        }, style: .settingsTile)
                    }
                }
                DeviceSettingsBackupGroup()
                SettingsGroup(title: "Account data") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Backup", subtitle: "Account or module backup", symbol: "arrow.clockwise.icloud", action: {
                            app.navigation.open(.settings(.dataStorage(.backup)))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Export", subtitle: "Account data export", symbol: "square.and.arrow.up", action: {
                            app.navigation.open(.settings(.dataStorage(.export)))
                        }, style: .settingsTile)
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
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Cache",
                    subtitle: "Images and temporary network responses download again automatically when needed.",
                    symbol: "internaldrive.fill",
                    showsTitle: false,
                    badge: cleared ? "Cleared" : nil,
                    badgeSymbol: "checkmark.circle.fill",
                    badgeTint: .green
                )
                SettingsGroup(title: "Rebuildable cache", subtitle: "Account sessions, drafts and offline module data are never removed.") {
                    SettingsDestructiveRow(
                        title: clearingCache ? "Clearing Cache…" : "Clear Cache",
                        subtitle: cleared ? "Cache cleared" : "Removes temporary images and cached responses",
                        symbol: "trash.fill",
                        disabled: clearingCache
                    ) {
                        confirmingClearCache = true
                        HapticEngine.shared.play(.warning)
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
                            }
                        }
                    } message: {
                        Text("Images and temporary files will download again when needed.")
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Cache")
            .navigationBarTitleDisplayMode(.inline)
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
            SettingsHeroBanner(title: "Storage & Downloads", subtitle: "Measured optional content on this device.", symbol: "square.stack.3d.up", showsTitle: false)
            ShellSceneImage(scene: .storageCloud)
                .scaledToFit()
                .frame(height: 120)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            if let usage {
                SettingsGroup(title: "Usage") {
                    VStack(spacing: 0) {
                        LabeledContent("modula Core", value: bytes(usage.coreBytes))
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
                            ModulaListRow(title: package.id, subtitle: "Version \(package.version) · \(bytes(package.bytes))", symbol: package.isGame ? "gamecontroller.fill" : "shippingbox.fill", action: {
                                packageToRemove = package
                            }, style: .settingsTile)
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
                        ModulaListRow(title: "Find optional content", subtitle: "Open Product Hub", symbol: "square.grid.2x2", action: {
                            app.navigation.open(.productHub(.featured))
                        }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Refresh storage", subtitle: "Measure downloads on this device", symbol: "arrow.clockwise", action: {
                            Task { await refresh() }
                        }, style: .settingsTile)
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
    @AppStorage(MediaDescriptionReminder.offStorageKey) private var mediaDescriptionReminderOff = false
    @AppStorage("settings.accessibility.passengerCalm") private var passengerCalm = false

    // Psychology: "status, then explanation, then the one place to change it" lowers decision cost; every row
    // shows the live system value (visibility of system status) and nothing here overrides an iOS setting.
    var body: some View {
        SettingsScrollCanvas {
            switch route {
            case .root, .text:
                SettingsGroup(title: "Text", subtitle: "modula follows the text size and Bold Text you set in iOS. modula Text Size adds a small extra scale on top and never overrides Dynamic Type.") {
    SettingsToggleCard {
        AccessibilityPreviewGraphic(
            sample: "modula text follows the system size you choose.",
            scale: dynamicTypeSize.isAccessibilitySize ? 1.35 : 1
        )
        LabeledContent("Dynamic Type", value: dynamicTypeSize.settingsLabel)
        LabeledContent("Bold Text", value: legibilityWeight == .bold ? "On" : "Off")
        if route == .root {
            Button { app.navigation.open(.settings(.appearance(.textSize))) } label: {
                Label("modula Text Size", systemImage: "textformat.size")
            }
            .foregroundStyle(.primary)
        }
                
    }
}
                if route == .root {
                    SettingsGroup(title: "Vision & motion", subtitle: "With Reduce Motion on, Moliboos hold a still pose and screens fade instead of sliding. With Reduce Transparency on, glass surfaces become solid so text stays readable.") {
    SettingsToggleCard {
        Button { app.navigation.open(.settings(.accessibility(.motion))) } label: {
            LabeledContent { Text(reduceMotion ? "Reduced" : "Full") } label: { Label("Motion", systemImage: "figure.walk.motion") }
        }
        LabeledContent { Text(reduceTransparency ? "On" : "Off") } label: { Label("Reduce Transparency", systemImage: "square.on.square.intersection.dashed") }
        Button { app.navigation.open(.settings(.accessibility(.contrast))) } label: {
            LabeledContent { Text(contrast == .increased ? "Increased" : "Standard") } label: { Label("Contrast", systemImage: "circle.lefthalf.filled") }
        }
        // Find 516: manual only, passengers only, easy exit (this switch).
        Toggle(isOn: $passengerCalm) {
            Label("Passenger Calm", systemImage: "car.fill")
        }
        .accessibilityIdentifier("settings.accessibility.passengerCalm")
        Text("For passengers only; never use modula while driving. The standard content margin is wider, Settings card rows grow taller, and motion that follows Extra motion reduction is calmed in the same way. Feed, Discover and module videos that would autoplay, and audio previews, stop starting on their own; videos you open still play. Passenger Calm itself uses no location, motion or journey detection: you turn it on and off yourself.")
            .font(.footnote).foregroundStyle(.secondary)
                    
    }
}
                    .foregroundStyle(.primary)
                    SettingsGroup(title: "Screen reader", subtitle: "Buttons, Moliboos and list rows have spoken labels, and long-press actions are also offered in the VoiceOver rotor.") {
    SettingsToggleCard {
        LabeledContent { Text(voiceOver ? "Running" : "Off") } label: { Label("VoiceOver", systemImage: "speaker.wave.2") }
        // Find 91: the way back from the composer's "Don't Ask Again".
        // Device preference, on this iPhone; it does not sync.
        Toggle(isOn: Binding(get: { !mediaDescriptionReminderOff }, set: { mediaDescriptionReminderOff = !$0 })) {
            Label("Remind me about media descriptions", systemImage: "text.below.photo")
        }
        .accessibilityIdentifier("settings.accessibility.mediaDescriptionReminder")
        Text("Before posting a photo or video with no description, modula asks once. This choice stays on this iPhone.")
            .font(.footnote).foregroundStyle(.secondary)
                    
    }
}
                    // M04: openSettingsURLString is Modula’s own page in iOS Settings, and iOS
                    // offers no public link to Accessibility. Name the destination honestly and
                    // give the manual path; never a private or undocumented settings URL.
                    SettingsGroup(title: "", subtitle: "These are iOS settings, so changing them affects every app on your iPhone. iOS gives modula no direct link to Accessibility, so open Settings and choose Accessibility. This button only opens modula’s own page in iOS Settings; go back to the main Settings list from there.") {
    SettingsToggleCard {
        Button("Open modula in iOS Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
        .accessibilityIdentifier("settings.accessibility.openModulaInIOSSettings")
                    
    }
}
                }
            case .contrast:
                SettingsGroup(title: "What iOS is set to", subtitle: "Increase Contrast in iOS Settings is respected. Appearance can raise contrast further without disabling system settings.") {
    SettingsToggleCard {
        LabeledContent("System contrast", value: contrast == .increased ? "Increased" : "Standard")
        LabeledContent("Reduce Transparency", value: reduceTransparency ? "On" : "Off")
    }
}
                SettingsGroup(title: "In modula") {
                    ModulaListRow(title: "Contrast & Transparency", subtitle: "Stronger contrast and calmer glass", symbol: "circle.lefthalf.filled", action: {
                        app.navigation.open(.settings(.appearance(.contrastTransparency)))
                    }, style: .settingsTile)
                }
            case .motion:
                SettingsGroup(title: "What iOS is set to", subtitle: "modula never overrides Reduce Motion. Motion personality only applies when the system allows motion; otherwise animations become simple fades.") {
    SettingsToggleCard {
        LabeledContent("Reduce Motion", value: reduceMotion ? "On" : "Off")
    }
}
                SettingsGroup(title: "In modula") {
                    ModulaListRow(title: "Motion", subtitle: "Personality and effects, when iOS allows motion", symbol: "figure.walk.motion", action: {
                        app.navigation.open(.settings(.appearance(.motion)))
                    }, style: .settingsTile)
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle(route == .root ? "Accessibility" : settingsDisplayTitle(route.rawValue))
        .navigationBarTitleDisplayMode(.inline)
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
        SettingsScrollCanvas {
            SettingsGroup(
                title: route == .experimental ? "Experiments in this build" : "On in this build",
                subtitle: "A read-only list of what this build actually includes. There are no switches here because these are decided when the app is built, not on this iPhone."
            ) {
                if flags.isEmpty {
                    Text("Nothing is listed for this build.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .padding(.vertical, ModulaSpacing.sm)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(flags.enumerated()), id: \.element.id) { index, flag in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: flag.enabled ? "checkmark.circle.fill" : "circle.dashed")
                                    .foregroundStyle(flag.enabled ? AnyShapeStyle(Color(uiColor: .systemGreen)) : AnyShapeStyle(.secondary))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(flag.title).font(.body.weight(.medium))
                                        Spacer(minLength: 8)
                                        Text(flag.enabled ? "On" : "Off")
                                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    }
                                    Text(flag.detail).font(.footnote).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(.vertical, ModulaSpacing.xs)
                            .frame(minHeight: 52)
                            .accessibilityElement(children: .combine)
                            if index < flags.count - 1 { SettingsDivider() }
                        }
                    }
                }
            }
        }
        .navigationTitle(route == .experimental ? "Experimental" : "Features")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.features")
    }
}

struct UpdateSettingsHost: View {
    let route: UpdateSettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "The modula app", subtitle: "App updates are managed by the App Store. modula cannot switch or downgrade the installed app from here.") {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    SettingsToggleCard {
                        LabeledContent("Distribution", value: channelTitle)
                        LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                        LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
                    }
                    switch route {
                    case .root, .channel, .stable:
                        Text("Production builds follow the App Store release channel.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    case .unstable:
                        Text("Unstable channels are for internal and TestFlight builds only, so there is no channel to join here.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    case .versionLock:
                        Text("Keeping a version applies to modules, not to the modula app itself.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, ModulaSpacing.xs)
            }
            // The real choice lives with modules: offered, never imposed.
            SettingsGroup(title: "Your modules", subtitle: "Your version stays yours. Updates are offered, and you can always go back.") {
                VStack(spacing: 0) {
                    ModulaListRow(title: "Updates offered", subtitle: "Newer versions, when there are any", symbol: "arrow.triangle.2.circlepath", action: {
                        app.navigation.open(.settings(.modules(.updates)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Library", subtitle: "Yours, and what is included with modula", symbol: "square.stack", action: {
                        app.navigation.open(.settings(.modules(.installed)))
                    }, style: .settingsTile)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.updates")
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
            // Internal only (#if DEBUG above), and said so on the page:
            // previews and diagnostics never sit unlabelled among the
            // settings a person uses every day.
            SettingsScrollCanvas {
                SettingsAPIFootnote(text: "Internal build only. Everything below is a developer preview or diagnostic — fixtures here are never your content, and none of it appears in a release build.")
                SettingsGroup(title: "Experiments in this build") {
                    SettingsToggleCard {
                        CommunityDeveloperEntry()
                        CollectionDraftSyncDeveloperEntry()
                    }
                }
                SettingsGroup(title: "Previews", subtitle: "Component and screen labs with fixture content.") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Components", subtitle: "Interaction and content catalogues", symbol: "square.grid.3x3", action: { app.navigation.open(.settings(.developer(.components))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Call Screens", subtitle: "Call screen previews", symbol: "phone", action: { app.navigation.open(.developer(.callScreens)) }, style: .settingsTile)
                            .accessibilityIdentifier("developer.settings.callScreens")
                        SettingsDivider()
                        ModulaListRow(title: "Module Studio", subtitle: "Developer module tools", symbol: "hammer", action: { app.navigation.open(.developer(.studio)) }, style: .settingsTile)
                            .accessibilityIdentifier("developer.settings.studio")
                        SettingsDivider()
                        ModulaListRow(title: "Board", subtitle: "The real Board", symbol: "square.grid.2x2", action: { app.navigation.open(.board) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "DIMON · Devnet", subtitle: "Devnet chain status — valueless test asset", symbol: "link", action: { app.navigation.open(.settings(.developer(.dimon))) }, style: .settingsTile)
                            .accessibilityIdentifier("developer.settings.dimon")
                    }
                }
                SettingsGroup(title: "Diagnostics") {
                    VStack(spacing: 0) {
                        ModulaListRow(title: "Runtime", subtitle: "Runtime diagnostics", symbol: "gauge", action: { app.navigation.open(.settings(.developer(.runtime))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Diagnostics", subtitle: "The same runtime diagnostics", symbol: "stethoscope", action: { app.navigation.open(.settings(.developer(.diagnostics))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Local Intelligence", subtitle: "On-device intelligence diagnostics", symbol: "brain", action: { app.navigation.open(.settings(.developer(.intelligence))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Modules", subtitle: "Bundled manifests", symbol: "shippingbox", action: { app.navigation.open(.settings(.developer(.modules))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Feature Flags", subtitle: "What this build includes", symbol: "flag", action: { app.navigation.open(.settings(.developer(.featureFlags))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Network", subtitle: "API host — tokens are never shown", symbol: "network", action: { app.navigation.open(.settings(.developer(.network))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Environment", subtitle: "Bundle, version and build", symbol: "info.circle", action: { app.navigation.open(.settings(.developer(.environment))) }, style: .settingsTile)
                    }
                }
            }
            .navigationTitle("Developer")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settings.developer")
        case .runtime, .diagnostics:
            RuntimeDiagnosticsView()
        case .intelligence:
            IntelligenceDiagnosticsView()
        case .dimon:
            DimonDevnetPanelView()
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
            SettingsScrollCanvas {
                SettingsGroup(title: "Bundled manifests", subtitle: "Code that ships inside this build. This is not your library — nothing here is installed by you.") {
                    if app.runtime.manifests.isEmpty {
                        Text("No bundled manifests in this build.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .padding(.vertical, ModulaSpacing.sm)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(app.runtime.manifests.enumerated()), id: \.element.id) { index, manifest in
                                LabeledContent(manifest.name, value: manifest.version)
                                    .frame(minHeight: 52)
                                if index < app.runtime.manifests.count - 1 { SettingsDivider() }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Developer Modules")
            .navigationBarTitleDisplayMode(.inline)
        case .network:
            SettingsScrollCanvas {
                SettingsGroup(title: "This build connects to") {
                    SettingsToggleCard {
                        LabeledContent("API host", value: apiHost)
                        Text("Tokens are never shown here.")
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Network")
            .navigationBarTitleDisplayMode(.inline)
        case .featureFlags:
            FeatureSettingsHost(route: .root)
        case .environment:
            SettingsScrollCanvas {
                SettingsGroup(title: "This build") {
                    SettingsToggleCard {
                        LabeledContent("Bundle", value: Bundle.main.bundleIdentifier ?? "—")
                        LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                        LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Environment")
            .navigationBarTitleDisplayMode(.inline)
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
    @State private var replayIntro = false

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

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    private var aboutHeroCard: some View {
        VStack(spacing: 12) {
            ModulaWordmark(height: 24)
            Text("Native intelligence and modular software.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                UIPasteboard.general.string = "modula \(appVersion) (\(appBuild))"
                HapticEngine.shared.play(.success)
            } label: {
                SettingsStatusPill(
                    text: "Version \(appVersion) · Build \(appBuild)",
                    symbol: "doc.on.doc",
                    tint: app.appearance.liveAccent
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy version \(appVersion) build \(appBuild)")
        }
        .padding(.vertical, 24)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .settingsThemeSurface(radius: 26, tint: app.appearance.liveAccent)
    }

    private var aboutForm: some View {
        SettingsScrollCanvas {
            switch route {
            case .root, .version:
                aboutHeroCard
                SettingsGroup(title: "This app", subtitle: "Tap the version pill above to copy it for support requests.") {
                    SettingsToggleCard {
                        LabeledContent("Version", value: appVersion)
                        SettingsDivider()
                        LabeledContent("Build", value: appBuild)
                        SettingsDivider()
                        LabeledContent("Name", value: "modula")
                    }
                }
                if route == .root {
                    SettingsGroup(title: "Introduction") {
                        VStack(spacing: 0) {
                            ModulaListRow(title: "Replay intro", subtitle: "Under ten seconds, skippable throughout", symbol: "play.rectangle.fill", action: { replayIntro = true }, style: .settingsTile)
                                .accessibilityIdentifier("settings.about.replayIntro")
                        }
                    }
                    AboutPerformanceSection()
                    SettingsGroup(title: "Legal", subtitle: "Both documents open natively inside modula and work offline.") {
                        VStack(spacing: 0) {
                            ModulaListRow(title: "Privacy Policy", subtitle: "What modula stores, and why", symbol: "hand.raised.fill", action: { app.navigation.open(.settings(.about(.privacy))) }, style: .settingsTile)
                            SettingsDivider()
                            ModulaListRow(title: "Terms of Service", subtitle: "The rules for using modula", symbol: "doc.text.fill", action: { app.navigation.open(.settings(.about(.terms))) }, style: .settingsTile)
                            SettingsDivider()
                            ModulaListRow(title: "Open-source licences", subtitle: "Third-party components", symbol: "doc.plaintext.fill", action: { app.navigation.open(.settings(.about(.licenses))) }, style: .settingsTile)
                        }
                    }
                    .foregroundStyle(.primary)
                    SettingsGroup(title: "Service") {
                        VStack(spacing: 0) {
                            ModulaListRow(title: "Service Status", subtitle: "Live health from modula’s servers", symbol: "waveform.path.ecg", action: { app.navigation.open(.settings(.help(.status))) }, style: .settingsTile)
                            SettingsDivider()
                            ModulaListRow(title: "What’s New", subtitle: "Highlights from recent updates", symbol: "sparkles", action: { app.navigation.open(.settings(.whatsNew(.root))) }, style: .settingsTile)
                            SettingsDivider()
                            ModulaListRow(title: "Help & Support", subtitle: "Guides and contact", symbol: "questionmark.circle.fill", action: { app.navigation.open(.settings(.help(.root))) }, style: .settingsTile)
                        }
                    }
                    .foregroundStyle(.primary)
                }
            case .licenses:
                SettingsHeroBanner(
                    title: "Open-source licences",
                    subtitle: "Third-party libraries and runtime components included in modula.",
                    symbol: "doc.plaintext.fill",
                    showsTitle: false
                )
                SettingsGroup(title: "Components", subtitle: "Each component is used under its upstream open-source licence. The modula application itself is proprietary.") {
                    SettingsToggleCard {
                        LabeledContent("React Native", value: "MIT")
                        SettingsDivider()
                        LabeledContent("Hermes", value: "MIT")
                        SettingsDivider()
                        LabeledContent("CocoaPods & Swift Packages", value: "Upstream")
                    }
                }
            case .privacy, .terms:
                EmptyView() // Rendered by LegalDocumentView above.
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle(route == .root ? "About" : route == .licenses ? "Licences" : settingsDisplayTitle(route.rawValue))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.about")
        .fullScreenCover(isPresented: $replayIntro) {
            CinematicIntroView { replayIntro = false }
        }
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
        // The shared Settings canvas, not a private ScrollView with its own
        // spacing and a 40 pt bottom that slid under the shell chrome. The
        // navigation bar already says Storage, so the page starts with the
        // measured ring instead of saying it again.
        SettingsScrollCanvas {
            if let usage {
                ringCard(usage)
            } else {
                ProgressView("Measuring storage…")
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: false)
            }
            if PremiumFeatureFlags.premiumEnabled() { premiumCard }
            quickActions
        }
        .modulaRefreshable { await refresh() }
        .onAppear { appeared = true }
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
                        Text("used by modula").font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(18)
                }
                .frame(width: 140, height: 140)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.9), value: appeared)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("modula uses \(fmt(u.totalBytes)) on this device")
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
                    Text("modula PREMIUM").font(.caption2.weight(.bold)).foregroundStyle(app.appearance.liveAccent)
                    Text("Premium, honestly labelled.").font(.headline)
                    Text("What is live today and what is only planned — no storage is added here.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
            Text("Manage space").font(.footnote.weight(.semibold)).foregroundStyle(Color.primary.opacity(0.8)).textCase(.uppercase).padding(.leading, 14).accessibilityAddTraits(.isHeader)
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
        // Was a bare `Section` inside the scroll canvas, so it drew with no
        // card, no insets and system header styling among glass groups.
        SettingsGroup(title: "Performance", subtitle: "Timings are measured on this device on the last launch, from process start, and stay on your phone.") {
          SettingsToggleCard {
            #if DEBUG
            LabeledContent("Build type", value: "Debug (slower)")
            #else
            LabeledContent("Build type", value: "Release (optimised)")
            #endif
            SettingsDivider()
            row("First frame", key: "modula.perf.firstFrame")
            SettingsDivider()
            row("Ready", key: "modula.perf.gateReady")
            SettingsDivider()
            row("Home feed", key: "modula.perf.firstFeedRow")
            if d.object(forKey: "modula.perf.launchFrames") != nil {
                let frames = d.integer(forKey: "modula.perf.launchFrames")
                let hitches = d.integer(forKey: "modula.perf.launchHitches")
                SettingsDivider()
                LabeledContent("Dropped frames (first 12 s)", value: "\(hitches) of \(frames)")
            }
            SettingsDivider()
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
                UIPasteboard.general.string = "modula \(version) (\(build)) · \(device.systemName) \(device.systemVersion)"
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
          }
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
        // Gated Money routes are never recorded, in any build: recents
        // cannot make the fresh gate read the host makes, so a recorded
        // Monetisation or Payouts title would resurface Money by name to
        // someone the gate hides (after one deep link, or an identity
        // switch). Dashboard insights and commerce invoices stay.
        guard route != .root, !MoneyGate.isGatedSettingsRoute(route),
              SettingsRegistry.destination(for: route) != nil else { return }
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
        let stored = UserDefaults.standard.stringArray(forKey: key) ?? []
        // Filter on load too, and prune what is stored: an earlier build
        // recorded gated Money routes, and they must not be offered back
        // by title or kept around to resurface later.
        let kept = stored.filter { path in
            guard case .settings(let route)? = RouteRegistry.parse(path) else { return true }
            return !MoneyGate.isGatedSettingsRoute(route)
        }
        if kept != stored {
            UserDefaults.standard.set(kept, forKey: key)
            let times = UserDefaults.standard.dictionary(forKey: key + ".times") as? [String: Double] ?? [:]
            UserDefaults.standard.set(times.filter { kept.contains($0.key) }, forKey: key + ".times")
        }
        return kept.compactMap { path in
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
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("Clear") {
                            SettingsRecents.clear()
                            withAnimation(reduceMotion ? nil : .snappy) { recents = [] }
                        }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("settings.recents.clear")
                    }
                    .padding(.horizontal, 4)
                    TelegramSettingsCard {
                        ForEach(Array(recents.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { TelegramDivider() }
                            ModulaListRow(title: item.title, symbol: item.symbol, action: {
                                app.navigation.open(.settings(item.route))
                            }, style: .telegram, value: SettingsRecents.openedLabel(item.route), tileTint: app.appearance.liveAccent)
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
/// plus a selection tick on a user flip. The tick lives in the control's own
/// binding setter (M01): SwiftUI calls it only for user interaction, so a
/// programmatic or server refresh of the bound value stays silent, and
/// `HapticEngine` applies the Settings haptics setting -- Off included.
struct SettingsAccentSwitch: View {
    let configuration: ToggleStyleConfiguration
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    private var userBinding: Binding<Bool> {
        Binding(
            get: { configuration.isOn },
            set: { newValue in
                let oldValue = configuration.isOn
                configuration.$isOn.wrappedValue = newValue
                if HapticGate.userToggleShouldTick(old: oldValue, new: newValue,
                                                    intensity: HapticEngine.shared.intensityProvider()) {
                    HapticEngine.shared.play(.selection)
                }
            }
        )
    }

    var body: some View {
        Toggle(isOn: userBinding) { configuration.label }
            .toggleStyle(.switch)
            .tint(app?.appearance.liveAccent ?? .accentColor)
    }
}


// MARK: - Device settings backup (local only)

/// Exports a small, typed ALLOWLIST of safe device preferences as a versioned .plist you can
/// save to Files, and restores one after showing exactly what will change.
///
/// Settings audit S01/S05 (2026-12-10): the previous version matched key PREFIXES against a
/// credential denylist, which swept in private activity — plaintext chat preview lines
/// (including decrypted E2EE text), message drafts, scheduled messages, browser history,
/// search recents, assistant context/notes, mood/habits, blocked words, account ids in key
/// names — and restore accepted any prefix-matching key, so a crafted file could inject
/// scheduled messages, disable E2EE maintenance or protections, empty chat locks, or forge
/// flags. That design is gone. There is now ONE schema, shared by export and restore:
///
/// - Only the fields named below can ever leave or enter the device. No prefixes, no denylist,
///   no stale keys, no account data, no content of any kind. Because nothing account-scoped
///   is in the file, restoring under a different account is safe by construction, and no
///   account identifier is embedded (embedding one was itself a leak).
/// - Privacy/security-affecting preferences are deliberately absent even though they are
///   device settings: default audience (a restore must never widen it), chat link previews,
///   keep-original-photo-data (location/camera metadata), include-handle-in-shares, and every
///   lock, protection, E2EE, extension and feature flag.
/// - Restore rejects, before writing anything: oversized files, anything but the current
///   format version (version 1 files are refused outright — they may contain private
///   activity), unknown top-level or value keys, wrong types (a plist integer is not a bool),
///   strings outside each field's known values, and numbers outside range.
/// - The user sees the full list of settings and values first. Applying captures the previous
///   values, verifies the read-back, and rolls everything back on any mismatch.
/// - Every field is read on demand through `ModulaPreferences` / `@AppStorage`, so there is no
///   cached singleton to overwrite a restore; the two UIKit-mirrored gestures are re-applied.
enum DeviceSettingsBackup {
    static let format = "modula.device-settings"
    static let currentVersion = 2
    /// The whole schema serialises to a few kilobytes; anything larger is not our file.
    static let maxBytes = 64 * 1024

    enum Kind: Sendable {
        case bool
        case choice(Set<String>)
        case number(ClosedRange<Double>)
    }

    struct Field: Sendable {
        let key: String
        let title: String
        let kind: Kind
    }

    enum Value: Equatable, Sendable {
        case bool(Bool)
        case string(String)
        case number(Double)

        var plist: Any {
            switch self {
            case .bool(let value): return value
            case .string(let value): return value
            case .number(let value): return value
            }
        }

        var display: String {
            switch self {
            case .bool(let on): return on ? "On" : "Off"
            case .number(let value): return value.formatted(.number.precision(.fractionLength(0...2))) + "×"
            case .string(let raw):
                let names = ["c": "Celsius", "f": "Fahrenheit", "heic": "HEIC", "jpeg": "JPEG",
                             "for-you": "For You", "zh-Hans": "Chinese (Simplified)", "zh-Hant": "Chinese (Traditional)"]
                return names[raw] ?? raw.replacingOccurrences(of: "-", with: " ").capitalized
            }
        }
    }

    struct Item: Identifiable, Equatable, Sendable {
        let key: String
        let title: String
        let value: Value
        var id: String { key }
    }

    /// A fully validated restore, shown to the user before anything is written.
    struct Plan: Identifiable, Sendable {
        let id = UUID()
        let exportedAt: Date?
        let items: [Item]
    }

    enum BackupError: Error, Equatable {
        case tooLarge
        case malformed
        case unsupportedVersion(Int)
        case unknownKey(String)
        case invalidValue(String)
        case applyFailed
        case nothingToExport

        var userMessage: String {
            switch self {
            case .unsupportedVersion(let version) where version < DeviceSettingsBackup.currentVersion:
                return "That file was made by an older modula and isn’t restored — older exports could contain private activity. Export again from the other phone."
            case .unsupportedVersion:
                return "That file was made by a newer modula than this one. Update modula here, then restore it."
            case .nothingToExport:
                return "There are no stored device preferences to export yet — change a setting first."
            case .tooLarge, .malformed, .unknownKey, .invalidValue:
                return "That file isn’t a valid modula Settings export. Nothing was changed."
            case .applyFailed:
                return "The restore didn’t take, so your settings were put back as they were."
            }
        }
    }

    private typealias K = ModulaPreferences.Key

    /// The one schema. Adding a field here is a privacy decision: it must be a safe device
    /// preference with a bounded set of values — never content, history, identity, a lock,
    /// a protection, or a flag.
    static let fields: [Field] = [
        Field(key: K.batteryDataSaver, title: "Data Saver", kind: .bool),
        Field(key: K.batteryPauseAutoplayOnLowPower, title: "Pause Autoplay in Low Power", kind: .bool),
        Field(key: K.batteryReduceMotionExtra, title: "Extra Motion Reduction", kind: .bool),
        Field(key: "settings.network.autoplayCellular", title: "Autoplay on Cellular", kind: .bool),
        Field(key: K.networkPreferWiFiUploads, title: "Prefer Wi‑Fi for Uploads", kind: .bool),
        Field(key: K.networkPreloadMedia, title: "Preload Media", kind: .bool),
        Field(key: K.mediaVideoQuality, title: "Video Quality", kind: .choice(["auto", "saver", "high"])),
        Field(key: K.mediaMuteStart, title: "Start Videos Muted", kind: .bool),
        Field(key: K.mediaHighResUploads, title: "High‑Resolution Uploads", kind: .bool),
        Field(key: K.audioAutoplayPreviews, title: "Autoplay Audio Previews", kind: .bool),
        Field(key: K.audioHapticOnPlay, title: "Haptic on Play", kind: .bool),
        Field(key: K.audioRaiseToListen, title: "Raise to Listen", kind: .bool),
        Field(key: K.audioVoicePlaybackSpeed, title: "Voice Message Speed", kind: .number(0.75...2.0)),
        Field(key: K.linksOpenInApp, title: "Open Links in App", kind: .bool),
        Field(key: K.chatsPreviewMedia, title: "Inline Media in Chats", kind: .bool),
        Field(key: K.chatsReadReceiptsDisplay, title: "Show Read Receipts", kind: .bool),
        Field(key: K.feedDefaultMode, title: "Home Feed Default", kind: .choice(["following", "for-you", "modules"])),
        Field(key: K.feedMediaOnly, title: "Media‑Only Feed", kind: .bool),
        Field(key: K.feedHideModulePosts, title: "Hide Module Posts", kind: .bool),
        Field(key: K.feedShowReplies, title: "Show Reply Threads", kind: .bool),
        Field(key: K.finderIncludeModules, title: "Search Includes Modules", kind: .bool),
        Field(key: K.finderPeopleFirst, title: "People First in Search", kind: .bool),
        Field(key: K.focusHideBadges, title: "Hide Badges in Focus", kind: .bool),
        Field(key: K.focusDimActivity, title: "Dim Activity in Focus", kind: .bool),
        Field(key: K.focusAllowMentions, title: "Allow Mentions in Focus", kind: .bool),
        Field(key: K.gesturesDoubleTapLike, title: "Double‑Tap to Like", kind: .bool),
        Field(key: K.gesturesEdgeBack, title: "Edge Swipe to Go Back", kind: .bool),
        Field(key: K.gesturesPostSwipeActions, title: "Swipe Posts to Save or Share", kind: .bool),
        Field(key: K.gesturesShakeUndo, title: "Shake to Undo", kind: .bool),
        Field(key: K.gesturesSwipeReply, title: "Swipe to Reply", kind: .bool),
        Field(key: K.keyboardCapsLock, title: "Auto‑Capitalise", kind: .bool),
        Field(key: K.keyboardPeriodShortcut, title: "Autocorrect", kind: .bool),
        Field(key: K.modulaKeyboard, title: "modula Keyboard", kind: .bool),
        Field(key: K.keyboardLanguage, title: "Keyboard Language", kind: .choice(["en", "ro"])),
        Field(key: K.languageTranslationHints, title: "Translation Hints", kind: .bool),
        Field(key: K.translateShowButton, title: "Show Translate Button", kind: .bool),
        Field(key: K.translateAutoDetect, title: "Detect Language", kind: .bool),
        Field(key: K.translateTarget, title: "Translate To",
              kind: .choice(["system", "original", "en", "fr", "de", "es", "it", "pt", "nl", "pl", "tr",
                             "ru", "uk", "ar", "hi", "ja", "ko", "zh-Hans", "zh-Hant", "id", "th", "vi"])),
        Field(key: K.personalisationCaptionSize, title: "Caption Size", kind: .choice(["compact", "standard", "comfortable"])),
        Field(key: K.personalisationModuleSuggestions, title: "Module Suggestions", kind: .bool),
        Field(key: K.personalisationSuggestedPeople, title: "Suggested People", kind: .bool),
        Field(key: K.photosAutoSaveStories, title: "Offer to Save Stories", kind: .bool),
        Field(key: K.photosLimitedLibraryHint, title: "Explain Limited Library", kind: .bool),
        Field(key: K.cameraGrid, title: "Camera Grid", kind: .bool),
        Field(key: K.cameraMirrorFront, title: "Mirror Front Camera", kind: .bool),
        Field(key: K.cameraSaveCapture, title: "Save Captures to Photos", kind: .bool),
        Field(key: K.cameraFormat, title: "Capture Format", kind: .choice(["heic", "jpeg"])),
        Field(key: K.sharingCopyAsLink, title: "Copy as Link", kind: .bool),
        Field(key: K.sharingPreferNativeSheet, title: "Use the System Share Sheet", kind: .bool),
        Field(key: K.timeRelative, title: "Relative Timestamps", kind: .bool),
        Field(key: K.timeUse24h, title: "24‑Hour Clock", kind: .bool),
        Field(key: K.unitsDistance, title: "Distance Units", kind: .choice(["metric", "imperial"])),
        Field(key: K.unitsTemperature, title: "Temperature Units", kind: .choice(["c", "f"])),
        Field(key: K.creatorShowInsightsHint, title: "Insights Hint", kind: .bool),
    ]

    private static var fieldsByKey: [String: Field] {
        Dictionary(uniqueKeysWithValues: fields.map { ($0.key, $0) })
    }

    /// Strict type check against the schema. A plist integer bridges to NSNumber just like a
    /// bool does, so bools are identified by Core Foundation type, never by `as? Bool`.
    static func validated(_ raw: Any, for field: Field) -> Value? {
        switch field.kind {
        case .bool:
            guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
            return .bool(number.boolValue)
        case .choice(let allowed):
            guard let string = raw as? String, allowed.contains(string) else { return nil }
            return .string(string)
        case .number(let range):
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let value = number.doubleValue
            guard value.isFinite, range.contains(value) else { return nil }
            return .number(value)
        }
    }

    /// Only schema fields that are actually stored and still valid. A corrupt stored value is
    /// left out rather than exported.
    static func snapshot(_ defaults: UserDefaults = .standard) -> [Item] {
        fields.compactMap { field in
            guard let raw = defaults.object(forKey: field.key),
                  let value = validated(raw, for: field) else { return nil }
            return Item(key: field.key, title: field.title, value: value)
        }
    }

    static func exportData(_ defaults: UserDefaults = .standard, now: Date = Date()) throws -> (data: Data, count: Int) {
        let items = snapshot(defaults)
        // A zero-value file would be rejected by restore as malformed; say so here.
        guard !items.isEmpty else { throw BackupError.nothingToExport }
        let values = Dictionary(uniqueKeysWithValues: items.map { ($0.key, $0.value.plist) })
        let payload: [String: Any] = ["format": format, "version": currentVersion, "exportedAt": now, "values": values]
        return (try PropertyListSerialization.data(fromPropertyList: payload, format: .xml, options: 0), items.count)
    }

    /// Written with complete file protection into a one-off temporary directory; the caller
    /// discards it as soon as the share sheet finishes, so no copy lingers in the container.
    static func exportFile() throws -> (url: URL, count: Int) {
        let export = try exportData()
        let day = Date().formatted(.iso8601.year().month().day())
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("modula-settings-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("Modula Settings \(day).plist")
        do {
            try export.data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        return (url, export.count)
    }

    static func discardExport(at url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// Validates the WHOLE file before anything is written. Any problem rejects the file.
    static func plan(from data: Data) throws -> Plan {
        guard data.count <= maxBytes else { throw BackupError.tooLarge }
        guard let parsed = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let root = parsed as? [String: Any],
              root["format"] as? String == format else { throw BackupError.malformed }
        guard Set(root.keys).isSubset(of: ["format", "version", "exportedAt", "values"]) else {
            throw BackupError.malformed
        }
        guard let versionNumber = root["version"] as? NSNumber,
              CFGetTypeID(versionNumber) != CFBooleanGetTypeID(),
              versionNumber.doubleValue == Double(versionNumber.intValue) else { throw BackupError.malformed }
        guard versionNumber.intValue == currentVersion else {
            throw BackupError.unsupportedVersion(versionNumber.intValue)
        }
        if let exportedAt = root["exportedAt"], !(exportedAt is Date) { throw BackupError.malformed }
        guard let values = root["values"] as? [String: Any], !values.isEmpty,
              values.count <= fields.count else { throw BackupError.malformed }
        let byKey = fieldsByKey
        var items: [Item] = []
        for key in values.keys.sorted() {
            guard let field = byKey[key] else { throw BackupError.unknownKey(key) }
            guard let raw = values[key], let value = validated(raw, for: field) else {
                throw BackupError.invalidValue(key)
            }
            items.append(Item(key: field.key, title: field.title, value: value))
        }
        // Schema order, so the preview reads like Settings rather than alphabet soup.
        let order = Dictionary(uniqueKeysWithValues: fields.enumerated().map { ($0.element.key, $0.offset) })
        items.sort { (order[$0.key] ?? 0) < (order[$1.key] ?? 0) }
        return Plan(exportedAt: root["exportedAt"] as? Date, items: items)
    }

    static func plan(from url: URL) throws -> Plan {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Refuse on size before reading the file into memory where the size is known.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes {
            throw BackupError.tooLarge
        }
        guard let data = try? Data(contentsOf: url) else { throw BackupError.malformed }
        return try plan(from: data)
    }

    /// Applies a validated plan: only the listed settings change, everything else on this
    /// phone stays. Previous values are captured first and put back if the read-back of any
    /// field does not match, so a restore is all-or-nothing. `write` is a test seam for the
    /// rollback path; production always writes through UserDefaults.
    @MainActor
    @discardableResult
    static func apply(_ plan: Plan, into defaults: UserDefaults = .standard,
                      write: ((UserDefaults, String, Any) -> Void)? = nil) throws -> Int {
        let previous: [(key: String, raw: Any?)] = plan.items.map { ($0.key, defaults.object(forKey: $0.key)) }
        for item in plan.items {
            if let write { write(defaults, item.key, item.value.plist) }
            else { defaults.set(item.value.plist, forKey: item.key) }
        }
        let byKey = fieldsByKey
        let verified = plan.items.allSatisfy { item in
            guard let field = byKey[item.key], let raw = defaults.object(forKey: item.key) else { return false }
            return validated(raw, for: field) == item.value
        }
        guard verified else {
            for entry in previous {
                if let raw = entry.raw { defaults.set(raw, forKey: entry.key) }
                else { defaults.removeObject(forKey: entry.key) }
            }
            throw BackupError.applyFailed
        }
        // The only cached mirrors of these fields are the two UIKit gestures.
        if defaults === UserDefaults.standard { ModulaRuntimePreferences.apply() }
        return plan.items.count
    }
}

struct DeviceSettingsBackupGroup: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    @State private var importing = false
    @State private var pendingPlan: DeviceSettingsBackup.Plan?
    @State private var status: String?
    @State private var keyCount = DeviceSettingsBackup.snapshot().count

    var body: some View {
        SettingsGroup(title: "This device", subtitle: "Safe device preferences only — never messages, drafts, history, or account data. Stays on your phone unless you share the file.") {
            VStack(spacing: 0) {
                ModulaListRow(title: "Export Device Settings", subtitle: keyCount == 0 ? "No stored preferences yet" : "\(keyCount) preferences · .plist file", symbol: "square.and.arrow.up.on.square", action: {
                    do {
                        let file = try DeviceSettingsBackup.exportFile()
                        HapticEngine.shared.play(.success)
                        PostSharing.presentSystemSheet(items: [file.url]) {
                            DeviceSettingsBackup.discardExport(at: file.url)
                        }
                        withAnimation(motionPolicy.animation(.snappy)) { status = "Exported \(file.count) preferences." }
                    } catch let error as DeviceSettingsBackup.BackupError {
                        HapticEngine.shared.play(.failure)
                        withAnimation(motionPolicy.animation(.snappy)) { status = error.userMessage }
                    } catch {
                        HapticEngine.shared.play(.failure)
                        withAnimation(motionPolicy.animation(.snappy)) { status = "Couldn’t create the export." }
                    }
                }, style: .settingsTile)
                .accessibilityIdentifier("settings.deviceBackup.export")
                SettingsDivider()
                ModulaListRow(title: "Restore Device Settings", subtitle: "See exactly what will change first", symbol: "square.and.arrow.down.on.square", action: {
                    importing = true
                }, style: .settingsTile)
                .accessibilityIdentifier("settings.deviceBackup.restore")
                if let status {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .transition(motionPolicy.transition(.opacity.combined(with: .move(edge: .top))))
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .xml]) { result in
            guard case .success(let url) = result else { return }
            do {
                pendingPlan = try DeviceSettingsBackup.plan(from: url)
            } catch let error as DeviceSettingsBackup.BackupError {
                HapticEngine.shared.play(.failure)
                withAnimation(motionPolicy.animation(.snappy)) { status = error.userMessage }
            } catch {
                HapticEngine.shared.play(.failure)
                withAnimation(motionPolicy.animation(.snappy)) { status = "That file isn’t a valid modula Settings export. Nothing was changed." }
            }
        }
        .sheet(item: $pendingPlan) { plan in
            Group {
                ModulaSheet(sizing: .form) {
                    DeviceSettingsRestorePreview(plan: plan) {
                        do {
                            let count = try DeviceSettingsBackup.apply(plan)
                            HapticEngine.shared.play(.success)
                            withAnimation(motionPolicy.animation(.snappy)) { status = "Restored \(count) preferences." }
                            keyCount = DeviceSettingsBackup.snapshot().count
                        } catch let error as DeviceSettingsBackup.BackupError {
                            HapticEngine.shared.play(.failure)
                            withAnimation(motionPolicy.animation(.snappy)) { status = error.userMessage }
                        } catch {
                            HapticEngine.shared.play(.failure)
                            withAnimation(motionPolicy.animation(.snappy)) { status = "The restore didn’t take, so your settings were put back as they were." }
                        }
                        pendingPlan = nil
                    }
                }
                }
            }
            .modulaSheetStyle()
    }
}

/// The restore preview: every setting in the file and the value it will take, before any
/// write happens. Only these change — account, messages, posts, locks and protections are
/// not in the file at all.
private struct DeviceSettingsRestorePreview: View {
    let plan: DeviceSettingsBackup.Plan
    let restore: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsScrollCanvas {
                SettingsGroup(
                    title: plan.exportedAt.map { "Exported \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "In this file",
                    subtitle: "Only these \(plan.items.count) device preferences change. Your account, messages, posts, locks and privacy protections aren’t in the file and aren’t touched."
                ) {
                    VStack(spacing: 0) {
                        ForEach(Array(plan.items.enumerated()), id: \.element.id) { index, item in
                            LabeledContent(item.title, value: item.value.display)
                                .frame(minHeight: 52)
                            if index < plan.items.count - 1 { SettingsDivider() }
                        }
                    }
                }
            }
            .navigationTitle("Restore Device Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Restore") { restore() }
                        .accessibilityIdentifier("settings.deviceBackup.confirmRestore")
                }
            }
        }
        .accessibilityIdentifier("settings.deviceBackup.preview")
    }
}
// MARK: - Module Extensions (composer panel tabs)

/// Extensions section on the Modules screen (settings audit §11.1, panel
/// survey §7.5): composer panel extensions from installed modules (browser
/// extensions stay in Links, where main already homes them). Per-account state is the source of truth: the
/// panel rows come from `GET /v1/modules/contributions` via
/// `PanelExtensionFeedStore`, and the on/off switch is the
/// per-contribution toggle (server D6/S3): one tab off while its module
/// stays on, keyed by account + module + contribution key.
struct ModuleExtensionsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var feed = PanelExtensionFeedStore.shared
    @State private var mutatingIDs: Set<String> = []
    @State private var loadFailed = false
    @State private var loading = true

    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "Panel extensions",
                          subtitle: "Each tab has its own switch; turning one off leaves its module on. Browser extensions live in Links.") {
                VStack(alignment: .leading, spacing: 12) {
                    if loading, feed.panelContributions.isEmpty {
                        ProgressView("Loading extensions…")
                    } else if feed.panelContributions.isEmpty {
                        if loadFailed {
                            Text("Couldn’t load extensions. Nothing here is guessed — try again when you are back online.")
                                .foregroundStyle(.secondary)
                            Button("Retry") { Task { await refresh() } }
                        } else {
                            Text("No extensions yet — installed modules can add tabs to the composer panel.")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(feed.panelContributions, id: \.extensionID) { contribution in
                            panelRow(contribution)
                        }
                        if loadFailed {
                            Text("Showing the last list that loaded; the latest check didn’t reach the server.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Retry") { Task { await refresh() } }
                        }
                    }
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .navigationTitle("Extensions")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.modules.extensions")
        .task { await refresh() }
    }

    @ViewBuilder
    private func panelRow(_ contribution: ModuleContribution) -> some View {
        let isOn = contribution.enabled
        let isBusy = mutatingIDs.contains(contribution.extensionID)
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: Binding(
                get: { isOn },
                set: { _ in
                    HapticEngine.shared.play(.selection)
                    Task { await setContributionEnabled(contribution, enabled: !isOn) }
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
            .disabled(isBusy)
            Text(capabilitiesLine(contribution))
                .font(.caption)
                .foregroundStyle(.secondary)
            if let hidden = hiddenLine(contribution) {
                Text(hidden)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Why a tab is hidden, in the server's own terms. Only an installation
    /// that is exactly enabled can show a tab; a missing status is never
    /// guessed into "off", and other states (quarantined, failed, updating)
    /// are not dressed up as a simple switch either.
    private func hiddenLine(_ contribution: ModuleContribution) -> String? {
        switch contribution.installationStatus {
        case "enabled": return nil
        case "disabled", "installedDisabled":
            return "Its module is off, so this tab stays hidden until the module is on."
        case nil:
            return "modula couldn’t confirm its module is on, so this tab stays hidden."
        default:
            return "Its module isn’t on, so this tab stays hidden."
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
        loading = true
        defer { loading = false }
        do {
            try await feed.refresh(client: app.client)
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }

    private func setContributionEnabled(_ contribution: ModuleContribution, enabled: Bool) async {
        guard !mutatingIDs.contains(contribution.extensionID) else { return }
        mutatingIDs.insert(contribution.extensionID)
        defer { mutatingIDs.remove(contribution.extensionID) }
        do {
            try await app.client.setContributionEnabled(moduleID: contribution.moduleId,
                                                        contributionKey: contribution.id,
                                                        enabled: enabled)
        } catch {
            // The refresh below restores the toggle to server state.
        }
        await refresh()
    }
}
