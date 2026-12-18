import SwiftUI
import UIKit

struct SettingsGroup<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    /// Search anchor for this group; it lands on the heading itself, so
    /// VoiceOver reads the group name rather than an unlabelled container.
    var anchor: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title).font(.footnote.weight(.semibold)).tracking(0.4).foregroundStyle(.secondary)
                    .textCase(.uppercase).padding(.leading, 14)
                    // M05: a real heading, so the VoiceOver Headings rotor can
                    // move group to group on a long Settings page. Find 802
                    // adds the level the trait alone never carried.
                    .modulaHeading()
                    .settingsAnchor(ifPresent: anchor)
            }
            SettingsGlassCard { content }
                .environment(\.settingsInsideCard, true)
            // iOS-style footer, only when a page supplies one.
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.caption).foregroundStyle(Color.primary.opacity(0.7)).padding(.horizontal, 14)
            }
        }
    }
}

/// Card of toggle / picker rows. Replaces `Form {}.scrollDisabled(true)
/// .frame(minHeight:)` nested inside a ScrollView, which clipped rows at
/// large text sizes and drew a second grouped background.
struct SettingsToggleCard<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(AppEnvironment.self) private var app
    @Environment(\.settingsInsideCard) private var insideCard
    @AppStorage("settings.accessibility.passengerCalm") private var passengerCalm = false

    var body: some View {
        Group {
            if insideCard {
                // Already inside a SettingsGroup card: plain rows, not a second bordered card.
                rows
            } else {
                SettingsGlassCard { rows }
            }
        }
        // Switches always use the shared accent style (a plain .switch here dropped the accent).
        .toggleStyle(SettingsHapticToggleStyle())
        .tint(.primary)
    }

    /// 52pt rows (62 in Passenger Calm, find 516); dividers stay hairlines
    /// (the minHeight used to apply to each divider too, which spaced
    /// Push › Notify me about rows ~110pt apart).
    /// Find 666: the card reads its resolved composition as a whole, so a
    /// conditional row that resolved away cannot leave a stray divider at
    /// an edge or doubled against its neighbour. Bounded Settings cards
    /// only; never a lazy list, and no business logic hides here.
    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { subviews in
                let kept = SettingsCardComposition.keptIndices(
                    isDivider: subviews.map { $0.containerValues.settingsIsDivider })
                ForEach(kept.map { subviews[$0] }) { row in
                    if row.containerValues.settingsIsDivider {
                        row
                    } else {
                        row.frame(maxWidth: .infinity,
                                  minHeight: ModulaPassengerCalm.settingsRowMinHeight(enabled: passengerCalm),
                                  alignment: .leading)
                    }
                }
            }
        }
    }
}

/// Find 666, pure: which resolved subviews a Settings card keeps. Rows
/// always; a divider only between two rows, never leading, trailing or
/// doubled.
enum SettingsCardComposition {
    static func keptIndices(isDivider: [Bool]) -> [Int] {
        var kept: [Int] = []
        for (index, divider) in isDivider.enumerated() {
            if !divider {
                kept.append(index)
            } else if let last = kept.last, !isDivider[last],
                      isDivider[(index + 1)...].contains(false) {
                kept.append(index)
            }
        }
        return kept
    }
}

private struct SettingsInsideCardKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True inside a `SettingsGroup` card, so nested cards render flat.
    var settingsInsideCard: Bool {
        get { self[SettingsInsideCardKey.self] }
        set { self[SettingsInsideCardKey.self] = newValue }
    }
}

struct SettingsDivider: View {
    var body: some View { Divider().padding(.leading, ModulaLayout.iconRowTextInset).containerValue(\.settingsIsDivider, true) }
}

extension ContainerValues {
    /// Marks `SettingsDivider` so card layouts don't give it a row's minimum height.
    @Entry var settingsIsDivider: Bool = false
}

/// Round 23: was a pass-through wrapper view; now the same type as `SettingsTileRow` (same arguments).
typealias SettingsNavigationRow = SettingsTileRow

struct SettingsRouteView: View {
    let route: SettingsRoute

    var body: some View {
        SettingsDestinationHost(route: route)
    }
}

// MARK: - S12 root summaries (Battery & Data, bonded companion)

/// One name for the folded battery, data and network page, used by the
/// Settings root and the page itself. The registry already calls it
/// "Battery & Data"; the root used to say "Power Saving" and show Data
/// Saver's value, and the page called itself "Battery & Network", so one
/// destination had three names and the root value belonged to a different
/// control. The two switches are independent (the Low Power pause defaults
/// on, Data Saver off), so the summary names each one rather than folding
/// them into a single On or Off.
enum SettingsBatteryDataSummary {
    static let title = "Battery & Data"

    static func subtitle(dataSaver: Bool, pauseAutoplayOnLowPower: Bool) -> String {
        "Data saver \(dataSaver ? "on" : "off") · Low Power pause \(pauseAutoplayOnLowPower ? "on" : "off")"
    }
}

/// What the Settings companion card may show. The card is about the acting
/// identity's bonded Personal Moliboo (the server Genesis record), never
/// the composer mascot: it used to read the composer kind, default to Pip,
/// and put that name under "YOUR COMPANION" while the art fell back to Pip
/// again for a premium kind without entitlement, so name and face could
/// disagree and neither was the bonded Moliboo.
struct SettingsCompanionCardPresentation: Equatable {
    enum Action: Equatable { case signIn, retry, openMoliboo }

    var eyebrow: String
    var title: String
    var subtitle: String
    /// The companion's own DNA, the only face this card may draw. A
    /// Genesis Personal is not a canon character: even if a record
    /// ever carried a character key, no canon face may stand in (A0).
    var dna: MolibooGenesisDNA?
    /// The companion's DNA palette, in server order, malformed values
    /// dropped. Empty when the record carries no palette: no colour is
    /// invented for it.
    var dnaPalette: [MolibooRGB]
    var action: Action

    var accessibilityHint: String {
        switch action {
        case .signIn: "Opens sign in"
        case .retry: "Tries loading your companion again"
        case .openMoliboo: "Opens Moliboo"
        }
    }
}

