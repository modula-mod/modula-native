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
                Text(title).font(.caption.weight(.semibold)).tracking(0.6).foregroundStyle(.secondary)
                    .textCase(.uppercase).padding(.leading, 16)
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
                Text(subtitle).font(.caption).foregroundStyle(Color.primary.opacity(0.68)).padding(.horizontal, 16)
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

/// Round 23's `SettingsNavigationRow` was a pass-through alias of the tile row;
/// phase 2 folded both spellings into `ModulaListRow` (`.settingsTile`).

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
    @Environment(\.accessibilityReduceMotion) private var reduceMotionRoot
    @ModulaLivePalette private var settingsRootPalette
    /// Settings root scroll offset (0 at rest), for the top blur's fade-in.
    @State private var rootScrollOffset: CGFloat = 0
    /// Live signed scroll offset (< 0 on pull-down, > 0 on scroll-up) for stretchy cover,
    /// pull-down hero avatar expansion, and Dynamic Island metaball morph. Saturated past the header.
    @State private var rootRawScrollOffset: CGFloat = 0
    /// Measured scroll container width so pull-down hero expansion spans edge-to-edge on any device.
    @State private var rootContainerWidth: CGFloat = UIScreen.main.bounds.width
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
        SettingsScrollCanvas(bleedsTopHeader: true) {
            settingsCanvasContent
        }
        .modifier(SettingsTopEdgeEffectHidden())
        .onScrollGeometryChange(for: SettingsRootScrollSample.self) { geometry in
            SettingsRootScrollSample(
                offset: geometry.contentOffset.y + geometry.contentInsets.top,
                width: geometry.containerSize.width
            )
        } action: { _, sample in
            let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
            let maxHeaderTrack = max(
                SettingsRootCover.blurRampEnd,
                SettingsRootCover.topChrome(safeTop: safeTop) + SettingsRootCover.coverArtHeight
            ) + 24
            let liveRaw = min(sample.offset, maxHeaderTrack)
            if abs(liveRaw - rootRawScrollOffset) >= 0.25 || (liveRaw == 0 && rootRawScrollOffset != 0) {
                rootRawScrollOffset = liveRaw
            }
            let clamped = min(max(0, (sample.offset / 2).rounded() * 2), SettingsRootCover.blurRampEnd + 2)
            if clamped != rootScrollOffset { rootScrollOffset = clamped }
            if sample.width > 0 && abs(sample.width - rootContainerWidth) >= 1 {
                rootContainerWidth = sample.width
            }
        }
        .overlay(alignment: .top) {
            let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
            // Raised: held solid only through the status bar and navigation
            // bar, then the one canonical fade, which plays out behind the
            // pinned glass search. Fades in only as the cover scrolls up
            // under the nav bar (as on Profile and Discover), so at rest it
            // never washes over the full-bleed cover.
            ModulaEdgeBlur(
                edge: .top,
                chrome: SettingsTopBlur.chromeHeight(safeTop: safeTop),
                reduceTransparency: reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
            )
            .frame(height: SettingsTopBlur.totalHeight(safeTop: safeTop))
            .opacity(settingsRootBlurOpacity)
            .animation(reduceMotionRoot ? nil : .easeOut(duration: 0.2), value: settingsRootBlurOpacity == 0)
        }
        .overlay(alignment: .top) {
            ModulaIslandAvatarMorphOverlay(
                state: settingsIslandMorphState,
                initials: identityInitials,
                url: identityAvatarURL,
                accent: app.appearance.liveAccent
            )
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                let settingsAlpha = (isSearching || searchPresented) ? 1.0 : settingsIslandMorphState.settingsTitleOpacity
                let swap = (isSearching || searchPresented) ? 0 : settingsIslandMorphState.titleSwapProgress
                ZStack {
                    Text("Settings")
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                        .opacity(settingsAlpha)
                        .offset(y: reduceMotionRoot ? 0 : -6 * CGFloat(1 - settingsAlpha))
                    Text(identityDisplayName)
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                        .opacity(Double(swap))
                        .offset(y: reduceMotionRoot ? 0 : 8 * (1 - swap))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(swap > 0.5 ? identityDisplayName : "Settings")
            }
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
        .modifier(SettingsSearchBarPlacement(query: $query, presented: $searchPresented, pullFade: Double(settingsPullDownHeroState.progress), onSubmit: openTopResult))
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
    /// 0 at rest (full-bleed cover clean) → 1 once the cover's bottom has
    /// scrolled up past the bottom of the navigation bar.
    private var settingsRootBlurOpacity: CGFloat {
        let start = SettingsTopBlur.searchBarHeight + SettingsRootCover.coverArtHeight
        return min(max((rootScrollOffset - start) / 24, 0), 1)
    }

    private var settingsPullDownHeroState: ModulaIslandAvatarMorphMath.PullDownHeroState {
        let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
        let restCoverHeight = SettingsRootCover.topChrome(safeTop: safeTop) + SettingsRootCover.coverArtHeight
        let pull = (isSearching || searchPresented) ? 0 : max(0, -rootRawScrollOffset)
        return ModulaIslandAvatarMorphMath.pullDownHero(
            pull: pull,
            restCoverHeight: restCoverHeight,
            avatarSize: 88,
            containerWidth: rootContainerWidth,
            reduceMotion: reduceMotionRoot
        )
    }

    private var settingsIslandMorphState: ModulaIslandAvatarMorphMath.IslandMorphState {
        let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
        let restAvatarCenterY = SettingsRootCover.topChrome(safeTop: safeTop) + SettingsRootCover.coverArtHeight
        let scrollUp = (isSearching || searchPresented) ? 0 : max(0, rootRawScrollOffset)
        return ModulaIslandAvatarMorphMath.islandMorph(
            scrollUp: scrollUp,
            restAvatarCenterY: restAvatarCenterY,
            avatarSize: 88,
            safeAreaTop: safeTop,
            containerWidth: rootContainerWidth,
            reduceMotion: reduceMotionRoot
        )
    }

    @ViewBuilder
    private var settingsCanvasContent: some View {
        if isSearching {
            // No cover while searching: keep the old 14 pt of air under the search bar.
            settingsSearchResults.padding(.top, 14)
        } else if searchPresented {
            suggestedSearches.padding(.top, 14)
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
                                    ModulaListRow(title: item.title, subtitle: searchSubtitle(item, category: group.category, values: values), symbol: item.symbol, action: {
                                        SettingsRecentSearches.add(query)
                                        openSearchResult(item)
                                    }, style: .settingsTile, highlight: query)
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
                            ModulaListRow(title: "Set identity photo", symbol: "camera.fill", action: { openProfileEdit() }, style: .settingsTile)
                        }
                    }

                    // Atlas v5 08.01 / 09.001: one pinned 2D Moliboo feature card, launch shortcuts,
                    // then the numbered categories, each destination listed once.
                    molibooHero

                    SettingsGroup(title: "Account & Membership") {
                        ModulaListRow(title: "Account", symbol: "person.fill", action: { app.navigation.open(.settings(.account(.root))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Arrangements", subtitle: "Setups you can switch, export and fork", symbol: "square.grid.2x2", action: { showsProfiles = true }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Identities", subtitle: "Company identities you own and their transfers", symbol: "person.2.badge.gearshape", action: { showsIdentities = true }, style: .settingsTile, value: app.identities.incomingPendingCount > 0 ? "\(app.identities.incomingPendingCount) incoming" : nil)
                        SettingsDivider()
                        ModulaListRow(title: "Insights", subtitle: "How your posts are doing", symbol: "chart.line.uptrend.xyaxis", action: {
                            app.navigation.open(.settings(.creator(.insights)))
                        }, style: .settingsTile)
                        if PremiumFeatureFlags.premiumEnabled() {
                            SettingsDivider()
                            ModulaListRow(title: "modula Premium", symbol: "sun.horizon.fill", action: {
                                app.navigation.open(.settings(.premium(.root)))
                            }, style: .settingsTile, value: PremiumEntitlementStore.shared.plan.shortTitle)
                            .accessibilityIdentifier("settings.premium")
                        }
                        SettingsDivider()
                        ModulaListRow(title: "Verification", symbol: "checkmark.seal.fill", action: {
                            app.navigation.open(.settings(.verification))
                        }, style: .settingsTile)
                        .accessibilityIdentifier("settings.verification.open")
                    }

                    if query.isEmpty { SettingsRecentsCard() }

                    SettingsGroup(title: "Appearance & Accessibility") {
                            // A plain row into the Appearance page (the inline preview block is gone).
                            ModulaListRow(title: "Appearance", symbol: "paintbrush.fill", action: { app.navigation.open(.settings(.appearance(.root))) }, style: .settingsTile, value: themeValue)
                                .accessibilityIdentifier("settings.appearance")
                            SettingsDivider()
                            ModulaListRow(title: "Personalisation", symbol: "slider.horizontal.3", action: { app.navigation.open(.settings(.personalisation(.root))) }, style: .settingsTile)
                            SettingsDivider()
                            ModulaListRow(title: "Accessibility", symbol: "accessibility", action: { app.navigation.open(.settings(.accessibility(.root))) }, style: .settingsTile)
                            SettingsDivider()
                            // Find 421: data usage beside Accessibility, where
                            // a person on a small plan looks for it, not only
                            // under storage. Same page, same keys.
                            ModulaListRow(title: "Data usage", subtitle: SettingsBatteryDataSummary.subtitle(dataSaver: dataSaver, pauseAutoplayOnLowPower: pauseAutoplay), symbol: "antenna.radiowaves.left.and.right", action: { app.navigation.open(.settings(.battery(.root))) }, style: .settingsTile)
                                .accessibilityIdentifier("settings.data-usage.open")
                            SettingsDivider()
                            ModulaListRow(title: "Language", symbol: "globe", action: { app.navigation.open(.settings(.language(.root))) }, style: .settingsTile)
                    }
    }

    @ViewBuilder
    private var settingsHomeMiddle: some View {
                    SettingsGroup(title: "Notifications & Communication") {
                        ModulaListRow(title: "Notifications and Sounds", symbol: "bell.fill", action: { app.navigation.open(.settings(.notifications(.root))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Chats", symbol: "bubble.left.and.bubble.right.fill", action: { app.navigation.open(.settings(.chats(.root))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Audio and Haptics", symbol: "speaker.wave.2.fill", action: { app.navigation.open(.settings(.audio(.root))) }, style: .settingsTile)
                    }

                    SettingsGroup(title: "Privacy & Security") {
                        ModulaListRow(title: "Privacy and Security", symbol: "lock.fill", action: { app.navigation.open(.settings(.privacy(.root))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Security Centre", symbol: "lock.shield.fill", action: { app.navigation.open(.settings(.privacy(.security))) }, style: .settingsTile)
                            .accessibilityIdentifier("settings.security-center.open")
                        if SettingsEligibility.decision(forRoute: .family(.root), developerMode: SettingsEligibility.currentDeveloperMode) != .hidden {
                            SettingsDivider()
                            ModulaListRow(title: "Family Centre", symbol: "figure.2.and.child.holdinghands", action: { app.navigation.open(.settings(.family(.root))) }, style: .settingsTile)
                                .accessibilityIdentifier("settings.family-centre.open")
                        }
                        SettingsDivider()
                        ModulaListRow(title: "Privacy Dashboard", symbol: "checkmark.shield.fill", action: { showsPrivacyDashboard = true }, style: .settingsTile)
                            .accessibilityIdentifier("settings.privacy-dashboard.open")
                    }

                    SettingsGroup(title: "Content, Social & Activity") {
                        ModulaListRow(title: "Saved", symbol: "bookmark.fill", action: { app.navigation.open(.saved(.root)) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Recent Activity", symbol: "clock.fill", action: { app.navigation.open(.activity(.all)) }, style: .settingsTile, value: app.activity.state(for: .all).unreadCount.flatMap { $0 > 0 ? "\($0) new" : nil })
                        SettingsDivider()
                        ModulaListRow(title: "Feed", symbol: "rectangle.stack.fill", action: { app.navigation.open(.settings(.feed(.root))) }, style: .settingsTile, value: feedValue)
                        SettingsDivider()
                        ModulaListRow(title: "Media and Camera", symbol: "photo.on.rectangle.angled", action: { app.navigation.open(.settings(.media(.root))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Gestures, Typing and Sharing", symbol: "hand.draw.fill", action: { app.navigation.open(.settings(.gestures(.root))) }, style: .settingsTile)
                    }

                    // modula Money: absent for a normal user until a fresh
                    // server status says payments are real; a marked,
                    // not-working preview in a developer build.
                    MoneyPanelDoor()

                    SettingsGroup(title: "Modules & Intelligence") {
                        ModulaListRow(title: "Modules", symbol: "shippingbox.fill", action: { app.navigation.open(.settings(.modules(.root))) }, style: .settingsTile, value: "\(app.catalogue.installedIDs.count)")
                        if app.catalogue.installations[FinanceBridge.moduleID]?.isRunnable == true || app.catalogue.product(FinanceBridge.moduleID) != nil {
                            SettingsDivider()
                            ModulaListRow(title: "Finance", symbol: "banknote.fill", action: { showsFinance = true }, style: .settingsTile, value: app.catalogue.installations[FinanceBridge.moduleID]?.isRunnable == true ? "Installed" : "In Product Hub")
                                .accessibilityIdentifier("settings.finance")
                        }
                        SettingsDivider()
                        ModulaListRow(title: "Intelligence", symbol: "brain", action: { app.navigation.open(.settings(.intelligence(.root))) }, style: .settingsTile, value: intelligenceStatus)
                    }

                    SettingsGroup(title: "Devices, Storage & Sync") {
                        ModulaListRow(title: "Devices", symbol: "laptopcomputer", action: { app.navigation.open(.settings(.account(.sessions))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Data and Storage", symbol: "internaldrive.fill", action: { app.navigation.open(.settings(.dataStorage(.root))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "Storage & Downloads", symbol: "square.stack.3d.up.fill", action: { app.navigation.open(.settings(.dataStorage(.packages))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: SettingsBatteryDataSummary.title, subtitle: SettingsBatteryDataSummary.subtitle(dataSaver: dataSaver, pauseAutoplayOnLowPower: pauseAutoplay), symbol: "battery.100.bolt", action: { app.navigation.open(.settings(.battery(.root))) }, style: .settingsTile)
                            .accessibilityIdentifier("settings.battery-data.open")

                    }
    }

    @ViewBuilder
    private var settingsHomeBottom: some View {
                    SettingsGroup(title: "Help, Legal & About") {
                        ModulaListRow(title: "Help and Status", symbol: "questionmark.bubble.fill", action: { app.navigation.open(.settings(.help(.root))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "What’s New", symbol: "sparkles", action: { app.navigation.open(.settings(.whatsNew(.root))) }, style: .settingsTile)
                        SettingsDivider()
                        ModulaListRow(title: "About", symbol: "info.circle.fill", action: { app.navigation.open(.settings(.about(.root))) }, style: .settingsTile, value: shortVersion)
                        SettingsDivider()
                        ModulaListRow(title: "Changed Settings", symbol: "arrow.uturn.backward.circle.fill", action: { showsChanged = true }, style: .settingsTile, value: changedCount == 0 ? "None" : "\(changedCount)")
                            .accessibilityHint("Settings on this device that differ from their defaults")
                            .accessibilityIdentifier("settings.changed.open")
                    }

                    #if DEBUG
                    SettingsGroup(title: "Developer", subtitle: "Debug builds only. Tools for building modula — never in the App Store build.") {
                        row("Developer", "hammer.fill", value: nil, .developer(.root))
                        SettingsDivider()
                        row("Labs", "flask.fill", value: nil, .labs(.root))
                        SettingsDivider()
                        ModulaListRow(title: "Component Catalog", symbol: "square.grid.3x3.fill", action: { app.navigation.open(.developer(.components)) }, style: .settingsTile)
                        SettingsDivider()
                        row("Runtime diagnostics", "stethoscope", value: nil, .developer(.runtime))
                            .accessibilityIdentifier("settings.runtime")
                    }
                    #endif

                    if app.auth.account != nil {
                        SettingsGroup(title: "Session") {
                            SettingsDestructiveRow(
                                title: "Sign Out",
                                symbol: "rectangle.portrait.and.arrow.right",
                                disabled: app.auth.busy
                            ) {
                                confirmSignOut = true
                            }
                            .accessibilityIdentifier("settings.sign-out")
                            .confirmationDialog("Sign out of modula?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                                Button("Sign Out", role: .destructive) {
                                    Task { await app.performSignOut() }
                                }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("Signing out clears the session on this device. You can sign back in any time.")
                            }
                            SettingsDivider()
                            SettingsDestructiveRow(
                                title: "Delete Account",
                                symbol: "trash.fill",
                                showsChevron: true
                            ) {
                                app.navigation.open(.settings(.account(.deleteAccount)))
                            }
                            .accessibilityIdentifier("settings.delete-account")
                        }
                    }

                    Button {
                        UIPasteboard.general.string = versionSummary
                        HapticEngine.shared.play(.success)
                    } label: {
                        HStack(spacing: 6) {
                            Text(versionSummary)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Image(systemName: "doc.on.doc")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                    .accessibilityLabel(versionSummary)
                    .accessibilityHint("Copies the version and build number")
                    .accessibilityIdentifier("settings.footer.version")
    }

    private func heroAvatar(size: CGFloat) -> some View {
        ModulaAvatar(initials: identityInitials, url: identityAvatarURL, size: size)
    }

    /// Centred identity header: cover banner across the top of a glass card, the avatar centred on
    /// its lower edge (fully inside the card, never clipped), name and handle centred below, then
    /// Edit identity and tidy stats. Counts come from the profile store; signed out shows a hint.
    /// Full-bleed identity cover + header: edge to edge from the physical top,
    /// behind the status bar, navigation bar and pinned search. The cover grows
    /// by that whole top chrome, so the avatar, name, handle, Edit identity and
    /// stats sit below the search bar exactly as they did inside the old card.
    private var settingsHeader: some View {
        let profile = app.profile.ownProfile
        let avatarSize: CGFloat = 88
        let card = TopOpenBottomRoundedRect(radius: 28)
        let bleed = !isSearching
        let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
        let topChrome = bleed ? SettingsRootCover.topChrome(safeTop: safeTop) : 0
        let baseCoverHeight = SettingsRootCover.coverArtHeight + topChrome
        let pull = bleed ? max(0, -rootRawScrollOffset) : 0
        let heroState = settingsPullDownHeroState
        let morphState = settingsIslandMorphState
        return VStack(spacing: 0) {
            Color.clear
                .frame(height: baseCoverHeight)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .top) {
                    settingsCoverArt
                        .frame(width: rootContainerWidth, height: baseCoverHeight + pull)
                        .clipped()
                        .overlay(LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .top, endPoint: .bottom))
                        .offset(y: -pull)
                }
                .overlay(alignment: .top) {
                    ModulaPullDownHeroAvatar(
                        state: heroState,
                        initials: identityInitials,
                        url: identityAvatarURL,
                        accent: app.appearance.liveAccent,
                        surfaceColor: settingsRootPalette.surface,
                        safeAreaTop: safeTop
                    )
                }
                .contentShape(Rectangle())
                .onTapGesture { openProfileEdit() }
                .accessibilityHidden(true)
                .zIndex(1)
            VStack(spacing: 4) {
                heroAvatar(size: avatarSize)
                    .overlay(Circle().strokeBorder(.white.opacity(0.92), lineWidth: 3))
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    .opacity((heroState.isActive || morphState.hidesInFlowAvatar) ? 0 : 1)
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
                    .opacity(Double(1 - morphState.titleSwapProgress))
                    .accessibilityAddTraits(.isHeader)
                if let identityHandle {
                    Text(identityHandle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .opacity(morphState.handleOpacity)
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
            .zIndex(2)
        }
        .background(settingsRootPalette.surface)
        .clipShape(card)
        .padding(.horizontal, bleed ? -ModulaLayout.contentInset : 0)
        .padding(.top, bleed ? 0 : 14)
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
        ModulaListRow(title: title, symbol: symbol, action: { app.navigation.open(.settings(route)) }, style: .settingsTile)
    }

    private func row(_ title: String, _ symbol: String, value: String?, _ route: SettingsRoute) -> some View {
        ModulaListRow(title: title, symbol: symbol, action: { app.navigation.open(.settings(route)) }, style: .settingsTile, value: value)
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
        return "modula"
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
        return "modula \(version) (\(build))"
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
        ModulaListRow(title: title, subtitle: subtitle, symbol: symbol, action: { app.navigation.open(.settings(route)) }, style: .settingsTile)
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
                ModulaListRow(title: suggestion.0, symbol: suggestion.1, action: { query = suggestion.0 }, style: .settingsTile)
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
            postPresentation: PostPresentationPreferences.shared.summary,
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
                ModulaText(text: "Trying out a new look for my modula. What do you think? 🎨", role: compact ? .body : .headline)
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
    @State private var activeIcon: AppearanceStore.AppIcon = .default
    @State private var refusal: String?
    @State private var applying = false

    private var groups: [(section: AppearanceStore.AppIconSection, icons: [AppearanceStore.AppIcon])] {
        AppearanceStore.AppIcon.groupedBySection
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: AppIconGridMetrics.tileSpacing),
              count: AppIconGridMetrics.columnCount)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Choose a custom app icon for your device's home screen. Change it any time.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                previewHeader

                ForEach(groups, id: \.section) { group in
                    VStack(alignment: .leading, spacing: 16) {
                        sectionHeader(group.section)

                        LazyVGrid(columns: columns, spacing: AppIconGridMetrics.rowSpacing) {
                            ForEach(group.icons) { icon in
                                iconTile(icon)
                            }
                        }
                    }
                }

                if !AppIconService.supportsAlternateIcons {
                    Text("This iPhone does not let apps change their Home Screen icon, so these icons cannot be applied.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("appicon.unsupported-note")
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .navigationTitle("App Icon")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // The system value wins: the icon may have been changed in a
            // previous session, so the stored cache follows it.
            activeIcon = AppIconService.currentIcon
            if app.appearance.appIcon != activeIcon {
                app.appearance.appIcon = activeIcon
            }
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

    /// The icon the phone is wearing, shown large on a soft wash of
    /// its own light — the one fancy surface on the page; the grid
    /// below stays calm. The artwork and copy swap with an identity
    /// content transition and the wash colours interpolate, all in a
    /// single layer, so the old icon never ghosts through the new
    /// one. Reduce Motion makes the swap a plain cut.
    private var previewHeader: some View {
        HStack(spacing: 16) {
            Image(activeIcon.previewImageName)
                .resizable()
                .scaledToFill()
                .frame(width: AppIconGridMetrics.previewSide,
                       height: AppIconGridMetrics.previewSide)
                .clipShape(RoundedRectangle(cornerRadius: AppIconGridMetrics.previewCornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AppIconGridMetrics.previewCornerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.35), Color.white.opacity(0.05), Color.black.opacity(0.06)],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                }
                .shadow(color: .black.opacity(0.20), radius: 10, x: 0, y: 4)
                .contentTransition(.opacity)

            VStack(alignment: .leading, spacing: 4) {
                Text("Your icon")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.8)

                Text(activeIcon.title)
                    .font(.headline)
                    .contentTransition(.opacity)

                Text(activeIcon.iconDescription)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    RadialGradient(
                        colors: [
                            activeIcon.glowColor.opacity(0.38),
                            activeIcon.glowColor.opacity(0.10),
                            Color.clear
                        ],
                        center: .leading,
                        startRadius: 8,
                        endRadius: 280
                    )
                )
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: activeIcon)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Your icon: \(activeIcon.title). \(activeIcon.accessibilityDescription).")
        .accessibilityIdentifier("appicon.preview")
    }

    /// A quiet shelf title over one section of the grid: small caps,
    /// letterspaced, with a hairline under it, plus the shelf's
    /// explainer line where it has one.
    private func sectionHeader(_ section: AppearanceStore.AppIconSection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(section.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(1.2)

            if let subtitle = section.subtitle {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
        }
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("appicon.section.\(section.rawValue)")
    }

    /// One tile: the artwork filling a large squircle, and under it the
    /// selection indicator — an empty ring, or the green check when this
    /// is the icon the phone is wearing. No name caption: the artwork is
    /// the label, exactly as it is on the Home Screen itself. Tapping
    /// applies at once; the check moves only when iOS confirms the
    /// change, so the grid never claims an icon the phone is not
    /// wearing, and a refusal is shown plainly instead.
    private func iconTile(_ icon: AppearanceStore.AppIcon) -> some View {
        Button {
            apply(icon)
        } label: {
            VStack(spacing: 10) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        Image(icon.previewImageName)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: AppIconGridMetrics.tileCornerRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: AppIconGridMetrics.tileCornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.32), Color.white.opacity(0.04), Color.black.opacity(0.05)],
                                    startPoint: .top, endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    }
                    .shadow(color: .black.opacity(0.18), radius: 9, x: 0, y: 4)
                selectionIndicator(for: icon)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(AppIconTileButtonStyle(reduceMotion: reduceMotion))
        .disabled(applying)
        .accessibilityLabel("\(icon.title) icon. \(icon.accessibilityDescription).")
        .accessibilityHint(icon == activeIcon ? "This is your current icon." : "Applies this icon to your Home Screen.")
        .accessibilityAddTraits(icon == activeIcon ? [.isSelected] : [])
        .accessibilityIdentifier("appicon.row.\(icon.rawValue)")
    }

    /// The ring under a tile, or the green check when this is the
    /// icon the phone is wearing. The check springs in when it
    /// lands; Reduce Motion swaps it with a plain fade.
    @ViewBuilder
    private func selectionIndicator(for icon: AppearanceStore.AppIcon) -> some View {
        let isActive = AppIconGridMetrics.showsCheck(for: icon, active: activeIcon)
        ZStack {
            if isActive {
                ZStack {
                    Circle()
                        .fill(AppIconGridMetrics.checkColour)
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                }
                .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
            } else {
                Circle()
                    .strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1.5)
                    .transition(.opacity)
            }
        }
        .frame(width: AppIconGridMetrics.indicatorDiameter,
               height: AppIconGridMetrics.indicatorDiameter)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.55),
                   value: isActive)
    }

    private func apply(_ icon: AppearanceStore.AppIcon) {
        guard icon != activeIcon, !applying else { return }
        applying = true
        AppIconService.apply(icon) { refusalMessage in
            applying = false
            if let refusalMessage {
                refusal = refusalMessage
            } else {
                activeIcon = icon
                app.appearance.appIcon = icon
                HapticEngine.shared.play(.selection)
            }
        }
    }
}

/// The tile's press: a small spring bounce under the finger, so
/// the grid answers the tap before iOS answers the apply. Reduce
/// Motion keeps the press still.
private struct AppIconTileButtonStyle: ButtonStyle {
    var reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? AppIconGridMetrics.pressScale : 1)
            .animation(.spring(response: 0.32, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

/// Pure layout facts for the App Icon grid, pinned by tests so the page
/// stays the sectioned settings grid it is: three columns of large
/// tiles, one indicator under each, and the check on the active icon
/// only. The grid is data-driven from the sectioned variant list, so a
/// future icon is a new case, its artwork and its section — never a
/// layout change.
enum AppIconGridMetrics {
    static let columnCount = 3
    static let tileSpacing: CGFloat = 18
    static let rowSpacing: CGFloat = 24
    static let tileCornerRadius: CGFloat = 26
    static let indicatorDiameter: CGFloat = 26
    static let previewSide: CGFloat = 84
    static let previewCornerRadius: CGFloat = 20
    static let pressScale: CGFloat = 0.93
    static let checkColour = Color(red: 0.08, green: 0.72, blue: 0.38)

    /// The green check marks the icon the phone is wearing — that one
    /// and no other.
    static func showsCheck(for icon: AppearanceStore.AppIcon,
                           active: AppearanceStore.AppIcon) -> Bool {
        icon == active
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
                        Label("Open identity media laboratory", systemImage: "person.crop.rectangle.stack")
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
                        ModulaListRow(title: "Appearance", subtitle: "Live settings", symbol: "paintpalette", action: {})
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
                catalog("Messages, stories, identity accent") {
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
                                preview: "Identity should become the social OS home",
                                lastEdited: Date(),
                                mediaCount: 0,
                                audienceTitle: nil
                            ),
                            onContinue: {},
                            onDelete: {}
                        )
                        SharePreview(payload: .module(id: "digital.modula.vault-notes", name: "Vault Notes", publisher: "modula"))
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
                lab("Identity Hero", note: "Uses the production cover crop, progressive fade, overlap geometry, and authenticated media loader.") {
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
                lab("Cover states", note: "The fallback is intentional modula artwork; unavailable remote media exposes retry instead of appearing absent.") {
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
private struct SettingsRootScrollSample: Equatable {
    var offset: CGFloat
    var width: CGFloat
}

private struct SettingsSearchBarPlacement: ViewModifier {
    @Binding var query: String
    @Binding var presented: Bool
    var pullFade: Double = 0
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
            .opacity(max(0, 1 - pullFade))
            .allowsHitTesting(pullFade < 0.25)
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

/// Settings › Appearance › Custom navigation.
/// X-style direct manipulation right on the live floating Liquid Glass preview pill:
/// tap any slot to swap, customise, or remove; tap + to add; drag horizontally to reorder.
struct CustomNavigationSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    @State private var notice: String?
    @State private var noticeToken = 0
    @State private var editingTab: AppTab?
    @State private var accessoryExpanded = false

    private var custom: TabBarCustomization { TabBarCustomization.shared }

    var body: some View {
        let bar = app.appearance.tabBar
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroPreviewSection(bar: bar)
                presetsSection(bar: bar)
                lookCard(bar: bar)
                behaviourCard
                accessoryCard
                restoreButton(bar: bar)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .bottom) { toast }
        .modulaSoftScrollEdge()
        .modulaCanvas()
        .navigationTitle("Custom navigation")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingTab) { tab in
            ModulaSheet(sizing: .form) {
                TabAppearanceSheet(tab: tab)
            }
            .modulaSheetStyle()
        }
    }

    // The notice itself is the island's (2026-12-16); nothing drawn here.
    @ViewBuilder private var toast: some View { EmptyView() }

    // MARK: - Hero Direct-Manipulation Preview

    private func heroPreviewSection(bar: [AppTab]) -> some View {
        VStack(spacing: 14) {
            HStack {
                Text("Tab bar")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                Text("\(bar.count) of \(AppTab.maxBarCount)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .modulaGlass(in: Capsule(), interactive: false, neverClear: true)
                    .accessibilityIdentifier("custom-navigation.count")
            }

            CustomNavigationPreviewBar(
                tabs: bar,
                onSwap: { existing, replacement in swap(existing, with: replacement) },
                onAdd: { tab in add(tab) },
                onRemove: { tab in remove(tab) },
                onReorder: { fromIndex, toIndex in reorder(fromIndex: fromIndex, toIndex: toIndex) },
                onCustomise: { tab in editingTab = tab }
            )
            .padding(.vertical, 10)

            VStack(spacing: 4) {
                Text("Tap any tab to swap, customise, or remove. Drag horizontally to reorder.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Text("Up to four tabs. Identity is the circle beside the bar. Swipe up on the bar for the Modules Dock.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 8)
        }
    }

    // MARK: - Presets 2×2 Grid

    private func presetsSection(bar: [AppTab]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Presets")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                if !TabBarPreset.allCases.contains(where: { bar == AppTab.sanitizedBar($0.tabs) }) {
                    Label("Custom arrangement", systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("custom-navigation.preset.custom")
                }
            }

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                ForEach(TabBarPreset.allCases) { preset in
                    presetCard(preset, active: bar == AppTab.sanitizedBar(preset.tabs))
                }
            }
        }
    }


    private func presetCard(_ preset: TabBarPreset, active: Bool) -> some View {
        let iconColor: Color = active ? Color.modulaOnPrimary.opacity(0.85) : .secondary
        let countColor: Color = active ? Color.modulaOnPrimary.opacity(0.75) : .secondary
        return Button { apply(preset) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: preset.symbol)
                        .font(.subheadline.weight(.semibold))
                    Text(preset.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    if active {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                }
                HStack(spacing: 8) {
                    ForEach(preset.tabs) { tab in
                        Image(systemName: custom.symbol(for: tab, selected: tab == .home))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(iconColor)
                    }
                    Spacer(minLength: 0)
                    Text("\(preset.tabs.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(countColor)
                }
            }
            .foregroundStyle(active ? Color.modulaOnPrimary : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.modulaPrimaryFill)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
        .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true, neverClear: true)
        .accessibilityLabel("\(preset.title) preset: \(preset.tabs.map(\.title).joined(separator: ", "))")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("custom-navigation.preset.\(preset.rawValue)")
    }

    // MARK: - Look Card

    private func lookCard(bar: [AppTab]) -> some View {
        @Bindable var custom = TabBarCustomization.shared
        let badged = bar.filter(\.hasTabBadge)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Look")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Icons")
                        .font(.subheadline.weight(.semibold))
                    ModulaSegmentedControl(
                        segments: TabIconStyle.allCases.map { .init(id: $0, title: $0.title) },
                        selection: animated($custom.iconStyle)
                    )
                }

                Divider()

                Toggle("Show labels", isOn: animated($custom.showLabels))
                    .font(.subheadline.weight(.medium))

                if badged.isEmpty {
                    Divider()
                    Text("Add Activity, Chats or Drafts to configure tab badges.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("custom-navigation.badges.none")
                } else {
                    ForEach(badged) { tab in
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(tab.title) badge")
                                .font(.subheadline.weight(.semibold))
                            ModulaSegmentedControl(
                                segments: TabBadgeStyle.allCases.map { .init(id: $0, title: $0.title) },
                                selection: animated(Binding(
                                    get: { custom.badgeStyle(for: tab) },
                                    set: { custom.setBadgeStyle($0, for: tab) }
                                ))
                            )
                            .accessibilityIdentifier("custom-navigation.badge.\(tab.rawValue)")
                        }
                    }
                }
            }
            .padding(16)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false, neverClear: true)
        }
    }

    // MARK: - Behaviour Card

    private var behaviourCard: some View {
        @Bindable var custom = TabBarCustomization.shared
        return VStack(alignment: .leading, spacing: 10) {
            Text("Behaviour")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            VStack(spacing: 12) {
                HStack {
                    Text("Tap active tab")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Picker("Tap the tab you are on", selection: $custom.reselect) {
                        ForEach(TabReselectAction.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(.primary)
                }

                Divider()

                Toggle("Haptics", isOn: $custom.haptics)
                    .font(.subheadline.weight(.medium))
            }
            .padding(16)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false, neverClear: true)
        }
    }

    // MARK: - Accessory Bar & Panels Card

    private var accessoryCard: some View {
        let bar = app.appearance.accessoryBar
        let display = bar.contexts + AccessoryBarContext.allCases.filter { !bar.contexts.contains($0) }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Accessory tray & identity")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Accessory tray")
                        .font(.subheadline.weight(.semibold))
                    ModulaSegmentedControl(
                        segments: AccessoryBarPresentation.allCases.map { .init(id: $0, title: $0.title) },
                        selection: animated(Binding(
                            get: { app.appearance.accessoryBar.presentation },
                            set: { app.appearance.accessoryBar.presentation = $0 }
                        ))
                    )
                    .accessibilityIdentifier("custom-navigation.accessory.presentation")
                }

                if bar.presentation != .off {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Where")
                            .font(.subheadline.weight(.semibold))
                        ModulaSegmentedControl(
                            segments: AccessoryBarVisibility.scopes.map { .init(id: $0, title: $0.title) },
                            selection: animated(Binding(
                                get: { app.appearance.accessoryBar.visibility },
                                set: { app.appearance.accessoryBar.visibility = $0 }
                            ))
                        )
                    }

                    Divider()

                    DisclosureGroup("Contexts (\(bar.contexts.count) active)", isExpanded: $accessoryExpanded) {
                        VStack(spacing: 10) {
                            ForEach(display) { context in
                                accessoryContextRow(context, bar: bar)
                            }
                        }
                        .padding(.top, 8)
                    }
                    .font(.subheadline.weight(.semibold))
                    .tint(.primary)
                }

                Divider()

                HStack {
                    Text("Hold identity")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Picker("Hold identity", selection: Binding(
                        get: { app.appearance.accessoryBar.identityLongPress },
                        set: { app.appearance.accessoryBar.identityLongPress = $0 }
                    )) {
                        ForEach(IdentityLongPressAction.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(.primary)
                    .accessibilityIdentifier("custom-navigation.identity-long-press")
                }
            }
            .padding(16)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false, neverClear: true)
        }
    }

    private func accessoryContextRow(_ context: AccessoryBarContext,
                                     bar: AccessoryBarCustomization) -> some View {
        let enabled = bar.contexts.contains(context)
        return HStack(spacing: 12) {
            Image(systemName: context.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary)
                .frame(width: 34, height: 34)
                .modulaGlass(in: RoundedRectangle(cornerRadius: 10, style: .continuous), interactive: false, neverClear: true)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(context.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    if bar.contexts.first == context {
                        Text("First")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(context.blurb)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Toggle(context.title, isOn: Binding(
                get: { app.appearance.accessoryBar.contexts.contains(context) },
                set: { setAccessoryContext(context, enabled: $0) }
            ))
            .labelsHidden()
            .accessibilityLabel("Show \(context.title)")
            .accessibilityIdentifier("custom-navigation.accessory.\(context.rawValue)")
        }
    }

    // MARK: - Restore Button

    private func restoreButton(bar: [AppTab]) -> some View {
        let isDefault = bar == AppTab.defaultBar && !custom.isCustomised && app.appearance.accessoryBar == .default
        return Button { restore() } label: {
            Label("Restore to default", systemImage: "arrow.counterclockwise")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Capsule(), interactive: true, neverClear: true)
        .disabled(isDefault)
        .opacity(isDefault ? 0.45 : 1)
        .accessibilityIdentifier("custom-navigation.restore")
    }

    // MARK: - Mutations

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

    private func animated<Value>(_ binding: Binding<Value>) -> Binding<Value> {
        binding.animation(motionPolicy.animation(.snappy))
    }

    private func swap(_ existing: AppTab, with replacement: AppTab) {
        guard existing != .home, replacement != .home, existing != replacement else { return }
        var bar = app.appearance.tabBar
        guard let existingIndex = bar.firstIndex(of: existing) else { return }
        if let replacementIndex = bar.firstIndex(of: replacement) {
            bar.swapAt(existingIndex, replacementIndex)
        } else {
            bar[existingIndex] = replacement
        }
        if custom.haptics { HapticEngine.shared.play(.selection) }
        commit(bar)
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

    private func reorder(fromIndex: Int, toIndex: Int) {
        var bar = app.appearance.tabBar
        guard fromIndex > 0, toIndex > 0,
              bar.indices.contains(fromIndex), bar.indices.contains(toIndex),
              fromIndex != toIndex else { return }
        let moved = bar.remove(at: fromIndex)
        bar.insert(moved, at: toIndex)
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
        withAnimation(reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.36, dampingFraction: 0.78)) {
            app.appearance.tabBar = clean
        }
    }

    private func flash(_ message: String) {
        if custom.haptics { HapticEngine.shared.play(.warning) }
        noticeToken += 1
        let token = noticeToken
        notice = message
        ModulaToastCenter.shared.show(message, symbol: "exclamationmark.triangle", tone: .warning)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            guard token == noticeToken else { return }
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
/// Interactive X-style direct-manipulation preview of the floating Liquid Glass tab bar.
/// Tap any slot to swap destinations, customise icon & colour, or remove; tap + to add;
/// press and drag any non-Home slot horizontally to reorder live.
private struct CustomNavigationPreviewBar: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    let tabs: [AppTab]
    let onSwap: (AppTab, AppTab) -> Void
    let onAdd: (AppTab) -> Void
    let onRemove: (AppTab) -> Void
    let onReorder: (Int, Int) -> Void
    let onCustomise: (AppTab) -> Void

    @State private var draggingTab: AppTab?
    @State private var dragTranslation: CGFloat = 0
    @State private var dragAnchorShift: CGFloat = 0

    private var custom: TabBarCustomization { TabBarCustomization.shared }
    private var canAdd: Bool { tabs.count < AppTab.maxBarCount }
    private var canRemove: Bool { tabs.count > AppTab.minBarCount }
    private var availableToAdd: [AppTab] { AppTab.barCandidates.filter { !tabs.contains($0) } }
    private var swapCandidates: [AppTab] { AppTab.barCandidates.filter { $0 != .home } }

    var body: some View {
        let barHeight = ShellTabBarMetrics.barHeight(for: dynamicTypeSize)
        let slotCount = tabs.count + (canAdd ? 1 : 0) + 1 // tabs + optional add + trailing Identity

        GeometryReader { proxy in
            let pillWidth = min(proxy.size.width, 440)
            let inset: CGFloat = ShellTabBarMetrics.capsuleInternalPadding
            let slotWidth = (pillWidth - inset * 2) / CGFloat(max(slotCount, 1))

            HStack(spacing: 0) {
                ForEach(tabs) { tab in
                    previewSlot(tab, slotWidth: slotWidth, barHeight: barHeight)
                        .transition(reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .scale(scale: 0.72).combined(with: .opacity),
                                removal: .scale(scale: 0.72).combined(with: .opacity)
                            ))
                }

                if canAdd {
                    addSlotButton(slotWidth: slotWidth, barHeight: barHeight)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.72).combined(with: .opacity))
                }

                // Identity slot at the trailing end inside the single capsule
                ZStack {
                    ModulaAvatar(
                        initials: ProfileTabAvatarRenderer.initials(
                            profile: app.profile.ownProfile,
                            account: app.auth.account
                        ),
                        url: app.profile.ownProfile?.avatarURL,
                        size: 30
                    )
                }
                .frame(width: slotWidth, height: barHeight)
                .accessibilityLabel("Identity")
            }
            .padding(.horizontal, inset)
            .frame(width: pillWidth, height: barHeight)
            .coordinateSpace(name: "customNavPreviewPill")
            .modulaGlass(in: Capsule(), interactive: false, neverClear: true)
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: scheme == .dark
                                ? [Color.white.opacity(contrast == .increased ? 0.34 : 0.20), Color.white.opacity(0.06)]
                                : [Color.white.opacity(0.92), Color.black.opacity(contrast == .increased ? 0.14 : 0.06)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.32 : 0.10),
                radius: 16,
                x: 0,
                y: 6
            )
            .frame(width: proxy.size.width, height: barHeight, alignment: .center)
            .animation(reduceMotion ? .easeInOut(duration: 0.16) : .spring(response: 0.36, dampingFraction: 0.78), value: tabs)
        }
        .frame(height: barHeight)
    }

    @ViewBuilder
    private func previewSlot(_ tab: AppTab, slotWidth: CGFloat, barHeight: CGFloat) -> some View {
        let isHome = tab == .home
        let isDragging = draggingTab == tab
        let labelSize = ShellTabBarMetrics.labelSize(for: dynamicTypeSize)
        let tint = custom.tint(for: tab).color
        let iconColor: Color = tint ?? (isHome ? Color.primary : Color.primary.opacity(scheme == .dark ? 0.70 : 0.68))

        let slotContent = VStack(spacing: 2) {
            Image(systemName: custom.symbol(for: tab, selected: isHome || isDragging))
                .font(.system(size: 20, weight: isHome || isDragging ? .semibold : .medium))
                .foregroundStyle(iconColor)
                .frame(width: ShellTabBarMetrics.iconBox, height: ShellTabBarMetrics.iconBox)
            if custom.showLabels {
                Text(tab.title)
                    .font(.system(size: labelSize, weight: isHome || isDragging ? .semibold : .medium))
                    .foregroundStyle(isHome || isDragging ? Color.primary : Color.primary.opacity(0.75))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(width: slotWidth, height: barHeight)
        .background {
            if isHome && !isDragging {
                Capsule(style: .continuous)
                    .fill(scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.075))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: scheme == .dark
                                        ? [Color.white.opacity(0.22), Color.white.opacity(0.05)]
                                        : [Color.white.opacity(0.85), Color.black.opacity(0.06)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 4)
            } else if isDragging {
                Capsule(style: .continuous)
                    .fill(app.appearance.liveAccent.opacity(scheme == .dark ? 0.24 : 0.14))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(app.appearance.liveAccent.opacity(0.55), lineWidth: 1)
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 4)
            }
        }
        .contentShape(Rectangle())

        Menu {
            if isHome {
                Button {
                    onCustomise(.home)
                } label: {
                    Label("Customise icon & colour…", systemImage: "paintbrush")
                }
                Divider()
                Text("Home stays first in your tab bar")
            } else {
                if canRemove {
                    Button(role: .destructive) {
                        onRemove(tab)
                    } label: {
                        Label("Remove", systemImage: "minus.circle")
                    }
                }
                Button {
                    onCustomise(tab)
                } label: {
                    Label("Customise icon & colour…", systemImage: "paintbrush")
                }
                Divider()
                Section("Swap destination") {
                    ForEach(swapCandidates) { candidate in
                        Button {
                            onSwap(tab, candidate)
                        } label: {
                            if candidate == tab {
                                Label(candidate.title, systemImage: "checkmark")
                            } else {
                                Label(candidate.title, systemImage: custom.symbol(for: candidate, selected: false))
                            }
                        }
                    }
                }
            }
        } label: {
            slotContent
        }
        .buttonStyle(.plain)
        .scaleEffect(isDragging && !reduceMotion ? 1.12 : 1.0)
        .offset(x: isDragging ? (dragTranslation - dragAnchorShift) : 0, y: isDragging ? -4 : 0)
        .shadow(color: isDragging ? Color.black.opacity(scheme == .dark ? 0.35 : 0.16) : .clear, radius: 10, x: 0, y: 5)
        .zIndex(isDragging ? 10 : 0)
        .animation(reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.28, dampingFraction: 0.76), value: isDragging)
        .simultaneousGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .named("customNavPreviewPill"))
                .onChanged { value in
                    guard !isHome else { return }
                    if draggingTab == nil {
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        draggingTab = tab
                        dragAnchorShift = 0
                        if custom.haptics { HapticEngine.shared.play(.selection) }
                    }
                    guard draggingTab == tab else { return }
                    dragTranslation = value.translation.width
                    let effectiveDelta = dragTranslation - dragAnchorShift
                    let threshold = max(slotWidth * 0.52, 24)
                    if abs(effectiveDelta) >= threshold,
                       let currentIndex = tabs.firstIndex(of: tab) {
                        let step = effectiveDelta > 0 ? 1 : -1
                        let targetIndex = max(1, min(tabs.count - 1, currentIndex + step))
                        if targetIndex != currentIndex {
                            onReorder(currentIndex, targetIndex)
                            dragAnchorShift += CGFloat(targetIndex - currentIndex) * slotWidth
                        }
                    }
                }
                .onEnded { _ in
                    guard draggingTab == tab else { return }
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.30, dampingFraction: 0.78)) {
                        draggingTab = nil
                        dragTranslation = 0
                        dragAnchorShift = 0
                    }
                }
        )
        .accessibilityLabel("\(tab.title) tab")
        .accessibilityHint(isHome ? "Tap to customise icon and colour" : "Tap to swap, customise, or remove. Drag horizontally to reorder.")
        .accessibilityIdentifier("custom-navigation.bar.\(tab.rawValue)")
    }

    private func addSlotButton(slotWidth: CGFloat, barHeight: CGFloat) -> some View {
        Menu {
            ForEach(availableToAdd) { candidate in
                Button {
                    onAdd(candidate)
                } label: {
                    Label(candidate.title, systemImage: custom.symbol(for: candidate, selected: false))
                }
            }
        } label: {
            ZStack {
                Circle()
                    .fill(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.07))
                    .frame(width: 34, height: 34)
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(app.appearance.liveAccent)
            }
            .frame(width: slotWidth, height: barHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add tab")
        .accessibilityIdentifier("custom-navigation.preview.add")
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
    /// The one canonical fade, shared with every other edge blur.
    static let fade: CGFloat = 34 // == ModulaEdgeBlur.restingFade (a View static is main-actor isolated)

    /// Everything the blur stays solid behind: the status area and the
    /// navigation bar. Raised (2026-12-21) from the old hold that ran on
    /// through the pinned search capsule: the hold now ends at the bottom
    /// of the nav bar and the canonical fade plays out behind the glass
    /// search.
    static func chromeHeight(safeTop: CGFloat) -> CGFloat {
        safeTop + navigationBarHeight
    }

    static func totalHeight(safeTop: CGFloat) -> CGFloat {
        chromeHeight(safeTop: safeTop) + fade
    }

    /// `ModulaEdgeBlur.solid` as a fraction of the blur's whole height,
    /// measured from the chrome rather than hand-picked.
    static func solidFraction(safeTop: CGFloat) -> CGFloat {
        ModulaEdgeBlur.solidFraction(chrome: chromeHeight(safeTop: safeTop),
                                     total: totalHeight(safeTop: safeTop))
    }
}

/// Settings root full-bleed cover metrics.
enum SettingsRootCover {
    /// Status bar + navigation bar + pinned search: what the cover bleeds behind.
    static func topChrome(safeTop: CGFloat) -> CGFloat {
        safeTop + SettingsTopBlur.navigationBarHeight + SettingsTopBlur.searchBarHeight
    }
    /// The cover art below the search bar (the old card's 132 pt banner).
    static let coverArtHeight: CGFloat = 132
    /// Scroll offset at which the blur is fully in: the cover's bottom edge
    /// reaches the bottom of the navigation bar, plus a short 24 pt ramp.
    static let blurRampEnd: CGFloat = SettingsTopBlur.searchBarHeight + coverArtHeight + 24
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
                        ModulaListRow(title: q, symbol: "clock.arrow.circlepath", action: { pick(q) }, style: .settingsTile)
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
                Text("What you earned on modula, what is still pending, and your own bookkeeping beside it — invoices, expenses and receipts. Finance, not a bank: modula holds no client money, and money only counts when the server confirms it.")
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
                    Text("Finance is in Product Hub. Installing there shows its permissions first — seeing your modula earnings, and keeping your invoices and expenses.")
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


// MARK: - Post & Media presentation (Settings › Appearance › Post & Media)

/// Settings › Appearance › Post & Media.
/// Matches the Liquid Glass look and feel of Custom navigation, with a live
/// miniature preview of feed card density, media framing, and composer tools.
struct PostPresentationSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ModulaPreferences.Key.networkAutoplayVideos) private var autoplayVideos = true
    @State private var prefs = PostPresentationPreferences.shared
    @State private var noticeText: String?

    private var animation: Animation? {
        reduceMotion ? nil : .snappy
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                livePreviewSection
                feedDensityCard
                mediaPresentationCard
                composerQuickActionsCard
                restoreButton
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .modulaSoftScrollEdge()
        .modulaCanvas()
        .navigationTitle("Post & Media")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Live Miniature Preview

    private var livePreviewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Live preview")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                Text(prefs.summary)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .modulaGlass(in: Capsule(), interactive: false, neverClear: true)
                    .accessibilityIdentifier("post-presentation.summary")
            }

            PostPresentationLivePreview(
                density: prefs.feedCardDensity,
                framing: prefs.mediaFraming,
                enabledActions: prefs.enabledComposerActions,
                accent: app.appearance.liveAccent,
                fontDesign: app.appearance.fontDesign
            )
            .animation(animation, value: prefs.feedCardDensity)
            .animation(animation, value: prefs.mediaFraming)
            .animation(animation, value: prefs.enabledComposerActions)
        }
    }

    // MARK: - Feed Card Density

    private var feedDensityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Feed card density")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            VStack(alignment: .leading, spacing: 12) {
                ModulaSegmentedControl(
                    segments: FeedCardDensity.allCases.map { .init(id: $0, title: $0.title) },
                    selection: Binding(
                        get: { prefs.feedCardDensity },
                        set: { next in
                            HapticEngine.shared.play(.selection)
                            withAnimation(animation) { prefs.feedCardDensity = next }
                        }
                    )
                )
                .accessibilityIdentifier("post-presentation.density")

                Text(prefs.feedCardDensity.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false, neverClear: true)
        }
    }

    // MARK: - Media Presentation

    private var mediaPresentationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Media presentation")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Framing")
                        .font(.subheadline.weight(.semibold))
                    ModulaSegmentedControl(
                        segments: PostMediaFraming.allCases.map { .init(id: $0, title: $0.title) },
                        selection: Binding(
                            get: { prefs.mediaFraming },
                            set: { next in
                                HapticEngine.shared.play(.selection)
                                withAnimation(animation) { prefs.mediaFraming = next }
                            }
                        )
                    )
                    .accessibilityIdentifier("post-presentation.framing")

                    Text(prefs.mediaFraming.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                Toggle(isOn: Binding(
                    get: { autoplayVideos },
                    set: { next in
                        HapticEngine.shared.play(.selection)
                        autoplayVideos = next
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Autoplay feed videos")
                            .font(.subheadline.weight(.medium))
                        Text("Off means feed videos wait until you tap to play.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("post-presentation.autoplay")
            }
            .padding(16)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false, neverClear: true)
        }
    }

    // MARK: - Composer Quick-Actions

    private var composerQuickActionsCard: some View {
        let order = prefs.composerActionOrder
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Composer quick-actions")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                Text("\(prefs.enabledComposerActions.count) of \(order.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                ForEach(Array(order.enumerated()), id: \.element.id) { index, action in
                    if index > 0 { Divider().padding(.vertical, 6) }
                    composerActionRow(action, index: index, total: order.count)
                }
            }
            .padding(16)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false, neverClear: true)

            if let noticeText {
                Text(noticeText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }

            Text("Audience, Moliboo desk, and More stay pinned in the composer bar so nothing becomes unreachable.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func composerActionRow(_ action: ComposerQuickAction, index: Int, total: Int) -> some View {
        let isEnabled = prefs.isComposerActionEnabled(action)
        return HStack(spacing: 12) {
            Image(systemName: action.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(isEnabled ? app.appearance.liveAccent : .secondary)
                .frame(width: 26)

            Text(action.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(isEnabled ? Color.primary : Color.secondary)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Button {
                    HapticEngine.shared.play(.selection)
                    withAnimation(animation) {
                        prefs.moveComposerAction(action, direction: -1)
                    }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.semibold))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(index > 0 ? Color.secondary : Color.secondary.opacity(0.35))
                .disabled(index == 0)
                .accessibilityLabel("Move \(action.title) earlier")

                Button {
                    HapticEngine.shared.play(.selection)
                    withAnimation(animation) {
                        prefs.moveComposerAction(action, direction: 1)
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(index < total - 1 ? Color.secondary : Color.secondary.opacity(0.35))
                .disabled(index == total - 1)
                .accessibilityLabel("Move \(action.title) later")
            }

            Toggle(action.title, isOn: Binding(
                get: { prefs.isComposerActionEnabled(action) },
                set: { next in
                    let changed = prefs.setComposerAction(action, enabled: next)
                    if changed {
                        noticeText = nil
                        HapticEngine.shared.play(.selection)
                    } else {
                        noticeText = "Keep at least one quick-action enabled in the composer bar."
                    }
                }
            ))
            .labelsHidden()
            .accessibilityLabel("Show \(action.title) in composer")
            .accessibilityIdentifier("post-presentation.composer.\(action.rawValue)")
        }
        .frame(minHeight: 36)
    }

    // MARK: - Restore Defaults

    private var restoreButton: some View {
        let isDefault = prefs.isDefault && autoplayVideos
        return Button {
            HapticEngine.shared.play(.selection)
            withAnimation(animation) {
                prefs.reset()
                autoplayVideos = true
                noticeText = nil
            }
        } label: {
            Label("Restore to default", systemImage: "arrow.counterclockwise")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Capsule(), interactive: true, neverClear: true)
        .disabled(isDefault)
        .opacity(isDefault ? 0.45 : 1)
        .accessibilityIdentifier("post-presentation.restore")
    }
}

/// Live miniature feed card + composer toolbar preview for Post & Media settings.
private struct PostPresentationLivePreview: View {
    let density: FeedCardDensity
    let framing: PostMediaFraming
    let enabledActions: [ComposerQuickAction]
    let accent: Color
    let fontDesign: Font.Design

    @Environment(\.colorScheme) private var scheme

    private var previewMediaHeight: CGFloat {
        switch density {
        case .cozy: 108
        case .balanced: 92
        case .compact: 72
        }
    }

    private var previewMediaRadius: CGFloat {
        framing == .rounded ? 12 : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Miniature feed post card
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    Circle()
                        .fill(accent.opacity(0.22))
                        .overlay {
                            Image(systemName: "person.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(accent)
                        }
                        .frame(width: density.avatarSize * 0.85, height: density.avatarSize * 0.85)

                    VStack(alignment: .leading, spacing: density.contentSpacing * 0.75) {
                        HStack(spacing: 5) {
                            Text("modula")
                                .font(.system(.subheadline, design: fontDesign, weight: .semibold))
                            Text("· Just now")
                                .font(.system(.caption, design: fontDesign))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: "ellipsis")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.primary.opacity(0.18))
                                .frame(height: 8)
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.primary.opacity(0.12))
                                .frame(width: 170, height: 8)
                        }

                        LinearGradient(
                            colors: [
                                accent.opacity(scheme == .dark ? 0.55 : 0.38),
                                accent.opacity(scheme == .dark ? 0.22 : 0.16)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(height: previewMediaHeight)
                        .clipShape(RoundedRectangle(cornerRadius: previewMediaRadius, style: .continuous))
                        .overlay(alignment: .bottomLeading) {
                            Label(framing.title, systemImage: framing == .rounded ? "rectangle.inset.filled" : "rectangle")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.45), in: Capsule())
                                .padding(8)
                        }

                        HStack(spacing: 16) {
                            Image(systemName: "heart")
                            Image(systemName: "bubble.right")
                            Image(systemName: "arrow.2.squarepath")
                            Image(systemName: "bookmark")
                            Spacer()
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, framing == .edgeToEdge ? 6 : 12)
                .padding(.top, density.topInset + 2)
                .padding(.bottom, density.bottomInset + 4)
            }
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false, neverClear: true)

            // Miniature composer quick-actions bar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(enabledActions) { action in
                        Image(systemName: action.symbol)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(accent)
                            .frame(width: 30, height: 30)
                    }
                    Divider().frame(height: 16)
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 30)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .modulaGlass(in: Capsule(), interactive: false, neverClear: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Composer preview with \(enabledActions.count) quick actions")
        }
    }
}
