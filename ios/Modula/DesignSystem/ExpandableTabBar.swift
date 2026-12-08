import SwiftUI

// MARK: - Expandable tab bar (tab-bar DESIGN.md)
//
// One floating glass capsule in three parts — spaces segment · the user's
// tab strip · identity capsule — with one state machine shared by both
// render backends. The material/morph primitive is the only thing that
// differs by OS version, and it comes from the shared glass kit
// (`ModulaGlassGroup` / `modulaGlass` / `modulaGlassID`: real Liquid Glass
// morphing on iOS 26, Material + matched-geometry below it). Behaviour —
// states, reselect, badges, policy consumption, panel and Focus menu
// content — is written once here (DESIGN §5.3, the drift rule).
//
// Suppression is decided SOLELY by `ShellChromePolicy`: the host renders
// this bar only while the policy's `bottomBarVisible` holds and drives
// `ExpandableTabBarStore.applyPolicy` from the same value, so the bar adds
// no visibility logic of its own (DESIGN §§1.4, 3).

/// The whole bar state machine (DESIGN §1.4). Expansion never survives a
/// navigation or a policy change; Suppressed restores Resting only.
enum ExpandableBarState: Equatable, Sendable {
    case resting
    case panel
    case menu
    case suppressed
}

@MainActor @Observable
final class ExpandableTabBarStore {
    private(set) var state: ExpandableBarState = .resting

    /// The non-primary identity the user is currently acting as, when one
    /// exists. Fed by the company-pages `ActingActorStore` when that
    /// programme lands in main; no such store exists yet, so this is nil
    /// and no acting-as treatment renders — the capsule never shows an
    /// identity the server has not confirmed (DESIGN §2.2 failure honesty).
    var actingIdentityName: String?

    func openPanel() {
        guard state == .resting else { return }
        state = .panel
    }

    func openMenu() {
        guard state == .panel else { return }
        state = .menu
    }

    func closeMenu() {
        guard state == .menu else { return }
        state = .panel
    }

    /// One dismiss step (DESIGN §2.3): Menu closes to Panel first, then
    /// Panel collapses to Resting — one step per outside tap.
    func dismiss() {
        switch state {
        case .menu: state = .panel
        case .panel: state = .resting
        case .resting, .suppressed: break
        }
    }

    /// Straight to Resting (navigation, spatial surface opening, keyboard).
    func collapse() {
        if state == .panel || state == .menu { state = .resting }
    }

    /// The policy is the only decider: hidden policy suppresses, and a
    /// restored policy returns the bar to Resting — never to Panel/Menu.
    func applyPolicy(bottomBarVisible: Bool) {
        if !bottomBarVisible {
            state = .suppressed
        } else if state == .suppressed {
            state = .resting
        }
    }
}

// MARK: - Focus (DESIGN §2.4)
//
// The product word is Focus; "presence" names only the underlying channel.
// A state appears in the menu only if selecting it changes real behaviour,
// so the rows are data-driven: each candidate row declares whether it is
// real at build time, and the menu renders exactly the available ones. A
// row arriving later is a configuration change, not a redesign.

enum ModulaFocusKind: String, CaseIterable, Identifiable, Sendable {
    case online
    case idle
    case doNotDisturb
    case invisible

    var id: String { rawValue }

    var title: String {
        switch self {
        case .online: "Online Focus"
        case .idle: "Idle"
        case .doNotDisturb: "Do Not Disturb"
        case .invisible: "Invisible"
        }
    }

    /// Shape-coded glyphs (DESIGN §4.3): SF Symbols only, never colour alone.
    var symbol: String {
        switch self {
        case .online: "circle.fill"
        case .idle: "moon.fill"
        case .doNotDisturb: "minus.circle.fill"
        case .invisible: "circle"
        }
    }

    var tint: Color {
        switch self {
        case .online: .green
        case .idle: .orange
        case .doNotDisturb: .red
        case .invisible: .secondary
        }
    }
}

struct ModulaFocusRow: Identifiable, Sendable {
    let kind: ModulaFocusKind
    let isAvailable: Bool
    /// Why the row is not in the menu yet, when it isn't. Recorded in code
    /// so the gap is explicit, never a hidden placeholder.
    let unavailableReason: String?

    var id: String { kind.rawValue }
}

