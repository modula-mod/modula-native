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
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Color.primary.opacity(0.8))
                    .textCase(.uppercase).padding(.leading, 14)
                    // M05: a real heading, so the VoiceOver Headings rotor can
                    // move group to group on a long Settings page.
                    .accessibilityAddTraits(.isHeader)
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

    /// 52pt rows; dividers stay hairlines (the minHeight used to apply to each divider too,
    /// which spaced Push › Notify me about rows ~110pt apart).
    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(subviews: content) { row in
                if row.containerValues.settingsIsDivider {
                    row
                } else {
                    row.frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                }
            }
        }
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

private struct AppearanceChoice<Value: Hashable>: View {
    let title: String
    let symbol: String?
    let value: Value
    @Binding var selection: Value
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button {
            selection = value
            HapticEngine.shared.play(.selection)
        } label: {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol) }
                Text(title).lineLimit(1).minimumScaleFactor(0.78)
                if selection == value { Image(systemName: "checkmark") }
            }
            .font(.subheadline.weight(.semibold))
            // Text/checkmark colour picked by the accent's luminance (white on yellow was unreadable).
            .foregroundStyle(selection == value ? Color.modulaOnPrimary : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(selection == value ? Color.modulaPrimaryFill : Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == value ? .isSelected : [])
    }

    static func onColor(_ color: Color) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return lum > 0.6 ? .black : .white
    }
}

private struct AppearanceMenuRow<Value: Hashable, Options: RandomAccessCollection>: View where Options.Element == Value {
    let title: String
    let symbol: String
    @Binding var selection: Value
    let options: Options
    let label: (Value) -> String