enum SettingsCompanionCard {
    /// Resolves the card from the acting identity and that identity's
    /// Genesis store. A store for any other account is ignored whole, so
    /// a switch can never show the previous identity's companion while
    /// the new one loads. A companion already loaded for this identity
    /// stays on the card through a refresh or a failed refresh: it is the
    /// last real record, and blanking it would be less true, not more.
    static func presentation(
        accountID: String?,
        storeAccountID: String?,
        phase: MolibooGenesisLoadPhase?,
        companion: MolibooGenesisCompanion?
    ) -> SettingsCompanionCardPresentation {
        func plain(_ subtitle: String, _ action: SettingsCompanionCardPresentation.Action)
            -> SettingsCompanionCardPresentation {
            SettingsCompanionCardPresentation(
                eyebrow: "MOLIBOO", title: "Your Moliboo", subtitle: subtitle,
                dna: nil, dnaPalette: [], action: action)
        }
        guard let accountID, !accountID.isEmpty else {
            return plain("Sign in to meet your companion", .signIn)
        }
        guard storeAccountID == accountID, let phase else {
            return plain("Loading your companion…", .openMoliboo)
        }
        if let companion {
            let dna = companion.dna
            return SettingsCompanionCardPresentation(
                eyebrow: "MOLIBOO · YOUR COMPANION",
                title: companion.displayName,
                subtitle: companion.isNamed
                    ? "\(companion.displayFamilyLabel) · Studio and sounds"
                    : "Not named yet · Meet them in Moliboo",
                // DNA alone decides the face; a character key, if one
                // ever appears, is never drawn, and the DNA body word is
                // a form, not the canon character of that name.
                dna: dna,
                dnaPalette: [dna?.palettePrimary, dna?.paletteSecondary, dna?.paletteAccent]
                    .compactMap { MolibooRGB(hex: $0) },
                action: .openMoliboo)
        }
        switch phase {
        case .idle, .loading:
            return plain("Loading your companion…", .openMoliboo)
        case .failed:
            return plain("Couldn’t load your companion · Tap to try again", .retry)
        case .notBorn, .loaded:
            return plain("Not born yet", .openMoliboo)
        }
    }
}

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var query = ""
    /// What the results list actually searches for: `query` debounced by
    /// ~150 ms so a fast typist doesn't re-scan the registry per keystroke.
    @State private var debouncedQuery = ""
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var searchPresented = false
    #if DEBUG
    @State private var debugScroll = ScrollPosition(edge: .top)
    #endif
    @State private var showsQR = false
    @State private var intelligenceStatus = "Checking local providers"
    @State private var showsPrivacyDashboard = false
    @State private var showsFinance = false
    /// Route the Finance sheet asked for, opened only after it dismisses.
    @State private var financePendingRoute: AppRoute?
    @State private var showsProfiles = false
    @State private var showsIdentities = false
    /// Pack 3.5.2: sign out asks first — the root sign-out row only arms this.
    @State private var confirmSignOut = false
    /// Round 47: "Changed by you": how many device settings differ from their defaults.
    @State private var changedCount = 0
    @State private var showsChanged = false
    /// Grouped results cached per debounced query, so a body pass never
    /// re-searches and re-groups the registry.
    @State private var searchGroups: [(category: String, items: [SettingsSearchItem])] = []
    @AppStorage("settings.battery.dataSaver") private var dataSaver = false
    @AppStorage("settings.battery.pauseAutoplayOnLowPower") private var pauseAutoplay = true
    @AppStorage("settings.audio.hapticOnPlay") private var hapticOnPlay = true
    @AppStorage("settings.sharing.preferNativeSheet") private var preferNativeShare = true
    @AppStorage("settings.focus.dimActivity") private var dimActivity = true
    @AppStorage("settings.focus.hideBadges") private var hideBadges = false
    @AppStorage("settings.focus.allowMentions") private var allowMentions = true
    @AppStorage("settings.feed.defaultMode") private var feedMode = "following"
    /// S12: the acting identity's Genesis store, loaded the same way World
    /// loads it. Replaced whole on an identity switch; the card also
    /// checks the store's account before showing anything from it.
    @State private var genesisStore: MolibooGenesisStore?

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        // One flow (2026-12-14, Andrei's video). This root used to hold
        // the scroll offset and the avatar's global frame in @State, so
        // every scroll frame re-ran the whole body; a large in-content
        // "Settings" snapped off at 55% collapse while the bar's own
        // "Settings" title and a principal identity name fought for the
        // same slot; the avatar flew to the Dynamic Island as a second
        // copy of itself; and the edge blur held full strength over
        // only 45% of its height, so its ramp was already fading
        // through the navigation bar and the search capsule — the
        // double text and the cover ghosting under Search. Now nothing
        // here reads the scroll at all: one inline title that never
        // changes, the same bar every leaf page has, a pinned search
        // capsule the scroll is inset for, and a blur measured to stay
        // solid behind the whole chrome and fade only below it.
        SettingsScrollCanvas {
            settingsCanvasContent
        }
        .modifier(SettingsTopEdgeEffectHidden())
        .overlay(alignment: .top) {
            let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
            ModulaEdgeBlur(
                edge: .top,
                extendsIntoSafeArea: false,
                solid: SettingsTopBlur.solidFraction(safeTop: safeTop),
                reduceTransparency: reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
            )
            .frame(height: SettingsTopBlur.totalHeight(safeTop: safeTop))
            .ignoresSafeArea(edges: .top)
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showsQR = true } label: { Image(systemName: "qrcode") }
                    .accessibilityLabel("My QR code")
            }
            // No toolbar search icon: the pinned search bar is the one search affordance.
        }
        .sheet(isPresented: $showsChanged, onDismiss: refreshChangedCount) {
            // Shared-sheet step 5.
            ModulaSheet(sizing: .form) {
                SettingsChangedDefaultsSheet()
            }
            .modulaSheetStyle()
        }
        .onAppear {
            refreshChangedCount()
            // Returning from Moliboo may mean a rename: re-read the record
            // rather than keep showing the name this view first loaded.
            Task { @MainActor in await loadCompanion() }
        }
        .task(id: app.auth.account?.accountId) { await loadCompanion() }
        .sheet(isPresented: $showsProfiles) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        ProfileProfilesView()
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsIdentities) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        IdentitiesView()
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsFinance, onDismiss: {
            if let route = financePendingRoute { financePendingRoute = nil; app.navigation.open(route) }
        }) {
            ModulaSheet(sizing: .form) {
                FinanceDiscoverySheet { route in financePendingRoute = route; showsFinance = false }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsPrivacyDashboard) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    SettingsPrivacyDashboard()
                }
            }
            .modulaSheetStyle()
        }
        .fullScreenCover(isPresented: $showsQR) {
            SettingsQRModal { showsQR = false }
                .modulaPullDownToDismiss { showsQR = false }
                .transition(.scale)
        }
        // Liquid Glass search capsule pinned under the nav bar (replaces the system `.searchable`
        // field, which rendered as a flat grey rounded rect). Same query → same results.
        .modifier(SettingsSearchBarPlacement(query: $query, presented: $searchPresented, onSubmit: openTopResult))
        .onChange(of: query) { _, q in
            if !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { ModulaTips.settingsSearched() }
            scheduleSearchDebounce()
        }
        .onChange(of: debouncedQuery) { _, q in searchGroups = groupedSearchItems(for: q) }
        .task {
            ModulaTips.settingsOpened()
            await refreshIntelligenceStatus()
            guard app.auth.account != nil else { return }
            await app.profile.loadIfNeeded(
                .me,
                handleHint: nil,
                accountHandle: app.auth.account?.primaryHandle,
                catalogue: app.catalogue.products
            )
        }
        #if DEBUG
        // Screenshot hooks: `--debug-settings-query <text>` prefills search,
        // `--debug-settings-scroll <y>` parks the page at an offset.
        .scrollPosition($debugScroll)
        .task {
            let args = ProcessInfo.processInfo.arguments
            func value(_ flag: String) -> String? {
                guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
                return args[i + 1]
            }
            try? await Task.sleep(for: .seconds(1))
            if let q = value("--debug-settings-query") { query = q }
            if let y = value("--debug-settings-scroll").flatMap(Double.init) { debugScroll.scrollTo(y: y) }
        }
        #endif
        .accessibilityIdentifier("settings.root")
    }

    // Build repair: the canvas content is split into opaque ViewBuilder
    // stages because the compiler could not type-check the whole body
    // expression in reasonable time. Same views, same order; ViewBuilder
    // stages keep the LazyVStack children flat.
    @ViewBuilder
    private var settingsCanvasContent: some View {
        if isSearching {
            settingsSearchResults
        } else if searchPresented {
            suggestedSearches
        } else {
            settingsHomeTop
            settingsHomeMiddle
            settingsHomeBottom
        }
    }

    @ViewBuilder
    private var settingsSearchResults: some View {
                    // Atlas v5 09.002: grouped matches, each with its breadcrumb; unavailable
                    // destinations say so instead of looking like working settings.
                    // Speed: one registry search per render (it ran twice: once for isEmpty, once to group).
                    let groups: [(category: String, items: [SettingsSearchItem])] = searchGroups
                    if groups.isEmpty {
                        SettingsGroup(title: "Results") {
                            ModulaEmptyState(title: "No settings for “\(debouncedQuery)”", message: "Try a broader word, like privacy or theme.", symbol: "magnifyingglass")
                                .frame(minHeight: 220)
                            SettingsDidYouMean(query: query) { query = $0 }
                        }
                    } else {
                        let totalResults = groups.reduce(0) { $0 + $1.items.count }
                        let values = searchValues // find 63: read once per render, not per row
                        Text("\(totalResults) result\(totalResults == 1 ? "" : "s")")
                            .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                            .accessibilityIdentifier("settings.search.count")
                        ForEach(groups, id: \.category) { group in
                            SettingsGroup(title: group.category) {
                                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                    SettingsTileRow(title: item.title, subtitle: searchSubtitle(item, category: group.category, values: values), symbol: item.symbol, highlight: query) {
                                        SettingsRecentSearches.add(query)
                                        openSearchResult(item)
                                    }
                                    if index < group.items.count - 1 { SettingsDivider() }
                                }
                            }
                        }
                    }
    }

    @ViewBuilder
    private var settingsHomeTop: some View {
                    settingsHeader

                    ModulaTipView(tip: SettingsSearchTip())

                    if identityAvatarURL == nil, app.auth.account != nil {
                        SettingsGroup(title: "") {
                            SettingsTileRow(title: "Set identity photo", symbol: "camera.fill") { openProfileEdit() }
                        }
                    }

                    // Atlas v5 08.01 / 09.001: one pinned 2D Moliboo feature card, launch shortcuts,
                    // then the numbered categories, each destination listed once.
                    molibooHero

                    SettingsGroup(title: "Account & Membership") {
                        SettingsTileRow(title: "Account", symbol: "person.fill") { app.navigation.open(.settings(.account(.root))) }
                        SettingsTileRow(title: "Arrangements", subtitle: "Setups you can switch, export and fork", symbol: "square.grid.2x2") { showsProfiles = true }
                        SettingsTileRow(title: "Identities", subtitle: "Company identities you own and their transfers", value: app.identities.incomingPendingCount > 0 ? "\(app.identities.incomingPendingCount) incoming" : nil, symbol: "person.2.badge.gearshape") { showsIdentities = true }
                        SettingsDivider()
                        SettingsTileRow(title: "Insights", subtitle: "How your posts are doing", symbol: "chart.line.uptrend.xyaxis") {
                            app.navigation.open(.settings(.creator(.insights)))
                        }
                        if PremiumFeatureFlags.premiumEnabled() {
                            SettingsDivider()
                            SettingsTileRow(title: "Modula Premium", value: PremiumEntitlementStore.shared.plan.shortTitle, symbol: "sun.horizon.fill") {
                                app.navigation.open(.settings(.premium(.root)))
                            }
                            .accessibilityIdentifier("settings.premium")
                        }
                        SettingsDivider()
                        SettingsTileRow(title: "Verification", symbol: "checkmark.seal.fill") {
                            app.navigation.open(.settings(.verification))
                        }
                        .accessibilityIdentifier("settings.verification.open")
                    }

                    if query.isEmpty { SettingsRecentsCard() }

                    SettingsGroup(title: "Appearance & Accessibility") {
                            // A plain row into the Appearance page (the inline preview block is gone).
                            SettingsTileRow(title: "Appearance", value: themeValue, symbol: "paintbrush.fill") { app.navigation.open(.settings(.appearance(.root))) }
                                .accessibilityIdentifier("settings.appearance")
                            SettingsDivider()
                            SettingsTileRow(title: "Personalisation", symbol: "slider.horizontal.3") { app.navigation.open(.settings(.personalisation(.root))) }
                            SettingsDivider()
                            SettingsTileRow(title: "Accessibility", symbol: "accessibility") { app.navigation.open(.settings(.accessibility(.root))) }
                            SettingsDivider()
                            // Find 421: data usage beside Accessibility, where
                            // a person on a small plan looks for it, not only
                            // under storage. Same page, same keys.
                            SettingsTileRow(title: "Data usage", subtitle: SettingsBatteryDataSummary.subtitle(dataSaver: dataSaver, pauseAutoplayOnLowPower: pauseAutoplay), symbol: "antenna.radiowaves.left.and.right") { app.navigation.open(.settings(.battery(.root))) }
                                .accessibilityIdentifier("settings.data-usage.open")
                            SettingsDivider()
                            SettingsTileRow(title: "Language", symbol: "globe") { app.navigation.open(.settings(.language(.root))) }
                    }
    }

    @ViewBuilder
    private var settingsHomeMiddle: some View {
                    SettingsGroup(title: "Notifications & Communication") {
                        SettingsTileRow(title: "Notifications and Sounds", symbol: "bell.fill") { app.navigation.open(.settings(.notifications(.root))) }
                        SettingsDivider()
                        SettingsTileRow(title: "Chats", symbol: "bubble.left.and.bubble.right.fill") { app.navigation.open(.settings(.chats(.root))) }
                        SettingsDivider()
                        SettingsTileRow(title: "Audio and Haptics", symbol: "speaker.wave.2.fill") { app.navigation.open(.settings(.audio(.root))) }
                    }

                    SettingsGroup(title: "Privacy & Security") {
                        SettingsTileRow(title: "Privacy and Security", symbol: "lock.fill") { app.navigation.open(.settings(.privacy(.root))) }
                        SettingsDivider()
                        SettingsTileRow(title: "Security Centre", symbol: "lock.shield.fill") { app.navigation.open(.settings(.privacy(.security))) }
                            .accessibilityIdentifier("settings.security-center.open")
                        if SettingsEligibility.decision(forRoute: .family(.root), developerMode: SettingsEligibility.currentDeveloperMode) != .hidden {
                            SettingsDivider()
                            SettingsTileRow(title: "Family Centre", symbol: "figure.2.and.child.holdinghands") { app.navigation.open(.settings(.family(.root))) }
                                .accessibilityIdentifier("settings.family-centre.open")
                        }
                        SettingsDivider()
                        SettingsTileRow(title: "Privacy Dashboard", symbol: "checkmark.shield.fill") { showsPrivacyDashboard = true }
                            .accessibilityIdentifier("settings.privacy-dashboard.open")
                    }

                    SettingsGroup(title: "Content, Social & Activity") {
                        SettingsTileRow(title: "Saved", symbol: "bookmark.fill") { app.navigation.open(.saved(.root)) }
                        SettingsDivider()
                        SettingsTileRow(title: "Recent Activity", value: app.activity.state(for: .all).unreadCount.flatMap { $0 > 0 ? "\($0) new" : nil }, symbol: "clock.fill") { app.navigation.open(.activity(.all)) }
                        SettingsDivider()
                        SettingsTileRow(title: "Feed", value: feedValue, symbol: "rectangle.stack.fill") { app.navigation.open(.settings(.feed(.root))) }
                        SettingsDivider()
                        SettingsTileRow(title: "Media and Camera", symbol: "photo.on.rectangle.angled") { app.navigation.open(.settings(.media(.root))) }
                        SettingsDivider()
                        SettingsTileRow(title: "Gestures, Typing and Sharing", symbol: "hand.draw.fill") { app.navigation.open(.settings(.gestures(.root))) }
                    }

                    // modula Money: absent for a normal user until a fresh
                    // server status says payments are real; a marked,
                    // not-working preview in a developer build.
                    MoneyPanelDoor()

                    SettingsGroup(title: "Modules & Intelligence") {
                        SettingsTileRow(title: "Modules", value: "\(app.catalogue.installedIDs.count)", symbol: "shippingbox.fill") { app.navigation.open(.settings(.modules(.root))) }
                        SettingsDivider()
                        SettingsTileRow(title: "Finance",
                                        value: app.catalogue.installations[FinanceBridge.moduleID]?.isRunnable == true ? "Installed"
                                            : app.catalogue.product(FinanceBridge.moduleID) != nil ? "In Product Hub"
                                            : app.catalogue.loaded ? "Not yet available" : nil,
                                        symbol: "banknote.fill") { showsFinance = true }
                            .accessibilityHint("Creator earnings, invoices and bookkeeping. Opens an explanation; nothing is installed from here unless Finance is a real catalogue product.")
                            .accessibilityIdentifier("settings.finance")
                        SettingsDivider()
                        SettingsTileRow(title: "Intelligence", value: intelligenceStatus, symbol: "brain") { app.navigation.open(.settings(.intelligence(.root))) }
                    }

                    SettingsGroup(title: "Devices, Storage & Sync") {
                        SettingsTileRow(title: "Devices", symbol: "laptopcomputer") { app.navigation.open(.settings(.account(.sessions))) }
                        SettingsDivider()
                        SettingsTileRow(title: "Data and Storage", symbol: "internaldrive.fill") { app.navigation.open(.settings(.dataStorage(.root))) }
                        SettingsDivider()
                        SettingsTileRow(title: "Storage & Downloads", symbol: "square.stack.3d.up.fill") { app.navigation.open(.settings(.dataStorage(.packages))) }
                        SettingsDivider()
                        SettingsTileRow(title: SettingsBatteryDataSummary.title, subtitle: SettingsBatteryDataSummary.subtitle(dataSaver: dataSaver, pauseAutoplayOnLowPower: pauseAutoplay), symbol: "battery.100.bolt") { app.navigation.open(.settings(.battery(.root))) }
                            .accessibilityIdentifier("settings.battery-data.open")
                        // Atlas v5.0 M-01: after Devices/Storage, before Help & About.
                        // Listable as an honest explanation, never a working command.
                        if SettingsEligibility.decision(forRoute: .migration(.root), developerMode: SettingsEligibility.currentDeveloperMode) != .hidden {
                            SettingsDivider()
                            SettingsTileRow(title: "Migration", value: "Not yet available", symbol: "arrow.triangle.swap") { app.navigation.open(.settings(.migration(.root))) }
                                .accessibilityHint("Explanation only. Moving your account to another GreenField node is not available yet.")
                                .accessibilityIdentifier("settings.migration")
                        }
                    }
    }

    @ViewBuilder
    private var settingsHomeBottom: some View {
                    SettingsGroup(title: "Help, Legal & About") {
                        SettingsTileRow(title: "Help and Status", symbol: "questionmark.bubble.fill") { app.navigation.open(.settings(.help(.root))) }
                        SettingsDivider()
                        SettingsTileRow(title: "What’s New", symbol: "sparkles") { app.navigation.open(.settings(.whatsNew(.root))) }
                        SettingsDivider()
                        SettingsTileRow(title: "About", value: shortVersion, symbol: "info.circle.fill") { app.navigation.open(.settings(.about(.root))) }
                        SettingsDivider()
                        SettingsTileRow(title: "Changed Settings", value: changedCount == 0 ? "None" : "\(changedCount)", symbol: "arrow.uturn.backward.circle.fill") { showsChanged = true }
                            .accessibilityHint("Settings on this device that differ from their defaults")
                            .accessibilityIdentifier("settings.changed.open")
                    }

                    #if DEBUG
                    SettingsGroup(title: "Developer", subtitle: "Debug builds only. Tools for building Modula — never in the App Store build.") {
                        row("Developer", "hammer.fill", value: nil, .developer(.root))
                        SettingsDivider()
                        row("Labs", "flask.fill", value: nil, .labs(.root))
                        SettingsDivider()
                        SettingsTileRow(title: "Component Catalog", symbol: "square.grid.3x3.fill") { app.navigation.open(.developer(.components)) }
                        SettingsDivider()
                        row("Runtime diagnostics", "stethoscope", value: nil, .developer(.runtime))
                            .accessibilityIdentifier("settings.runtime")
                    }
                    SettingsGroup(title: "Previews — not real yet", subtitle: "Designed screens without a backend. Nothing here works, saves, or ships.") {
                        tinted("Glass Privacy", "eye.slash.circle.fill", .teal, .privacy(.glassPrivacy))
                        SettingsDivider()
                        tinted("Connectors & Integrations", "link.circle.fill", .blue, .connectors(.root))
                        SettingsDivider()
                        tinted("Monetisation", "creditcard.fill", .green, .monetisation(.root))
                        SettingsDivider()
                        tinted("Widgets & Location", "location.square.fill", .purple, .widgets(.root))
                    }
                    #endif

                    // Pack 3.5.2: sign out / delete at the bottom, red, with confirmation.
                    // The Account page keeps its own copies; this is the findable one.
                    if app.auth.account != nil {
                        SettingsGroup(title: "Session") {
                            Button("Sign Out", role: .destructive) {
                                confirmSignOut = true
                            }
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .disabled(app.auth.busy)
                            .accessibilityIdentifier("settings.sign-out")
                            .confirmationDialog("Sign out of Modula?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                                Button("Sign Out", role: .destructive) {
                                    Task { await app.performSignOut() }
                                }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("Signing out clears the session on this device. You can sign back in any time.")
                            }
                            SettingsDivider()
                            SettingsTileRow(title: "Delete Account", symbol: "trash.fill") {
                                app.navigation.open(.settings(.account(.deleteAccount)))
                            }
                            .accessibilityIdentifier("settings.delete-account")
                        }
                    }

                    Text(versionSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                        // Long-press to copy the exact version/build for bug reports.
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string = versionSummary
                                HapticEngine.shared.play(.success)
                            } label: { Label("Copy version", systemImage: "doc.on.doc") }
                        }
                        .accessibilityIdentifier("settings.footer.version")
    }

    private func heroAvatar(size: CGFloat) -> some View {
        ModulaAvatar(initials: identityInitials, url: identityAvatarURL, size: size)
    }

    /// Centred identity header: cover banner across the top of a glass card, the avatar centred on
    /// its lower edge (fully inside the card, never clipped), name and handle centred below, then
    /// Edit identity and tidy stats. Counts come from the profile store; signed out shows a hint.
    private var settingsHeader: some View {
        let profile = app.profile.ownProfile
        let avatarSize: CGFloat = 88
        let card = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return VStack(spacing: 0) {
            settingsCoverArt
                .frame(height: 132)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .top, endPoint: .bottom))
                .contentShape(Rectangle())
                .onTapGesture { openProfileEdit() }
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                heroAvatar(size: avatarSize)
                    .overlay(Circle().strokeBorder(.white.opacity(0.92), lineWidth: 3))
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    .onTapGesture { openProfileEdit() }
                    .accessibilityLabel("Identity photo")
                    .accessibilityAddTraits(.isButton)
                    .padding(.top, -avatarSize / 2)
                    .padding(.bottom, 6)
                Text(identityDisplayName)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                if let identityHandle {
                    Text(identityHandle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                if let acting = app.actingActor.actingIdentityName {
                    ActingAsPill(name: acting)
                        .padding(.top, 4)
                }
                Button { openProfileEdit() } label: {
                    Label("Edit identity", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.modulaSecondary)
                .padding(.top, 10)
                .accessibilityIdentifier("settings.edit.cover")

                if app.auth.account != nil, let profile {
                    HStack(spacing: 0) {
                        settingsStat(profile.postCount, "Posts")
                        Divider().frame(height: 28)
                        settingsStat(profile.followerCount, "Followers")
                        Divider().frame(height: 28)
                        settingsStat(profile.followingCount, "Following")
                    }
                    .padding(.top, 14)
                } else if app.auth.account == nil {
                    Text("Sign in to see your posts, followers and following.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 12)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .clipShape(card)
        .settingsThemeSurface(radius: 28)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.cover")
    }

    @ViewBuilder
    private var settingsCoverArt: some View {
        if let url = app.profile.ownProfile?.coverURL {
            ModulaRemoteImage(url: url, cacheKey: "settings-cover:\(url.absoluteString)") { phase in
                switch phase {
                case .success(let image):
                    Image(uiImage: image).resizable().scaledToFill()
                default:
                    settingsCoverFallback
                }
            }
        } else {
            settingsCoverFallback
        }
    }

    private var settingsCoverFallback: some View {
        LinearGradient(
            colors: [Color(hex: app.profile.ownProfile?.coverColour ?? "#369CAA"), app.appearance.liveAccent.opacity(0.85)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private func settingsStat(_ count: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(count.formatted())
                .font(.headline.monospacedDigit())
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label), \(count.formatted())")
    }


    /// Developer rows: each gets its own symbol and colour tile (they all looked like the same puzzle piece).
    private func tinted(_ title: String, _ symbol: String, _ tint: Color, _ route: SettingsRoute) -> some View {
        SettingsTileRow(title: title, symbol: symbol) { app.navigation.open(.settings(route)) }
    }

    private func row(_ title: String, _ symbol: String, value: String?, _ route: SettingsRoute) -> some View {
        SettingsTileRow(title: title, value: value, symbol: symbol) { app.navigation.open(.settings(route)) }
    }

    private var themeValue: String {
        switch app.appearance.theme {
        case .system: "System"
        case .light: "Light · \(app.appearance.lightStyle.title)"
        case .dark: "Dark · \(app.appearance.darkStyle.title)"
        }
    }

    private var feedValue: String {
        switch feedMode { case "for-you": "For You"; case "modules": "Modules"; default: "Following" }
    }

    private var shortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private var identityDisplayName: String {
        if let name = app.profile.ownProfile?.displayName, !name.isEmpty { return name }
        if let handle = app.auth.account?.primaryHandle, !handle.isEmpty { return handle }
        return "Modula"
    }

    private var identityHandle: String? {
        let handle = app.profile.ownProfile?.handle ?? app.auth.account?.primaryHandle
        guard let handle, !handle.isEmpty else { return nil }
        return handle.hasPrefix("@") ? handle : "@\(handle)"
    }

    private var identityInitials: String {
        ProfileTabAvatarRenderer.initials(profile: app.profile.ownProfile, account: app.auth.account)
    }

    private var identityAvatarURL: URL? {
        app.profile.ownProfile?.avatarURL
    }

    private var moduleSummary: String {
        let count = app.catalogue.installedIDs.count
        return "\(count) installed · permissions and updates"
    }

    private var versionSummary: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "Modula \(version) (\(build))"
    }

    private func searchItems(for query: String) -> [SettingsSearchItem] {
        // Eligibility (developer-only, preview, unavailable) is decided
        // once in SettingsEligibility, inside the registry search.
        var items = SettingsRegistry.search(query: query, includeDeveloper: SettingsEligibility.currentDeveloperMode).map {
            SettingsSearchItem($0.title, $0.subtitle, $0.symbol, $0.route, $0.anchor, unavailable: SettingsEligibility.decision(for: $0, developerMode: SettingsEligibility.currentDeveloperMode) == .unavailable)
        }
        // Saved and Recent Activity are root rows, not settings pages, so the registry
        // never covers them — without these, "saved" and "activity" found nothing.
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.count >= 3, "saved".contains(q) {
            items.append(SettingsSearchItem(appRoute: .saved(.root), title: "Saved", subtitle: "Posts you kept", symbol: "bookmark.fill", category: "Content, Social & Activity"))
        }
        if q.count >= 3, ("recent activity".contains(q) || "activity".contains(q)) {
            items.append(SettingsSearchItem(appRoute: .activity(.all), title: "Recent Activity", subtitle: "Likes, follows, comments and mentions", symbol: "clock.fill", category: "Content, Social & Activity"))
        }
        return items
    }

    private func refreshIntelligenceStatus() async {
        let providers = await app.intelligence.providers.allProviders()
        let providerIDs = providers.map(\.id)
        if let cached = IntelligenceStatusCache.status(for: providerIDs) {
            intelligenceStatus = cached
            return
        }
        var nodusLabel = "Nodus not registered"
        for provider in providers where provider.id == NodusIntelligenceProvider.providerID {
            let availability = await provider.availability()
            nodusLabel = availability == .available ? "Nodus available" : availability.displayName
        }
        let product = providers.filter { $0.id != DeterministicLocalProvider.providerID }
        intelligenceStatus = product.isEmpty ? "Not set up" : (nodusLabel == "Nodus available" ? "Nodus ready" : "On device")
        IntelligenceStatusCache.store(intelligenceStatus, providerIDs: providerIDs)
    }

    /// Runs the search 150 ms after the last keystroke; the previous pending
    /// run is cancelled, so a fast typist triggers one registry search.
    private func scheduleSearchDebounce() {
        searchDebounceTask?.cancel()
        let text = query
        searchDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            debouncedQuery = text
        }
    }

    /// Cached intelligence status: the provider availability checks used to
    /// re-run on every Settings open. The status only changes when the
    /// registered providers change, so cache it keyed by provider IDs (with
    /// a 5-minute TTL as a safety valve for availability changes).
    @MainActor
    private enum IntelligenceStatusCache {
        private static var providerIDs: [String]?
        private static var status: String?
        private static var cachedAt: Date?
        private static let ttl: TimeInterval = 300

        static func status(for ids: [String]) -> String? {
            guard ids == providerIDs, let status, let cachedAt,
                  Date().timeIntervalSince(cachedAt) < ttl else { return nil }
            return status
        }

        static func store(_ status: String, providerIDs ids: [String]) {
            self.status = status
            self.providerIDs = ids
            self.cachedAt = Date()
        }
    }

    private func refreshChangedCount() {
        changedCount = SettingsChangedDefaults.changed().count
    }

    /// Round 47: Return in the search field opens the top available result (and remembers the search).
    private func openTopResult() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        searchDebounceTask?.cancel()
        debouncedQuery = text
        let groups = groupedSearchItems(for: text)
        searchGroups = groups
        guard let item = groups.lazy.flatMap(\.items).first(where: { !$0.unavailable }) else { return }
        HapticEngine.shared.play(.selection)
        SettingsRecentSearches.add(text)
        openSearchResult(item)
    }

    private var themeSubtitle: String {
        switch app.appearance.theme {
        case .system: "System · \(app.appearance.lightStyle.title) and \(app.appearance.darkStyle.title)"
        case .light: "Light · \(app.appearance.lightStyle.title)"
        case .dark: "Dark · \(app.appearance.darkStyle.title)"
        }
    }

    private var feedSubtitle: String {
        switch feedMode {
        case "for-you": "For You is the Home default"
        case "modules": "Modules is the Home default"
        default: "Following is the Home default"
        }
    }

    private func quickLabel(_ title: String, _ symbol: String, _ anchor: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.body.weight(.medium))
            .settingsAnchor(anchor)
    }

    private func category(_ title: String, _ subtitle: String, _ symbol: String, _ route: SettingsRoute) -> some View {
        SettingsNavigationRow(title: title, subtitle: subtitle, symbol: symbol) { app.navigation.open(.settings(route)) }
    }

    private func sectionHeader(_ title: String) -> some View {
        ModulaSectionHeader(title: title, style: .caption)
            .padding(.leading, 4)
    }

    /// Loads (or re-reads) the acting identity's Genesis record. The store
    /// is replaced whole when the identity changes, and its own load guard
    /// makes the appear and identity tasks collapse into one read. This is
    /// the same server read World and the Genesis banner already make.
    @MainActor
    private func loadCompanion() async {
        guard let accountID = app.auth.account?.accountId, !accountID.isEmpty else {
            genesisStore = nil
            return
        }
        if genesisStore?.accountID != accountID {
            genesisStore = MolibooGenesisStore(client: app.client, accountID: accountID)
        }
        await genesisStore?.load()
    }

    /// Pinned companion card (Atlas v5 S5-03, identity fixed in S12): the
    /// acting identity's bonded Personal Moliboo from the server Genesis
    /// record, or an honest loading, failed, not-born or signed-out state.
    /// Never the composer mascot and never a default Pip.
    private var molibooHero: some View {
        let card = SettingsCompanionCard.presentation(
            accountID: app.auth.account?.accountId,
            storeAccountID: genesisStore?.accountID,
            phase: genesisStore?.phase,
            companion: genesisStore?.genesis)
        return Button {
            HapticEngine.shared.play(.selection)
            switch card.action {
            case .signIn:
                app.navigation.open(.auth(.login))
            case .retry:
                Task { @MainActor in await loadCompanion() }
            case .openMoliboo:
                app.navigation.open(.settings(.moliboo))
            }
        } label: {
            HStack(spacing: 14) {
                companionArt(card)
                    .frame(width: 72, height: 72)
                    .background((card.dnaPalette.first?.color ?? app.appearance.liveAccent).opacity(0.16),
                                in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.eyebrow)
                        .font(.caption2.weight(.bold))
                        .tracking(0.6)
                        // Secondary label colour: the accent (dark red on dark glass) failed contrast.
                        .foregroundStyle(.secondary)
                    Text(card.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                    Text(card.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 6)
                Image(systemName: card.action == .retry ? "arrow.clockwise" : "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsThemeSurface(tint: card.dnaPalette.first?.color ?? app.appearance.liveAccent)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(card.title). \(card.subtitle)")
        .accessibilityHint(card.accessibilityHint)
        .accessibilityIdentifier("settings.moliboo.hero")
    }

    /// The companion's own DNA figure, still until A2, with no wardrobe
    /// (DNA dressing is not ready) and never a canon face. No DNA, its
    /// colours; no record, no art.
    @ViewBuilder
    private func companionArt(_ card: SettingsCompanionCardPresentation) -> some View {
        if let dna = card.dna {
            MolibooGenesisDNAFigure(dna: dna, size: 56)
        } else if !card.dnaPalette.isEmpty {
            HStack(spacing: 4) {
                ForEach(Array(card.dnaPalette.enumerated()), id: \.offset) { _, colour in
                    Circle()
                        .fill(colour.color)
                        .frame(width: 18, height: 18)
                        .overlay { Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1) }
                }
            }
        } else {
            Image(systemName: "pawprint.fill")
                .font(.title2)
                .foregroundStyle(.secondary)
        }
    }

    /// Shown while the search field is focused and empty (Atlas v5 09.002 "suggested searches").
    private var suggestedSearches: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsRecentSearchesGroup { query = $0 }
            suggestedGroup
        }
    }

    private var suggestedGroup: some View {
        SettingsGroup(title: "Suggested") {
            ForEach(Array(Self.suggestions.enumerated()), id: \.element.0) { index, suggestion in
                SettingsTileRow(title: suggestion.0, symbol: suggestion.1) { query = suggestion.0 }
                if index < Self.suggestions.count - 1 { SettingsDivider() }
            }
        }
        .accessibilityIdentifier("settings.search.suggested")
    }

    /// Each suggestion names the destination it searches for, so a
    /// suggestion is only offered while that destination is available.
    private static var suggestions: [(String, String)] {
        let all: [(String, String, SettingsRoute)] = [
            ("Privacy", "lock.fill", .privacy(.root)), ("Notifications", "bell.fill", .notifications(.root)),
            ("Appearance", "paintbrush.fill", .appearance(.root)), ("Moliboo", "pawprint.fill", .moliboo),
            ("Storage", "internaldrive.fill", .dataStorage(.root)), ("Accessibility", "accessibility", .accessibility(.root))
        ]
        return all.filter {
            SettingsEligibility.decision(forRoute: $0.2, developerMode: SettingsEligibility.currentDeveloperMode) == .available
        }.map { ($0.0, $0.1) }
    }

    /// Opens a search result: a top-level route for Saved / Recent Activity, else the
    /// settings page (with the focus anchor when the destination can scroll to it).
    private func openSearchResult(_ item: SettingsSearchItem) {
        if let appRoute = item.appRoute {
            // Saved and Recent Activity are not Settings pages: no anchor
            // may survive into whatever Settings page comes next.
            app.navigation.settingsFocusAnchor = nil
            app.navigation.open(appRoute)
        } else if let route = item.route {
            app.navigation.settingsFocusAnchor = SettingsAnchorResolver.anchor(
                for: route, registered: item.anchor, query: debouncedQuery)
            app.navigation.open(.settings(route))
        }
    }

    private func groupedSearchItems(for query: String) -> [(category: String, items: [SettingsSearchItem])] {
        var order: [String] = []
        var buckets: [String: [SettingsSearchItem]] = [:]
        for item in searchItems(for: query) {
            let category = item.category ?? item.route.map(SettingsV5Category.title(for:)) ?? "Settings"
            if buckets[category] == nil { order.append(category) }
            buckets[category, default: []].append(item)
        }
        return order.sorted { SettingsV5Category.rank($0) < SettingsV5Category.rank($1) }
            .map { ($0, buckets[$0] ?? []) }
    }

    private func searchSubtitle(_ item: SettingsSearchItem, category: String, values: SettingsSearchDetail.Values) -> String {
        let crumb = "Settings › \(category)"
        // Unavailable destinations claim no scope and no value.
        if item.unavailable { return "\(crumb) · Not available yet" }
        return SettingsSearchDetail.subtitle(
            crumb: crumb, registrySubtitle: item.subtitle,
            route: item.route, values: values)
    }

    /// Find 63: the live values a search result may state, read from the
    /// stores that own them. Nothing server-held is read from a mirror.
    private var searchValues: SettingsSearchDetail.Values {
        let a = app.appearance
        func label(_ raw: String) -> String { raw == "oled" ? "OLED" : raw.capitalized }
        // Switch expressions cannot be call arguments: bind them first.
        let feedMode = switch ModulaPreferences.feedDefaultMode {
            case .following: "Following"
            case .forYou: "For You"
            case .modules: "Modules"
        }
        let videoQuality = switch ModulaPreferences.videoQuality {
            case .auto: "Auto"
            case .saver: "Data saver"
            case .high: "High"
        }
        let creatorAudience = switch ModulaPreferences.string(ModulaPreferences.Key.creatorDefaultAudience, "public") {
            case "followers": "Followers"
            case "private": "Only me"
            default: "Everyone"
        }
        return SettingsSearchDetail.Values(
            theme: label(a.theme.rawValue),
            darkStyle: label(a.darkStyle.rawValue),
            accent: a.accentTitle,
            fontFamily: label(a.fontFamily.rawValue),
            textSize: label(a.textSize.rawValue),
            density: label(a.density.rawValue),
            motion: label(a.motion.rawValue),
            haptics: label(a.haptics.rawValue),
            iconStyle: label(a.iconStyle.rawValue),
            interfaceShape: label(a.interfaceShape.rawValue),
            tabCount: a.tabBar.count,
            dataSaver: ModulaPreferences.dataSaver,
            feedMode: feedMode,
            videoQuality: videoQuality,
            autoplayPreviews: ModulaPreferences.audioAutoplayPreviews,
            creatorAudience: creatorAudience)
    }

    private func openAccountOrLogin() {
        app.navigation.open(app.auth.account == nil ? .auth(.login) : .settings(.account(.root)))
    }

    private func openProfileEdit() {
        if app.auth.account == nil {
            app.navigation.open(.auth(.login))
        } else {
            // Push on top of Settings so Cancel/Back returns here (open() swapped the Profile tab root).
            app.navigation.push(.me(.edit))
        }
    }
}

/// Centered Settings identity that dissolves into compact toolbar chrome on scroll.
struct SettingsIdentityHero: View {
    let namespace: Namespace.ID
    var progress: CGFloat
    var displayName: String
    var handle: String?
    var initials: String
    var avatarURL: URL?
    var onIdentityTap: () -> Void
    var onEdit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: CGFloat { ModulaScrollProgress.clamp(progress) }
    private var heroOpacity: Double {
        reduceMotion ? (clamped > 0.55 ? 0 : 1) : Double(max(0, 1 - clamped * 1.35))
    }
    private var heroScale: CGFloat {
        reduceMotion ? 1 : max(0.72, 1 - clamped * 0.28)
    }

    var body: some View {
        VStack(spacing: 12) {
            Button(action: onIdentityTap) {
                ModulaAvatar(initials: initials, url: avatarURL, size: 96)
                    .matchedGeometryEffect(id: "settings.identity.avatar", in: namespace, isSource: clamped < 0.55)
                    .scaleEffect(heroScale)
                    .accessibilityLabel("Account")
            }
            .buttonStyle(.plain)

            Button(action: onIdentityTap) {
                VStack(spacing: 4) {
                    Text(displayName)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let handle {
                        Text(handle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(handle.map { "\(displayName), \($0)" } ?? displayName)

            Button(action: onEdit) {
                Label("Edit Identity", systemImage: "pencil")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.modulaSecondary)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("settings.identity.edit")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .opacity(heroOpacity)
        .allowsHitTesting(heroOpacity > 0.2)
        .accessibilityHidden(heroOpacity < 0.2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.identity.hero")
    }
}

struct SettingsCompactIdentity: View {
    let namespace: Namespace.ID
    var displayName: String
    var initials: String
    var avatarURL: URL?

    var body: some View {
        HStack(spacing: 8) {
            ModulaAvatar(initials: initials, url: avatarURL, size: 28)
                .matchedGeometryEffect(id: "settings.identity.avatar", in: namespace, isSource: true)
            Text(displayName)
                .font(.headline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(displayName)
        .accessibilityIdentifier("settings.identity.compact")
    }
}

private struct SettingsSearchItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    /// Settings destination, when the result is a settings page.
    let route: SettingsRoute?
    /// Top-level destination (Saved, Recent Activity), when the result lives outside Settings.
    let appRoute: AppRoute?
    /// Grouping category; defaults to the settings category of `route`.
    let category: String?
    let anchor: String?
    var unavailable = false

    init(_ title: String, _ subtitle: String, _ symbol: String, _ route: SettingsRoute, _ anchor: String?, unavailable: Bool = false) {
        self.unavailable = unavailable
        id = RouteSerializer.serialize(.settings(route)) + (anchor ?? "")
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.route = route
        self.appRoute = nil
        self.category = nil
        self.anchor = anchor
    }

    /// A result that opens a top-level route instead of a settings page.
    init(appRoute: AppRoute, title: String, subtitle: String, symbol: String, category: String) {
        id = RouteSerializer.serialize(appRoute)
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.route = nil
        self.appRoute = appRoute
        self.category = category
        self.anchor = nil
    }
}

// Appearance lives in AppearanceSettingsView.swift (2026-12-12 overhaul:
// one page for every route, real palettes, no legacy twin).

struct AppearancePreviewView: View {
    var compact = false
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ModulaCard {
            VStack(alignment: .leading, spacing: 12 * app.appearance.density.spacingScale) {
                HStack {
                    ModulaAvatar(initials: "M")
                        .accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        ModulaText(text: app.auth.account.map { "@\($0.primaryHandle)" } ?? "Your identity", role: .headline)
                        Text("Just now · Preview").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    ModulaBadge(title: "Live", symbol: "sparkles")
                }
                ModulaText(text: "Trying out a new look for my Modula. What do you think? 🎨", role: compact ? .body : .headline)
                // A realistic mini post, so accent / theme / density changes are visible live.
                HStack(spacing: 18) {
                    Image(systemName: "heart.fill").foregroundStyle(.primary)
                    Image(systemName: "bubble.left")
                    Image(systemName: "arrow.2.squarepath")
                    Spacer()
                    Image(systemName: "bookmark")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
                // Preview only: looks like the real button, not tappable.
                if !compact { ModulaButton(title: "Follow", symbol: "person.badge.plus") {}.allowsHitTesting(false).accessibilityHidden(true) }
            }
        }
    }
}

struct AppearancePreviewScreen: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme

    private var previewScheme: ColorScheme {
        switch app.appearance.theme {
        case .light: .light
        case .dark: .dark
        case .system: scheme
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                AppearanceLivePreview(scheme: previewScheme)
                    .accessibilityIdentifier("appearance.live-preview.full")
                AppearancePreviewView()
                ModulaSection(title: "Navigation accessory") {
                    VStack(alignment: .leading, spacing: 8) {
                        ModulaTabAccessory(route: .home("following"))
                        Text("The live system tab bar remains visible below and minimizes with this accessory while scrolling.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                ModulaSection(title: "Module sample") {
                    ModulaCard {
                        VStack(alignment: .leading, spacing: 10) {
                            ModulaBadge(title: "Module environment v1", symbol: "shippingbox")
                            ModulaText(text: "A module, in your colours", role: .title)
                            Text("Canvas, accent, type, density, motion and branding update through the additive host environment.").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(18)
        }
        .modulaSoftScrollEdge()
        .modulaCanvas()
        .navigationTitle("Appearance Preview")
    }
}

// MARK: - App icon (alternate icons)
//
// The picker is the only door to UIApplication's alternate-icon API.
// iOS shows its own confirmation after a successful change, and
// UIApplication.alternateIconName is the truth: the picker reads it on
// appear and reconciles the stored AppearanceStore.appIcon cache
// against it, never the other way round. Every variant is the real
// modula flower — the primary artwork and the generated alternate icon
// sets in the asset catalogue share the same source image.

enum AppIconService {
    static var supportsAlternateIcons: Bool {
        UIApplication.shared.supportsAlternateIcons
    }

    static var currentIcon: AppearanceStore.AppIcon {
        AppearanceStore.AppIcon.fromAlternateIconName(UIApplication.shared.alternateIconName)
    }

    /// Applies an icon. The completion runs on the main actor with a
    /// plain-words refusal when iOS declines, or nil on success.
    static func apply(_ icon: AppearanceStore.AppIcon,
                      completion: @escaping @MainActor (String?) -> Void) {
        guard UIApplication.shared.supportsAlternateIcons else {
            Task { @MainActor in
                completion("This iPhone does not let apps change their Home Screen icon.")
            }
            return
        }
        UIApplication.shared.setAlternateIconName(icon.alternateIconName) { error in
            Task { @MainActor in
                if let error {
                    completion("iOS could not change the icon: \(error.localizedDescription)")
                } else {
                    completion(nil)
                }
            }
        }
    }
}

struct AppIconPickerView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: AppearanceStore.AppIcon = .default
    @State private var activeIcon: AppearanceStore.AppIcon = .default
    @State private var carouselIcon: AppearanceStore.AppIcon?
    @State private var refusal: String?
    @State private var applying = false

    private var icons: [AppearanceStore.AppIcon] { AppearanceStore.AppIcon.allCases }
    private var selectionIndex: Int { icons.firstIndex(of: selection) ?? 0 }

    var body: some View {
        ZStack {
            stageBackdrop
            ScrollView {
                VStack(spacing: 26) {
                    heroCarousel
                    VStack(spacing: 26) {
                        nameBlock
                        progressTrail
                        devicePreview
                        iconGrid
                        footnote
                    }
                    .padding(.horizontal, 18)
                }
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .modulaSoftScrollEdge()
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .navigationTitle("App Icon")
        .safeAreaInset(edge: .bottom) {
            useButton
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 6)
                .background(
                    LinearGradient(colors: [.clear, .black.opacity(0.9)],
                                   startPoint: .top, endPoint: .bottom)
                )
        }
        .onAppear {
            // The system value wins: the icon may have been changed in a
            // previous session, so the stored cache follows it.
            activeIcon = AppIconService.currentIcon
            selection = activeIcon
            carouselIcon = activeIcon
            if app.appearance.appIcon != activeIcon {
                app.appearance.appIcon = activeIcon
            }
        }
        .onChange(of: carouselIcon) { _, newValue in
            if let newValue, newValue != selection { selection = newValue }
        }
        .onChange(of: selection) { _, newValue in
            if carouselIcon != newValue { carouselIcon = newValue }
        }
        .alert("Icon not changed", isPresented: Binding(
            get: { refusal != nil },
            set: { if !$0 { refusal = nil } }
        )) {
            Button("OK") { refusal = nil }
        } message: {
            Text(refusal ?? "")
        }
    }

    /// The stage: near-black, washed with the selected icon's own light,
    /// crossfading as the selection moves. A faint oversized phone
    /// silhouette curves behind the hero — drawn, not an image, and far
    /// too subtle to read as a fake device; the literal Home Screen
    /// proof is the device mockup further down.
    private var stageBackdrop: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.05, blue: 0.07),
                                    selection.glowDeepColor],
                           startPoint: .top, endPoint: .bottom)
            RoundedRectangle(cornerRadius: 120, style: .continuous)
                .stroke(.white.opacity(0.055), lineWidth: 1.5)
                .frame(width: 600, height: 1080)
                .offset(y: -280)
            RadialGradient(colors: [selection.glowColor.opacity(0.38), .clear],
                           center: .top, startRadius: 10, endRadius: 430)
                .offset(y: -150)
            RadialGradient(colors: [selection.glowColor.opacity(0.15), .clear],
                           center: .center, startRadius: 20, endRadius: 380)
                .offset(y: 200)
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: selection)
        .accessibilityHidden(true)
    }

    /// The hero carousel: one icon large at centre stage, its neighbours
    /// peeking at the edges, shrinking and dimming as they leave centre,
    /// with a slight parallax drift against the scroll. Dragging slides
    /// the rail; whichever icon settles at centre becomes the selection.
    private var heroCarousel: some View {
        GeometryReader { proxy in
            let pageWidth = proxy.size.width * 0.58
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) {
                    ForEach(icons) { icon in
                        Image(icon.previewImageName)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 188, height: 188)
                            .clipShape(RoundedRectangle(cornerRadius: 43, style: .continuous))
                            .shadow(color: icon.glowColor.opacity(0.5), radius: 30, y: 14)
                            .shadow(color: .black.opacity(0.5), radius: 16, y: 9)
                            .frame(width: pageWidth, height: 212)
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                let distance = min(abs(phase.value), 1.0)
                                return content
                                    .scaleEffect(reduceMotion ? 1 : 1 - distance * 0.24)
                                    .opacity(1 - distance * 0.5)
                                    .offset(x: reduceMotion ? 0 : phase.value * -16)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(icon.title) icon. \(icon.accessibilityDescription). \(icon.iconDescription)")
                            .accessibilityAddTraits(icon == activeIcon ? [.isSelected] : [])
                            .accessibilityIdentifier("appicon.page.\(icon.rawValue)")
                            .id(icon)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, (proxy.size.width - pageWidth) / 2)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $carouselIcon)
            .scrollClipDisabled()
        }
        .frame(height: 216)
    }

    /// Name in large type, the one-line description, and the badge when
    /// the icon on stage is the one the phone is already wearing. The
    /// texts are single layers whose words swap in place: the first cut
    /// keyed this block by selection and crossfaded it, so mid-swipe the
    /// old and new names drew over each other. The only animation left
    /// is the badge's height coming and going.
    private var nameBlock: some View {
        VStack(spacing: 9) {
            Text(selection.title)
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
                .contentTransition(.identity)
            Text(selection.iconDescription)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300)
                .contentTransition(.identity)
            if selection == activeIcon {
                yourIconBadge
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: selection == activeIcon)
    }

    private var yourIconBadge: some View {
        Text("Your icon")
            .font(.caption.weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.accentColor, in: Capsule())
            .foregroundStyle(.white)
    }

    /// The progress trail: a row of dots with the current one stretched
    /// into a dash. It stays a slim indicator at any icon count — the
    /// chevrons step one by one and the grid below jumps anywhere, so
    /// nobody has to swipe through a long rail to reach the far end.
    private var progressTrail: some View {
        HStack(spacing: 14) {
            Button {
                moveSelection(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(selectionIndex == 0)
            .accessibilityLabel("Previous icon")

            HStack(spacing: 6) {
                ForEach(icons) { icon in
                    Capsule()
                        .fill(icon == selection ? Color.white : Color.white.opacity(0.28))
                        .frame(width: icon == selection ? 24 : 6, height: 6)
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.35), value: selection)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Icon \(selectionIndex + 1) of \(icons.count)")

            Button {
                moveSelection(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(selectionIndex == icons.count - 1)
            .accessibilityLabel("Next icon")
        }
        .accessibilityIdentifier("appicon.page-controls")
    }

    /// The proof: the selected icon on a phone, at home. The mockup is
    /// a drawn replica of the studio product shot Andrei sent — a
    /// titanium iPhone tilted in three-quarter perspective on a soft
    /// studio backdrop, its screen carrying only modula's icon at true
    /// Home Screen size. See AppIconDeviceMockup below; the flat
    /// straight-on outline with filler tiles that stood here before
    /// read as a diagram, not a device, and its tile grid crossfaded
    /// the icon over itself on every swipe.
    private var devicePreview: some View {
        VStack(spacing: 12) {
            AppIconDeviceMockup(icon: selection, reduceMotion: reduceMotion)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Preview of the \(selection.title) icon on a phone Home Screen. \(selection.accessibilityDescription).")
                .accessibilityIdentifier("appicon.home-preview")
            Text("On your Home Screen")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var useButton: some View {
        Button {
            applySelection()
        } label: {
            Text(selection == activeIcon ? "This is your icon" : "Use \(selection.title)")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modulaPrimaryCTA()
        .disabled(selection == activeIcon || applying || !AppIconService.supportsAlternateIcons)
        .accessibilityIdentifier("appicon.use")
    }

    /// The jump-anywhere overview: every icon as a thumbnail with its
    /// name, the selected one ringed, the active one badged. With ten or
    /// fifteen icons this is how you reach the far end in one tap.
    private var iconGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("All icons")
                .font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 12)], spacing: 16) {
                ForEach(icons) { icon in
                    Button {
                        selection = icon
                    } label: {
                        VStack(spacing: 7) {
                            Image(icon.previewImageName)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 58, height: 58)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(icon == selection ? Color.white : .clear, lineWidth: 2)
                                )
                            Text(icon.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                            ZStack {
                                if icon == activeIcon {
                                    Text("Your icon")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor, in: Capsule())
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(height: 18)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(icon.title) icon. \(icon.accessibilityDescription).")
                    .accessibilityHint(icon == activeIcon ? "This is your current icon." : "Shows this icon on the stage above.")
                    .accessibilityAddTraits(icon == activeIcon ? [.isSelected] : [])
                    .accessibilityIdentifier("appicon.row.\(icon.rawValue)")
                }
            }
        }
    }

    private var footnote: some View {
        VStack(spacing: 10) {
            Text("Changing the icon changes only how modula looks on your Home Screen. Your account, data and settings stay exactly as they are.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if !AppIconService.supportsAlternateIcons {
                Text("This iPhone does not let apps change their Home Screen icon, so the icons here are previews only.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("appicon.unsupported-note")
            }
        }
    }

    private func moveSelection(by delta: Int) {
        let next = min(max(selectionIndex + delta, 0), icons.count - 1)
        selection = icons[next]
    }

    private func applySelection() {
        applying = true
        AppIconService.apply(selection) { refusalMessage in
            applying = false
            if let refusalMessage {
                refusal = refusalMessage
            } else {
                activeIcon = selection
                app.appearance.appIcon = selection
                HapticEngine.shared.play(.selection)
            }
        }
    }
}

// MARK: - App icon device mockup

/// Pure geometry for the drawn device, pinned by tests so the preview
/// keeps the real phone's proportions: the front's aspect matches a
/// current iPhone, and the icon's share of the screen width matches a
/// real Home Screen (60pt of icon on a 383pt screen). Every other
/// measurement hangs off these, so the device can never drift back
/// into a diagram.
enum AppIconDeviceMockupMetrics {
    static let frontWidth: CGFloat = 178
    static let frontHeight: CGFloat = 387
    static let frameCornerRadius: CGFloat = 26
    static let bezelInset: CGFloat = 3
    static let screenInset: CGFloat = 6.5
    static var screenWidth: CGFloat { frontWidth - screenInset * 2 }
    static var screenHeight: CGFloat { frontHeight - screenInset * 2 }
    static let iconSide: CGFloat = 26
    static let iconCornerRadius: CGFloat = 6
    /// How far the titanium slab behind the front face peeks out on the
    /// left — the side of the phone the three-quarter tilt turns to us.
    static let sideDepth: CGFloat = 10
    static let frontOffsetX: CGFloat = 4
    static let frontOffsetY: CGFloat = -3
    static var bodyOffsetX: CGFloat { frontOffsetX - sideDepth }
    static var bodyOffsetY: CGFloat { frontOffsetY + 8 }
    static var containerWidth: CGFloat { frontWidth + sideDepth }
    static var containerHeight: CGFloat { frontHeight + 8 }
    static var buttonCentreX: CGFloat { frontOffsetX - frontWidth / 2 - 1 }
    static var actionButtonCentreY: CGFloat { frontOffsetY - frontHeight / 2 + 74 }
    static var volumeUpCentreY: CGFloat { frontOffsetY - frontHeight / 2 + 114 }
    static var volumeDownCentreY: CGFloat { frontOffsetY - frontHeight / 2 + 149 }
    static var antennaCentreX: CGFloat { frontOffsetX - frontWidth / 2 - sideDepth / 2 }
    static var antennaTopY: CGFloat { frontOffsetY - frontHeight / 2 + 30 }
    static var antennaBottomY: CGFloat { frontOffsetY + frontHeight / 2 - 30 }
    static let tiltDegrees: Double = 15
}

/// Every colour the mockup paints, resolved from the active colour
/// scheme — nothing in the device is hard-coded to one theme. The
/// studio backdrop and the titanium shading follow the scheme, and the
/// screen stays a believable Home Screen in both: near-black wallpaper
/// with a white label in dark, a pale glow-washed wallpaper with a dark
/// label in light. The bezel and the Dynamic Island stay black in both,
/// because the hardware does.
struct AppIconStudioPalette {
    let backdropTop: Color
    let backdropBottom: Color
    let backdropGlowOpacity: Double
    let frameLight: Color
    let frameMid: Color
    let frameDeep: Color
    let sideSlab: Color
    let rimOpacity: Double
    let wallpaper: Color
    let wallpaperGlowOpacity: Double
    let screenInk: Color
    let sheenOpacity: Double
    let shadowOpacity: Double
    let cardStroke: Color

    init(scheme: ColorScheme) {
        switch scheme {
        case .light:
            backdropTop = Color(red: 0.96, green: 0.95, blue: 0.94)
            backdropBottom = Color(red: 0.83, green: 0.82, blue: 0.80)
            backdropGlowOpacity = 0.10
            frameLight = Color(red: 0.94, green: 0.93, blue: 0.90)
            frameMid = Color(red: 0.74, green: 0.72, blue: 0.68)
            frameDeep = Color(red: 0.53, green: 0.51, blue: 0.47)
            sideSlab = Color(red: 0.45, green: 0.43, blue: 0.40)
            rimOpacity = 0.9
            wallpaper = Color(red: 0.93, green: 0.94, blue: 0.95)
            wallpaperGlowOpacity = 0.16
            screenInk = Color(red: 0.05, green: 0.05, blue: 0.06)
            sheenOpacity = 0.16
            shadowOpacity = 0.28
            cardStroke = Color.black.opacity(0.10)
        case .dark:
            backdropTop = Color(red: 0.21, green: 0.21, blue: 0.23)
            backdropBottom = Color(red: 0.07, green: 0.07, blue: 0.08)
            backdropGlowOpacity = 0.13
            frameLight = Color(red: 0.60, green: 0.58, blue: 0.54)
            frameMid = Color(red: 0.36, green: 0.35, blue: 0.32)
            frameDeep = Color(red: 0.15, green: 0.145, blue: 0.13)
            sideSlab = Color(red: 0.09, green: 0.085, blue: 0.08)
            rimOpacity = 0.38
            wallpaper = Color(red: 0.012, green: 0.012, blue: 0.016)
            wallpaperGlowOpacity = 0.20
            screenInk = .white
            sheenOpacity = 0.10
            shadowOpacity = 0.55
            cardStroke = Color.white.opacity(0.16)
        @unknown default:
            backdropTop = Color(red: 0.21, green: 0.21, blue: 0.23)
            backdropBottom = Color(red: 0.07, green: 0.07, blue: 0.08)
            backdropGlowOpacity = 0.13
            frameLight = Color(red: 0.60, green: 0.58, blue: 0.54)
            frameMid = Color(red: 0.36, green: 0.35, blue: 0.32)
            frameDeep = Color(red: 0.15, green: 0.145, blue: 0.13)
            sideSlab = Color(red: 0.09, green: 0.085, blue: 0.08)
            rimOpacity = 0.38
            wallpaper = Color(red: 0.012, green: 0.012, blue: 0.016)
            wallpaperGlowOpacity = 0.20
            screenInk = .white
            sheenOpacity = 0.10
            shadowOpacity = 0.55
            cardStroke = Color.white.opacity(0.16)
        }
    }
}

/// The device preview on the App Icon stage: an original SwiftUI
/// drawing of the studio product shot Andrei sent — a titanium iPhone
/// in three-quarter perspective, left edge turned toward the viewer,
/// action and volume buttons on the rim, antenna bands, a specular rim
/// light and a soft studio shadow — its screen showing a true status
/// bar and only the selected icon at real Home Screen size, labelled
/// "modula" exactly as iOS labels it. No image assets and no borrowed
/// renders: frame, buttons, glyphs and sheen are all drawn here. The
/// studied references agree on the traits that sell it — a thin bright
/// rim along the frame's outer edge, elongated pill buttons that sit
/// proud of the side band, a near-black screen with one soft diagonal
/// sheen, and a grey studio backdrop with a single soft floor shadow.
struct AppIconDeviceMockup: View {
    let icon: AppearanceStore.AppIcon
    let reduceMotion: Bool

    @Environment(AppEnvironment.self) private var app

    /// The scheme the device is drawn for: the app's own appearance
    /// choice, with "system" resolved from the screen's traits (the
    /// picker page forces its stage dark, so the environment scheme
    /// cannot be trusted here).
    private var studioScheme: ColorScheme {
        switch app.appearance.theme {
        case .light: return .light
        case .dark: return .dark
        case .system: return UIScreen.main.traitCollection.userInterfaceStyle == .light ? .light : .dark
        }
    }

    private var palette: AppIconStudioPalette { AppIconStudioPalette(scheme: studioScheme) }

    var body: some View {
        let palette = palette
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(colors: [palette.backdropTop, palette.backdropBottom],
                                     startPoint: .top, endPoint: .bottom))
            RadialGradient(colors: [icon.glowColor.opacity(palette.backdropGlowOpacity), .clear],
                           center: UnitPoint(x: 0.5, y: 0.36), startRadius: 12, endRadius: 250)
            Ellipse()
                .fill(Color.black.opacity(palette.shadowOpacity))
                .frame(width: 225, height: 28)
                .blur(radius: 13)
                .offset(y: 184)
            device(palette: palette)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 440)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
            .stroke(palette.cardStroke, lineWidth: 1))
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: icon)
    }

    /// The phone itself: titanium slab, side buttons and front face in
    /// one group, tilted together so the left side turns toward us.
    /// When the selection changes the washes above and inside animate;
    /// the icon artwork itself swaps in place, never crossfading over
    /// its own ghost.
    private func device(palette: AppIconStudioPalette) -> some View {
        let m = AppIconDeviceMockupMetrics.self
        return ZStack {
            RoundedRectangle(cornerRadius: m.frameCornerRadius, style: .continuous)
                .fill(LinearGradient(colors: [palette.frameMid, palette.sideSlab],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: m.frontWidth, height: m.frontHeight)
                .offset(x: m.bodyOffsetX, y: m.bodyOffsetY)
            sideButtons(palette: palette)
            frontFace(palette: palette)
                .offset(x: m.frontOffsetX, y: m.frontOffsetY)
        }
        .frame(width: m.containerWidth, height: m.containerHeight)
        .rotation3DEffect(.degrees(m.tiltDegrees), axis: (x: 0.14, y: 1, z: 0), anchor: .center, perspective: 0.55)
        .shadow(color: .black.opacity(palette.shadowOpacity * 0.75), radius: 22, x: -12, y: 20)
    }

    /// The action button above the two volume pills, sitting proud of
    /// the side band, plus the antenna bands that cross the rim near
    /// the top and bottom — the details the reference shots all share.
    private func sideButtons(palette: AppIconStudioPalette) -> some View {
        let m = AppIconDeviceMockupMetrics.self
        return ZStack {
            sideButton(palette: palette, height: 22)
                .offset(x: m.buttonCentreX, y: m.actionButtonCentreY)
            sideButton(palette: palette, height: 38)
                .offset(x: m.buttonCentreX, y: m.volumeUpCentreY)
            sideButton(palette: palette, height: 38)
                .offset(x: m.buttonCentreX, y: m.volumeDownCentreY)
            Rectangle()
                .fill(palette.frameLight.opacity(0.5))
                .frame(width: m.sideDepth, height: 1.6)
                .offset(x: m.antennaCentreX, y: m.antennaTopY)
            Rectangle()
                .fill(palette.frameLight.opacity(0.5))
                .frame(width: m.sideDepth, height: 1.6)
                .offset(x: m.antennaCentreX, y: m.antennaBottomY)
        }
    }

    private func sideButton(palette: AppIconStudioPalette, height: CGFloat) -> some View {
        Capsule()
            .fill(LinearGradient(colors: [palette.frameLight, palette.frameMid],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: 5, height: height)
            .overlay(Capsule().stroke(Color.white.opacity(palette.rimOpacity * 0.5), lineWidth: 0.5))
    }

    /// Titanium frame with its specular rim, the black bezel, and the
    /// screen inset inside both.
    private func frontFace(palette: AppIconStudioPalette) -> some View {
        let m = AppIconDeviceMockupMetrics.self
        return ZStack {
            RoundedRectangle(cornerRadius: m.frameCornerRadius, style: .continuous)
                .fill(LinearGradient(colors: [palette.frameLight, palette.frameMid, palette.frameDeep],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: m.frameCornerRadius, style: .continuous)
                .stroke(LinearGradient(colors: [Color.white.opacity(palette.rimOpacity),
                                                Color.white.opacity(palette.rimOpacity * 0.12),
                                                Color.black.opacity(0.18)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1.2)
            RoundedRectangle(cornerRadius: m.frameCornerRadius - m.bezelInset, style: .continuous)
                .fill(Color.black)
                .padding(m.bezelInset)
            screen(palette: palette)
                .padding(m.screenInset)
                .clipShape(RoundedRectangle(cornerRadius: m.frameCornerRadius - m.screenInset, style: .continuous))
        }
        .frame(width: m.frontWidth, height: m.frontHeight)
    }

    /// Wallpaper washed with the icon's own light, the status bar, the
    /// one icon in its first-slot place, the home indicator — and one
    /// soft diagonal sheen across the glass, like the studio light
    /// catching the real screen.
    private func screen(palette: AppIconStudioPalette) -> some View {
        let m = AppIconDeviceMockupMetrics.self
        return ZStack {
            palette.wallpaper
            RadialGradient(colors: [icon.glowColor.opacity(palette.wallpaperGlowOpacity), .clear],
                           center: UnitPoint(x: 0.28, y: 0.16), startRadius: 4, endRadius: 150)
            VStack(spacing: 0) {
                statusBar(palette: palette)
                iconCell(palette: palette)
                    .padding(.top, 18)
                Spacer(minLength: 0)
                Capsule()
                    .fill(palette.screenInk.opacity(0.35))
                    .frame(width: 46, height: 3.5)
                    .padding(.bottom, 4)
            }
            .padding(.horizontal, 11)
            .padding(.top, 9)
            LinearGradient(colors: [Color.white.opacity(palette.sheenOpacity),
                                    Color.white.opacity(palette.sheenOpacity * 0.25),
                                    .clear],
                           startPoint: .topLeading,
                           endPoint: UnitPoint(x: 0.8, y: 0.6))
        }
        .frame(width: m.screenWidth, height: m.screenHeight)
    }

    /// Time on the left, signal/wifi/battery on the right, and the
    /// Dynamic Island centred over both — black in either scheme, with
    /// its camera lens sitting inside, because that is the hardware.
    private func statusBar(palette: AppIconStudioPalette) -> some View {
        ZStack {
            Capsule()
                .fill(Color.black)
                .frame(width: 50, height: 15)
                .overlay(alignment: .trailing) {
                    Circle()
                        .fill(Color(red: 0.10, green: 0.11, blue: 0.14))
                        .frame(width: 5, height: 5)
                        .padding(.trailing, 4)
                }
            HStack {
                Text("9:41")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.screenInk)
                Spacer()
                statusGlyphs(palette: palette)
            }
        }
        .frame(height: 20)
    }

    /// Signal bars, a wifi fan and a battery, each drawn from simple
    /// shapes in the screen's ink — no glyph fonts, no images.
    private func statusGlyphs(palette: AppIconStudioPalette) -> some View {
        HStack(spacing: 4) {
            HStack(alignment: .bottom, spacing: 1.3) {
                ForEach(0..<4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 0.8, style: .continuous)
                        .fill(palette.screenInk)
                        .frame(width: 2.4, height: 3.5 + CGFloat(index) * 1.6)
                }
            }
            wifiGlyph(palette: palette)
            batteryGlyph(palette: palette)
        }
    }

    private func wifiGlyph(palette: AppIconStudioPalette) -> some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height + 1)
            for radius in [3.4, 6.2, 9.0] {
                var path = Path()
                let steps = 12
                for step in 0...steps {
                    let angle = Double.pi * (1.22 + 0.56 * Double(step) / Double(steps))
                    let point = CGPoint(x: centre.x + radius * CGFloat(cos(angle)),
                                        y: centre.y + radius * CGFloat(sin(angle)))
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                context.stroke(path, with: .color(palette.screenInk),
                               style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            }
            context.fill(Path(ellipseIn: CGRect(x: centre.x - 1, y: centre.y - 2.4, width: 2, height: 2)),
                         with: .color(palette.screenInk))
        }
        .frame(width: 13, height: 9)
    }

    private func batteryGlyph(palette: AppIconStudioPalette) -> some View {
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2.4, style: .continuous)
                    .stroke(palette.screenInk.opacity(0.5), lineWidth: 0.8)
                    .frame(width: 16, height: 8)
                RoundedRectangle(cornerRadius: 1.4, style: .continuous)
                    .fill(palette.screenInk)
                    .frame(width: 11, height: 5)
                    .padding(.leading, 1.5)
            }
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(palette.screenInk.opacity(0.5))
                .frame(width: 1.6, height: 3.4)
        }
    }

    /// The first Home Screen slot, and the only one filled — the
    /// reference screen is clean, so this one is too. The artwork swaps
    /// in place when the carousel settles; nothing crossfades.
    private func iconCell(palette: AppIconStudioPalette) -> some View {
        let m = AppIconDeviceMockupMetrics.self
        return HStack {
            VStack(spacing: 2.5) {
                Image(icon.previewImageName)
                    .resizable()
                    .scaledToFit()
                    .frame(width: m.iconSide, height: m.iconSide)
                    .clipShape(RoundedRectangle(cornerRadius: m.iconCornerRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                Text("modula")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(palette.screenInk)
                    .shadow(color: studioScheme == .dark ? .black.opacity(0.45) : .clear, radius: 1, y: 0.5)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 1)
        .accessibilityHidden(true)
    }
}

struct ComponentCatalogView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var query = ""

    var body: some View {
        @Bindable var appearance = app.appearance
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                catalog("Live Appearance") {
                    VStack(spacing: 12) {
                        ModulaSegmentedControl("Theme", selection: $appearance.theme, options: AppearanceStore.Theme.allCases) { settingsDisplayTitle($0.rawValue) }
                        HStack {
                            Picker("Dark Canvas", selection: $appearance.darkStyle) { ForEach(AppearanceStore.DarkStyle.allCases) { Text($0.title).tag($0) } }
                            Picker("Light Canvas", selection: $appearance.lightStyle) { ForEach(AppearanceStore.LightStyle.allCases) { Text($0.title).tag($0) } }
                        }
                        HStack {
                            Picker("Accent", selection: $appearance.accent) { ForEach(AppearanceStore.Accent.allCases) { Text($0.title).tag($0) } }
                            Picker("Font", selection: $appearance.fontFamily) { ForEach(AppearanceStore.FontFamily.allCases, id: \.self) { Text(settingsDisplayTitle($0.rawValue)).tag($0) } }
                        }
                        ModulaSegmentedControl("Density", selection: $appearance.density, options: AppearanceStore.Density.allCases) { settingsDisplayTitle($0.rawValue) }
                    }
                }
                AppearancePreviewView()
                catalog("Advanced Interaction") {
                    NavigationLink {
                        AdvancedInteractionCatalogView()
                    } label: {
                        Label("Open interaction laboratory", systemImage: "hand.tap")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
                    }
                    .accessibilityIdentifier("catalog.advanced-interaction")
                }
                catalog("Content & Posts") {
                    NavigationLink {
                        ContentPostCatalogView()
                    } label: {
                        Label("Open universal content laboratory", systemImage: "rectangle.stack.badge.play")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
                    }
                    .accessibilityIdentifier("catalog.content-posts")
                }
                catalog("Profile") {
                    NavigationLink {
                        ProfileCatalogLabView()
                    } label: {
                        Label("Open profile media laboratory", systemImage: "person.crop.rectangle.stack")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
                    }
                    .accessibilityIdentifier("catalog.profile")
                }
                catalog("Buttons & controls") {
                    VStack {
                        ModulaButton(title: "Primary Button", symbol: "sparkles") {}
                        ModulaButton(title: "Primary Button", isLoading: true, loadingTitle: "Working…") {}
                        ModulaButton(title: "Disabled Button") {}.disabled(true)
                        FormFieldCatalogSample()
                        HStack {
                            ModulaIconButton(title: "Search", symbol: "magnifyingglass") {}
                            ModulaChip(title: "Selected", selected: true) {}
                            ModulaChip(title: "Available") {}
                        }
                    }
                }
                catalog("Typography") {
                    VStack(alignment: .leading) {
                        ModulaText(text: "Hero typography", role: .hero)
                        ModulaText(text: "Section title", role: .title)
                        ModulaText(text: "Body copy follows Dynamic Type.", role: .body)
                        ModulaText(text: "0123456789 · Supporting caption", role: .caption)
                        TypographyPreviewCard(family: appearance.fontFamily)
                    }
                }
                catalog("Identity & status") {
                    ViewThatFits(in: .horizontal) {
                        HStack { ModulaAvatar(initials: "M", size: 56); ModulaBadge(title: "Verified", symbol: "checkmark.seal"); ModulaBadge(title: "Installed", symbol: "arrow.down.circle") }
                        VStack(alignment: .leading) { ModulaAvatar(initials: "M", size: 56); ModulaBadge(title: "Verified", symbol: "checkmark.seal"); ModulaBadge(title: "Installed", symbol: "arrow.down.circle") }
                    }
                }
                catalog("Forms & rows") {
                    VStack {
                        ModulaSearchField(text: $query)
                        ModulaListRow(title: "Appearance", subtitle: "Live settings", symbol: "paintpalette") {}
                        ModulaListRow(title: "Static information", subtitle: "No fake action", symbol: "info.circle")
                    }
                }
                catalog("Metrics") { ModulaMetadataRail(values: [("24", "Modules"), ("1", "Runtime"), ("Swift", "Shell")]) }
                catalog("States") {
                    VStack {
                        ModulaLoadingState(title: "Loading state")
                        ModulaEmptyState(title: "Empty state", message: "Nothing here yet.", symbol: "tray")
                        ModulaErrorState(message: "A recoverable error state.") {}
                    }
                }
                if let product = app.catalogue.product("digital.modula.vault-notes") {
                    catalog("Product Hub") { VStack { ProductHero(product: product) {}; ProductCard(product: product, installed: true) {} } }
                }
                catalog("Global navigation accessory") {
                    VStack(alignment: .leading, spacing: 8) {
                        ShellAccessoryDock(route: .home("following"))
                        Text("The five-item native tab bar is the live shell chrome below this catalog. AI Mode is a pull-from-top action beside Search, Refresh, and Command.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                catalog("Pull actions") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Pull down to refresh. While pulled, slide left for Command, right for Search, and further right for AI Mode.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        ModulaPullActionsChooser(destination: .refresh, refreshing: false, progress: 1)
                    }
                }
                catalog("Global sidebar") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Leading overlay for library and account destinations. The five root tabs stay in the tab bar; route contexts live in the tab accessory.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        ShellSidebarTrigger()
                        ForEach(ShellSidebarDestination.allCases) { item in
                            ModulaListRow(title: item.title, subtitle: item.subtitle, symbol: item.symbol)
                        }
                    }
                }
                catalog("Messages, stories, profile accent") {
                    VStack(alignment: .leading, spacing: 16) {
                        MessageBubble(message: MessagingFixtures.thread()[1]) { _ in }
                        MessageBubble(message: MessagingFixtures.thread()[0]) { _ in }
                        HStack(spacing: 16) {
                            StoryRing(state: .unseen, accent: app.appearance.liveAccent)
                            StoryRing(state: .seen, accent: app.appearance.liveAccent)
                            StoryRing(state: .own, accent: app.appearance.liveAccent)
                        }
                        StoryProgressBar(count: 4, index: 1, progress: 0.4)
                        ProfileAccentPicker(selection: .constant(.violet), writable: true)
                    }
                }
                catalog("Creation Studio") {
                    VStack(alignment: .leading, spacing: 12) {
                        AudiencePicker(selection: .constant(.everyone))
                        DraftStatusView(saved: true, publishing: false)
                        CreationToolDock(
                            kind: .post,
                            capabilities: .production,
                            developerMode: true,
                            accent: app.appearance.liveAccent,
                            photoPicker: { EmptyView() },
                            videoPicker: { EmptyView() },
                            onTool: { _ in }
                        )
                    }
                }
                catalog("Command platform") {
                    VStack(alignment: .leading, spacing: 12) {
                        CommandRow(
                            command: ModulaCommand(
                                id: "create.post",
                                title: "Create Post",
                                icon: .init("square.and.pencil"),
                                category: .create,
                                action: .composeStart(.post)
                            ),
                            selected: false,
                            action: {}
                        )
                        DraftRow(
                            item: DraftLibraryItem(
                                id: "sample",
                                kind: .post,
                                preview: "Profile should become the social OS home",
                                lastEdited: Date(),
                                mediaCount: 0,
                                audienceTitle: nil
                            ),
                            onContinue: {},
                            onDelete: {}
                        )
                        SharePreview(payload: .module(id: "digital.modula.vault-notes", name: "Vault Notes", publisher: "Modula"))
                        CollectionCard(collection: ModulaCollection(
                            id: "sample",
                            name: "Design inspiration",
                            storage: .local,
                            itemIDs: ["a", "b"],
                            createdAt: Date(),
                            updatedAt: Date(),
                            isDefault: false
                        ))
                    }
                }
            }
            .padding(18)
        }
        .modulaSoftScrollEdge()
        .modulaCanvas()
        .navigationTitle("Components")
        .accessibilityIdentifier("developer.components")
    }

    private func catalog<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ModulaSection(title: title) { content() }
    }
}

private struct ProfileCatalogLabView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                lab("Profile Hero", note: "Uses the production cover crop, progressive fade, overlap geometry, and authenticated media loader.") {
                    ProfileCover(
                        coverURL: app.profile.ownProfile?.coverURL,
                        coverColour: app.profile.ownProfile?.coverColour ?? "#369CAA",
                        safeAreaTop: 0,
                        pocketCenterX: ModulaLayout.contentInset + 52,
                        pocketRadius: 60
                    )
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
                }
                lab("Avatar states", note: "Absent media uses initials. Loading and network failure remain visually distinct from absence.") {
                    HStack(spacing: ModulaSpacing.md) {
                        avatarState("Absent", url: nil)
                        VStack(spacing: 6) {
                            ProgressView().frame(width: 64, height: 64).background(Color.primary.opacity(0.05), in: Circle())
                            Text("Loading").font(.caption2).foregroundStyle(.secondary)
                        }
                        avatarState("Failure", url: URL(string: "https://invalid.example.test/avatar.jpg"))
                        if let url = app.profile.ownProfile?.avatarURL { avatarState("Live", url: url) }
                    }
                }
                lab("Cover states", note: "The fallback is intentional Modula artwork; unavailable remote media exposes retry instead of appearing absent.") {
                    VStack(spacing: ModulaSpacing.sm) {
                        ProfileCover(coverURL: nil, coverColour: "#369CAA", safeAreaTop: 0)
                            .frame(height: 170).clipShape(RoundedRectangle(cornerRadius: ModulaRadius.medium))
                        ProfileCover(coverURL: URL(string: "https://invalid.example.test/cover.jpg"), coverColour: "#369CAA", safeAreaTop: 0)
                            .frame(height: 170).clipShape(RoundedRectangle(cornerRadius: ModulaRadius.medium))
                    }
                }
                lab("Large Dynamic Type", note: "Identity content may grow without changing media ownership or creating a second profile layout.") {
                    HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                        ModulaAvatar(initials: "AR", size: 72)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Alex Rivers").font(.title2.bold())
                            Text("@alex · Product designer and photographer")
                            Text("Joined September 2026").foregroundStyle(.secondary)
                        }
                    }
                    .environment(\.dynamicTypeSize, .accessibility3)
                }
            }
            .padding(ModulaSpacing.md)
        }
        .modulaCanvas()
        .navigationTitle("Profile Lab")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("catalog.profile.lab")
    }

    private func avatarState(_ title: String, url: URL?) -> some View {
        VStack(spacing: 6) {
            ModulaAvatar(initials: "AR", url: url, size: 64)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func lab<Content: View>(_ title: String, note: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text(title).font(.headline)
            Text(note).font(.footnote).foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ModulaSpacing.md)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: ModulaRadius.large))
    }
}