enum ModulaFocus {
    /// Effective Focus, computed from the same stores Settings edits — the
    /// canonical Quiet Hours mirror (`QuietHoursWindow`, written only by
    /// the push-preferences model after a server-confirmed load/save) and
    /// the iOS Focus-filter state — so the bar and Settings can never
    /// disagree (DESIGN §2.4: the dot never lies).
    static func effective(now: Date = Date()) -> ModulaFocusKind {
        if QuietHoursWindow.stored().contains(now) { return .doNotDisturb }
        if ModulaPreferences.focusFilterActive { return .doNotDisturb }
        return .online
    }

    /// "Quiet Hours until 07:00" while a scheduled window is active.
    static func quietHoursEndLabel(now: Date = Date()) -> String? {
        let window = QuietHoursWindow.stored()
        guard window.contains(now) else { return nil }
        return QuietHoursWindow.clock(window.endMinutes)
    }

    /// Every Focus state, in menu order, with its build-time availability.
    ///
    /// - Online Focus: real today — the presence channel's default state.
    /// - Idle: NOT available. The presence channel is binary — the server
    ///   answers online/offline (plus hidden) from `lastActiveAt` within an
    ///   online window; there is no away/idle derivation to derive from,
    ///   and the client reports heartbeats only. Missing: an idle status
    ///   in the presence DTO (server derivation or a client inactivity
    ///   report) before this row can ship (DESIGN §2.4, Q8).
    /// - Do Not Disturb: NOT available as a switch. The canonical Quiet
    ///   Hours store is a scheduled window only — its contract
    ///   (enabled/start/end/timezone) has no manual-activation form yet,
    ///   so there is nothing real for the row to write. The *effective*
    ///   state above still reflects an active window. Missing: slice
    ///   S2a's manual-activation API on the canonical store.
    /// - Invisible: NOT available. The messaging privacy setting
    ///   `presenceVisibility = nobody` masks presence reads, but it is
    ///   reciprocal (you then see no one) and typing indicators are not
    ///   masked, so it is not the end-to-end masking DESIGN §2.4
    ///   requires. Missing: slice S2b's per-account masked flag honoured
    ///   on every surface presence is rendered or inferred from.
    static func rows() -> [ModulaFocusRow] {
        [
            ModulaFocusRow(kind: .online, isAvailable: true, unavailableReason: nil),
            ModulaFocusRow(kind: .idle, isAvailable: false, unavailableReason: "Presence is binary (online/offline); no away derivation exists yet."),
            ModulaFocusRow(kind: .doNotDisturb, isAvailable: false, unavailableReason: "The canonical Quiet Hours store has no manual-activation form yet (slice S2a)."),
            ModulaFocusRow(kind: .invisible, isAvailable: false, unavailableReason: "End-to-end presence masking has not landed yet (slice S2b)."),
        ]
    }

    /// The rows the menu renders: exactly the states that are real.
    static var availableRows: [ModulaFocusRow] { rows().filter(\.isAvailable) }
}

// MARK: - Acting-as pill (DESIGN §§2.1, Decision 3)

/// The persistent acting-as indicator. The wording is verbatim product
/// copy — "Acting as <identity name>" — everywhere the state is shown.
struct ActingAsPill: View {
    let name: String
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Label("Acting as \(name)", systemImage: "person.crop.circle.badge.checkmark")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(app.appearance.liveAccent.opacity(0.16), in: Capsule())
            .foregroundStyle(app.appearance.liveAccent)
            .accessibilityElement(children: .combine)
    }
}

// MARK: - Bottom chrome host

/// The shell's bottom chrome: the existing accessory host above the one
/// expandable bar, mirroring `ModulaBottomChrome`'s outer layout. The bar
/// itself is the floating glass capsule; the accessory dock keeps its own
/// chrome, exactly as it did over the old bar.
struct ExpandableBottomChrome: View {
    let route: AppRoute
    var showsAccessory = true
    let store: ExpandableTabBarStore

    var body: some View {
        VStack(spacing: 0) {
            if showsAccessory {
                ShellAccessoryDock(route: route)
                    .padding(.horizontal, ModulaSpacing.xs)
                    .padding(.top, ModulaSpacing.xxs)
                    .padding(.bottom, ModulaSpacing.hairline)
            }
            ExpandableTabBar(store: store)
        }
        .padding(.horizontal, ModulaSpacing.xs)
        .padding(.bottom, ModulaSpacing.xxs)
        .padding(.top, ModulaSpacing.hairline)
    }
}

// MARK: - The bar

struct ExpandableTabBar: View {
    let store: ExpandableTabBarStore
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsSpaces = false
    @State private var showsIdentities = false
    @State private var scrubbedRow: Int?
    @Namespace private var glassMorph