    var body: some View {
        HStack(spacing: ModulaLayout.iconRowSpacing) {
            SettingsIconTile(symbol: symbol)
            Text(title)
            Spacer()
            Picker(title, selection: $selection) {
                ForEach(Array(options), id: \.self) { option in Text(label(option)).tag(option) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
        .frame(minHeight: ModulaLayout.iconRowHeight)
    }
}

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
    /// The companion's own character, only when the server record names
    /// one this build can draw. A Genesis Personal is not a canon
    /// character (the live record carries DNA, no character key), so this
    /// is usually nil and no other character's face may stand in.
    var kind: ModulaMascotKind?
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
                kind: nil, dnaPalette: [], action: action)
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
                    ? "\(companion.displayFamilyLabel) · Studio, wardrobe and sounds"
                    : "Not named yet · Meet them in Moliboo",
                // The server key alone decides the face. The DNA body word
                // is never mapped to a kind: a body called "puff" is a form,
                // not the canon Puff. Entitlement is not consulted either,
                // because a bonded Moliboo is not a premium mascot to unlock.
                kind: companion.characterKey.flatMap { ModulaMascotKind(rawValue: $0) },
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var identityNamespace
    @State private var query = ""
    /// What the results list actually searches for: `query` debounced by
    /// ~150 ms so a fast typist doesn't re-scan the registry per keystroke.
    @State private var debouncedQuery = ""
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var searchPresented = false
    #if DEBUG
    @State private var debugScroll = ScrollPosition(edge: .top)
    #endif
    @State private var scrollY: CGFloat = 0
    @State private var avatarFrame: CGRect = .zero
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
    /// Round 47 speed: grouped results cached per debounced query. The body re-runs on every
    /// header-collapse scroll step, and each pass used to re-search and re-group the registry.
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
        SettingsScrollCanvas {
            settingsCanvasContent
        }
        .onScrollGeometryChange(for: CGFloat.self) {
            // Only -280...150 drives anything (stretch / collapse), and it is
            // snapped to 4 pt steps in the transform itself: scrollY is root
            // @State, so every write re-runs the whole Settings body - that
            // used to happen every 0.5 pt of the first screenful of scroll.
            ModulaScrollProgress.quantised(offsetY: $0.contentOffset.y + $0.contentInsets.top,
                                           step: 4, lower: -281, upper: 151)
        } action: { _, y in
            if y != scrollY { scrollY = y }
        }
        // Shared progressive blur instead of the system's opaque band (as on Profile / Discover):
        // hidden at rest, fades in once rows start sliding under the search bar.
        .modifier(SettingsTopEdgeEffectHidden())
        .overlay(alignment: .top) {
            ModulaEdgeBlur(
                edge: .top,
                tint: ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas,
                extendsIntoSafeArea: false,
                solid: 0.45,
                reduceTransparency: reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
            )
            .frame(height: ProfileFullBleedMetrics.windowSafeAreaTop + 44 + SettingsTopBlur.searchBarHeight + ModulaEdgeBlur.restingFade)
            .ignoresSafeArea(edges: .top)
            .opacity(Double(min(max(scrollY / 24, 0), 1)))
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        // Login's Spectral Drape world, dimmed for the glass cards (static under Reduce Motion,
        // solid under Reduce Transparency, paused off-screen by the drape itself).
        .overlay {
            if !isSearching {
                IslandAvatarMerge(frame: avatarFrame, reduceMotion: reduceMotion) { heroAvatar(size: 100) }
            }
        }
        // Title only once the hero header has collapsed: no cramped title between the buttons.
        .navigationTitle(collapse > 0.6 ? "Settings" : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Trailing, not leading: an invisible-but-present leading item sat in the same glass
            // group as Back and soaked up taps meant for it once the header collapsed.
            ToolbarItem(placement: .topBarTrailing) {
                if collapse < 0.6 {
                    Button { showsQR = true } label: { Image(systemName: "qrcode") }
                        .accessibilityLabel("My QR code")
                }
            }
            ToolbarItem(placement: .principal) {
                Text(identityDisplayName)
                    .font(.headline)
                    .opacity(Double(max(0, (collapse - 0.6) / 0.4)))
                    .offset(y: reduceMotion ? 0 : (1 - collapse) * 8)
                    .accessibilityHidden(collapse < 0.6)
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
                        ForEach(Array(groups.enumerated()), id: \.element.category) { gi, group in
                            SettingsGroup(title: group.category) {
                                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                    SettingsTileRow(title: item.title, subtitle: searchSubtitle(item, category: group.category, values: values), symbol: item.symbol, highlight: query) {
                                        SettingsRecentSearches.add(query)
                                        openSearchResult(item)
                                    }
                                    if index < group.items.count - 1 { SettingsDivider() }
                                }
                            }
                            .modulaAppear(delay: Double(min(gi, 5)) * 0.04)
                        }
                    }
    }

    @ViewBuilder
    private var settingsHomeTop: some View {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Settings")
                            .font(.largeTitle.bold())
                            .opacity(collapse > 0.55 ? 0 : 1)
                            .accessibilityAddTraits(.isHeader)
                        Text("Personalise your Modula experience.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .opacity(collapse > 0.35 ? 0 : 1)
                    }
                    .accessibilityIdentifier("settings.heading")

                    settingsHeader

                    ModulaTipView(tip: SettingsSearchTip())

                    if identityAvatarURL == nil, app.auth.account != nil {
                        SettingsGroup(title: "") {
                            SettingsTileRow(title: "Set Profile Photo", symbol: "camera.fill") { openProfileEdit() }
                        }
                    }

                    // Atlas v5 08.01 / 09.001: one pinned 2D Moliboo feature card, launch shortcuts,
                    // then the numbered categories, each destination listed once.
                    molibooHero

                    SettingsGroup(title: "Account & Membership") {
                        SettingsTileRow(title: "Account", symbol: "person.fill") { app.navigation.open(.settings(.account(.root))) }
                        SettingsTileRow(title: "Profiles", subtitle: "Arrangements you can switch, export and fork", symbol: "person.crop.rectangle.stack") { showsProfiles = true }
                        SettingsTileRow(title: "Identities", subtitle: "Company identities you own and their transfers", value: app.identities.incomingPendingCount > 0 ? "\(app.identities.incomingPendingCount) incoming" : nil, symbol: "person.2.badge.gearshape") { showsIdentities = true }
                        SettingsDivider()
                        SettingsTileRow(title: "Your Stats", symbol: "chart.line.uptrend.xyaxis") {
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
                    SettingsGroup(title: "Developer", subtitle: "Debug builds only — includes previews of features without a backend.") {
                        row("Developer", "hammer.fill", value: nil, .developer(.root))
                        SettingsDivider()
                        row("Labs", "flask.fill", value: nil, .labs(.root))
                        SettingsDivider()
                        SettingsTileRow(title: "Component Catalog", symbol: "square.grid.3x3.fill") { app.navigation.open(.developer(.components)) }
                        SettingsDivider()
                        row("Runtime diagnostics", "stethoscope", value: nil, .developer(.runtime))
                            .accessibilityIdentifier("settings.runtime")
                        SettingsDivider()
                        tinted("Glass Privacy (preview)", "eye.slash.circle.fill", .teal, .privacy(.glassPrivacy))
                        SettingsDivider()
                        tinted("Connectors & Integrations (preview)", "link.circle.fill", .blue, .connectors(.root))
                        SettingsDivider()
                        tinted("Monetisation (preview)", "creditcard.fill", .green, .monetisation(.root))
                        SettingsDivider()
                        tinted("Widgets & Location (preview)", "location.square.fill", .purple, .widgets(.root))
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

    /// 0 → 1 as the hero name scrolls under the nav bar.
    private var collapse: CGFloat { min(max(scrollY / 150, 0), 1) }

    private func heroAvatar(size: CGFloat) -> some View {
        ModulaAvatar(initials: identityInitials, url: identityAvatarURL, size: size)
    }

    /// Centred identity header: cover banner across the top of a glass card, the avatar centred on
    /// its lower edge (fully inside the card, never clipped), name and handle centred below, then
    /// Edit profile and tidy stats. Counts come from the profile store; signed out shows a hint.
    private var settingsHeader: some View {
        let profile = app.profile.ownProfile
        let merge = IslandAvatarMerge<EmptyView>.progress(for: avatarFrame)
        let avatarSize: CGFloat = 92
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
                    .opacity(merge > 0 ? 0 : 1)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { avatarFrame = $0 }
                    .onTapGesture { openProfileEdit() }
                    .accessibilityLabel("Profile photo")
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
                Button { openProfileEdit() } label: {
                    Label("Edit profile", systemImage: "pencil")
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
        .modulaGlass(in: card, interactive: false, specular: true)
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
        switch app.appearance.theme { case .system: "System"; case .light: "Light"; case .dark: "Dark" }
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
        case .system: "System theme"
        case .light: "Light theme"
        case .dark: "Dark theme"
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
        .modulaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(card.title). \(card.subtitle)")
        .accessibilityHint(card.accessibilityHint)
        .accessibilityIdentifier("settings.moliboo.hero")
    }

    /// The companion's own face when the server record names a character
    /// this build can draw, drawn directly so premium entitlement can never
    /// swap a bonded Moliboo for Pip, and with no wardrobe, so the face and
    /// colours are the record's own. A Genesis Personal has no canon face
    /// in this build, so it shows its DNA colours, the same identity the
    /// reveal shows, rather than another character. No record, no art.
    @ViewBuilder
    private func companionArt(_ card: SettingsCompanionCardPresentation) -> some View {
        if let kind = card.kind {
            ModulaMascotFigure(kind: kind, pose: .still(.happy), size: 32)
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
                Label("Edit Profile", systemImage: "pencil")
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

struct AppearanceSettingsView: View {
    let focus: AppearanceSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmsReset = false
    @State private var showsAdvanced = false
    @State private var wheel = Color(hex: "#369CAA")
    /// Why a wheel colour was refused, in words. Nil while the live accent
    /// is the colour the person last chose successfully.
    @State private var accentRefusal: String?
    /// Set while the wheel is being put back to the live accent after a
    /// refusal, so that correction is not read as a fresh choice.
    @State private var revertingWheel = false

    var body: some View {
        @Bindable var store = app.appearance
        Group {
            if focus == .root {
                rootExperience(store)
            } else {
                legacyExperience(store)
            }
        }
        .confirmationDialog("Reset Appearance?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Reset Appearance", role: .destructive) { store.reset() }
        } message: {
            Text("This restores Modula appearance defaults without changing other settings.")
        }
        .accessibilityIdentifier("settings.appearance")
        .onAppear {
            wheel = store.customAccentHex.map(Color.init(hex:)) ?? store.accent.color
        }
    }

    private func rootExperience(_ store: AppearanceStore) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("YOUR EXPERIENCE")
                        .font(.caption.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(store.liveAccent)
                    Text("Make it yours.")
                        .font(.largeTitle.bold())
                    Text("See every change before you apply it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)

                AppearanceLivePreview(scheme: previewScheme(store))
                    .accessibilityIdentifier("appearance.live-preview")

                themeSection(store)
                accentSection(store)
                brandingSection(store)
                progressWritingSection(store)
                navigationSection(store)
                effectsSection
                SettingsHapticsPreview()
                ChatWallpaperSettingsRow()
                CallIDSettingsRow()
                CallsPreferencesRow()
                ModulaNumberSettingsRow()
                ConnectPhoneNumbersRow()
                advancedSection(store)

                Text("Saved on this iPhone. Account appearance sync isn’t available — the server route has no declared preference shape.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("appearance.storage-note")
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 12) {
                    Button("Restore defaults") { confirmsReset = true }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .modulaGlass(in: Capsule(), interactive: true)
                        .accessibilityIdentifier("appearance.restore")
                    Button {
                        app.navigation.open(.settings(.appearance(.preview)))
                    } label: {
                        HStack(spacing: 6) {
                            Text("Preview full screen")
                            Image(systemName: "arrow.up.right")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .modulaPrimaryCTA()
                    .accessibilityIdentifier("appearance.preview-full")
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, 8)
        }
        .modulaSoftScrollEdge()
        .modulaCanvas()
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Reset") { confirmsReset = true }
                    .accessibilityIdentifier("appearance.reset")
            }
        }
    }

    private func previewScheme(_ store: AppearanceStore) -> ColorScheme {
        switch store.theme {
        case .light: .light
        case .dark: .dark
        case .system: scheme
        }
    }

    private func themeSection(_ store: AppearanceStore) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Choose your appearance").font(.headline)
                Spacer()
                Text("Theme").font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                AppearanceThemeCard(title: "Light", kind: .light, selected: store.theme == .light, accent: store.liveAccent) {
                    select(store, theme: .light)
                }
                AppearanceThemeCard(title: "Dark", kind: .dark, selected: store.theme == .dark, accent: store.liveAccent) {
                    select(store, theme: .dark)
                }
                AppearanceThemeCard(title: "System", kind: .system, selected: store.theme == .system, accent: store.liveAccent) {
                    select(store, theme: .system)
                }
            }
            Text(store.theme == .system ? "System follows your iPhone, switching to dark at night if you've set that up in iOS." : "Modula stays \(store.theme == .dark ? "dark" : "light") whatever your iPhone is set to.")
                .font(.footnote).foregroundStyle(.secondary)
            if store.theme == .dark || (store.theme == .system && scheme == .dark) {
                Text("Dark canvas").font(.subheadline.weight(.semibold))
                darkCanvasChoices(store)
                Text("Dim is softer on the eyes; OLED uses true black, which saves battery on iPhone OLED screens.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func darkCanvasChoices(_ store: AppearanceStore) -> some View {
        @Bindable var store = store
        return HStack(spacing: 8) {
            AppearanceChoice(title: "Standard", symbol: nil, value: .standard, selection: $store.darkStyle)
            AppearanceChoice(title: "Dim", symbol: nil, value: .dim, selection: $store.darkStyle)
            AppearanceChoice(title: "OLED", symbol: nil, value: .oled, selection: $store.darkStyle)
        }
    }

    private func select(_ store: AppearanceStore, theme: AppearanceStore.Theme) {
        let change = {
            store.theme = theme
            HapticEngine.shared.play(.selection)
        }
        if reduceMotion { change() } else { withAnimation(.snappy) { change() } }
    }

    private func accentSection(_ store: AppearanceStore) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Accent colour").font(.headline)
                Spacer()
                Text("\(store.accentTitle) selected")
                    .font(.subheadline)
                    .foregroundStyle(store.liveAccent)
            }
            AccentLivePreview(accent: store.liveAccent)
            HStack(spacing: 12) {
                ForEach(AppearanceStore.Accent.allCases) { accent in
                    let selected = store.customAccentHex == nil && store.accent == accent
                    Button {
                        store.selectNamedAccent(accent)
                        accentRefusal = nil
                        wheel = accent.color
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Circle()
                            .fill(accent.color)
                            .frame(width: 34, height: 34)
                            .overlay {
                                if selected {
                                    Circle().strokeBorder(Color.primary, lineWidth: 2).padding(-5)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel(accent.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("appearance.accent.\(accent.rawValue)")
                }
                ColorPicker("Custom accent colour", selection: $wheel, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 44, height: 44)
                    .overlay {
                        if store.customAccentHex != nil {
                            Circle().strokeBorder(Color.primary, lineWidth: 2).padding(2)
                        }
                    }
                    .accessibilityIdentifier("appearance.accent.custom")
                    .onChange(of: wheel) { _, newValue in
                        if revertingWheel { revertingWheel = false; return }
                        let hex = AppearanceStore.hex(from: newValue)
                        if let match = AppearanceStore.Accent.allCases.first(where: { $0.hex.caseInsensitiveCompare(hex) == .orderedSame }) {
                            accentRefusal = nil
                            if store.customAccentHex != nil || store.accent != match { store.selectNamedAccent(match) }
                        } else if store.customAccentHex?.caseInsensitiveCompare(hex) != .orderedSame {
                            if store.selectCustomAccent(hex: hex) {
                                accentRefusal = nil
                            } else {
                                accentRefusal = "That colour is too close to the light or dark background to stay visible, so your accent has not changed. Choose a colour with more contrast."
                                if wheel != store.liveAccent {
                                    revertingWheel = true
                                    wheel = store.liveAccent
                                }
                            }
                        }
                    }
            }
            Text("Your accent colours every button, toggle and highlight, inside modules too. Use the wheel for any custom colour that stays visible on light and dark.")
                .font(.footnote).foregroundStyle(.secondary)
            if let accentRefusal {
                Label(accentRefusal, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .accessibilityIdentifier("appearance.accent.refused")
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func brandingSection(_ store: AppearanceStore) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Header branding").font(.headline)
                Spacer()
                Text("Shown on Home").font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                ForEach(AppearanceStore.BrandWordmark.allCases) { mark in
                    AppearanceLogoChoice(mark: mark, selected: store.brandWordmark == mark) {
                        store.brandWordmark = mark
                        HapticEngine.shared.play(.selection)
                    }
                }
            }
            Text("The wordmark at the top of Home. It only changes how Modula looks to you.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// Finds 317 + 333: two dials that are honoured by named real surfaces
    /// only — no toggle here changes nothing, and the examples are labelled
    /// as examples rather than dressed up as live data.
    private func progressWritingSection(_ store: AppearanceStore) -> some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 12) {
            Text("Progress style").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                ForEach(AppearanceStore.ProgressStyle.allCases) { style in
                    AppearanceChoice(title: style.title, symbol: nil, value: style, selection: $store.progressStyle)
                        .accessibilityIdentifier("appearance.progress.\(style.rawValue)")
                }
            }
            HStack(spacing: 10) {
                Text("Example").font(.caption).foregroundStyle(.secondary)
                AppearanceProgressView(value: 0.6, style: store.progressStyle, tint: store.liveAccent)
                    .accessibilityHidden(true)
                Text("60%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text("Used only where Modula knows a real percentage — model downloads, module progress and game loading. The percentage always stays readable.")
                .font(.footnote).foregroundStyle(.secondary)
            Divider()
            Text("Writing surface").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                ForEach(AppearanceStore.WritingSurface.allCases) { surface in
                    AppearanceChoice(title: surface.title, symbol: nil, value: surface, selection: $store.writingSurface)
                        .accessibilityIdentifier("appearance.writing.\(surface.rawValue)")
                }
            }
            Text("Writing in Modula, in your own hand.")
                .font(.system(.body, design: store.writingSurface.fontDesign(appDesign: store.fontDesign)))
                .lineSpacing(store.writingSurface.lineSpacing)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(store.writingSurface.background(scheme: scheme) ?? Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityIdentifier("appearance.writing.example")
            Text("Changes the long-post and article editor only. iOS does not let Modula restyle the system keyboard, so no keyboard skin or key sounds are promised.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityIdentifier("appearance.progress-writing")
    }

    /// Settings › Appearance › Custom navigation (tab bar destinations).
    private func navigationSection(_ store: AppearanceStore) -> some View {
        Button {
            app.navigation.open(.settings(.appearance(.tabBar)))
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "dock.rectangle")
                    .font(.body.weight(.semibold))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Custom navigation").font(.headline)
                    Text(store.tabBar.map(\.title).joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityHint("Choose the tabs in your bottom bar")
        .accessibilityIdentifier("appearance.custom-navigation")
    }

    /// App-wide Effects intensity (Off / Subtle / Full): the same single control the wallpaper picker uses.
    private var effectsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Effects", systemImage: "sparkles")
                .font(.headline)
            ModulaEffectsIntensityPicker()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
        .accessibilityIdentifier("appearance.effects")
    }

    private func advancedSection(_ store: AppearanceStore) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                if reduceMotion { showsAdvanced.toggle() } else { withAnimation(.snappy) { showsAdvanced.toggle() } }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fine-tune your interface").font(.headline).foregroundStyle(.primary)
                        Text("Type, glass, motion and more").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(showsAdvanced ? "Hide" : "Advanced")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(store.liveAccent)
                    Image(systemName: showsAdvanced ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(store.liveAccent)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("appearance.advanced")
            if showsAdvanced {
                advancedGroups(store)
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder
    private func advancedGroups(_ store: AppearanceStore) -> some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 18) {
            AppearanceMenuRow(title: "Contrast & Transparency", symbol: "circle.righthalf.filled", selection: $store.contrastTransparency, options: AppearanceStore.ContrastTransparency.allCases, label: display)
            AppearanceMenuRow(title: "Font Family", symbol: "textformat", selection: $store.fontFamily, options: AppearanceStore.FontFamily.allCases, label: display)
            AppearanceMenuRow(title: "Text Size", symbol: "textformat.size", selection: $store.textSize, options: AppearanceStore.TextSize.allCases, label: display)
            TypographyPreviewCard(family: store.fontFamily)
            GlassIntensityRow()
            AppearanceMenuRow(title: "Density", symbol: "arrow.up.left.and.arrow.down.right", selection: $store.density, options: AppearanceStore.Density.allCases, label: display)
            AppearanceMenuRow(title: "Motion", symbol: "waveform.path", selection: $store.motion, options: AppearanceStore.MotionPersonality.allCases, label: display)
            AppearanceMenuRow(title: "Haptics", symbol: "hand.tap", selection: $store.haptics, options: AppearanceStore.HapticIntensity.allCases, label: display)
            AppearanceMenuRow(title: "Icon Style", symbol: "circle.grid.cross", selection: $store.iconStyle, options: AppearanceStore.IconStyle.allCases, label: display)
            AppearanceMenuRow(title: "Interface Shape", symbol: "rectangle.roundedtop", selection: $store.interfaceShape, options: AppearanceStore.InterfaceShape.allCases, label: display)
            AppearanceMenuRow(title: "Module Branding", symbol: "paintbrush", selection: $store.moduleBranding, options: AppearanceStore.ModuleBranding.allCases, label: display)
        }
    }

    @ViewBuilder
    private func legacyExperience(_ store: AppearanceStore) -> some View {
        @Bindable var store = store
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                AppearanceLivePreview(scheme: previewScheme(store))
                SettingsGroup(title: "Colour") {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Theme").font(.subheadline.weight(.semibold)).settingsAnchor("appearance.theme")
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                AppearanceChoice(title: "System", symbol: "circle.lefthalf.filled", value: .system, selection: $store.theme)
                                AppearanceChoice(title: "Light", symbol: "sun.max", value: .light, selection: $store.theme)
                                AppearanceChoice(title: "Dark", symbol: "moon", value: .dark, selection: $store.theme)
                            }
                            VStack(spacing: 8) {
                                AppearanceChoice(title: "System", symbol: "circle.lefthalf.filled", value: .system, selection: $store.theme)
                                AppearanceChoice(title: "Light", symbol: "sun.max", value: .light, selection: $store.theme)
                                AppearanceChoice(title: "Dark", symbol: "moon", value: .dark, selection: $store.theme)
                            }
                        }
                        if store.theme == .dark || scheme == .dark {
                            Text("Dark canvas").font(.subheadline.weight(.semibold))
                            HStack(spacing: 8) {
                                AppearanceChoice(title: "Standard", symbol: nil, value: .standard, selection: $store.darkStyle)
                                AppearanceChoice(title: "Dim", symbol: nil, value: .dim, selection: $store.darkStyle)
                                AppearanceChoice(title: "OLED", symbol: nil, value: .oled, selection: $store.darkStyle)
                            }
                        }
                        Divider()
                        Text("Accent").font(.subheadline.weight(.semibold)).settingsAnchor("appearance.accent")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 12)], spacing: 12) {
                            ForEach(AppearanceStore.Accent.allCases) { accent in
                                Button {
                                    store.selectNamedAccent(accent)
                                    HapticEngine.shared.play(.selection)
                                } label: {
                                    VStack(spacing: 7) {
                                        Circle()
                                            .fill(accent.color)
                                            .frame(width: 38, height: 38)
                                            .overlay(Circle().stroke(.primary, lineWidth: store.accent == accent ? 3 : 0).padding(-4))
                                        Text(accent.title).font(.caption2).lineLimit(1).minimumScaleFactor(0.72)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 68)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(accent.title)
                                .accessibilityAddTraits(store.accent == accent ? .isSelected : [])
                            }
                        }
                        Divider()
                        AppearanceMenuRow(title: "Contrast & Transparency", symbol: "circle.righthalf.filled", selection: $store.contrastTransparency, options: AppearanceStore.ContrastTransparency.allCases, label: display).settingsAnchor("appearance.contrastTransparency")
                    }
                }
                SettingsGroup(title: "Logo", subtitle: "Shown at the top of Home. Both follow your theme and accent.") {
                    HStack(spacing: 12) {
                        ForEach(AppearanceStore.BrandWordmark.allCases) { mark in
                            AppearanceLogoChoice(mark: mark, selected: store.brandWordmark == mark) {
                                store.brandWordmark = mark
                                HapticEngine.shared.play(.selection)
                            }
                        }
                    }
                }
                SettingsGroup(title: "Typography", subtitle: "Every sample responds to Dynamic Type.", anchor: "appearance.typography") {
                    VStack(spacing: 0) {
                        AppearanceMenuRow(title: "Font Family", symbol: "textformat", selection: $store.fontFamily, options: AppearanceStore.FontFamily.allCases, label: display).settingsAnchor("appearance.fontFamily")
                        SettingsDivider()
                        AppearanceMenuRow(title: "Text Size", symbol: "textformat.size", selection: $store.textSize, options: AppearanceStore.TextSize.allCases, label: display).settingsAnchor("appearance.textSize")
                        Divider().padding(.vertical, 12)
                        TypographyPreviewCard(family: store.fontFamily)
                    }
                }
                SettingsGroup(title: "Interface") {
                    VStack(spacing: 0) {
                        GlassIntensityRow()
                        SettingsDivider()
                        AppearanceMenuRow(title: "Density", symbol: "arrow.up.left.and.arrow.down.right", selection: $store.density, options: AppearanceStore.Density.allCases, label: display).settingsAnchor("appearance.density")
                        SettingsDivider()
                        MediaGridSizeSettingsRow()
                        SettingsDivider()
                        ReadableWidthSettingsRow()
                        SettingsDivider()
                        AppearanceMenuRow(title: "Motion", symbol: "waveform.path", selection: $store.motion, options: AppearanceStore.MotionPersonality.allCases, label: display).settingsAnchor("appearance.motion")
                        SettingsDivider()
                        AppearanceMenuRow(title: "Haptics", symbol: "hand.tap", selection: $store.haptics, options: AppearanceStore.HapticIntensity.allCases, label: display).settingsAnchor("appearance.haptics")
                        SettingsDivider()
                        AppearanceMenuRow(title: "Icon Style", symbol: "circle.grid.cross", selection: $store.iconStyle, options: AppearanceStore.IconStyle.allCases, label: display).settingsAnchor("appearance.iconStyle")
                        SettingsDivider()
                        AppearanceMenuRow(title: "Interface Shape", symbol: "rectangle.roundedtop", selection: $store.interfaceShape, options: AppearanceStore.InterfaceShape.allCases, label: display).settingsAnchor("appearance.interfaceShape")
                        SettingsDivider()
                        AppearanceMenuRow(title: "Module Branding", symbol: "paintbrush", selection: $store.moduleBranding, options: AppearanceStore.ModuleBranding.allCases, label: display).settingsAnchor("appearance.moduleBranding")
                    }
                }
                SettingsGroup(title: "Preview & Defaults") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Full Appearance Preview", subtitle: nil, symbol: "rectangle.inset.filled") {
                            app.navigation.open(.settings(.appearance(.preview)))
                        }
                        SettingsDivider()
                        Button(role: .destructive) { confirmsReset = true } label: {
                            Label("Reset Appearance", systemImage: "arrow.counterclockwise")
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        }
                    }
                }
                Text("Appearance preferences are saved on this device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .settingsAnchorScrolling()
        .modulaSoftScrollEdge()
        .modulaCanvas()
        .navigationTitle(display(focus.rawValue))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func display<T: RawRepresentable>(_ value: T) -> String where T.RawValue == String { display(value.rawValue) }
    private func display(_ value: String) -> String {
        value.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression).replacingOccurrences(of: "-", with: " ").capitalized
    }
}

struct AppearanceLivePreview: View {
    var scheme: ColorScheme
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let store = app.appearance
        let accent = store.liveAccent
        let resolved = scheme == .dark ? "Dark" : "Light"
        let label = store.theme == .system ? "System (\(resolved))" : resolved
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Live preview").font(.subheadline.weight(.semibold))
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(accent).frame(width: 7, height: 7)
                    Text("Previewing \(label) · \(store.accentTitle)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                }
            }
            .accessibilityHidden(true)
            chrome
                .padding(12)
                .background(scheme == .dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .environment(\.colorScheme, scheme)
                .tint(accent)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(reduceTransparency ? AnyShapeStyle(Color.primary.opacity(0.06)) : AnyShapeStyle(.background))
        }
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Live preview. \(label), \(store.accentTitle) accent, \(store.brandWordmark.title) header.\(installedModuleName.map { " Module: \($0)." } ?? "")")
    }

    /// A real installed module, only when the catalogue is already loaded.
    /// The preview never loads the catalogue just to decorate itself, and
    /// never invents a module name.
    private var installedModuleName: String? {
        app.catalogue.products.first { app.catalogue.installations[$0.id]?.isPresent == true }?.name
    }

    private var chrome: some View {
        let accent = app.appearance.liveAccent
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                switch app.appearance.brandWordmark {
                case .modula: ModulaWordmark(height: 16)
                case .moliboos: MoliboosWordmark(height: 18)
                }
                Spacer()
                Image(systemName: "plus").font(.caption.weight(.bold))
                Image(systemName: "ellipsis").font(.caption.weight(.bold)).padding(.leading, 8)
            }
            .foregroundStyle(.primary)
            HStack(spacing: 8) {
                Circle().fill(accent).frame(width: 26, height: 26)
                    .overlay(Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(.white))
                Circle().fill(Color.primary.opacity(0.12)).frame(width: 26, height: 26)
                Text("Stories").font(.caption.weight(.semibold))
                Text("Following").font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(app.auth.account?.primaryHandle ?? "modula") · preview")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("A space that feels like yours.")
                        .font(.caption.weight(.semibold))
                        .lineLimit(2)
                    HStack(spacing: 10) {
                        Image(systemName: "heart.fill").foregroundStyle(.primary)
                        Image(systemName: "bubble.left")
                        Image(systemName: "arrow.2.squarepath")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.55), accent.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 78, height: 52)
                    .accessibilityHidden(true)
            }
            if let installedModuleName {
                Label(installedModuleName, systemImage: "shippingbox.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
            }
            HStack {
                Label("Home", systemImage: "house.fill").foregroundStyle(.primary).labelStyle(.titleAndIcon)
                Spacer()
                Image(systemName: "safari")
                Spacer()
                Image(systemName: "shippingbox")
                Spacer()
                Image(systemName: "bell")
                Spacer()
                Image(systemName: "person")
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }
}

private struct AppearanceThemeCard: View {
    enum Kind { case light, dark, system }
    let title: String
    let kind: Kind
    let selected: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                preview
                    .frame(height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(selected ? accent.opacity(0.14) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(selected ? accent : Color.clear, lineWidth: 2))
            .overlay(alignment: .bottomTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) appearance")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("appearance.theme.\(title.lowercased())")
    }

    @ViewBuilder private var preview: some View {
        switch kind {
        case .light:
            miniature(background: Color(red: 0.96, green: 0.97, blue: 0.98), ink: .black.opacity(0.72))
        case .dark:
            miniature(background: Color(red: 0.12, green: 0.13, blue: 0.15), ink: .white.opacity(0.86))
        case .system:
            HStack(spacing: 0) {
                miniature(background: Color(red: 0.96, green: 0.97, blue: 0.98), ink: .black.opacity(0.72))
                miniature(background: Color(red: 0.12, green: 0.13, blue: 0.15), ink: .white.opacity(0.86))
            }
        }
    }

    private func miniature(background: Color, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(ink.opacity(0.4)).frame(width: 34, height: 6)
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(ink.opacity(0.16)).frame(height: 22)
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(ink.opacity(0.16)).frame(height: 22)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(background)
        .accessibilityHidden(true)
    }
}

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
                        ModulaText(text: app.auth.account?.primaryHandle ?? "modula", role: .headline)
                        Text("Just now · Preview").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    ModulaBadge(title: "Live", symbol: "sparkles")
                }
                ModulaText(text: "Trying out a new look for my Modula. What do you think? 🎨", role: compact ? .body : .headline)
                // A realistic mini post, so accent / theme / density changes are visible live.
                HStack(spacing: 18) {
                    Label("24", systemImage: "heart.fill").foregroundStyle(.primary)
                    Label("6", systemImage: "bubble.left")
                    Label("2", systemImage: "arrow.2.squarepath")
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
                            ModulaText(text: "Vault Notes", role: .title)
                            Text("Accent, type, density, motion and branding update through the additive host environment.").foregroundStyle(.secondary)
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

struct AppIconPickerView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 18)], spacing: 18) {
                Button {
                    app.appearance.appIcon = .default
                    HapticEngine.shared.play(.selection)
                } label: {
                    VStack(spacing: 10) {
                        Image("ModulaAppIcon")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 96, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        Label("Default", systemImage: "checkmark.circle.fill").font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.background, in: RoundedRectangle(cornerRadius: 20))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isSelected)
            }
            .padding(18)
            Text("Only the approved production icon is available. Alternate icons will appear here after their device assets pass visual review.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)
        }
        .modulaSoftScrollEdge()
        .modulaCanvas()
        .navigationTitle("App Icon")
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
                        ModulaSegmentedControl("Dark Style", selection: $appearance.darkStyle, options: AppearanceStore.DarkStyle.allCases) { settingsDisplayTitle($0.rawValue) }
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
private struct GlassIntensityRow: View {
    @AppStorage(ModulaGlassIntensity.storageKey) private var raw = ModulaGlassIntensity.standard.rawValue

    var body: some View {
        // Same icon tile, spacing and height as the Appearance rows around it (was a bare 31 pt
        // glyph in a 48 pt row, so its title started 1 pt off and the row sat shorter).
        HStack(spacing: ModulaLayout.iconRowSpacing) {
            SettingsIconTile(symbol: "cube.transparent")
            Text("Glass Intensity")
            Spacer(minLength: 8)
            Picker("Glass Intensity", selection: $raw) {
                ForEach(ModulaGlassIntensity.allCases) { level in
                    Text(level.title).tag(level.rawValue)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
        .frame(minHeight: ModulaLayout.iconRowHeight)
        .accessibilityIdentifier("appearance.glass-intensity")
    }
}


/// Appearance → header branding. The real wordmark assets, never a retyped logo.
private struct AppearanceLogoChoice: View {
    let mark: AppearanceStore.BrandWordmark
    let selected: Bool
    let action: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                switch mark {
                case .modula:
                    ModulaWordmark(height: 20)
                case .moliboos:
                    Image(systemName: "sparkle")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .accessibilityHidden(true)
                    MoliboosWordmark(height: 22)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.horizontal, 12)
            .background(selected ? app.appearance.liveAccent.opacity(0.1) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? app.appearance.liveAccent : Color.primary.opacity(0.08), lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(mark.title) header")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("appearance.logo.\(mark.rawValue)")
    }
}


// MARK: - Glass search bar

/// Pins the search capsule at the top. On iOS 26 `safeAreaBar` lets the scroll view's soft top
/// edge blur extend under it, so rows scrolling up dissolve behind the glass instead of
/// running sharp under it.
private struct SettingsSearchBarPlacement: ViewModifier {
    @Binding var query: String
    @Binding var presented: Bool
    var onSubmit: () -> Void = {}

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.safeAreaBar(edge: .top, spacing: 0) { bar }
        } else {
            content.safeAreaInset(edge: .top, spacing: 0) { bar }
        }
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
                Section("More destinations") {
                    ForEach(more) { tab in
                        moreRow(tab, full: bar.count >= AppTab.maxBarCount)
                            .listRowBackground(CustomNavigationRowGlass())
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

    @ViewBuilder private var toast: some View {
        if let notice {
            Text(notice)
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .modulaGlass(in: Capsule(), interactive: false)
                .padding(.bottom, 16)
                .transition(motionPolicy.transition(.move(edge: .bottom).combined(with: .opacity)))
        }
    }

    private func presetGrid(bar: [AppTab]) -> some View {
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
            .accessibilityLabel("Add \(tab.title)")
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
            optionRow("Accessory bar") {
                ModulaSegmentedControl(
                    segments: AccessoryBarVisibility.allCases.map { .init(id: $0, title: $0.title) },
                    selection: animated(Binding(
                        get: { app.appearance.accessoryBar.visibility },
                        set: { app.appearance.accessoryBar.visibility = $0 })))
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
            Text("The first context is the one the bar rests on. Drag to reorder. On the bar you can swipe sideways to change context and up to show everything — or always tap the context name and the chevron. Tools lives on Home; other tabs show Modules and Quick. Swipe up on your identity for its panel, hold it for the choice above, and swipe a panel's header down to close it — you can always tap outside instead.")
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
                flash("Keep at least one context, or turn the accessory bar off")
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
            optionRow("Badges") {
                ModulaSegmentedControl(segments: TabBadgeStyle.allCases.map { .init(id: $0, title: $0.title) }, selection: animated($custom.badgeStyle))
            }
            Toggle("Show labels", isOn: animated($custom.showLabels))
                .listRowBackground(CustomNavigationRowGlass())
        } header: {
            Text("Look")
        } footer: {
            Text("Labels off keeps the same bar and the same touch targets, icons only.")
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
        withAnimation(motionPolicy.animation(.snappy)) { notice = message }
        UIAccessibility.post(notification: .announcement, argument: message)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    let tabs: [AppTab]

    var body: some View {
        let custom = TabBarCustomization.shared
        HStack(spacing: 2) {
            ForEach(Array(tabs.enumerated()), id: \.element) { offset, tab in
                let selected = offset == 0
                VStack(spacing: 3) {
                    Image(systemName: custom.symbol(for: tab, selected: selected))
                        .font(.system(size: custom.showLabels ? 18 : 21, weight: selected ? .semibold : .medium))
                        .foregroundStyle(custom.tint(for: tab).color ?? (selected ? Color.primary : Color.secondary))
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tab bar preview: \(tabs.map(\.title).joined(separator: ", "))")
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
}



// MARK: - Accent live preview (t235u)

/// A small mock of where the accent shows (toggle, link, unread dot, progress, selected tab)
/// so you can judge a colour before leaving Appearance.
struct AccentLivePreview: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let accent: Color
    @State private var on = true

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle().fill(accent).frame(width: 8, height: 8)
                    Text("New message").font(.subheadline.weight(.semibold))
                }
                Text("Read more").font(.footnote.weight(.semibold)).foregroundStyle(accent)
                ProgressView(value: 0.62).tint(accent).frame(maxWidth: 120)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 10) {
                Toggle("Preview toggle", isOn: $on)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(accent)
                HStack(spacing: 14) {
                    Image(systemName: "house.fill").foregroundStyle(accent)
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Image(systemName: "bubble.left").foregroundStyle(.secondary)
                }
                .font(.system(size: 16, weight: .semibold))
            }
        }
        .padding(14)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: accent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Accent preview")
        .modulaAppear()
        .accessibilityIdentifier("settings.appearance.accentPreview")
    }
}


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