/// Developer catalog sample for `ModulaFormField` (focus, validation, secure toggle).
private struct FormFieldCatalogSample: View {
    private enum Field: Hashable { case email, secret }
    @State private var email = "name@"
    @State private var secret = ""
    @FocusState private var focused: Field?

    var body: some View {
        VStack(spacing: ModulaSpacing.sm) {
            ModulaFormField(title: "Email", symbol: "envelope", text: $email,
                            message: SignInView.looksLikeEmail(email) ? nil : "That email address looks incomplete.",
                            focus: $focused, focusValue: Field.email, identifier: "catalog.form-field.email")
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
            ModulaFormField(title: "Password", symbol: "lock", text: $secret, kind: .secure,
                            focus: $focused, focusValue: Field.secret, identifier: "catalog.form-field.secret")
        }
    }
}


/// Glass intensity: Clear (iOS 26 clear glass), Standard, or Frosted (extra material backing).

// MARK: - Glass search bar

/// Pins the search capsule at the top. On iOS 26 `safeAreaBar` lets the scroll view's soft top
/// edge blur extend under it, so rows scrolling up dissolve behind the glass instead of
/// running sharp under it.
private struct SettingsSearchBarPlacement: ViewModifier {
    @Binding var query: String
    @Binding var presented: Bool
    var onSubmit: () -> Void = {}