    private var navigation: NavigationCoordinator { app.navigation }
    private var expanded: Bool { store.state == .panel || store.state == .menu }
    private var effectiveFocus: ModulaFocusKind { ModulaFocus.effective() }

    var body: some View {
        ModulaGlassGroup(spacing: 8) {
            VStack(spacing: 0) {
                if expanded {
                    panelContent
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
                bottomRow
            }
            .modulaGlass(
                in: RoundedRectangle(cornerRadius: expanded ? 28 : 32, style: .continuous),
                interactive: false,
                specular: true
            )
            .modulaGlassID("expandable-tab-bar", in: glassMorph)
        }
        .animation(
            reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 0.86),
            value: store.state
        )
        .onChange(of: navigation.spatial.isDockOpen) { _, isOpen in
            // The Dock is a spatial surface: any expansion is cancelled the
            // moment it starts opening (DESIGN §3 — cancelled, not animated out).
            if isOpen { store.collapse() }
        }
        .onChange(of: navigation.spatial.activeSheet) { _, sheet in
            if sheet != nil { store.collapse() }
        }
        .task {
            await app.identities.loadIfNeeded()
            await app.profileAssemblies.loadIfNeeded()
        }
        .sheet(isPresented: $showsSpaces) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack { ProfileProfilesView() }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsIdentities) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack { IdentitiesView() }
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Global navigation")
    }

    // MARK: Bottom row (Resting; compressed at the panel's base)

    private var bottomRow: some View {
        HStack(spacing: ModulaSpacing.xs) {
            HStack(spacing: ModulaSpacing.xs) {
                spacesSegment
                tabStrip
            }
            // Gesture origin rule (DESIGN §3): the Dock's swipe-up lives on
            // the bar EXCEPT the capsule. This container excludes the
            // capsule, so a drag is claimed by where it begins — decided at
            // touch-down, never re-decided mid-drag.
            .modifier(AccessoryModulesLift())
            identityCapsule
        }
        .padding(.horizontal, ModulaSpacing.xs)
        .frame(minHeight: 56)
    }

    /// §1.1a: shows the active space (assembly profile) from the same store
    /// the switcher surface uses, and opens that surface — the Profiles
    /// surface, in the sheet presentation it already uses in its own homes
    /// (identity surface, Settings). No second spaces UI is built here:
    /// `ModulaSpaceSwitcher` is a design-system component whose only live
    /// use is a Settings catalog demo; the live switching surface is
    /// `ProfileProfilesView` backed by `ProfileAssemblyStore`, whose
    /// apply-on-switch is what re-scopes Board layout, tab set and modules.
    private var spacesSegment: some View {
        let assemblies = app.profileAssemblies
        let active = assemblies.activeSummary
        let canSwitch = assemblies.profiles.count > 1
        return Button {
            if canSwitch { showsSpaces = true }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 16, weight: .medium))
                // Glyph-only when compressed (panel open) or at large
                // Dynamic Type sizes, rather than squeezing tab targets.
                if !expanded, !dynamicTypeSize.isAccessibilitySize, let active {
                    Text(active.name)
                        .font(.footnote.weight(.medium))
                        .lineLimit(1)
                        .frame(maxWidth: 72, alignment: .leading)
                }
            }
            .frame(minWidth: ModulaLayout.minimumTouch, minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        // A single-space account still shows its space — a fact worth
        // seeing — but the tap is inert over a list of one (§1.1a).
        .disabled(!canSwitch)
        .accessibilityLabel(active.map { "Space: \($0.name)" } ?? "Space")
        .accessibilityHint(canSwitch ? "Opens the space switcher" : "")
        .accessibilityIdentifier("tabbar.space")
    }

    private var tabStrip: some View {
        // Badge counts computed once per body pass, not per tab
        // (speed audit #11, same rule as RootView's system path).
        let badgeCounts = ModulaTabBarCounts.snapshot(app: app)
        return HStack(spacing: ModulaSpacing.hairline) {
            ForEach(navigation.visibleTabs) { tab in
                tabButton(tab, badgeCounts: badgeCounts)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func tabButton(_ tab: AppTab, badgeCounts: ModulaTabBarCounts) -> some View {
        let custom = TabBarCustomization.shared
        if tab == .accessories {
            // §1.2a: Accessories never becomes the selected tab and never
            // navigates — its tap opens the Modules Dock, the tappable
            // equivalent of the bar's swipe-up. The accessory host carries
            // no glyph of its own (its grabber is a plain pill), so the tab
            // uses the modules-family glyph from the tab model.
            Button {
                store.collapse()
                openDock()
                if custom.haptics { HapticEngine.shared.play(.contextOpen) }
            } label: {
                Image(systemName: custom.symbol(for: tab, selected: false))
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tab.title)
            .accessibilityHint("Opens the Modules Dock")
            .accessibilityIdentifier("tab.\(tab.rawValue)")
        } else {
            let selected = navigation.selectedTab == tab
            Button {
                select(tab, custom: custom)
            } label: {
                HStack(spacing: 4) {
                    ZStack(alignment: .topTrailing) {
                        tabIcon(tab, selected: selected, custom: custom)
                        ModulaTabBarBadge(
                            kind: ModulaTabBarBadgeKind.kind(count: badgeCounts.count(for: tab), style: custom.badgeStyle),
                            selected: selected
                        )
                        .offset(x: 10, y: -8)
                    }
                    // The selected tab expands to icon + label; unselected
                    // tabs stay icon-only (§1.2). At the panel's base the
                    // strip compresses to icons (§2.2).
                    if selected, !expanded {
                        Text(tab.title)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .foregroundStyle(selected ? app.appearance.liveAccent : .secondary)
                .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tab.title)
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            .accessibilityIdentifier("tab.\(tab.rawValue)")
        }
    }

    @ViewBuilder
    private func tabIcon(_ tab: AppTab, selected: Bool, custom: TabBarCustomization) -> some View {
        if tab == .profile {
            ProfileTabIcon(selected: selected, size: 24)
        } else {
            Image(systemName: custom.symbol(for: tab, selected: selected))
                .font(.system(size: 19, weight: selected ? .semibold : .medium))
                .symbolEffect(.bounce, value: reduceMotion ? false : selected)
                .contentTransition(reduceMotion ? ContentTransition.opacity : ContentTransition.symbolEffect(.replace))
        }
    }

    /// Tab selection with the reselect semantics PR #477 fixed, shared with
    /// the system path: re-tapping the selected tab pops to root / scrolls
    /// to top / refreshes per Settings › Custom navigation › Reselect.
    /// `.refresh` needs RootView's rebuild token, which this bar does not
    /// own; it falls back to scroll-to-top, as the previous custom bar did.
    private func select(_ tab: AppTab, custom: TabBarCustomization) {
        store.collapse()
        if navigation.selectedTab == tab {
            if !navigation.path(for: tab).isEmpty {
                if custom.reselect != .nothing {
                    navigation.binding(for: tab).wrappedValue = []
                    if custom.haptics { HapticEngine.shared.play(.selection) }
                }
            } else if custom.reselect == .scrollToTop || custom.reselect == .refresh {
                ModulaTabReselect.post(tab)
                if custom.haptics { HapticEngine.shared.play(.selection) }
            }
        } else {
            navigation.select(tab)
            if custom.haptics { HapticEngine.shared.play(.navigation) }
        }
    }

    /// The Modules Dock, opened the same way `AccessoryModulesLift` opens
    /// it: the spatial full-body panel when spatial navigation is on, the
    /// installed-modules sheet otherwise.
    private func openDock() {
        if navigation.spatialEnabled {
            withAnimation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade : SpatialSheetMetrics.settleSpring) {
                navigation.spatial.openDock()
            }
        } else {
            PresentationCoordinator.present(.installedModules, in: navigation)
        }
    }

    // MARK: Identity capsule (DESIGN §2.1)

    private var identityCapsule: some View {
        HStack(spacing: 2) {
            ZStack(alignment: .bottomTrailing) {
                capsuleAvatar(size: 34)
                focusDot
                    .offset(x: 3, y: 3)
            }
            Image(systemName: "chevron.up")
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(minWidth: ModulaLayout.minimumTouch, minHeight: ModulaLayout.minimumTouch)
        .contentShape(Rectangle())
        // Plain tap keeps today's identity-tab behaviour: it opens the
        // identity surface (§1.3). The panel's doors are the swipe up that
        // BEGINS on the capsule and the long-press (Q2) — both attached to
        // the capsule alone, so the Dock's bar-wide swipe-up never claims
        // them and they never claim its drags (§3 origin rule).
        .onTapGesture {
            store.collapse()
            navigation.select(.profile)
        }
        .onLongPressGesture(minimumDuration: 0.4) {
            store.openPanel()
            HapticEngine.shared.play(.contextOpen)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 14)
                .onEnded { value in
                    let dy = value.translation.height
                    let dx = value.translation.width
                    guard dy < -20, abs(dy) > abs(dx) else { return }
                    store.openPanel()
                    HapticEngine.shared.play(.contextOpen)
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(capsuleAccessibilityLabel)
        .accessibilityAction {
            // Default action = the plain-tap behaviour.
            store.collapse()
            navigation.select(.profile)
        }
        .accessibilityAction(named: "Open identity panel") {
            store.openPanel()
        }
        .accessibilityIdentifier("tabbar.identityCapsule")
    }

    private var capsuleAccessibilityLabel: String {
        let focus = effectiveFocus.title
        if let acting = store.actingIdentityName {
            return "Acting as \(acting), \(focus)"
        }
        let name = app.profile.ownProfile?.displayName ?? app.identities.primaryIdentity?.displayName ?? "You"
        return "Identity, \(name), \(focus)"
    }

    @ViewBuilder
    private func capsuleAvatar(size: CGFloat) -> some View {
        if let acting = store.actingIdentityName {
            // Acting as a page: rounded-square avatar + accent ring (§2.1).
            // (No acting actor exists in main yet — see the store note —
            // so this renders only once the company-pages store feeds it.)
            ModulaAvatar(initials: String(acting.prefix(1)).uppercased(), size: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .stroke(app.appearance.liveAccent, lineWidth: 1.5)
                }
        } else if let image = app.profile.tabBarAvatar {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            ModulaAvatar(
                initials: initials(of: app.profile.ownProfile?.displayName),
                url: app.profile.ownProfile?.avatarURL,
                size: size,
                name: app.profile.ownProfile?.displayName
            )
            .clipShape(Circle())
        }
    }

    /// The Focus dot: the person's effective Focus, shape-coded (§§2.1, 4.3).
    private var focusDot: some View {
        ZStack {
            Circle()
                .fill(Color(uiColor: .systemBackground))
                .frame(width: 15, height: 15)
            Image(systemName: effectiveFocus.symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(effectiveFocus.tint)
        }
        .accessibilityHidden(true)
    }

    private func initials(of name: String?) -> String {
        guard let name, !name.isEmpty else { return "?" }
        return name.split(separator: " ").prefix(2).map { String($0.prefix(1)).uppercased() }.joined()
    }

    // MARK: Switching panel (DESIGN §2.2)

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            panelHeader
            if let acting = store.actingIdentityName {
                ActingAsPill(name: acting)
            }
            Divider()
            switchList
            if store.state == .menu {
                focusMenu
            }
            Divider()
            panelFooter
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Identity panel")
    }

    private var panelHeader: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Button {
                store.collapse()
                navigation.select(.profile)
            } label: {
                HStack(spacing: ModulaSpacing.sm) {
                    capsuleAvatar(size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(headerName)
                            .font(.headline)
                            .lineLimit(1)
                        if let handle = headerHandle {
                            Text("@\(handle)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        // The acting identity's real badges, from the
                        // identity DTO — never another identity's (§2.2).
                        if let badges = app.profile.ownProfile?.badges, !badges.isEmpty {
                            ProfileBadgeChipsRow(badges: badges)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View identity")
            Spacer(minLength: ModulaSpacing.sm)
            focusButton
        }
    }

    private var headerName: String {
        app.profile.ownProfile?.displayName
            ?? app.identities.primaryIdentity?.displayName
            ?? app.auth.account?.primaryHandle
            ?? "You"
    }

    private var headerHandle: String? {
        app.profile.ownProfile?.handle ?? app.identities.primaryIdentity?.handle
    }

    private var focusButton: some View {
        Button {
            if store.state == .menu { store.closeMenu() } else { store.openMenu() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: effectiveFocus.symbol)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(effectiveFocus.tint)
                Text(effectiveFocus.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: store.state == .menu ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Focus, \(effectiveFocus.title)")
        .accessibilityHint("Opens the Focus menu")
    }

    /// Real sources only: the account's primary identity ("You") plus the
    /// other identities the shipped identities API returns (PR #525).
    /// Acting-as switching itself belongs to the company-pages programme
    /// (`ActingActorStore` + `GET /v1/me/pages`), which has not landed in
    /// main — so no row pretends to switch: the current identity is marked,
    /// and another identity's row opens that identity. No placeholder rows.
    private var switchList: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Text("Your identities")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            let identities = app.identities.identities
            if identities.isEmpty {
                identityRow(name: headerName, detail: "You", isCurrent: true) {
                    store.collapse()
                    navigation.select(.profile)
                }
            } else {
                ForEach(identities) { identity in
                    identityRow(
                        name: identity.displayName,
                        detail: identity.isPrimary ? "You" : kindLabel(identity.kind),
                        isCurrent: identity.isPrimary
                    ) {
                        openIdentity(identity)
                    }
                }
            }
        }
    }

    private func identityRow(name: String, detail: String, isCurrent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isCurrent ? app.appearance.liveAccent : .secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.body.weight(isCurrent ? .semibold : .regular)).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCurrent ? "\(name), \(detail), current identity" : "Open \(name), \(detail)")
    }

    private func kindLabel(_ kind: String) -> String {
        switch kind {
        case "organisation": "Organisation"
        case "team": "Team"
        case "service": "Service"
        default: "Identity"
        }
    }

    private func openIdentity(_ identity: OwnedIdentity) {
        store.collapse()
        if identity.isPrimary {
            navigation.select(.profile)
        } else if let profileId = identity.profileId {
            navigation.open(.profile(profileId, .overview))
        } else {
            showsIdentities = true
        }
    }

    private var panelFooter: some View {
        HStack(spacing: ModulaSpacing.md) {
            Button {
                store.collapse()
                navigation.select(.profile)
            } label: {
                Text("View identity")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                store.collapse()
                showsIdentities = true
            } label: {
                HStack(spacing: 4) {
                    Text("Manage identities")
                        .font(.subheadline.weight(.semibold))
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .heavy))
                }
                .frame(minHeight: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Focus menu (DESIGN §2.3)

    /// Rows are the data-driven available set (see `ModulaFocus.rows()`):
    /// exactly the Focus states that are real at build time. Every row is
    /// a plain button; the drag-scrub is an accelerator over them, never
    /// the only path (§4.3).
    private var focusMenu: some View {
        let rows = ModulaFocus.availableRows
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                Button {
                    selectFocus(row.kind)
                } label: {
                    HStack(spacing: ModulaSpacing.sm) {
                        Image(systemName: row.kind.symbol)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(row.kind.tint)
                            .frame(width: 22)
                        Text(row.kind.title)
                            .font(.body.weight(effectiveFocus == row.kind ? .semibold : .regular))
                        Spacer()
                        if effectiveFocus == row.kind {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(app.appearance.liveAccent)
                        }
                    }
                    .padding(.horizontal, ModulaSpacing.xs)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .background(scrubbedRow == index ? Color.primary.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.kind.title)
                .accessibilityAddTraits(effectiveFocus == row.kind ? [.isSelected, .isButton] : .isButton)
            }
            if effectiveFocus == .doNotDisturb, let end = ModulaFocus.quietHoursEndLabel() {
                // Effective DND comes from a scheduled Quiet Hours window:
                // there is no manual override to offer until slice S2a
                // lands, so the menu says where the state is edited
                // instead of pretending the Online row can clear it.
                HStack(spacing: ModulaSpacing.sm) {
                    Text("Quiet Hours is on until \(end).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Quiet Hours") {
                        store.collapse()
                        navigation.open(.settings(.notifications(.quietHours)))
                    }
                    .font(.footnote.weight(.semibold))
                }
                .padding(.top, ModulaSpacing.xs)
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    let index = Int(value.location.y / ModulaLayout.minimumTouch)
                    guard rows.indices.contains(index) else { return }
                    if scrubbedRow != index {
                        scrubbedRow = index
                        HapticEngine.shared.play(.selection)
                    }
                }
                .onEnded { value in
                    let index = Int(value.location.y / ModulaLayout.minimumTouch)
                    scrubbedRow = nil
                    if rows.indices.contains(index) { selectFocus(rows[index].kind) }
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Focus menu")
    }

    private func selectFocus(_ kind: ModulaFocusKind) {
        // Online Focus is the presence channel's default state — nothing
        // to write. When the effective state is Do Not Disturb from a
        // scheduled Quiet Hours window, selecting Online cannot clear it
        // (no manual-activation API exists yet), so the menu stays open
        // and its note says where the window is edited; the dot only ever
        // reflects confirmed state (§2.3).
        guard kind != effectiveFocus else {
            store.collapse()
            return
        }
        if kind == .online, effectiveFocus == .doNotDisturb { return }
        store.collapse()
    }
}
