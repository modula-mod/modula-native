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
    /// The route's tools, expanded inside the same capsule. Not a second
    /// bar: the capsule grows, exactly as it does for the identity panel,
    /// and the two expansions can never be open at once.
    case tools
    case panel
    case menu
    case suppressed
}

@MainActor @Observable
final class ExpandableTabBarStore {
    private(set) var state: ExpandableBarState = .resting

    /// The non-primary identity the user is currently acting as, when one
    /// exists. Fed by the company-pages `ActingActorStore` (synced in
    /// `ExpandableTabBar` from `AppEnvironment.actingActor`): the name
    /// and identity image come from the acting identity's profile DTO,
    /// so the capsule never shows an identity the server has not
    /// confirmed (DESIGN §2.2 failure honesty).
    var actingIdentityName: String?
    var actingIdentityAvatarURL: URL?

    func toggleTools() {
        switch state {
        case .resting: state = .tools
        case .tools: state = .resting
        case .panel, .menu, .suppressed: break
        }
    }

    func openPanel() {
        // Tools yields to the panel: the identity capsule stays visible
        // and interactive under the tray, so its long-press, swipe-up and
        // VoiceOver action must work. One state still means never both.
        guard state == .resting || state == .tools else { return }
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
        case .panel, .tools: state = .resting
        case .resting, .suppressed: break
        }
    }

    /// Straight to Resting (navigation, spatial surface opening, keyboard).
    func collapse() {
        if state == .panel || state == .menu || state == .tools { state = .resting }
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

/// The glass-effect identity behind the bar ↔ panel morph. Under
/// Reduce Motion the identity is withheld (DESIGN §4.2): the two
/// layouts then crossfade at fixed geometry instead of one surface
/// travelling into the other — no travelling avatar, no growing menu.
private struct ExpandableBarMorphID: ViewModifier {
    let active: Bool
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if active {
            content.modulaGlassID("expandable-tab-bar", in: namespace)
        } else {
            content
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
    /// The server-composed Quiet Hours truth: quiet by the scheduled
    /// window, by a live manual activation (Do Not Disturb), or by the
    /// iOS Focus filter — the same stores Settings edits.
    static func quietActive(now: Date = Date()) -> Bool {
        QuietHoursWindow.stored().isQuiet(at: now) || ModulaPreferences.focusFilterActive
    }

    /// Effective Focus from the local stores alone — the fallback used
    /// until the server Focus read-back has confirmed a state, and when
    /// the Focus endpoint is unreachable. It can only ever produce the
    /// pre-existing local truths (Online Focus / Do Not Disturb); the new
    /// rows (Idle, Invisible) are rendered only from a confirmed
    /// read-back, never from a local guess.
    static func effective(now: Date = Date()) -> ModulaFocusKind {
        quietActive(now: now) ? .doNotDisturb : .online
    }

    /// "07:00" while a scheduled window is active (its end clock).
    static func quietHoursEndLabel(now: Date = Date()) -> String? {
        let window = QuietHoursWindow.stored()
        guard window.contains(now), !window.manualActiveNow(now) else { return nil }
        return QuietHoursWindow.clock(window.endMinutes)
    }

    /// The end of a manual activation, when it has one: "until 07:00"
    /// for a timed activation, "until you turn it off" for an indefinite
    /// one, nil when no manual activation is live.
    static func manualEndLabel(now: Date = Date()) -> String? {
        let window = QuietHoursWindow.stored()
        guard window.manualActiveNow(now) else { return nil }
        guard let until = window.manualUntil else { return "until you turn it off" }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: until)
        return "until " + QuietHoursWindow.clock((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    // MARK: Dual-check unification (DESIGN SS2.4)

    /// Reachability — where your attention is and who can connect with
    /// your identity — is one check; Do Not Disturb (quiet active) is an
    /// independent second check. They are computed and displayed
    /// independently: you can be Online Focus + Do Not Disturb at once.

    /// The reachability kind a server `effectiveStatus` confirms, or nil
    /// when the status has no menu row (`offline` — there is no Offline
    /// row; the owner's own session is live, and the fallback below
    /// applies until the channel reports a row state).
    static func reachabilityKind(for status: PresenceEffectiveStatus?) -> ModulaFocusKind? {
        switch status {
        case .online: .online
        case .idle: .idle
        case .invisible: .invisible
        case .offline, nil: nil
        }
    }

    /// Whether a menu row carries the check. The reachability rows check
    /// against the confirmed reachability; the Do Not Disturb row checks
    /// against quiet — both can be checked at the same time.
    static func rowIsChecked(_ kind: ModulaFocusKind, reachability: ModulaFocusKind, quietActive: Bool) -> Bool {
        kind == .doNotDisturb ? quietActive : reachability == kind
    }

    /// The one glyph the capsule dot shows, by priority: Invisible (the
    /// hollow ring, rendered only for the owner from their own
    /// read-back), then Do Not Disturb, then the reachability kind.
    static func dotKind(reachability: ModulaFocusKind, quietActive: Bool) -> ModulaFocusKind {
        if reachability == .invisible { return .invisible }
        if quietActive { return .doNotDisturb }
        return reachability
    }

    // MARK: Do Not Disturb timed variants (DESIGN SS2.4)

    enum DoNotDisturbDuration: CaseIterable, Sendable {
        case oneHour
        case tomorrowMorning
        case untilTurnedOff

        var title: String {
            switch self {
            case .oneHour: "For 1 hour"
            case .tomorrowMorning: "Until tomorrow morning"
            case .untilTurnedOff: "Until I turn it off"
            }
        }
    }

    /// The real end instant a duration writes as `manualUntil`; nil is
    /// the indefinite form ("until I turn it off"). "Tomorrow morning"
    /// is 07:00 local — the canonical window's default end.
    static func manualUntil(for duration: DoNotDisturbDuration, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch duration {
        case .oneHour:
            return now.addingTimeInterval(60 * 60)
        case .tomorrowMorning:
            let startOfToday = calendar.startOfDay(for: now)
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now
            return calendar.date(bySettingHour: 7, minute: 0, second: 0, of: tomorrow)
        case .untilTurnedOff:
            return nil
        }
    }

    /// Every Focus state, in menu order. A row exists iff its wiring
    /// exists — the honesty property is structural (DESIGN SS2.4):
    ///
    /// - Online Focus: the channel's default state; selecting it clears
    ///   the idle pin and the mask through the Focus endpoint.
    /// - Idle: the pin is real — `PATCH /v1/presence/focus`
    ///   `{idlePinned: true}` (server PR #408), and contacts see it via
    ///   the read-back `effectiveStatus`. Derived idle does NOT exist:
    ///   the channel is binary with a socket heartbeat and no inactivity
    ///   signal, so nothing here derives it or pretends contacts see a
    ///   derived state; the row is the pin, honestly.
    /// - Do Not Disturb: a real switch over the canonical Quiet Hours
    ///   store's manual activation (server PR #408, `quietHours`
    ///   `manualActive` / `manualUntil` on `PATCH /v1/push/preferences`).
    /// - Invisible: end-to-end masking is real — `PATCH
    ///   /v1/presence/focus` `{invisible: true}` (server PR #408); the
    ///   server reports the masked actor as offline, with no last-active
    ///   time, on every surface, and withholds typing.
    static func rows() -> [ModulaFocusRow] {
        ModulaFocusKind.allCases.map { ModulaFocusRow(kind: $0, isAvailable: true, unavailableReason: nil) }
    }

    /// The rows the menu renders: exactly the states that are real.
    static var availableRows: [ModulaFocusRow] { rows().filter(\.isAvailable) }
}

// MARK: - Focus server state (server PR #408)

/// The Focus read-back DTO (`GET / PATCH /v1/presence/focus`,
/// `FocusDto` in the messaging service): the actor's own masking and
/// idle pin, plus the status the server composes from them.
struct PresenceFocus: Codable, Equatable, Sendable {
    var invisible: Bool
    var idlePinned: Bool
    var effectiveStatus: PresenceEffectiveStatus
}

/// The full `effectiveStatus` enum from the server DTO: `online`,
/// `idle`, `offline`, `invisible` (a masked actor's own read-back).
enum PresenceEffectiveStatus: String, Codable, Sendable {
    case online, idle, offline, invisible
}

/// The tab bar's server-confirmed Focus state. Nothing here is assumed:
/// `focus` and `preferences` hold only values a server response carried,
/// a row's check is rendered from them, and a failed apply leaves them
/// untouched (and the menu open, showing the failure) — DESIGN SS2.3's
/// apply-failure rule. The transport is injectable so the failure
/// behaviour is testable without a network.
@MainActor @Observable
final class FocusSession {
    typealias Transport = @MainActor (String, String, JSONValue?) async throws -> JSONValue

    private(set) var focus: PresenceFocus?
    private(set) var preferences: PushPreferences?
    private(set) var applying = false
    var applyError: String?
    var transport: Transport?

    static let focusPath = "/v1/presence/focus"

    /// Loads both canonical read-backs. A failure leaves the previous
    /// confirmed state in place — the bar falls back to local truth for
    /// the pre-existing rows and renders nothing unconfirmed for the new
    /// ones. A successful preferences load refreshes the local Quiet
    /// Hours mirror, so badge suppression and the dot share the truth.
    func load() async {
        guard let transport else { return }
        if let value = try? await transport("GET", Self.focusPath, nil),
           let decoded = try? GreenfieldValueDecoder.decode(PresenceFocus.self, from: value) {
            focus = decoded
        }
        if let value = try? await transport("GET", PushAPI.preferences, nil),
           let decoded = try? GreenfieldValueDecoder.decode(PushPreferences.self, from: value) {
            preferences = decoded
            QuietHoursWindow.mirror(decoded.quietHours)
        }
    }

    /// Applies a reachability selection. Online Focus clears the pin and
    /// the mask; Idle pins (and unmasks — one reachability at a time);
    /// Invisible masks. Returns true only when the server confirmed.
    func applyReachability(_ kind: ModulaFocusKind) async -> Bool {
        guard let transport, !applying else { return false }
        let body: JSONValue
        switch kind {
        case .online: body = .object(["invisible": .bool(false), "idlePinned": .bool(false)])
        case .idle: body = .object(["invisible": .bool(false), "idlePinned": .bool(true)])
        case .invisible: body = .object(["invisible": .bool(true)])
        case .doNotDisturb: return false
        }
        applying = true
        defer { applying = false }
        do {
            let value = try await transport("PATCH", Self.focusPath, body)
            focus = try GreenfieldValueDecoder.decode(PresenceFocus.self, from: value)
            applyError = nil
            return true
        } catch {
            applyError = "Couldn\u{2019}t update Focus. Check your connection and try again."
            return false
        }
    }

    /// Turns Do Not Disturb on with a real end instant (nil = "until I
    /// turn it off"), through the canonical store's manual activation.
    func applyDoNotDisturb(until: Date?) async -> Bool {
        var quiet: [String: JSONValue] = ["manualActive": .bool(true)]
        quiet["manualUntil"] = until.map { .string(QuietHoursWindow.isoString($0)) } ?? .null
        return await patchQuietHours(.object(quiet))
    }

    /// Turns Do Not Disturb off (manual activation cleared). A scheduled
    /// window is not touched — it is edited in Quiet Hours settings.
    func clearDoNotDisturb() async -> Bool {
        await patchQuietHours(.object(["manualActive": .bool(false), "manualUntil": .null]))
    }

    /// PATCHes the canonical push-preferences store and, only on a
    /// confirmed response, adopts it and refreshes the local mirror.
    private func patchQuietHours(_ quietHours: JSONValue) async -> Bool {
        guard let transport, !applying else { return false }
        if preferences == nil { await load() }
        guard let current = preferences else {
            applyError = "Couldn\u{2019}t load your Quiet Hours. Check your connection and try again."
            return false
        }
        applying = true
        defer { applying = false }
        let body: JSONValue = .object([
            "quietHours": quietHours,
            "expectedVersion": .number(Double(current.version)),
        ])
        do {
            let value = try await transport("PATCH", PushAPI.preferences, body)
            let decoded = try GreenfieldValueDecoder.decode(PushPreferences.self, from: value)
            preferences = decoded
            QuietHoursWindow.mirror(decoded.quietHours)
            applyError = nil
            return true
        } catch {
            applyError = "Couldn\u{2019}t update Do Not Disturb. Check your connection and try again."
            return false
        }
    }

    /// The confirmed reachability for display: the read-back's composed
    /// status when one exists, else the pre-existing local truth.
    var reachability: ModulaFocusKind {
        ModulaFocus.reachabilityKind(for: focus?.effectiveStatus) ?? .online
    }

    /// Quiet truth for the DND check: the mirrored window's
    /// time-evaluated `isQuiet`, evaluated at read time — never the
    /// loaded preferences' `activeNow`, which the server composed at
    /// load time and which goes stale the moment a timed activation
    /// expires (or a scheduled window starts) while the app stays open.
    /// The mirror is refreshed on every confirmed load/PATCH (`load` /
    /// `patchQuietHours`), so this is the one truth the row check, the
    /// dot, the status note and badge suppression share — the dot
    /// never lies (DESIGN §2.4). When preferences were never loaded,
    /// the mirror holds whatever was last confirmed, which is exactly
    /// the pre-existing local fallback.
    var quietActive: Bool { quietActive(now: Date()) }

    /// The same truth at an explicit instant (testable without a reload).
    func quietActive(now: Date) -> Bool {
        ModulaFocus.quietActive(now: now)
    }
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

/// The shell's bottom chrome: ONE floating glass capsule (tab-bar DESIGN
/// §1.1). Until 2026-12-11 a full-width Tools bar was stacked permanently
/// above it — two bars, 116 pt of chrome, and content legible through both
/// in Andrei's phone video. The route's tools now live inside the capsule:
/// a small handle on its top edge expands them as a tray in the same glass
/// surface (the identity panel's own pattern), so at rest the shell is one
/// capsule and nothing else. No action was removed — the tray hosts the
/// same `ShellAccessoryHost`, pages and gestures included, with labels.
struct ExpandableBottomChrome: View {
    let route: AppRoute
    var showsAccessory = true
    let store: ExpandableTabBarStore

    @Environment(AppEnvironment.self) private var app

    var body: some View {
        VStack(spacing: 0) {
            // The persistent acting-as label (company-pages DESIGN §3):
            // while the acting actor is a saved non-primary identity the
            // shell says so, verbatim, above the bar — the anti-wrong-
            // identity guarantee is a UI invariant, not a setting.
            if let actingName = app.actingActor.actingIdentityName {
                ActingAsPill(name: actingName)
                    .padding(.bottom, ModulaSpacing.xxs)
            }
            if let notice = app.actingActor.fallbackNotice {
                // An acting-as authorisation failure dropped the context
                // back to the primary actor: the banner says so, in the
                // open, until dismissed (§8 rule 3 — never silent).
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                    Text(notice)
                        .font(.caption.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button {
                        app.actingActor.dismissFallbackNotice()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                    }
                    .accessibilityLabel("Dismiss")
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, ModulaSpacing.xs)
                .padding(.bottom, ModulaSpacing.xxs)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("shell.actingAsFallback")
            }
            if showsAccessory, store.state == .resting || store.state == .tools {
                toolsHandle
            }
            ExpandableTabBar(route: route, showsAccessory: showsAccessory, store: store)
        }
        .padding(.horizontal, ModulaSpacing.xs)
        .padding(.bottom, ModulaSpacing.xxs)
        .padding(.top, ModulaSpacing.hairline)
        // Scroll content still passes behind the floating glass mid-scroll;
        // without a backdrop its text stayed legible through both bars
        // (2026-12-11 video: "Your modules" readable inside the Tools row).
        // The shared bottom edge blur fades it out before it reaches them.
        .background { ModulaEdgeBlur(edge: .bottom, solid: 0.82).padding(.top, -24) }
    }

    /// The tools door: a centred glass handle merged into the capsule's top
    /// edge. Net height is `ShellChromeMetrics.toolsHandleHeight`: a full
    /// 44 pt hit frame (the minimumTouch token) pulled in 8 pt each side,
    /// raised above the capsule so the whole 44 pt is the handle's — the
    /// 8 pt it borrows from the 56 pt row still leaves tabs 48 pt.
    /// VoiceOver gets a named button, not a gesture.
    private var toolsHandle: some View {
        let open = store.state == .tools
        return Button {
            store.toggleTools()
            HapticEngine.shared.play(.selection)
        } label: {
            Image(systemName: open ? "chevron.down" : "ellipsis")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(.secondary)
                .frame(width: 54, height: 18)
                .modulaGlass(in: Capsule(), interactive: true)
                .frame(width: 96, height: ModulaLayout.minimumTouch, alignment: .bottom)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -8)
        .zIndex(1)
        .accessibilityLabel(open ? "Hide tools" : "Tools")
        .accessibilityHint(open ? "" : "Shows this screen's tools in the bar")
        .accessibilityIdentifier("tabbar.toolsHandle")
    }
}

// MARK: - The bar

struct ExpandableTabBar: View {
    let route: AppRoute
    var showsAccessory = true
    let store: ExpandableTabBarStore
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsSpaces = false
    @State private var showsIdentities = false
    @State private var scrubbedRow: Int?
    /// Measured height of the Focus rows stack (scrub geometry, §4.3).
    @State private var focusRowsHeight: CGFloat = 0
    @State private var focusSession = FocusSession()
    @State private var dndOptionsOpen = false
    @Namespace private var glassMorph

    private var navigation: NavigationCoordinator { app.navigation }
    private var expanded: Bool { store.state == .panel || store.state == .menu }
    /// Reachability from the server-confirmed read-back (local fallback
    /// until one lands), and quiet as an independent second check — the
    /// dual-check rule (DESIGN SS2.4). The dot shows their unification.
    private var reachability: ModulaFocusKind { focusSession.reachability }
    private var quietActive: Bool { focusSession.quietActive }
    private var effectiveFocus: ModulaFocusKind {
        ModulaFocus.dotKind(reachability: reachability, quietActive: quietActive)
    }

    var body: some View {
        ModulaGlassGroup(spacing: 8) {
            VStack(spacing: 0) {
                if expanded {
                    panelContent
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
                if store.state == .tools, showsAccessory {
                    // The route's tools as a tray in this same capsule: same
                    // host, same pages (Tools / Modules / Quick), same
                    // swipe and long-press — labelled, and gone the moment
                    // the user navigates, taps outside or taps the handle.
                    VStack(spacing: 0) {
                        ShellAccessoryHost(route: route, embedded: true)
                        Divider().padding(.horizontal, ModulaSpacing.md)
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
                bottomRow
            }
            .modulaGlass(
                in: RoundedRectangle(cornerRadius: expanded || store.state == .tools ? 28 : 32, style: .continuous),
                interactive: false,
                specular: true
            )
            .modifier(ExpandableBarMorphID(active: !reduceMotion, namespace: glassMorph))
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
            if app.auth.isSignedIn {
                await app.actingActor.loadPagesIfNeeded()
                let client = app.client
                focusSession.transport = { @MainActor (method, path, body) in
                    try await client.authenticatedJSON(method, path: path, body: body)
                }
                await focusSession.load()
            }
        }
        .onChange(of: app.actingActor.actingActorId) { _, _ in
            // The bar's acting-as treatment is a mirror of the one
            // ActingActorStore (company-pages §3): name + identity image
            // from the acting identity's DTO, nil as the primary actor.
            store.actingIdentityName = app.actingActor.actingIdentityName
            store.actingIdentityAvatarURL = app.actingActor.actingAvatarURL
        }
        .onAppear {
            store.actingIdentityName = app.actingActor.actingIdentityName
            store.actingIdentityAvatarURL = app.actingActor.actingAvatarURL
        }
        .onChange(of: store.state) { oldState, state in
            // Haptics (DESIGN §4.1): a light impact on Panel open and
            // on Panel close, centralised here so every door — swipe
            // up, long-press, the VoiceOver action, the scrim, a
            // confirmed switch — agrees. The only other bar haptics
            // are the Focus ones: the scrub crossing and the confirmed
            // Focus change, both `.selection` at their sites.
            if oldState == .resting, state == .panel {
                HapticEngine.shared.play(.lightImpact)
            }
            if (oldState == .panel || oldState == .menu), state == .resting {
                HapticEngine.shared.play(.lightImpact)
            }
            // Opening the panel re-reads both canonical stores, so the
            // menu's checks open on confirmed state, not on a stale cache.
            if state == .panel, app.auth.isSignedIn, focusSession.transport != nil {
                Task { await focusSession.load() }
            }
            if state == .panel, app.auth.isSignedIn {
                // The switcher's rows re-read their source of truth
                // (`GET /v1/me/pages` + the identities list) on open.
                Task { await app.actingActor.loadPages() }
            }
            if state == .resting { dndOptionsOpen = false }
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
                // Glyph-only when compressed (panel open), at large Dynamic
                // Type sizes, or once the bar carries four or more tabs: the
                // space name was taking the width the selected tab's label
                // needed, so both truncated ("Andrei mil…" beside "Mod…").
                // The name stays in the accessibility label and the switcher.
                if !expanded, navigation.visibleTabs.count <= 3,
                   !dynamicTypeSize.isAccessibilitySize, let active {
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
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .foregroundStyle(selected ? app.appearance.liveAccent : .secondary)
                // Equal shares truncated the one tab carrying a label: the
                // selected tab takes its intrinsic width and the icon-only
                // tabs share what is left. No tab is removed to make room.
                .frame(maxWidth: selected && !expanded ? nil : .infinity,
                       minHeight: ModulaLayout.minimumTouch)
                .layoutPriority(selected && !expanded ? 1 : 0)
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
    /// No haptics here: DESIGN §4.1 specifies no haptic on tab
    /// interactions, selection and reselect included.
    private func select(_ tab: AppTab, custom: TabBarCustomization) {
        store.collapse()
        if navigation.selectedTab == tab {
            if !navigation.path(for: tab).isEmpty {
                if custom.reselect != .nothing {
                    navigation.binding(for: tab).wrappedValue = []
                }
            } else if custom.reselect == .scrollToTop || custom.reselect == .refresh {
                ModulaTabReselect.post(tab)
            }
        } else {
            navigation.select(tab)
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
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 14)
                .onEnded { value in
                    let dy = value.translation.height
                    let dx = value.translation.width
                    guard dy < -20, abs(dy) > abs(dx) else { return }
                    store.openPanel()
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
            // Acting as a saved identity: its identity image (resolved
            // from its profile DTO by ActingActorStore), rounded-square
            // + accent ring (§2.1).
            ModulaAvatar(initials: String(acting.prefix(1)).uppercased(), url: store.actingIdentityAvatarURL, size: size, name: acting)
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
        Group {
            if dynamicTypeSize >= .accessibility3 {
                // AX3+ (DESIGN §4.3): the panel scrolls internally
                // at a capped height instead of compressing its rows
                // below their 44 pt target height.
                ScrollView { panelStack }
                    .frame(maxHeight: 460)
            } else {
                panelStack
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Identity panel")
        // VoiceOver dismiss (DESIGN §4.3): the panel group carries
        // an Escape action performing the same one-step dismiss as an
        // outside tap — Menu to Panel, then Panel to Resting.
        .accessibilityAction(.escape) { store.dismiss() }
    }

    private var panelStack: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            panelHeader
            if let acting = store.actingIdentityName {
                ActingAsPill(name: acting)
            }
            Divider()
            switchList
            if store.state == .menu {
                focusMenu
                    // Reduce Motion (DESIGN §4.2): the menu
                    // crossfades in place; it does not grow out of
                    // the Focus row.
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
            Divider()
            panelFooter
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var panelHeader: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Button {
                viewCurrentIdentity()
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
                        // The shown identity's real badges, from its own
                        // DTO — the acting identity's when acting, never
                        // another identity's (§2.2).
                        if let badges = headerBadges, !badges.isEmpty {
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
        if let acting = app.actingActor.actingProfile {
            return acting.displayName
        }
        return app.profile.ownProfile?.displayName
            ?? app.identities.primaryIdentity?.displayName
            ?? app.auth.account?.primaryHandle
            ?? "You"
    }

    private var headerHandle: String? {
        if let acting = app.actingActor.actingProfile {
            return acting.handle
        }
        return app.profile.ownProfile?.handle ?? app.identities.primaryIdentity?.handle
    }

    private var headerBadges: [ProfileBadge]? {
        if let acting = app.actingActor.actingProfile {
            return acting.badges
        }
        return app.profile.ownProfile?.badges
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

    /// The switcher (company-pages DESIGN §3/§7): rows come from the two
    /// real sources — the identities list (PR #525) and `GET /v1/me/pages`
    /// via `ActingActorStore` — and selecting a row SETS the acting actor:
    /// the primary identity ("You"), each owned identity/page, and each
    /// role-held page with its role shown. No row exists for a page the
    /// server did not return (§8 rule 3). The current acting identity is
    /// the checked row; a user with no pages sees only themselves (§8
    /// rule 6).
    private var switchList: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Text("Act as")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            let acting = app.actingActor
            let identities = app.identities.identities
            if identities.isEmpty {
                identityRow(name: headerName, detail: "You", isCurrent: acting.actingActorId == nil) {
                    acting.setActingAsPrimary()
                    store.collapse()
                }
            } else {
                ForEach(identities) { identity in
                    if identity.isPrimary {
                        identityRow(
                            name: identity.displayName,
                            detail: "You",
                            isCurrent: acting.actingActorId == nil
                        ) {
                            acting.setActingAsPrimary()
                            store.collapse()
                        }
                    } else {
                        identityRow(
                            name: identity.displayName,
                            detail: switcherDetail(for: identity),
                            isCurrent: acting.actingActorId == identity.actorId
                        ) {
                            Task { await acting.setActingActor(actorId: identity.actorId, handle: identity.handle) }
                            store.collapse()
                        }
                    }
                }
                // Role-held pages the account does not own (owned pages
                // already appear as their identity row above).
                let ownedIds = Set(identities.map(\.actorId))
                ForEach(acting.pages.filter { !$0.isOwned && !ownedIds.contains($0.actorId) }) { page in
                    identityRow(
                        name: page.displayName,
                        detail: "\(page.accessLabel) · \(PageCategory.label(for: page.category)) page",
                        isCurrent: acting.actingActorId == page.actorId
                    ) {
                        Task { await acting.setActingActor(actorId: page.actorId, handle: page.handle) }
                        store.collapse()
                    }
                }
            }
            if let error = acting.pagesError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// An owned identity's switcher detail: its page standing when it
    /// has a page (from `/v1/me/pages`), else its identity kind.
    private func switcherDetail(for identity: OwnedIdentity) -> String {
        if let page = app.actingActor.pageAccess(actorId: identity.actorId) {
            return "\(PageCategory.label(for: page.category)) page · \(page.accessLabel)"
        }
        return kindLabel(identity.kind)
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
        .accessibilityLabel(isCurrent ? "\(name), \(detail), current identity" : "Act as \(name), \(detail)")
    }

    private func kindLabel(_ kind: String) -> String {
        switch kind {
        case "organisation": "Organisation"
        case "team": "Team"
        case "service": "Service"
        default: "Identity"
        }
    }

    /// "View identity" opens the identity currently being acted as.
    /// Selecting the profile tab always shows the primary identity, so
    /// while acting as a page it showed the wrong person entirely.
    private func viewCurrentIdentity() {
        store.collapse()
        if let acting = app.actingActor.actingProfile, !acting.handle.isEmpty {
            navigation.open(.profile(acting.handle, .overview))
        } else {
            navigation.select(.profile)
        }
    }

    private var panelFooter: some View {
        HStack(spacing: ModulaSpacing.md) {
            Button {
                viewCurrentIdentity()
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

    /// Rows are the data-driven set (see `ModulaFocus.rows()`): exactly
    /// the Focus states whose wiring exists. Every row is a plain
    /// button; the drag-scrub is an accelerator over them, never the
    /// only path (SS4.3). Every row's hit area is at least 44 pt
    /// tall: the rows' `minHeight` is `ModulaLayout.minimumTouch`,
    /// which is `GeneratedDesignContract.Layout.minimumTouchTarget`
    /// = 44. Checks follow the dual-check rule: the
    /// reachability rows check against the confirmed read-back, the
    /// Do Not Disturb row checks against quiet — independently.
    private var focusMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            focusRows
            if dndOptionsOpen {
                dndDurationOptions
            }
            if quietActive, !dndOptionsOpen {
                quietStatusNote
            }
            if let error = focusSession.applyError {
                // Apply-failure rule (SS2.3): the menu stays open, the
                // checks stay on the last confirmed state, and the
                // failure is shown where the tap happened.
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.top, ModulaSpacing.xs)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Focus menu")
    }

    private var focusRows: some View {
        let rows = ModulaFocus.availableRows
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                let checked = ModulaFocus.rowIsChecked(row.kind, reachability: reachability, quietActive: quietActive)
                Button {
                    selectFocus(row.kind)
                } label: {
                    HStack(spacing: ModulaSpacing.sm) {
                        Image(systemName: row.kind.symbol)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(row.kind.tint)
                            .frame(width: 22)
                        Text(row.kind.title)
                            .font(.body.weight(checked ? .semibold : .regular))
                        Spacer()
                        if checked {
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
                .accessibilityAddTraits(checked ? [.isSelected, .isButton] : .isButton)
                .onLongPressGesture(minimumDuration: 0.4) {
                    // The DND row's secondary UI: a long-press opens the
                    // timed variants before anything is applied.
                    if row.kind == .doNotDisturb, !quietActive {
                        dndOptionsOpen = true
                    }
                }
            }
        }
        .background {
            // The rows' real height, for the scrub geometry below:
            // rows are 44 pt at standard type sizes but grow with
            // Dynamic Type, so dividing the drag location by a fixed
            // 44 would mis-map the finger to a row at accessibility
            // sizes (DESIGN §4.3).
            GeometryReader { proxy in
                Color.clear
                    .onAppear { focusRowsHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { _, height in focusRowsHeight = height }
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    guard let index = scrubIndex(forY: value.location.y, rowCount: rows.count) else { return }
                    if scrubbedRow != index {
                        scrubbedRow = index
                        // Selection haptic as the highlight crosses
                        // into a new row (DESIGN §4.1). The
                        // highlight itself is position, not
                        // animation: it follows the finger with no
                        // trailing effect, Reduce Motion included
                        // (DESIGN §4.2).
                        HapticEngine.shared.play(.selection)
                    }
                }
                .onEnded { value in
                    let index = scrubIndex(forY: value.location.y, rowCount: rows.count)
                    scrubbedRow = nil
                    if let index { selectFocus(rows[index].kind) }
                }
        )
    }

    /// Maps a scrub drag's local Y to a row index using the rows'
    /// measured height, falling back to the 44 pt minimum before the
    /// first measurement lands.
    private func scrubIndex(forY y: CGFloat, rowCount: Int) -> Int? {
        guard rowCount > 0 else { return nil }
        let rowHeight = focusRowsHeight > 0 ? focusRowsHeight / CGFloat(rowCount) : ModulaLayout.minimumTouch
        let index = Int(y / rowHeight)
        return (0..<rowCount).contains(index) ? index : nil
    }

    /// The Do Not Disturb timed variants (SS2.4): each writes a real end
    /// time as `manualUntil` on the canonical store.
    private var dndDurationOptions: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ModulaFocus.DoNotDisturbDuration.allCases, id: \.title) { duration in
                Button {
                    applyDoNotDisturb(duration)
                } label: {
                    HStack(spacing: ModulaSpacing.sm) {
                        Image(systemName: "clock")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22)
                        Text(duration.title)
                            .font(.body)
                        Spacer()
                    }
                    .padding(.horizontal, ModulaSpacing.xs)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Do Not Disturb, \(duration.title)")
            }
        }
        .padding(.leading, ModulaSpacing.md)
    }

    @ViewBuilder
    private var quietStatusNote: some View {
        if QuietHoursWindow.stored().manualActiveNow(Date()) {
            // Manual DND: its end, and the way to a timed end instead.
            HStack(spacing: ModulaSpacing.sm) {
                Text("Do Not Disturb is on \(ModulaFocus.manualEndLabel() ?? "until you turn it off").")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Duration") { dndOptionsOpen = true }
                    .font(.footnote.weight(.semibold))
            }
            .padding(.top, ModulaSpacing.xs)
        } else if let end = ModulaFocus.quietHoursEndLabel() {
            // Scheduled Quiet Hours: the menu cannot clear a window, so
            // it says where the window is edited instead of pretending
            // the Online Focus row clears it.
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

    private func selectFocus(_ kind: ModulaFocusKind) {
        focusSession.applyError = nil
        if kind == .doNotDisturb {
            // The DND row is the quiet toggle, independent of
            // reachability: on (indefinite by default — the timed
            // variants live in its secondary rows) or off. A scheduled
            // window alone is not the row's to clear.
            if QuietHoursWindow.stored().manualActiveNow(Date()) || (focusSession.preferences?.quietHours.manualActive ?? false) {
                Task {
                    if await focusSession.clearDoNotDisturb() {
                        // Selection haptic on the confirmed change
                        // only (DESIGN §4.1) — never on the tap.
                        HapticEngine.shared.play(.selection)
                        store.collapse()
                    }
                }
            } else if quietActive {
                return // Scheduled window only: the note names its editor.
            } else {
                applyDoNotDisturb(.untilTurnedOff)
            }
            return
        }
        // Reachability rows: selecting the already-checked row just
        // closes the menu; anything else is applied and confirmed by the
        // server before the check (and the dot) may move.
        guard kind != reachability else {
            store.collapse()
            return
        }
        Task {
            if await focusSession.applyReachability(kind) {
                // Selection haptic on the confirmed change only
                // (DESIGN §4.1): after the server confirmed, so a
                // failed apply — menu stays open — stays silent.
                HapticEngine.shared.play(.selection)
                store.collapse()
            }
        }
    }

    private func applyDoNotDisturb(_ duration: ModulaFocus.DoNotDisturbDuration) {
        focusSession.applyError = nil
        let until = ModulaFocus.manualUntil(for: duration)
        Task {
            if await focusSession.applyDoNotDisturb(until: until) {
                // Selection haptic on the confirmed change only (§4.1).
                HapticEngine.shared.play(.selection)
                dndOptionsOpen = false
                store.collapse()
            }
        }
    }
}