    func body(content: Content) -> some View {
        // safeAreaInset, not iOS 26 safeAreaBar: the bar adds its own
        // system scroll-edge treatment, which stacked on the measured
        // ModulaEdgeBlur behind the chrome and let content read through
        // the capsule. The inset reserves the space; the one blur the
        // root draws is the only thing behind it.
        content.safeAreaInset(edge: .top, spacing: 0) { bar }
    }

    private var bar: some View {
        SettingsGlassSearchBar(text: $query, presented: $presented, onSubmit: onSubmit)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 8)
    }
}

/// Capsule Liquid Glass field matching the 44pt header glass buttons, interactive while focused,
/// with an inline clear button and a Cancel capsule that clears and dismisses.
private struct SettingsGlassSearchBar: View {
    @Binding var text: String
    @Binding var presented: Bool
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }

    private var active: Bool { focused || !text.isEmpty }

    var body: some View {
        ModulaGlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("Search Settings", text: $text)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit(onSubmit)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("settings.search")
                    ModulaClearFieldButton(isVisible: !text.isEmpty) { text = "" }
                }
                .padding(.leading, 14)
                .padding(.trailing, text.isEmpty ? 14 : 8)
                .frame(height: 44)
                .contentShape(Capsule())
                .onTapGesture { focused = true }
                .modulaGlass(in: Capsule(), interactive: focused, specular: true)

                if active {
                    Button {
                        text = ""
                        focused = false
                        presented = false
                    } label: {
                        Text("Cancel")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: Capsule(), interactive: true)
                    .accessibilityIdentifier("settings.search.cancel")
                    .transition(motionPolicy.transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .leading))))
                }
            }
        }
        .animation(motionPolicy.animation(.snappy(duration: 0.25)), value: active)
        .animation(motionPolicy.animation(.easeOut(duration: 0.15)), value: text.isEmpty)
        // The collapsed-header magnifying glass still "presents" search: focus the field.
        .onChange(of: presented) { _, isPresented in
            if isPresented != focused { focused = isPresented }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused != presented { presented = isFocused }
        }
    }
}

/// Atlas v5 category names used as search breadcrumbs. Presentation only: routes are unchanged.
enum SettingsV5Category {
    static let order = [
        "Moliboo", "Account & Membership", "Appearance & Accessibility",
        "Notifications & Communication", "Privacy & Security", "Content, Social & Activity",
        "Modules & Marketplace", "Intelligence & Agents", "Connections & Automations",
        "Devices, Storage & Sync", "Help, Legal & About", "Developer & Labs"
    ]

    static func rank(_ title: String) -> Int { order.firstIndex(of: title) ?? order.count }

    static func title(for route: SettingsRoute) -> String {
        switch route {
        case .moliboo: "Moliboo"
        case .account, .premium, .creator, .passkeys, .qrCode, .family, .monetisation, .verification: "Account & Membership"
        case .privacy, .safety: "Privacy & Security"
        case .appearance, .personalisation, .accessibility, .language, .translate, .keyboard, .timeUnits: "Appearance & Accessibility"
        case .notifications, .chats, .audio, .digests, .focus: "Notifications & Communication"
        case .feed, .media, .camera, .photos, .gestures, .sharing, .finder: "Content, Social & Activity"
        case .modules, .features, .updates: "Modules & Marketplace"
        case .intelligence: "Intelligence & Agents"
        case .connectors, .integrations, .widgets, .location: "Connections & Automations"
        case .dataStorage, .battery, .network, .migration: "Devices, Storage & Sync"
        case .help, .whatsNew, .about: "Help, Legal & About"
        case .developer, .labs: "Developer & Labs"
        default: "Settings"
        }
    }
}


// MARK: - Custom navigation (tab bar)

/// Settings › Appearance › Custom navigation (t226u/t227u). "In your tab bar" is an ordered list
/// with native drag handles (Home pinned with a lock, − removes); "More destinations" adds with +.
/// Presets, per-tab icon + colour, and bar options all preview live and save locally
/// (`AppearanceStore.tabBar` + `TabBarCustomization`).
struct CustomNavigationSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    @State private var notice: String?
    @State private var noticeToken = 0
    @State private var editingTab: AppTab?
    @State private var editMode: EditMode = .active

    private var custom: TabBarCustomization { TabBarCustomization.shared }

    var body: some View {
        let bar = app.appearance.tabBar
        let more = AppTab.barCandidates.filter { !bar.contains($0) }
        List {
            Section {
                CustomNavigationPreviewBar(tabs: bar)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                presetGrid(bar: bar)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
            } header: {
                Text("Preview")
            } footer: {
                Text("Identity is always the circle beside the bar.")
            }

            Section {
                ForEach(bar) { tab in
                    barRow(tab, bar: bar)
                        .moveDisabled(tab == .home)
                        .listRowBackground(CustomNavigationRowGlass())
                }
                .onMove { from, to in move(from: from, to: to) }
            } header: {
                Text("In your tab bar · \(bar.count) of \(AppTab.maxBarCount)")
            } footer: {
                Text("Drag to reorder. Tap a tab to change its icon and colour.")
            }

            if !more.isEmpty {
                Section {
                    ForEach(more) { tab in
                        moreRow(tab, full: bar.count >= AppTab.maxBarCount)
                            .listRowBackground(CustomNavigationRowGlass())
                    }
                } header: {
                    Text("More destinations")
                } footer: {
                    if bar.count >= AppTab.maxBarCount {
                        Text("Your bar is full at \(AppTab.maxBarCount) tabs. Remove one above to add another.")
                    }
                }
            }

            accessorySection
            lookSection
            behaviourSection

            Section {
                Button { restore() } label: {
                    Label("Restore to default", systemImage: "arrow.counterclockwise")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .modulaGlass(in: Capsule(), interactive: true)
                .disabled(bar == AppTab.defaultBar && !custom.isCustomised && app.appearance.accessoryBar == .default)
                .opacity(bar == AppTab.defaultBar && !custom.isCustomised && app.appearance.accessoryBar == .default ? 0.5 : 1)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("custom-navigation.restore")
            }
        }
        .environment(\.editMode, $editMode)
        .scrollContentBackground(.hidden)
        .overlay(alignment: .bottom) { toast }
        .modulaSoftScrollEdge()
        .modulaCanvas()
        .navigationTitle("Custom navigation")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingTab) { tab in
            // Shared-sheet step 5.
            ModulaSheet(sizing: .form) {
                TabAppearanceSheet(tab: tab)
            }
            .modulaSheetStyle()
        }
    }

    // The notice itself is the island's (2026-12-16); nothing drawn here.
    @ViewBuilder private var toast: some View { EmptyView() }

    private func presetGrid(bar: [AppTab]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(TabBarPreset.allCases) { preset in
                let active = bar == AppTab.sanitizedBar(preset.tabs)
                Button { apply(preset) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: preset.symbol).font(.body.weight(.semibold))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(preset.title).font(.subheadline.weight(.semibold))
                            Text("\(preset.tabs.count) tabs").font(.caption).foregroundStyle(active ? Color.modulaOnPrimary.opacity(0.75) : .secondary)
                        }
                        Spacer(minLength: 0)
                        if active { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                    }
                    .foregroundStyle(active ? Color.modulaOnPrimary : Color.primary)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .background {
                        if active { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.modulaPrimaryFill) }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
                .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
                .accessibilityLabel("\(preset.title) preset: \(preset.tabs.map(\.title).joined(separator: ", "))")
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("custom-navigation.preset.\(preset.rawValue)")
            }
        }
        if !TabBarPreset.allCases.contains(where: { bar == AppTab.sanitizedBar($0.tabs) }) {
            // No preset is selected because none matches: say so, rather
            // than four identical cards implying no arrangement at all.
            Label("Custom arrangement", systemImage: "checkmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("custom-navigation.preset.custom")
        }
        }
    }

    private func icon(_ tab: AppTab, selected: Bool = false) -> some View {
        let tint = custom.tint(for: tab).color
        return Image(systemName: custom.symbol(for: tab, selected: selected))
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(tint ?? Color.primary)
            .frame(width: 40, height: 40)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: false)
            .accessibilityHidden(true)
    }

    private func barRow(_ tab: AppTab, bar: [AppTab]) -> some View {
        HStack(spacing: 12) {
            if tab == .home {
                Image(systemName: "lock.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .accessibilityLabel("Pinned")
            } else {
                Button { remove(tab) } label: {
                    Image(systemName: "minus")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.borderless)
                .modulaGlass(in: Circle(), interactive: true)
                .accessibilityLabel("Remove \(tab.title)")
                .accessibilityIdentifier("custom-navigation.remove.\(tab.rawValue)")
            }
            Button { editingTab = tab } label: {
                HStack(spacing: 12) {
                    icon(tab, selected: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tab.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                        Text(tab == .home ? "Always first" : tab.blurb)
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Text("\((bar.firstIndex(of: tab) ?? 0) + 1)")
                        .font(.caption.weight(.bold)).monospacedDigit()
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityHint("Change icon and colour")
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("custom-navigation.bar.\(tab.rawValue)")
    }

    private func moreRow(_ tab: AppTab, full: Bool) -> some View {
        HStack(spacing: 12) {
            Button { add(tab) } label: {
                Image(systemName: "plus")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(full ? Color.secondary : Color.modulaOnPrimary)
                    .frame(width: 30, height: 30)
                    .background(full ? Color.clear : Color.modulaPrimaryFill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.borderless)
            .modulaGlass(in: Circle(), interactive: true)
            .disabled(full)
            .opacity(full ? 0.4 : 1)
            .accessibilityLabel("Add \(tab.title)")
            .accessibilityHint(full ? "Your bar is full. Remove a tab first." : "")
            .accessibilityIdentifier("custom-navigation.add.\(tab.rawValue)")
            Button { editingTab = tab } label: {
                HStack(spacing: 12) {
                    icon(tab)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tab.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                        Text(tab.blurb).font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
        .moveDisabled(true)
    }

    /// Tab bar v2: the visible accessory bar and its panel, edited over
    /// the same versioned value the bar reads — every control here changes
    /// the real bar immediately. Hold identity joined when the gesture
    /// did; no tab-scrub toggle, because scrub was not built (the Modules
    /// summon outranks it) and a toggle for a gesture that does not exist
    /// would be a fake row.
    @ViewBuilder private var accessorySection: some View {
        let bar = app.appearance.accessoryBar
        // Enabled contexts in the user's order, then the rest, so one
        // reorderable list edits order and enablement together.
        let display = bar.contexts + AccessoryBarContext.allCases.filter { !bar.contexts.contains($0) }
        Section {
            optionRow("Accessory tray") {
                ModulaSegmentedControl(
                    segments: AccessoryBarPresentation.allCases.map { .init(id: $0, title: $0.title) },
                    selection: animated(Binding(
                        get: { app.appearance.accessoryBar.presentation },
                        set: { app.appearance.accessoryBar.presentation = $0 })))
            }
            .accessibilityIdentifier("custom-navigation.accessory.presentation")
            if bar.presentation != .off {
                optionRow("Where") {
                    ModulaSegmentedControl(
                        segments: AccessoryBarVisibility.scopes.map { .init(id: $0, title: $0.title) },
                        selection: animated(Binding(
                            get: { app.appearance.accessoryBar.visibility },
                            set: { app.appearance.accessoryBar.visibility = $0 })))
                }
            }
            ForEach(display) { context in
                accessoryContextRow(context, bar: bar)
                    .listRowBackground(CustomNavigationRowGlass())
            }
            .onMove { from, to in moveAccessoryContexts(display: display, from: from, to: to) }
            Picker("Hold identity", selection: Binding(
                get: { app.appearance.accessoryBar.identityLongPress },
                set: { app.appearance.accessoryBar.identityLongPress = $0 })) {
                ForEach(IdentityLongPressAction.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .tint(.primary)
            .listRowBackground(CustomNavigationRowGlass())
            .accessibilityIdentifier("custom-navigation.identity-long-press")
            .moveDisabled(true)
        } header: {
            Text("Accessory bar & panels")
        } footer: {
            Text("On demand keeps one bar: tap the small handle above it, or pull it up, and the tray appears with the same contexts and actions, smaller. Swipe it down, tap the handle again, or choose an action to put it away; holding Home opens it too. Always show is the permanent bar, exactly as it was. The first context is the one the tray opens on. Drag to reorder. Swipe sideways to change context and up to show everything — or always tap the context name and the chevron. Tools lives on Home; other tabs show Modules and Quick. Swipe up on your identity for its panel, hold it for the choice above, and swipe a panel's header down to close it — you can always tap outside instead.")
        }
    }

    private func accessoryContextRow(_ context: AccessoryBarContext,
                                     bar: AccessoryBarCustomization) -> some View {
        let enabled = bar.contexts.contains(context)
        return HStack(spacing: 12) {
            Image(systemName: context.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary)
                .frame(width: 40, height: 40)
                .modulaGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(context.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    if bar.contexts.first == context {
                        Text("First")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(context.blurb)
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Toggle(context.title, isOn: Binding(
                get: { app.appearance.accessoryBar.contexts.contains(context) },
                set: { setAccessoryContext(context, enabled: $0) }))
                .labelsHidden()
                .accessibilityLabel("Show \(context.title)")
                .accessibilityIdentifier("custom-navigation.accessory.\(context.rawValue)")
        }
        .padding(.vertical, 2)
    }

    private func setAccessoryContext(_ context: AccessoryBarContext, enabled: Bool) {
        var contexts = app.appearance.accessoryBar.contexts
        if enabled {
            guard !contexts.contains(context) else { return }
            contexts.append(context)
        } else {
            guard contexts.count > 1 else {
                flash("Keep at least one context, or turn the accessory tray off")
                return
            }
            contexts.removeAll { $0 == context }
        }
        if custom.haptics { HapticEngine.shared.play(.selection) }
        withAnimation(motionPolicy.animation(.snappy)) {
            app.appearance.accessoryBar.contexts = contexts
        }
    }

    private func moveAccessoryContexts(display: [AccessoryBarContext],
                                       from source: IndexSet, to destination: Int) {
        var ordered = display
        ordered.move(fromOffsets: source, toOffset: destination)
        let enabled = app.appearance.accessoryBar.contexts
        if custom.haptics { HapticEngine.shared.play(.selection) }
        app.appearance.accessoryBar.contexts = ordered.filter { enabled.contains($0) }
    }

    @ViewBuilder private var lookSection: some View {
        @Bindable var custom = TabBarCustomization.shared
        Section {
            optionRow("Icons") {
                ModulaSegmentedControl(segments: TabIconStyle.allCases.map { .init(id: $0, title: $0.title) }, selection: animated($custom.iconStyle))
            }
            // No tab-bar-size row: the live bar never honoured it (and
            // compact-on-scroll exists nowhere), so the row is gone rather
            // than lying. The stored field stays for a slice that builds
            // size with its metrics; labels, tint and haptics are live.
            // Find 1000: each pinned tab that has something real to
            // count chooses for itself, in bar order. A tab the bar
            // has no count for gets no row and no invented dot.
            let badged = app.appearance.tabBar.filter(\.hasTabBadge)
            if badged.isEmpty {
                Text("No tab in your bar has a badge. Activity, Chats and Drafts are the tabs that can.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowBackground(CustomNavigationRowGlass())
                    .accessibilityIdentifier("custom-navigation.badges.none")
            } else {
                ForEach(badged) { tab in
                    optionRow("\(tab.title) badge") {
                        ModulaSegmentedControl(
                            segments: TabBadgeStyle.allCases.map { .init(id: $0, title: $0.title) },
                            selection: animated(Binding(
                                get: { custom.badgeStyle(for: tab) },
                                set: { custom.setBadgeStyle($0, for: tab) })))
                        .accessibilityIdentifier("custom-navigation.badge.\(tab.rawValue)")
                    }
                }
            }
            Toggle("Show labels", isOn: animated($custom.showLabels))
                .listRowBackground(CustomNavigationRowGlass())
        } header: {
            Text("Look")
        } footer: {
            Text("A badge choice changes that tab only, not notifications or the app icon. Activity and Chats count unread items; Drafts counts unsent drafts on this iPhone. Labels off keeps the same bar and the same touch targets, icons only.")
        }
    }

    @ViewBuilder private var behaviourSection: some View {
        @Bindable var custom = TabBarCustomization.shared
        Section {
            Picker("Tap the tab you are on", selection: $custom.reselect) {
                ForEach(TabReselectAction.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .tint(.primary)
            .listRowBackground(CustomNavigationRowGlass())
            // No long-press-menu toggle: the live bar has no per-tab menu
            // to switch. Home long-press shows all tools; the rest is
            // reserved until each tab has real actions to offer.
            Toggle("Haptics", isOn: $custom.haptics)
                .listRowBackground(CustomNavigationRowGlass())
        } header: {
            Text("Behaviour")
        } footer: {
            Text("Tapping the tab you are on pops it to its start, or does this. Haptics cover tab taps, context changes and panels.")
        }
    }

    private func optionRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            content()
        }
        .padding(.vertical, 4)
        .listRowBackground(CustomNavigationRowGlass())
    }

    private func animated<Value>(_ binding: Binding<Value>) -> Binding<Value> {
        binding.animation(motionPolicy.animation(.snappy))
    }

    private func add(_ tab: AppTab) {
        var bar = app.appearance.tabBar
        guard bar.count < AppTab.maxBarCount else {
            flash("Up to \(AppTab.maxBarCount) tabs. Remove one first.")
            return
        }
        bar.append(tab)
        if custom.haptics { HapticEngine.shared.play(.selection) }
        commit(bar)
    }

    private func remove(_ tab: AppTab) {
        var bar = app.appearance.tabBar
        guard tab != .home, let index = bar.firstIndex(of: tab) else { return }
        guard bar.count > AppTab.minBarCount else {
            flash("Keep at least \(AppTab.minBarCount) tabs")
            return
        }
        bar.remove(at: index)
        if custom.haptics { HapticEngine.shared.play(.selection) }
        commit(bar)
    }

    private func move(from source: IndexSet, to destination: Int) {
        var bar = app.appearance.tabBar
        bar.move(fromOffsets: source, toOffset: max(destination, 1))
        if custom.haptics { HapticEngine.shared.play(.selection) }
        commit(bar)
    }

    private func apply(_ preset: TabBarPreset) {
        if custom.haptics { HapticEngine.shared.play(.selection) }
        custom.applyPresetLook(preset)
        commit(preset.tabs)
        UIAccessibility.post(notification: .announcement, argument: "\(preset.title) preset applied")
    }

    private func restore() {
        if custom.haptics { HapticEngine.shared.play(.selection) }
        custom.reset()
        app.appearance.accessoryBar = .default
        commit(AppTab.defaultBar)
    }

    private func commit(_ bar: [AppTab]) {
        let clean = AppTab.sanitizedBar(bar)
        withAnimation(motionPolicy.animation(.snappy)) { app.appearance.tabBar = clean }
    }

    private func flash(_ message: String) {
        if custom.haptics { HapticEngine.shared.play(.warning) }
        noticeToken += 1
        let token = noticeToken
        notice = message
        ModulaToastCenter.shared.show(message, symbol: "exclamationmark.triangle", tone: .warning)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            guard token == noticeToken else { return }
            // The automatic dismissal follows the same policy as the
            // entrance (M03): it used to slide out unconditionally.
            withAnimation(motionPolicy.animation(.snappy)) { notice = nil }
        }
    }
}

/// Per-tab icon + colour picker (Custom navigation → tap a tab).
private struct TabAppearanceSheet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    let tab: AppTab
    @Environment(\.dismiss) private var dismiss
    private var custom: TabBarCustomization { TabBarCustomization.shared }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    let tint = custom.tint(for: tab).color
                    VStack(spacing: 8) {
                        Image(systemName: custom.symbol(for: tab, selected: true))
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(tint ?? Color.primary)
                            .frame(width: 76, height: 76)
                            .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
                            .contentTransition(motionPolicy.symbolContentTransition)
                        Text(tab.title).font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)

                    Text("Icon").font(.headline)
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(Array(tab.iconChoices.enumerated()), id: \.offset) { index, choice in
                            let on = custom.iconIndex(for: tab) == index
                            Button {
                                HapticEngine.shared.play(.selection)
                                withAnimation(motionPolicy.animation(.snappy)) { custom.setIconIndex(index, for: tab) }
                            } label: {
                                Image(systemName: on ? choice.filled : choice.outline)
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(on ? Color.modulaOnPrimary : Color.primary)
                                    .frame(maxWidth: .infinity, minHeight: 60)
                                    .background {
                                        if on { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.modulaPrimaryFill) }
                                    }
                                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
                            .accessibilityLabel(index == 0 ? "Default icon" : "Alternate icon \(index)")
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }

                    Text("Colour").font(.headline)
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(TabIconTint.allCases) { option in
                            let on = custom.tint(for: tab) == option
                            Button {
                                HapticEngine.shared.play(.selection)
                                withAnimation(motionPolicy.animation(.snappy)) { custom.setTint(option, for: tab) }
                            } label: {
                                VStack(spacing: 6) {
                                    swatch(option)
                                        .frame(width: 40, height: 40)
                                        .overlay { Circle().strokeBorder(Color.primary, lineWidth: on ? 3 : 0).padding(-5) }
                                    Text(option.title)
                                        .font(.caption2.weight(on ? .semibold : .regular))
                                        .foregroundStyle(on ? Color.primary : Color.secondary)
                                        .fixedSize()
                                }
                                .frame(maxWidth: .infinity, minHeight: 72)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.title)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, 16)
            }
            .navigationTitle("\(tab.title) icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { MessagesDoneButton { dismiss() } }
            }
        }
    }

    @ViewBuilder private func swatch(_ option: TabIconTint) -> some View {
        if let color = option.color {
            Circle().fill(color)
        } else {
            Circle()
                .fill(LinearGradient(colors: [.black, .black, .white, .white], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { Circle().strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1) }
        }
    }
}

/// Glass row background for the Custom navigation list (solid with Reduce Transparency via modulaGlass).
private struct CustomNavigationRowGlass: View {
    var body: some View {
        Color.clear.modulaGlass(in: Rectangle(), interactive: false)
    }
}

/// Live, non-interactive copy of the bottom bar for the Custom navigation page.
private struct CustomNavigationPreviewBar: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    let tabs: [AppTab]

    var body: some View {
        let custom = TabBarCustomization.shared
        HStack(spacing: ShellTabBarMetrics.capsuleGap) {
        HStack(spacing: 2) {
            ForEach(Array(tabs.enumerated()), id: \.element) { offset, tab in
                let selected = offset == 0
                VStack(spacing: 3) {
                    Image(systemName: custom.symbol(for: tab, selected: selected))
                        .font(.system(size: custom.showLabels ? 18 : 21, weight: selected ? .semibold : .medium))
                        .foregroundStyle(custom.tint(for: tab).color ?? (selected ? app.appearance.liveAccent : Color.secondary))
                        .contentTransition(motionPolicy.symbolContentTransition)
                    if custom.showLabels {
                        Text(tab.title)
                            .font(.caption2.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: ShellTabBarMetrics.barHeight(for: dynamicTypeSize))
                .transition(motionPolicy.transition(.scale.combined(with: .opacity)))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .modulaGlass(in: Capsule(), interactive: false)
        // The circle the footer promises, with the real identity image.
        ModulaAvatar(initials: ProfileTabAvatarRenderer.initials(profile: app.profile.ownProfile, account: app.auth.account),
                     url: app.profile.ownProfile?.avatarURL,
                     size: ShellTabBarMetrics.identityDiameter(for: dynamicTypeSize))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tab bar preview: \(tabs.map(\.title).joined(separator: ", ")), and your identity circle")
    }
}


/// Settings root: hide the system top scroll-edge band; the shared progressive blur replaces it.
private struct SettingsTopEdgeEffectHidden: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

enum SettingsTopBlur {
    /// Pinned glass search bar: 44pt field + 4pt top + 8pt bottom padding.
    static let searchBarHeight: CGFloat = 56
    static let navigationBarHeight: CGFloat = 44
    /// The fade below the chrome, and only below it.
    static let fade: CGFloat = 28

    /// Everything the blur must stay solid behind: status area,
    /// navigation bar and the pinned search capsule.
    static func chromeHeight(safeTop: CGFloat) -> CGFloat {
        safeTop + navigationBarHeight + searchBarHeight
    }

    static func totalHeight(safeTop: CGFloat) -> CGFloat {
        chromeHeight(safeTop: safeTop) + fade
    }

    /// `ModulaEdgeBlur.solid` is a fraction of the blur's whole height.
    /// It was a hand-picked 0.45, which on a Dynamic Island phone held
    /// full strength for about 87 of the 159 pt of chrome — the ramp
    /// was already half gone through the title and the search field,
    /// so rows and the cover ghosted through both. Measured, the ramp
    /// starts exactly where the chrome ends.
    static func solidFraction(safeTop: CGFloat) -> CGFloat {
        let total = totalHeight(safeTop: safeTop)
        guard total > 0 else { return 0 }
        return chromeHeight(safeTop: safeTop) / total
    }
}



// MARK: - Accent live preview (t235u)

/// A small mock of where the accent shows (toggle, link, unread dot, progress, selected tab)
/// so you can judge a colour before leaving Appearance.


// MARK: - Recent settings searches

enum SettingsRecentSearches {
    static let key = "settings.search.recent"
    static var all: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func add(_ raw: String) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return }
        var list = all.filter { $0.caseInsensitiveCompare(q) != .orderedSame }
        list.insert(q, at: 0)
        UserDefaults.standard.set(Array(list.prefix(5)), forKey: key)
    }
    /// Round 47: drop one search (long-press a recent).
    static func remove(_ raw: String) {
        UserDefaults.standard.set(all.filter { $0.caseInsensitiveCompare(raw) != .orderedSame }, forKey: key)
    }
}

/// Last five searches that led somewhere (saved when you open a result); tap to search again.
struct SettingsRecentSearchesGroup: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let pick: (String) -> Void
    @State private var recents = SettingsRecentSearches.all

    var body: some View {
        if !recents.isEmpty {
            SettingsGroup(title: "Recent") {
                VStack(spacing: 0) {
                    ForEach(Array(recents.enumerated()), id: \.element) { index, q in
                        SettingsTileRow(title: q, symbol: "clock.arrow.circlepath") { pick(q) }
                            .contextMenu {
                                Button(role: .destructive) {
                                    SettingsRecentSearches.remove(q)
                                    withAnimation(reduceMotion ? nil : .snappy) { recents = SettingsRecentSearches.all }
                                } label: { Label("Remove from Recents", systemImage: "minus.circle") }
                            }
                        if index < recents.count - 1 { SettingsDivider() }
                    }
                    Button("Clear Recent Searches") {
                        UserDefaults.standard.removeObject(forKey: SettingsRecentSearches.key)
                        withAnimation(reduceMotion ? nil : .snappy) { recents = [] }
                        HapticEngine.shared.play(.selection)
                    }
                    .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .accessibilityIdentifier("settings.search.recent.clear")
                }
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
            .accessibilityIdentifier("settings.search.recent")
        }
    }
}

/// Finance discovery. Bundled code is not an installation: this sheet reads
/// the live catalogue and only ever offers what is real — open it when the
/// account has a runnable installation, go to Product Hub when a published
/// product exists (the one installer), or say plainly that it is not
/// available yet. No local installed flag, no invented price or version.
/// Debug builds additionally offer the zero-grant UI preview.
struct FinanceDiscoverySheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let go: (AppRoute) -> Void

    private var installed: Bool {
        app.catalogue.installations[FinanceBridge.moduleID]?.isRunnable == true
    }
    private var published: Bool { app.catalogue.product(FinanceBridge.moduleID) != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Finance").font(.largeTitle.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("What you earned on Modula, what is still pending, and your own bookkeeping beside it — invoices, expenses and receipts. Finance, not a bank: Modula holds no client money, and money only counts when the server confirms it.")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 10) {
                    Label("Overview — creator earnings, in and out, invoices due", systemImage: "chart.bar")
                    Label("Activity & Receipts — every row labelled by its source", systemImage: "list.bullet.rectangle")
                    Label("Get Paid — drafts, sent, overdue and paid invoices", systemImage: "doc.richtext")
                    Label("Amount-first keypad, tap to hide amounts, optional Face ID", systemImage: "lock")
                }
                .font(.subheadline)
                if !app.catalogue.loaded {
                    Text("Couldn’t check the catalogue yet, so this doesn’t guess whether Finance is available.")
                        .foregroundStyle(.secondary)
                    Button("Check again") { Task { await app.catalogue.load() } }
                        .buttonStyle(.modulaSecondary)
                } else if installed {
                    Button("Open Finance") { go(.module(FinanceBridge.moduleID, localPath: nil)) }
                        .buttonStyle(.modulaPrimary)
                        .accessibilityIdentifier("settings.finance.open")
                } else if published {
                    Text("Finance is in Product Hub. Installing there shows its permissions first — seeing your Modula earnings, and keeping your invoices and expenses.")
                        .foregroundStyle(.secondary)
                    Button("View in Product Hub") {
                        go(.productHub(.module(FinanceBridge.moduleID, .overview)))
                    }
                    .buttonStyle(.modulaPrimary)
                    .accessibilityIdentifier("settings.finance.productHub")
                } else {
                    Text("Finance isn’t available to install yet. It needs its server side live and a real published catalogue product first — there is no install button until then, and no data is invented in the meantime.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.finance.unavailable")
                }
                #if DEBUG
                if !installed {
                    Button("Preview the UI (Debug, no data)") {
                        go(.module(FinanceBridge.moduleID, localPath: FinanceBridge.previewPath))
                    }
                    .buttonStyle(.modulaSecondary)
                    .accessibilityHint("Looks at the bundled Finance screens with no installation, no server connection and no data.")
                    .accessibilityIdentifier("settings.finance.preview")
                }
                #endif
                Button("Done") { dismiss() }
                    .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
            }
            .padding(20)
        }
        .task { if !app.catalogue.loaded { await app.catalogue.load() } }
    }
}
