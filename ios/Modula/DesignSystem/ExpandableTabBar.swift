import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - Expandable tab bar (tab-bar DESIGN.md)
//
// Two floating glass objects — the user's tab capsule and a separate
// circular identity button (2026-12-11 redesign: no blur or scrim outside
// the glass, every tab labelled in an equal cell, nothing overlapping the
// resting bar) — with one state machine shared by both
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
    /// The compact accessory tray, summoned on demand from the handle
    /// above the capsule (2026-12-16). Temporary like every other
    /// expansion: navigation, the keyboard, a spatial surface or the
    /// action it was summoned for all put it away, and it reserves no
    /// scroll height while it stands.
    case tray
    /// The accessory bar grown into its blurred region, rising from
    /// where the bar was. Never open at the same time as
    /// the identity panel: one state means the expansions exclude each
    /// other. (Was `.tools`, the hidden tray; renamed honestly in v2.)
    case accessories
    /// The Spaces switcher, anchored above the capsule's leading edge:
    /// switch only, over the one `ProfileAssemblyStore`; management stays
    /// in the existing surface. Excludes every other expansion, as above.
    case spaces
    case panel
    case menu
    case suppressed

    /// The slim accessory capsule stands down while Spaces is open
    /// (2026-12-14 phone QA): Spaces, the Modules/Product Hub pill and
    /// the tab bar were three bars piled at the bottom of the screen.
    /// The tab capsule itself always stays, so the spaces glyph that
    /// opened the panel is still the one that closes it, and no gesture
    /// or tab changes hands. Accessories open already replaces the
    /// capsule with its blurred region, as before.
    var showsAccessoryCapsule: Bool {
        self != .accessories && self != .spaces && self != .tray
    }
}

/// Spaces panel geometry, pure so the void cannot come back unnoticed
/// (2026-12-14 phone QA: two rows floating in the middle of a dark slab
/// more than half the screen tall). The old list was a ViewThatFits
/// around a ScrollView inside a maxHeight frame, and the flexible
/// scroll view claimed the whole cap whatever the rows needed. The list
/// is now exactly as tall as its measured rows, bounded at half the
/// screen, inside which it scrolls -- many spaces and accessibility
/// text sizes scroll, two spaces are two rows.
enum SpacesPanelLayout {
    /// One row at rest: a little over a minimum touch target, so the
    /// active row's pill has air around its two lines.
    static let rowMinimumHeight: CGFloat = 56
    static let rowSpacing: CGFloat = 2
    /// The list never takes more than half the screen; the header and
    /// Manage spaces stay fixed outside it.
    static let listScreenFraction: CGFloat = 0.5

    /// Before the first measurement, the rows' own minimums -- never
    /// zero (a panel that flashes empty) and never the cap (the void).
    static func estimatedListHeight(rowCount: Int) -> CGFloat {
        guard rowCount > 0 else { return 0 }
        return CGFloat(rowCount) * rowMinimumHeight
            + CGFloat(rowCount - 1) * rowSpacing
    }

    static func listHeight(measured: CGFloat, rowCount: Int,
                           screenHeight: CGFloat) -> CGFloat {
        let content = measured > 0 ? measured : estimatedListHeight(rowCount: rowCount)
        return min(max(content, 0), max(screenHeight, 0) * listScreenFraction)
    }
}

/// Find 411's long-press-drag scrub, and only the scrub. The other
/// half of that find -- the floating bar shrinking eight points while
/// the Home feed scrolled -- is gone (Andrei, 2026-12-16: "the tab bar
/// keeps shrinking and expanding slightly, and it's not nice"). It
/// compounded with the shell's 0.96 hide-on-scroll scale and an
/// unbounded bounce in the hide policy, so the whole bottom stack
/// breathed at every scroll start, stop and rubber-band. Chrome
/// geometry is now fixed whatever the feed does: hide-on-scroll is
/// translation and opacity in RootView, bounded in
/// `FeedChromeHidePolicy`, and nothing in this bar reads a scroll
/// signal at all. The scrub stays because it is deliberate -- a
/// long-press under the finger, never something scrolling does to
/// the bar -- and its floors and arbitration are pure, tested rules.
enum TabBarScrub {
    /// Shorter than Home's learned 0.45 s tools door, which is also why
    /// a scrub may not START on Home while that door exists (below).
    static let longPressDuration: Double = 0.35

    /// Gesture arbitration, decided once at touch-down. A scrub starts
    /// only at rest (an open panel keeps plain taps), and never on Home
    /// while the accessory bar shows: Home's long-press is the learned
    /// tools door and keeps its touch whole. A scrub started anywhere
    /// else may still land on Home.
    static func canBeginScrub(start: AppTab, showsAccessory: Bool,
                              state: ExpandableBarState) -> Bool {
        state == .resting && !(start == .home && showsAccessory)
    }

    /// The tab under the finger, clamped to the ends so sliding past
    /// the capsule keeps the end tab rather than losing the scrub.
    /// Local X grows left to right in both layout directions, so
    /// right-to-left mirrors the logical order the HStack drew.
    static func index(atX x: CGFloat, cellWidth: CGFloat, count: Int,
                      rightToLeft: Bool) -> Int? {
        guard count > 0, cellWidth > 0 else { return nil }
        let visual = min(max(Int(x / cellWidth), 0), count - 1)
        return rightToLeft ? count - 1 - visual : visual
    }

    static func visualIndex(logical: Int, count: Int, rightToLeft: Bool) -> Int {
        rightToLeft ? max(count - 1 - logical, 0) : logical
    }

    /// The tab under the finger grows, its neighbours a little, the
    /// rest not at all. Reduce Motion grows nothing: the pill, the
    /// full-primary label and the name bubble still say where the
    /// finger is, because position is not animation.
    static func magnification(distance: Int?, reduceMotion: Bool) -> CGFloat {
        guard !reduceMotion, let distance else { return 1 }
        switch abs(distance) {
        case 0: return 1.16
        case 1: return 1.06
        default: return 1
        }
    }

    /// A clear upward drag belongs to the capsule's Modules lift, even
    /// one that began as a long-press: the scrub stands down whole
    /// rather than selecting a tab under a rising panel.
    /// The lift recognises at 16 pt from touch-down with 1.35x vertical
    /// dominance; this drag only starts after a long-press that allows
    /// 10 pt, so 6 pt of dominant upward travel here can already be a
    /// recognised lift there. Yield on the lift's own dominance rule at
    /// that worst-case offset: one touch can never both select a tab
    /// and open the Modules Dock, Reduce Motion included.
    static func yieldsToModulesLift(translation: CGSize) -> Bool {
        translation.height <= -6
            && abs(translation.height) > abs(translation.width) * PostGestureThresholds.verticalDominanceRatio
    }

    /// Sliding well off the bar cancels the landing (and sliding back
    /// resumes it), the usual scrub escape.
    static func isInScrubBand(y: CGFloat, height: CGFloat) -> Bool {
        y >= -44 && y <= height + 44
    }

    /// Releasing on the tab already showing does nothing: a scrub is
    /// an accelerator for going somewhere, never a surprise stack pop
    /// or scroll-to-top. Accessories keeps its tap meaning, the Dock.
    static func activates(scrubbed: AppTab, selected: AppTab) -> Bool {
        scrubbed == .accessories || scrubbed != selected
    }

    /// The name bubble centres on its tab, held inside the strip so an
    /// end tab's name never runs off the capsule.
    static func bubbleOffsetX(visualIndex: Int, cellWidth: CGFloat, count: Int) -> CGFloat {
        let width = cellWidth * CGFloat(max(count, 1))
        let centre = (CGFloat(visualIndex) + 0.5) * cellWidth - width / 2
        let limit = max(width / 2 - 40, 0)
        return min(max(centre, -limit), limit)
    }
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

    /// The accessory context the user swiped or tapped to, this visit.
    /// Nil means the resting one: the first enabled context this route
    /// can perform, because order is the default. Reset on navigation
    /// and on a customisation change, never stored. On the store, not
    /// the bar, because the blurred Accessories region is hosted by the
    /// shell (it bleeds behind the capsule) and the two must never
    /// disagree about the current context.
    var accessoryContext: AccessoryBarContext?

    func toggleAccessories() {
        switch state {
        case .resting, .tray: state = .accessories
        case .accessories: state = .resting
        case .panel, .menu, .spaces, .suppressed: break
        }
    }

    /// The handle and Home's long-press in On demand: the tray opens
    /// only from rest and closes only itself, so it can never stand
    /// under a panel, Spaces or the blurred region.
    func toggleTray() {
        switch state {
        case .resting: state = .tray
        case .tray: state = .resting
        case .accessories, .panel, .menu, .spaces, .suppressed: break
        }
    }

    func openTray() {
        if state == .resting { state = .tray }
    }

    func closeTray() {
        if state == .tray { state = .resting }
    }

    /// The accessory bar stays visible and interactive under the identity
    /// panel, so its expand chevron and swipe-up must work there too: the
    /// panel yields, one state still means never both.
    func openAccessories() {
        guard state != .suppressed else { return }
        state = .accessories
    }

    func openPanel() {
        // Accessories yields to the panel: the identity circle stays
        // visible and interactive under it, so its long-press, swipe-up and
        // VoiceOver action must work. One state still means never both.
        guard state == .resting || state == .tray || state == .accessories || state == .spaces else { return }
        state = .panel
    }

    /// Focus, direct (v2): the identity panel already in `.menu`, so a
    /// long-press is one gesture to the Focus rows instead of two. The
    /// menu is still the panel's menu — one outside tap steps back to
    /// `.panel`, dual checks and read-back untouched. Works under the
    /// accessories and spaces panels for the same reason `openPanel` does:
    /// the circle stays visible and interactive, and one state still
    /// means never both.
    func openFocus() {
        guard state != .suppressed else { return }
        state = .menu
    }

    /// The spaces glyph toggles its panel, and yields nothing to a panel
    /// standing over it: the glyph stays visible under the identity and
    /// accessories panels, so its tap must work there too.
    func toggleSpaces() {
        switch state {
        case .spaces: state = .resting
        case .suppressed: break
        case .resting, .tray, .accessories, .panel, .menu: state = .spaces
        }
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
        case .panel, .tray, .accessories, .spaces: state = .resting
        case .resting, .suppressed: break
        }
    }

    /// Straight to Resting (navigation, spatial surface opening, keyboard).
    func collapse() {
        if state != .resting && state != .suppressed { state = .resting }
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
    let id: String
    let active: Bool
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if active {
            content.modulaGlassID(id, in: namespace)
        } else {
            content
        }
    }
}

/// Home's long-press, kept as an accelerator — never a door anyone
/// needs, because Always show has the bar and its chevron and On
/// demand has the handle, but the gesture people learned still lands
/// in the same place: the blurred region in Always show, the tray in
/// On demand. Only while the accessory layer itself exists: a layer
/// the user turned off does not keep a hidden panel behind a
/// long-press.
private struct HomeAccessoriesDoor: ViewModifier {
    let enabled: Bool
    let isOpen: Bool
    /// On demand names the tray; Always show keeps the learned words.
    var isTray = false
    let longPress: () -> Void
    let toggle: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.45)
                        .onEnded { _ in longPress() }
                )
                .accessibilityAction(named: Text(
                    isTray ? (isOpen ? "Hide accessory tray" : "Show accessory tray")
                           : (isOpen ? "Hide tools" : "Show all tools"))) { toggle() }
                .accessibilityHint(isOpen ? ""
                    : isTray ? "Long-press for the accessory tray" : "Long-press for all tools")
        } else {
            content
        }
    }
}

/// Swipe down on an open anchored panel's header closes it whole (v2).
/// The header only, never scrollable content — content scrolls, it never
/// dismisses — and the same pure rule the accessories panel closes by
/// (`AccessoryBarGesture.closesPanel`: vertically dominant, 40 pt or a
/// clear flick), so every anchored panel answers the hand the same way.
/// An accelerator, never the only door: outside tap, Escape and the
/// panel's own controls all remain.
private struct PanelHeaderSwipeDown: ViewModifier {
    let enabled: Bool
    let close: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .contentShape(Rectangle())
                // High priority, never simultaneous (PR #595 B1, same rule):
                // a flick down commits at 14 pt, inside the identity
                // header buttons or the Spaces close chevron, and a
                // simultaneous drag would also tap the button it ends in.
                // Once recognised the drag owns the touch; a touch under
                // the recognition distance stays the button plain tap.
                .highPriorityGesture(
                    DragGesture(minimumDistance: AccessoryBarGesture.recognitionDistance)
                        .onEnded { value in
                            if AccessoryBarGesture.closesPanel(translation: value.translation,
                                                               velocity: value.velocity) {
                                close()
                            }
                        }
                )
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

    /// Account change: nothing confirmed for the previous account may
    /// colour the dot, check a row, or answer a panel for the next one.
    /// The bar keys its loading task to the account id and calls this
    /// first, so a session that first appeared signed out also gets its
    /// transport when an account arrives.
    func reset() {
        focus = nil
        preferences = nil
        applying = false
        applyError = nil
        transport = nil
    }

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

    /// The acting identity's own DTO, when it is the one named: its
    /// silhouette travels with the pill, so a company never wears a
    /// person glyph in the shell or the composer.
    private var acting: ModulaProfile? {
        guard let profile = app.actingActor.actingProfile,
              profile.displayName == name else { return nil }
        return profile
    }

    var body: some View {
        HStack(spacing: 6) {
            if let acting {
                IdentityMarkView(shape: acting.presentation().markShape,
                                 name: acting.displayName, handle: acting.handle,
                                 imageURL: acting.avatarURL, size: 18)
            } else {
                Image(systemName: "person.crop.circle.badge.checkmark")
            }
            Text("Acting as \(name)")
                .lineLimit(1)
                .truncationMode(.tail)
            if let acting, !acting.presentation().isPersonal {
                Text("· \(acting.presentation().kindLabel)")
                    .lineLimit(1)
                    .foregroundStyle(app.appearance.liveAccent.opacity(0.75))
            }
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(app.appearance.liveAccent.opacity(0.16), in: Capsule())
        .foregroundStyle(app.appearance.liveAccent)
        .accessibilityElement(children: .combine)
        // Truncation is visual only: VoiceOver always hears the whole identity.
        .accessibilityLabel(acting.map { "Acting as \(name), \($0.presentation().kindLabel)" }
                            ?? "Acting as \(name)")
    }
}

// MARK: - Bottom chrome host

/// The shell's bottom chrome (2026-12-11 redesign, v2 accessory bar).
/// At rest it is the tab capsule and identity circle, with the slim
/// accessory capsule above them where the user keeps it — floating
/// with visible air on every side, and NOTHING behind them: the bottom
/// edge blur that used to sit here held full-strength triple material
/// over most of its height, ate the content above the bar, and left the
/// Liquid Glass sampling pre-blurred grey instead of the feed, which is
/// most of why the capsule read as a flat slab. Andrei: no blur on the
/// bottom. The system soft scroll edge is suppressed for the shell in
/// `modulaSoftScrollEdge`; legibility now comes from the glass itself,
/// near-primary unselected symbols, and the selected pill — and is a
/// phone check over real media, not an assumption. Scroll content is
/// still reachable: RootView reserves the bar's height as content
/// margins, which is empty scroll space, never a visual overlay.
///
/// The acting-as pill and its fallback notice stay: they are identity
/// invariants, not chrome decoration, and only exist while acting as a
/// non-primary identity (or after that authorisation dropped).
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
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Dismiss")
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.bottom, ModulaSpacing.xxs)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("shell.actingAsFallback")
            }
            ExpandableTabBar(route: route, showsAccessory: showsAccessory, store: store)
        }
        .padding(.horizontal, ShellTabBarMetrics.sideMargin)
        .padding(.bottom, ShellTabBarMetrics.bottomOffset)
    }
}

// MARK: - Accessories blurred region, hosted by the shell

/// Hosts the open Accessories region at shell level, between the tabs
/// and the chrome: the frost has to bleed to both screen edges and
/// behind the tab capsule, which the chrome's own margins and bottom
/// offset would have cut into a card again. The capsule is drawn after
/// this layer and stays cleanly present and interactive in front of
/// the blur; the sharp app above the fade is covered by one clear
/// catcher, so a tap there closes instead of triggering what is
/// underneath, and the tiles -- drawn after the catcher -- keep every
/// tap of their own.
///
/// Motion is the full-body family's: one progress number, the panel
/// spring in and out, content arriving faded and blurred then
/// sharpening, Reduce Motion a plain fade. The region stays mounted
/// for its close, on a snapshot of the route and contexts it opened
/// with, so a tile that navigates never re-pages the frost mid-fade.
struct AccessoriesBlurLayer: View {
    let route: AppRoute
    let showsAccessory: Bool
    let store: ExpandableTabBarStore

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var progress: CGFloat = 0
    @State private var shown = false
    @State private var hideGeneration = 0
    /// Bumped on every open, so a quick reopen during the 700 ms
    /// close -- same mounted panel, replaced snapshot -- is a new
    /// open the panel refreezes for, never the previous one's pages.
    @State private var openGeneration = 0
    @State private var snapshot: Snapshot?

    private struct Snapshot {
        var route: AppRoute
        var contexts: [AccessoryBarContext]
        var current: AccessoryBarContext
        var generation: Int
    }

    private func takeSnapshot(current: AccessoryBarContext) {
        openGeneration += 1
        snapshot = Snapshot(route: route, contexts: contexts,
                            current: current, generation: openGeneration)
    }

    private var isHome: Bool {
        if case .home = route { return true }
        return false
    }
    private var contexts: [AccessoryBarContext] {
        app.appearance.accessoryBar.availableContexts(isHome: isHome)
    }
    private var current: AccessoryBarContext? {
        AccessoriesRegionLayout.selected(store.accessoryContext, in: contexts)
    }
    private var isOpen: Bool { showsAccessory && store.state == .accessories && current != nil }

    /// What the content must clear, from the same metrics the chrome
    /// draws with: the capsule, the offset it floats at, the accessory
    /// gap, and the acting-as pill while one is actually shown above it.
    private var bottomClearance: CGFloat {
        ShellTabBarMetrics.barHeight(for: dynamicTypeSize)
            + ShellTabBarMetrics.bottomOffset
            + ShellTabBarMetrics.accessoryGap
            + (app.actingActor.actingIdentityName != nil
                ? ShellChromeMetrics.actingPillHeight(for: dynamicTypeSize) : 0)
    }

    private func barHaptic(_ semantic: HapticSemantic) {
        if TabBarCustomization.shared.haptics { HapticEngine.shared.play(semantic) }
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                if shown || isOpen, let shownSnapshot = snapshot {
                    if isOpen {
                        // The sharp app above the fade: tappable to close,
                        // never through to the content underneath. Clear,
                        // so nothing dims; the region below is drawn after
                        // it and keeps its own taps.
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { close() }
                            .accessibilityLabel("Hide tools")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { close() }
                    }
                    AccessoryBarPanel(
                        route: shownSnapshot.route, contexts: shownSnapshot.contexts,
                        current: shownSnapshot.current,
                        openGeneration: shownSnapshot.generation,
                        bottomClearance: bottomClearance,
                        containerHeight: geometry.size.height,
                        bottomInset: geometry.safeAreaInsets.bottom,
                        progress: progress,
                        onSelectContext: { context in
                            store.accessoryContext = context
                            // The @State, not the rendered copy above:
                            // paging rewrites the snapshot the region
                            // will close on.
                            if var updated = snapshot {
                                updated.current = context
                                snapshot = updated
                            }
                            barHaptic(.selection)
                        },
                        onClose: { close() },
                        onAction: { run in
                            store.collapse()
                            run()
                        }
                    )
                    .frame(maxWidth: .infinity)
                    // Modal only while open, like the full-body panels: a
                    // region on its way out must not hold the tree.
                    .accessibilityHidden(!isOpen)
                    // And no finger either: the region stays mounted
                    // for its 700 ms close over the destination, and
                    // fading tiles, segments or the header drag must
                    // never fire over the new screen. The clear
                    // catcher above exists only while open, so a
                    // closing region takes nothing at all and the
                    // destination is live immediately.
                    .allowsHitTesting(isOpen)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .onChange(of: isOpen) { _, open in
            if open {
                if let current { takeSnapshot(current: current) }
                shown = true
                withAnimation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade
                                           : SpatialSheetMetrics.panelSpring) { progress = 1 }
            } else {
                withAnimation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade
                                           : SpatialSheetMetrics.panelSpring) { progress = 0 }
                scheduleHide()
            }
        }
        .onAppear {
            if isOpen, let current {
                takeSnapshot(current: current)
                shown = true
                progress = 1
            }
        }
    }

    private func close() {
        store.dismiss()
        barHaptic(.lightImpact)
    }

    /// Leaves the region mounted until its spring has finished, then
    /// unmounts it. The generation keeps an earlier close's timer from
    /// unmounting a region that was reopened and closed again -- the
    /// full-body panel's own rule.
    private func scheduleHide() {
        hideGeneration += 1
        let generation = hideGeneration
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            if generation == hideGeneration, !isOpen, progress == 0 {
                shown = false
                snapshot = nil
            }
        }
    }
}

// MARK: - The bar

struct ExpandableTabBar: View {
    let route: AppRoute
    var showsAccessory = true
    let store: ExpandableTabBarStore
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.layoutDirection) private var layoutDirection
    /// The existing management surface, reached from the Spaces panel's
    /// footer — create, rename, export and the rest stay there, once.
    @State private var showsSpacesManagement = false
    @State private var switchingSpaceId: String?
    @State private var spaceSwitchError: String?
    @AccessibilityFocusState private var spacesHeaderFocused: Bool
    /// Measured height of the Spaces rows, so the glass fits its
    /// content instead of claiming a cap (SpacesPanelLayout).
    @State private var spacesRowsHeight: CGFloat = 0
    @State private var showsIdentities = false
    @State private var showsDimonWallet = false
    @State private var scrubbedRow: Int?
    /// Measured height of the Focus rows stack (scrub geometry, §4.3).
    @State private var focusRowsHeight: CGFloat = 0
    @State private var focusSession = FocusSession()
    @State private var dndOptionsOpen = false
    @Namespace private var glassMorph
    @Namespace private var selectionThumb
    @State private var selectionStretch: CGFloat = 1.0
    @State private var selectionStretchTask: Task<Void, Never>?
    @State private var previousSelectedTab: AppTab?
    /// Latched by the Home long-press and consumed by the next Home
    /// button action, so the release of that same touch never also
    /// navigates/reselects however long the finger stays down. A timed
    /// window expired mid-hold: holding past about 1.05 s collapsed the
    /// panel the long-press had just opened.
    @State private var homeReleaseSuppressed = false
    /// Find 411 scrub: the tab under the finger, whether this touch
    /// has been arbitrated yet, and whether it lost (Home's door, an
    /// open panel, the Modules lift). The release latch eats the
    /// starting button's own touch-up; its generation lets a short
    /// timer clear a latch no button ever consumed, so the next real
    /// tap is never eaten.
    @State private var scrubbedTab: AppTab?
    @State private var scrubTouchDecided = false
    @State private var scrubTouchCancelled = false
    @State private var scrubReleaseSuppressed = false
    @State private var scrubSuppressionGeneration = 0
    // Unified gesture arbiter + Liquid Glass lens state (X-matched bar)
    @State private var arbiterPhase: TabBarArbiterPhase = .idle
    @State private var lensActive = false
    @State private var settlingTab: AppTab? = nil
    @State private var lensCenterX: CGFloat = 0
    @State private var lensStretchX: CGFloat = 1.0
    @State private var lensSquashY: CGFloat = 1.0
    @State private var lensHoveredSlot: Int? = nil
    @State private var tapLensGeneration = 0
    @State private var identityPullUpProgress: CGFloat = 0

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
    /// Fixed at every moment (2026-12-16): Dynamic Type chooses it,
    /// scrolling never does. The identity circle and the accessory
    /// chrome read the same metrics, so the stack can only ever slide
    /// as one object, never resize.
    private var barHeight: CGFloat { ShellTabBarMetrics.barHeight(for: dynamicTypeSize) }
    /// The spaces glyph exists only when it can actually switch. A
    /// single-space account used to carry a disabled, inert grid in the
    /// scarcest row in the app; the space itself still lives in the
    /// switcher surface and Settings. The bar does change width when a
    /// second space appears — honestly, because a real control arrived.
    private var showsSpacesGlyph: Bool { app.profileAssemblies.profiles.count > 1 }
    /// Near-primary, not tertiary grey: with no backdrop slab these symbols
    /// sit on glass over real content, and faint grey was the first
    /// casualty. Increase Contrast takes them to full primary.
    private var unselectedColor: Color {
        contrast == .increased ? .primary : Color.primary.opacity(scheme == .dark ? 0.78 : 0.82)
    }
    private var isHome: Bool {
        if case .home = route { return true }
        return false
    }
    private var accessoryContexts: [AccessoryBarContext] {
        app.appearance.accessoryBar.availableContexts(isHome: isHome)
    }
    private var currentAccessoryContext: AccessoryBarContext? {
        AccessoriesRegionLayout.selected(store.accessoryContext, in: accessoryContexts)
    }

    /// Every bar haptic, gated by the user's Custom navigation haptics
    /// choice — the setting the live bar used to ignore. A haptic means
    /// something happened: nothing here fires on a cancelled drag or a
    /// gesture that died at arbitration.
    private func barHaptic(_ semantic: HapticSemantic) {
        if TabBarCustomization.shared.haptics { HapticEngine.shared.play(semantic) }
    }

    var body: some View {
        // One glass container for capsule, circle and any temporary card,
        // so they share light on iOS 26. Fusion spacing stays below the
        // real gaps: separate objects must not merge back into one.
        // No hand-drawn specular rim — the system's own glass edge does
        // the separation, and a fake rim over it was part of the flat
        // grey outline. Reduce Transparency and pre-26 keep the shared
        // kit's opaque/material answer at identical geometry.
        ModulaGlassGroup(spacing: ShellTabBarMetrics.glassFusionSpacing) {
            VStack(spacing: 0) {
                if expanded {
                    // The panel keeps its insides and its honest wiring;
                    // only the presentation changed. It is its own glass
                    // card, anchored to the identity's side, with the
                    // resting bar still visible and usable underneath —
                    // Modula's panel does real work (switching, acting-as,
                    // Focus) and hiding navigation to pretend the bar
                    // "became" it would be worse, not calmer. No dimming
                    // scrim: RootView's outside-tap catcher is clear.
                    // No Spacer beside the panel: a maxWidth cap is not a
                    // width claim against a Spacer, and the two flexible
                    // children would split the row roughly in half. The
                    // flexible panel stack claims up to the cap first,
                    // then a full-width trailing frame anchors it to the
                    // identity side: 340 pt at both 375 pt (351 pt inside
                    // the 12 pt margins) and 440 pt (416 pt inside).
                    panelContent
                        .frame(maxWidth: ShellTabBarMetrics.panelMaximumWidth)
                        .modulaChromePanel(
                            in: RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous)
                        )
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.bottom, ShellTabBarMetrics.expansionGap)
                        .transition(reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .scale(scale: 0.90, anchor: .bottomTrailing)
                                    .combined(with: .opacity)
                                    .combined(with: .move(edge: .bottom)),
                                removal: .scale(scale: 0.95, anchor: .bottomTrailing)
                                    .combined(with: .opacity)
                            ))
                }
                if store.state == .spaces {
                    // Anchored to the glyph's side, its own glass card, the
                    // resting chrome still visible underneath and no scrim:
                    // the identity panel's presentation, mirrored. The
                    // flexible content claims up to the cap first, then a
                    // full-width leading frame anchors it — no Spacer
                    // splitting the row (the #594 width lesson).
                    spacesPanel
                        .frame(maxWidth: ShellTabBarMetrics.spacesPanelMaximumWidth)
                        // True Liquid Glass, the tab capsule's own answer
                        // (Andrei, 2026-12-14: "make it glass, Liquid
                        // Glass"). modulaChromePanel lays regularMaterial
                        // and a canvas wash UNDER the glass, so the glass
                        // sampled pre-blurred grey and the panel read as
                        // an opaque slab. modulaGlass alone is real
                        // glassEffect on iOS 26 inside this same
                        // ModulaGlassGroup, a material before it, and the
                        // theme palette's opaque surface under Reduce
                        // Transparency -- all eight themes, one kit.
                        // neverClear: real rows over the live feed are
                        // regular Liquid Glass even under the Clear
                        // intensity, so the text stays readable without
                        // a material slab under the glass.
                        .modulaGlass(
                            in: RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous),
                            interactive: false,
                            neverClear: true
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, ShellTabBarMetrics.expansionGap)
                        .transition(reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .scale(scale: 0.90, anchor: .bottomLeading)
                                    .combined(with: .opacity)
                                    .combined(with: .move(edge: .bottom)),
                                removal: .scale(scale: 0.95, anchor: .bottomLeading)
                                    .combined(with: .opacity)
                            ))
                }
                if showsAccessory, let current = currentAccessoryContext,
                   // Adaptive tab: the Tools strip shares the + row below.
                   !adaptiveToolsInPlusRow {
                    accessoryLayer(current)
                }
                if store.state == .resting,
                   !navigation.spatial.isDockOpen,
                   !navigation.spatial.isSidebarOpen,
                   !navigation.spatial.isProfileOpen,
                   showsFloatingComposerRow {
                    floatingComposerRow
                        .padding(.bottom, isBarCollapsed ? 14 : 18)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.88, anchor: .bottomTrailing).combined(with: .opacity))
                }
                bottomRow
            }
        }
        // Modula's motion tokens, so personality and extra motion
        // reduction reach the bar too. Selection is animated in its own
        // right: it used to snap, because only the state was keyed.
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.36, dampingFraction: 0.78),
                   value: store.state)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.74, blendDuration: 0.08),
                   value: navigation.selectedTab)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.40, dampingFraction: 0.80),
                   value: navigation.visibleTabs)
        .animation(ModulaMotion.animation(.selection, personality: app.appearance.motion, reduceMotion: reduceMotion),
                   value: scrubbedTab)
        .onChange(of: navigation.selectedTab) { oldTab, newTab in
            triggerSelectionStretch(from: oldTab, to: newTab)
        }
        .onChange(of: navigation.spatial.isDockOpen) { _, isOpen in
            // The Dock is a spatial surface: any expansion is cancelled the
            // moment it starts opening (DESIGN §3 — cancelled, not animated out).
            if isOpen { store.collapse() }
        }
        .onChange(of: navigation.spatial.activeSheet) { _, sheet in
            if sheet != nil { store.collapse() }
        }
        .onChange(of: route) { _, _ in
            // Order is the default: a new route rests on its first context.
            store.accessoryContext = nil
            // A scroll signal raised on the old tab must not still
            // be lowering frame rates here, and no scrub survives
            // navigation (find 411).
            ModulaScrollActivity.shared.set(false)
            scrubbedTab = nil
        }
        .onChange(of: app.appearance.accessoryBar) { _, _ in
            store.accessoryContext = nil
            // A standing changed in Settings: no tray summoned under
            // the old one stays up under the new one.
            store.closeTray()
        }
        .onChange(of: showsAccessory) { _, shows in
            // The bar the user just turned off (or policy just hid) does
            // not leave its panel standing.
            if !shows, store.state == .accessories || store.state == .tray { store.collapse() }
        }
        .onChange(of: showsSpacesGlyph) { _, switchable in
            // A panel whose glyph just left (the second space was deleted
            // in management) does not stay standing over nothing.
            if !switchable, store.state == .spaces { store.collapse() }
        }
        .task(id: app.auth.account?.accountId) {
            // Keyed to the account: a switch clears the previous
            // account's confirmed Focus before anything reloads, and a
            // bar that first appeared signed out gains its transport.
            focusSession.reset()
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
            let wasIdentity = oldState == .panel || oldState == .menu
            let isIdentity = state == .panel || state == .menu
            if !wasIdentity, isIdentity {
                barHaptic(.lightImpact)
            }
            if wasIdentity, state == .resting {
                barHaptic(.lightImpact)
            }
            if oldState != .spaces, state == .spaces {
                barHaptic(.lightImpact)
                spaceSwitchError = nil
            }
            if oldState == .spaces, state == .resting {
                barHaptic(.lightImpact)
            }
            // Opening the panel re-reads both canonical stores, so the
            // menu's checks open on confirmed state, not on a stale cache.
            // Opening includes the long-press straight into `.menu`:
            // Focus direct must not mean Focus stale. Stepping between
            // panel and menu re-reads nothing — it is already open.
            if !wasIdentity, isIdentity, app.auth.isSignedIn, focusSession.transport != nil {
                Task { await focusSession.load() }
            }
            if !wasIdentity, isIdentity, app.auth.isSignedIn {
                // The switcher's rows re-read their source of truth
                // (`GET /v1/me/pages` + the identities list) on open.
                Task { await app.actingActor.loadPages() }
            }
            if state == .resting { dndOptionsOpen = false }
        }
        .sheet(isPresented: $showsSpacesManagement) {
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
        .sheet(isPresented: $showsDimonWallet) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack { DimonWalletView(accountId: app.auth.account?.accountId) }
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Global navigation")
    }

    // MARK: Accessory layer -- bar, handle or tray

    /// One bar by default (Andrei, 2026-12-16). Always show keeps the
    /// permanent slim capsule whole; On demand stands only the small
    /// handle at rest and melts the compact tray out of the bar when
    /// it is summoned; Off draws nothing (and `showsAccessory` is
    /// already false). The blurred region is never here: it is hosted
    /// by the shell (AccessoriesBlurLayer), because its frost bleeds
    /// to the screen edges and behind this capsule, and the chrome's
    /// margins would have cut it into a card. No catcher and no scrim
    /// in any standing -- the tray takes only its own capsule's
    /// touches, the feed scrolls around it, and a tab tap, a panel, a
    /// spatial surface, the keyboard or a navigation puts it away
    /// through the state machine's own rules.
    @ViewBuilder
    private func accessoryLayer(_ current: AccessoryBarContext) -> some View {
        switch app.appearance.accessoryBar.presentation {
        case .off:
            EmptyView()
        case .always:
            if store.state.showsAccessoryCapsule {
                AccessoryBarView(
                    route: route, contexts: accessoryContexts, current: current,
                    onSelect: { context in
                        store.accessoryContext = context
                        barHaptic(.selection)
                    },
                    onExpand: {
                        store.openAccessories()
                        barHaptic(.lightImpact)
                    }
                )
                .modifier(ExpandableBarMorphID(id: "tab-bar-accessory",
                                               active: !reduceMotion, namespace: glassMorph))
                .frame(maxWidth: .infinity)
                .padding(.bottom, ShellTabBarMetrics.accessoryGap)
                .transition(.opacity)
            }
        case .onDemand:
            if store.state == .tray {
                VStack(spacing: 0) {
                    trayHandle(isOpen: true)
                    AccessoryBarView(
                        route: route, contexts: accessoryContexts, current: current,
                        onSelect: { context in
                            store.accessoryContext = context
                            barHaptic(.selection)
                        },
                        onExpand: {
                            store.openAccessories()
                            barHaptic(.lightImpact)
                        },
                        isTray: true,
                        onDismiss: {
                            store.closeTray()
                            barHaptic(.lightImpact)
                        },
                        onAction: { store.closeTray() }
                    )
                    .modifier(ExpandableBarMorphID(id: "tab-bar-accessory",
                                                   active: !reduceMotion, namespace: glassMorph))
                    .padding(.horizontal, ShellTabBarMetrics.accessoryTrayInset)
                    .frame(maxWidth: .infinity)
                }
                .padding(.bottom, ShellTabBarMetrics.accessoryGap)
                // Out of the bar, at its final size: a short rise and a
                // fade, never a scale. Reduce Motion is the fade alone.
                .transition(reduceMotion ? .opacity
                            : .opacity.combined(with: .offset(y: 12)))
                .accessibilityAction(.escape) { store.closeTray() }
            } else if store.state == .resting {
                // Chevron handle removed from resting bar (X-matched single bar);
                // tray remains reachable via Home long-press and VoiceOver action.
                EmptyView()
            }
        }
    }

    private func trayHandle(isOpen: Bool) -> some View {
        AccessoryTrayHandle(
            isOpen: isOpen, contexts: accessoryContexts,
            onToggle: {
                store.toggleTray()
                barHaptic(.lightImpact)
            },
            onOpen: {
                store.openTray()
                barHaptic(.lightImpact)
            },
            onClose: {
                store.closeTray()
                barHaptic(.lightImpact)
            })
        .frame(maxWidth: .infinity)
    }

    // MARK: Floating Composer + Context Row (X-matched)

    private var showsFloatingComposerButton: Bool {
        !(navigation.selectedTab == .home && navigation.isHomeInlineComposerVisible)
    }

    private var showsFloatingComposerRow: Bool {
        if adaptiveStripActive || adaptiveToolsInPlusRow { return true }
        let nowPlaying = BoardNowPlayingModel.shared
        let hasLivePlayback = nowPlaying.access == .granted && nowPlaying.isPlaying && (nowPlaying.title?.isEmpty == false)
        return hasLivePlayback || showsFloatingComposerButton
    }

    /// Adaptive tab: the permanent Tools strip moves into the row with
    /// the blue +, as X's strip shares its row with the +.
    private var adaptiveToolsInPlusRow: Bool {
        showsAccessory && currentAccessoryContext != nil
            && app.appearance.accessoryBar.presentation == .always
            && store.state == .resting
    }

    private var adaptiveStripActive: Bool { AdaptiveTabStrip.isActive(app: app) }

    private var floatingComposerRow: some View {
        let nowPlaying = BoardNowPlayingModel.shared
        let hasLivePlayback = nowPlaying.access == .granted && nowPlaying.isPlaying && (nowPlaying.title?.isEmpty == false)
        return HStack(spacing: 10) {
            if adaptiveStripActive {
                AdaptiveTabStrip()
            } else if adaptiveToolsInPlusRow, let current = currentAccessoryContext {
                AccessoryBarView(
                    route: route, contexts: accessoryContexts, current: current,
                    onSelect: { context in
                        store.accessoryContext = context
                        barHaptic(.selection)
                    },
                    onExpand: {
                        store.openAccessories()
                        barHaptic(.lightImpact)
                    }
                )
            } else if hasLivePlayback, let trackTitle = nowPlaying.title {
                HStack(spacing: 8) {
                    if let art = nowPlaying.artwork {
                        Image(uiImage: art)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 28, height: 28)
                            .clipShape(Circle())
                    } else {
                        Image(systemName: "waveform")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 28, height: 28)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(trackTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let artist = nowPlaying.artist, !artist.isEmpty {
                            Text(artist)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Button {
                        nowPlaying.togglePlay()
                        barHaptic(.selection)
                    } label: {
                        Image(systemName: nowPlaying.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(nowPlaying.isPlaying ? "Pause playback" : "Resume playback")
                }
                .padding(.leading, 8)
                .padding(.trailing, 10)
                .frame(height: 46)
                .modulaGlass(in: Capsule(), interactive: true, neverClear: true)
            } else {
                Spacer(minLength: 0)
            }

            if showsFloatingComposerButton {
            Button {
                barHaptic(.lightImpact)
                app.presentComposer(.post)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(
                        Circle()
                            .fill(Color(red: 0.11, green: 0.61, blue: 0.94))
                    )
                    .overlay {
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.45), Color.white.opacity(0.05)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                    }
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.40 : 0.18), radius: 10, x: 0, y: 4)
            }
            .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.45)
                    .onEnded { _ in
                        barHaptic(.contextOpen)
                        app.navigation.present(.createPicker)
                    }
            )
            .accessibilityLabel("New post")
            .accessibilityHint("Long-press for more ways to create")
            .accessibilityAction(named: "More ways to create") {
                app.navigation.present(.createPicker)
            }
            .accessibilityIdentifier("tabbar.composerFAB")
            }
        }
        .frame(maxWidth: 440)
        .animation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.28, dampingFraction: 0.82), value: showsFloatingComposerButton)
    }

    // MARK: Resting row — tab capsule + detached identity button (X-matched scroll collapse)

    private var isBarCollapsed: Bool {
        navigation.isTabBarCollapsed
            && store.state == .resting
            && !navigation.spatial.isDockOpen
            && !navigation.spatial.isProfileOpen
            && !navigation.spatial.isSidebarOpen
            && !lensActive
    }

    private var totalCapsuleSlots: Int {
        max(navigation.visibleTabs.count, 1)
    }

    private func slotCenterX(for slotIndex: Int, cellWidth: CGFloat) -> CGFloat {
        let count = totalCapsuleSlots
        let visual = layoutDirection == .rightToLeft ? (count - 1 - slotIndex) : slotIndex
        return ShellTabBarMetrics.capsuleInternalPadding + (CGFloat(visual) + 0.5) * cellWidth
    }

    private func slotIndex(atLocalX x: CGFloat, cellWidth: CGFloat) -> Int {
        let count = totalCapsuleSlots
        let inset = ShellTabBarMetrics.capsuleInternalPadding
        let raw = Int(floor((x - inset) / max(cellWidth, 1)))
        let clampedVisual = min(max(raw, 0), count - 1)
        return layoutDirection == .rightToLeft ? (count - 1 - clampedVisual) : clampedVisual
    }

    private var activeSelectedSlot: Int? {
        navigation.visibleTabs.firstIndex(of: navigation.selectedTab)
    }

    private var collapsedTab: AppTab {
        if navigation.visibleTabs.contains(navigation.selectedTab) {
            return navigation.selectedTab
        }
        return navigation.visibleTabs.first ?? .home
    }

    private var bottomRow: some View {
        let collapsed = isBarCollapsed
        return GeometryReader { proxy in
            let layout = ShellTabBarMetrics.layout(
                availableWidth: proxy.size.width,
                tabCount: navigation.visibleTabs.count,
                showsSpaces: false,
                dynamicTypeSize: dynamicTypeSize
            )
            let identityDiameter = min(layout.identityDiameter, barHeight)
            HStack(spacing: ShellTabBarMetrics.capsuleGap) {
                tabCapsule(layout, collapsed: collapsed)
                if collapsed {
                    Spacer(minLength: 0)
                }
                detachedIdentityButton(diameter: identityDiameter)
            }
            .frame(width: proxy.size.width, height: barHeight, alignment: collapsed ? .leading : .center)
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.15)
                    : (collapsed
                       ? .spring(response: 0.22, dampingFraction: 0.88)
                       : .spring(response: 0.25, dampingFraction: 0.82)),
                value: collapsed
            )
        }
        .frame(height: barHeight)
        .onChange(of: navigation.selectedTab) { _, _ in
            if navigation.isTabBarCollapsed {
                navigation.isTabBarCollapsed = false
            }
        }
        .onChange(of: store.state) { _, newState in
            if newState != .resting, navigation.isTabBarCollapsed {
                navigation.isTabBarCollapsed = false
            }
        }
    }

    @ViewBuilder
    private func hoveredLensIcon(
        slot: Int,
        badgeCounts: ModulaTabBarCounts,
        custom: TabBarCustomization
    ) -> some View {
        let tabs = navigation.visibleTabs
        if tabs.indices.contains(slot) {
            let tab = tabs[slot]
            let isAccessories = tab == .accessories
            let badge: ModulaTabBarBadgeKind = isAccessories
                ? .none
                : ModulaTabBarBadgeKind.kind(count: badgeCounts.count(for: tab), style: custom.badgeStyle(for: tab))
            let iconTint = custom.tint(for: tab).color
            let iconColor: Color = iconTint ?? Color.primary
            ZStack(alignment: .topTrailing) {
                tabIcon(tab, selected: true, custom: custom)
                    .foregroundStyle(iconColor)
                    .frame(width: ShellTabBarMetrics.iconBox, height: ShellTabBarMetrics.iconBox)
                ModulaTabBarBadge(kind: badge, selected: true)
                    .offset(x: 10, y: -6)
            }
            .scaleEffect(reduceMotion ? 1.0 : 1.12)
        } else {
            EmptyView()
        }
    }

    private func tabCapsule(_ layout: ShellTabBarMetrics.Layout, collapsed: Bool) -> some View {
        let badgeCounts = ModulaTabBarCounts.snapshot(app: app)
        let custom = TabBarCustomization.shared
        let lensWidth = max(layout.cellWidth * 1.56, 92)
        let lensHeight = barHeight + 18
        let targetWidth = collapsed ? barHeight : layout.capsuleWidth

        // Apply Liquid Glass directly to the icon row (build7/build9 arrangement) so
        // the resting bar stays 100% razor sharp in both Light and Dark Mode.
        // When collapsed, shrink smoothly to a leading circle showing only the
        // selected tab's filled icon (no grey pill).
        // When the lifted lens is active, hide only the single hovered slot in the
        // base row and render its crisp icon directly inside ModulaTabBarGlassLens
        // so iOS 26 composites the icon razor sharp on top of the clear refracting glass.
        return ZStack(alignment: .leading) {
            if collapsed {
                let tab = collapsedTab
                let iconTint = custom.tint(for: tab).color
                tabIcon(tab, selected: true, custom: custom)
                    .foregroundStyle(iconTint ?? Color.primary)
                    .frame(width: barHeight, height: barHeight)
                    .transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(navigation.visibleTabs.enumerated()), id: \.element.id) { index, tab in
                        let isSelectedTab = navigation.selectedTab == tab
                        capsuleTabSlot(
                            tab,
                            slotIndex: index,
                            cellWidth: layout.cellWidth,
                            badgeCounts: badgeCounts,
                            custom: custom,
                            hideGlyphForLens: false
                        )
                        .opacity(collapsed && !isSelectedTab ? 0 : 1)
                        .blur(radius: (!reduceMotion && collapsed && !isSelectedTab) ? 6 : 0)
                    }
                }
                .padding(.horizontal, ShellTabBarMetrics.capsuleInternalPadding)
                .frame(width: layout.capsuleWidth, height: barHeight)
                .compositingGroup()
                .mask {
                    ZStack(alignment: .leading) {
                        Rectangle()
                        Capsule(style: .continuous)
                            .frame(width: lensWidth, height: lensHeight)
                            .scaleEffect(
                                x: reduceMotion ? 1.0 : (lensActive ? lensStretchX : 0.85),
                                y: reduceMotion ? 1.0 : (lensActive ? lensSquashY : 0.85),
                                anchor: .center
                            )
                            .position(x: lensCenterX, y: barHeight / 2)
                            .opacity(lensActive ? 1.0 : 0.0)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92, anchor: .leading)))
            }
        }
        .frame(width: targetWidth, height: barHeight, alignment: .leading)
        .background {
            ZStack {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                Capsule(style: .continuous)
                    .fill(
                        scheme == .dark
                            ? Color(white: 0.09).opacity(reduceTransparency ? 0.96 : 0.78)
                            : Color.white.opacity(reduceTransparency ? 0.97 : 0.78)
                    )
            }
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [Color.white.opacity(contrast == .increased ? 0.34 : 0.20), Color.white.opacity(0.06)]
                            : [Color.white.opacity(0.95), Color.black.opacity(contrast == .increased ? 0.14 : 0.07)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        }
        .shadow(
            color: Color.black.opacity(scheme == .dark ? 0.36 : 0.10),
            radius: 16,
            x: 0,
            y: 6
        )
        .overlay(alignment: .leading) {
            if !collapsed {
                let lensMagnification: CGFloat = reduceMotion ? 1.0 : 1.18
                let rowOffsetX = (layout.capsuleWidth / 2 - lensCenterX) * lensMagnification
                ModulaTabBarGlassLens(
                    width: lensWidth,
                    height: lensHeight,
                    stretchX: lensActive ? lensStretchX : (reduceMotion ? 1.0 : 0.85),
                    squashY: lensActive ? lensSquashY : (reduceMotion ? 1.0 : 0.85)
                ) {
                    HStack(spacing: 0) {
                        ForEach(Array(navigation.visibleTabs.enumerated()), id: \.element.id) { index, tab in
                            capsuleTabSlot(
                                tab,
                                slotIndex: index,
                                cellWidth: layout.cellWidth,
                                badgeCounts: badgeCounts,
                                custom: custom,
                                hideGlyphForLens: false,
                                showSelectionPill: false
                            )
                        }
                    }
                    .padding(.horizontal, ShellTabBarMetrics.capsuleInternalPadding)
                    .frame(width: layout.capsuleWidth, height: barHeight)
                    .scaleEffect(lensMagnification, anchor: .center)
                    .offset(x: rowOffsetX)
                }
                .position(x: lensCenterX, y: barHeight / 2)
                .opacity(lensActive ? 1.0 : 0.0)
                .allowsHitTesting(false)
            }
        }
        .contentShape(Capsule())
        .gesture(
            TabBarGestureArbiter(
                onBegan: { local, global in
                    if collapsed {
                        arbiterPhase = .pending(startSlot: -1, startLocal: local, startGlobal: global)
                    } else {
                        handleArbiterBegan(local: local, global: global, layout: layout)
                    }
                },
                onMoved: { local, global, velocity in
                    if collapsed {
                        // Swiping up on the folded button expands the bar only (does not open Modules).
                        if case .pending(_, let startLocal, _) = arbiterPhase {
                            let dx = local.x - startLocal.x
                            let dy = local.y - startLocal.y
                            if dy < -14 && abs(dy) > abs(dx) * PostGestureThresholds.verticalDominanceRatio {
                                arbiterPhase = .longPressed
                                navigation.isTabBarCollapsed = false
                                barHaptic(.lightImpact)
                            }
                        }
                    } else {
                        handleArbiterMoved(local: local, global: global, velocity: velocity, layout: layout)
                    }
                },
                onLongPress: { local in
                    if !collapsed {
                        handleArbiterLongPress(local: local, layout: layout)
                    }
                },
                onEnded: { local, global, velocity in
                    if collapsed {
                        let phase = arbiterPhase
                        arbiterPhase = .idle
                        if case .pending = phase {
                            // Tapping the folded button expands the bar only; feed does not move.
                            navigation.isTabBarCollapsed = false
                            barHaptic(.selection)
                        }
                    } else {
                        handleArbiterEnded(local: local, global: global, velocity: velocity, layout: layout)
                    }
                },
                onCancelled: {
                    handleArbiterCancelled()
                }
            )
        )
        .accessibilityAction(named: collapsed ? "Expand tab bar" : (navigation.spatialEnabled ? "Modules Dock" : "Installed modules")) {
            if collapsed {
                navigation.isTabBarCollapsed = false
            } else {
                openDock()
            }
        }
        .modifier(ExpandableBarMorphID(id: "tab-bar-main", active: !reduceMotion, namespace: glassMorph))
    }

    /// Detached circular Liquid Glass identity button at the trailing edge of the bar.
    /// Keeps Focus presence dot, tap (identity), long press (Focus / panel), swipe up (panel with Spaces),
    /// and VoiceOver actions.
    private func detachedIdentityButton(diameter: CGFloat) -> some View {
        let selected = navigation.selectedTab == .profile
        let avatarSize = min(ShellTabBarMetrics.identityImage, diameter - 16)

        return ZStack {
            if selected {
                Circle()
                    .fill(scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08))
                    .padding(4)
            }
            ZStack {
                capsuleAvatar(size: avatarSize)
                focusDot
                    .offset(x: avatarSize * 0.36, y: avatarSize * 0.36)
            }
        }
        .frame(width: diameter, height: diameter)
        .background {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                Circle()
                    .fill(
                        scheme == .dark
                            ? Color(white: 0.09).opacity(reduceTransparency ? 0.96 : 0.78)
                            : Color.white.opacity(reduceTransparency ? 0.97 : 0.78)
                    )
            }
        }
        .overlay {
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [Color.white.opacity(contrast == .increased ? 0.34 : 0.20), Color.white.opacity(0.06)]
                            : [Color.white.opacity(0.95), Color.black.opacity(contrast == .increased ? 0.14 : 0.07)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        }
        .shadow(
            color: Color.black.opacity(scheme == .dark ? 0.36 : 0.10),
            radius: 16,
            x: 0,
            y: 6
        )
        .contentShape(Circle())
        .onTapGesture {
            navigation.isTabBarCollapsed = false
            store.collapse()
            navigation.select(.profile)
            barHaptic(.selection)
        }
        .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 12) {
            navigation.isTabBarCollapsed = false
            switch app.appearance.accessoryBar.identityLongPress {
            case .focus:
                store.openFocus()
                barHaptic(.lightImpact)
            case .panel:
                store.openPanel()
                barHaptic(.lightImpact)
            case .off:
                break
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 14, coordinateSpace: .global)
                .onChanged { value in
                    let dy = value.translation.height
                    let dx = value.translation.width
                    guard dy < 0, abs(dy) > abs(dx) * PostGestureThresholds.verticalDominanceRatio else { return }
                    identityPullUpProgress = min(max(-dy / 140, 0), 1)
                }
                .onEnded { value in
                    let dy = value.translation.height
                    let dx = value.translation.width
                    let predictedDy = value.predictedEndTranslation.height
                    let progress = identityPullUpProgress
                    identityPullUpProgress = 0
                    guard dy < 0, abs(dy) > abs(dx) * PostGestureThresholds.verticalDominanceRatio else { return }
                    if progress > 0.30 || predictedDy < -120 {
                        navigation.isTabBarCollapsed = false
                        store.openPanel()
                        barHaptic(.lightImpact)
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(capsuleAccessibilityLabel)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction {
            navigation.isTabBarCollapsed = false
            store.collapse()
            navigation.select(.profile)
        }
        .accessibilityAction(named: "Open identity panel") {
            navigation.isTabBarCollapsed = false
            store.openPanel()
        }
        .accessibilityAction(named: "Change Focus") {
            navigation.isTabBarCollapsed = false
            store.openFocus()
        }
        .accessibilityAction(named: "Switch space") {
            if showsSpacesGlyph {
                navigation.isTabBarCollapsed = false
                store.toggleSpaces()
            }
        }
        .accessibilityIdentifier("tabbar.identity")
    }

    // MARK: Unified Gesture Arbiter Handlers

    private func handleArbiterBegan(local: CGPoint, global: CGPoint, layout: ShellTabBarMetrics.Layout) {
        let slot = slotIndex(atLocalX: local.x, cellWidth: layout.cellWidth)
        arbiterPhase = .pending(startSlot: slot, startLocal: local, startGlobal: global)
        tapLensGeneration += 1
        let targetX = slotCenterX(for: slot, cellWidth: layout.cellWidth)
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.24, dampingFraction: 0.78)) {
            lensActive = true
            lensCenterX = targetX
            lensHoveredSlot = slot
            lensStretchX = 1.0
            lensSquashY = 1.0
        }
    }

    private func handleArbiterMoved(local: CGPoint, global: CGPoint, velocity: CGPoint, layout: ShellTabBarMetrics.Layout) {
        switch arbiterPhase {
        case .idle, .longPressed:
            return
        case .pending(let startSlot, let startLocal, let startGlobal):
            let dx = local.x - startLocal.x
            let dy = local.y - startLocal.y
            let dist = hypot(dx, dy)
            guard dist >= 8 else { return }

            let isIdentityStart = false
            let verticalUp = dy < 0 && abs(dy) > abs(dx) * PostGestureThresholds.verticalDominanceRatio

            if verticalUp {
                let canLiftDock = !isIdentityStart
                    && navigation.spatialEnabled
                    && !navigation.spatial.isDockOpen
                    && navigation.spatial.canBegin(
                        from: .bottomBar,
                        at: startGlobal,
                        isAtStackRoot: true,
                        systemSheetPresented: navigation.presented != nil,
                        enabled: true
                    )
                if isIdentityStart || canLiftDock || (!isIdentityStart && !navigation.spatialEnabled) {
                    arbiterPhase = .verticalPullUp(isIdentity: isIdentityStart, startGlobalY: startGlobal.y)
                    withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.22, dampingFraction: 0.85)) {
                        lensActive = false
                        lensHoveredSlot = nil
                        lensStretchX = 1.0
                        lensSquashY = 1.0
                    }
                    let dragDelta = min(0, global.y - startGlobal.y + 8)
                    if isIdentityStart {
                        identityPullUpProgress = min(max(-dragDelta / 140, 0), 1)
                    } else if navigation.spatialEnabled, !reduceMotion {
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            navigation.spatial.liveDockDrag = dragDelta
                        }
                    }
                    return
                }
            }

            // Lock to horizontal Liquid Glass lens scrub
            arbiterPhase = .horizontalScrub
            updateHorizontalLens(localX: local.x, velocityX: velocity.x, layout: layout)

        case .horizontalScrub:
            updateHorizontalLens(localX: local.x, velocityX: velocity.x, layout: layout)

        case .verticalPullUp(let isIdentity, let startGlobalY):
            // Continuous, 1:1 finger tracking anchored at the initial touch slop.
            // Dragging back down reduces progress toward 0 so the gesture is fully reversible.
            let dragDelta = min(0, global.y - startGlobalY + 8)
            if isIdentity {
                identityPullUpProgress = min(max(-dragDelta / 140, 0), 1)
            } else if navigation.spatialEnabled, !reduceMotion {
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    navigation.spatial.liveDockDrag = dragDelta
                }
            }
        }
    }

    private func updateHorizontalLens(localX: CGFloat, velocityX: CGFloat, layout: ShellTabBarMetrics.Layout) {
        let minCenter = ShellTabBarMetrics.capsuleInternalPadding + layout.cellWidth * 0.5 - 6
        let maxCenter = layout.capsuleWidth - ShellTabBarMetrics.capsuleInternalPadding - layout.cellWidth * 0.5 + 6
        let clampedX: CGFloat
        if localX < minCenter {
            clampedX = minCenter - (minCenter - localX) * 0.22
        } else if localX > maxCenter {
            clampedX = maxCenter + (localX - maxCenter) * 0.22
        } else {
            clampedX = localX
        }

        let speed = min(abs(velocityX), 1200)
        let stretch = 1.0 + (speed / 1200) * 0.22
        let squash = 1.0 - (speed / 1200) * 0.05
        let slot = slotIndex(atLocalX: localX, cellWidth: layout.cellWidth)

        if slot != lensHoveredSlot {
            lensHoveredSlot = slot
            barHaptic(.selection)
        }
        withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.18, dampingFraction: 0.82)) {
            lensActive = true
            lensCenterX = clampedX
            lensStretchX = stretch
            lensSquashY = squash
        }
    }

    private func handleArbiterLongPress(local: CGPoint, layout: ShellTabBarMetrics.Layout) {
        guard case .pending(let startSlot, _, _) = arbiterPhase else { return }
        let tabs = navigation.visibleTabs
        if startSlot == tabs.count {
            switch app.appearance.accessoryBar.identityLongPress {
            case .focus:
                arbiterPhase = .longPressed
                store.openFocus()
                barHaptic(.lightImpact)
                dismissLens()
            case .panel:
                arbiterPhase = .longPressed
                store.openPanel()
                barHaptic(.lightImpact)
                dismissLens()
            case .off:
                break
            }
        } else if tabs.indices.contains(startSlot), tabs[startSlot] == .home, showsAccessory {
            arbiterPhase = .longPressed
            toggleAccessories()
            dismissLens()
        }
        // Slots without a dedicated long-press action stay in .pending so a hold
        // followed by a drag seamlessly scrubs the glass lens across tabs.
    }

    private func handleArbiterEnded(local: CGPoint, global: CGPoint, velocity: CGPoint, layout: ShellTabBarMetrics.Layout) {
        let phase = arbiterPhase
        arbiterPhase = .idle

        switch phase {
        case .idle, .longPressed:
            dismissLens()

        case .pending(let startSlot, _, _):
            activateSlot(startSlot, fromScrub: false)
            // Keep the Liquid Glass lens briefly visible as it springs to the tapped slot,
            // then settle cleanly back into the resting grey capsule (X tap feel).
            let gen = tapLensGeneration + 1
            tapLensGeneration = gen
            let targetX = slotCenterX(for: startSlot, cellWidth: layout.cellWidth)
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.30, dampingFraction: 0.72)) {
                lensCenterX = targetX
                lensStretchX = 1.0
                lensSquashY = 1.0
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 80 : 190))
                if tapLensGeneration == gen, case .idle = arbiterPhase {
                    dismissLens()
                }
            }

        case .horizontalScrub:
            // Position + clamped predicted velocity for responsive flicks.
            // Commit the lens settle animation immediately on release so lazy-tab
            // loading on the main thread can never stall or freeze the glass lens.
            let velocityBoost = max(-layout.cellWidth * 0.42, min(layout.cellWidth * 0.42, velocity.x * 0.06))
            let targetSlot = slotIndex(atLocalX: local.x + velocityBoost, cellWidth: layout.cellWidth)
            let snapX = slotCenterX(for: targetSlot, cellWidth: layout.cellWidth)
            let tabs = navigation.visibleTabs
            if tabs.indices.contains(targetSlot), tabs[targetSlot] != .accessories {
                var t = Transaction(animation: nil)
                t.disablesAnimations = true
                withTransaction(t) {
                    settlingTab = tabs[targetSlot]
                }
            }
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.22, dampingFraction: 0.80)) {
                lensCenterX = snapX
                lensStretchX = 1.0
                lensSquashY = 1.0
                lensActive = false
                lensHoveredSlot = nil
            }
            Task { @MainActor in
                await Task.yield()
                activateSlot(targetSlot, fromScrub: true)
                settlingTab = nil
            }

        case .verticalPullUp(let isIdentity, let startGlobalY):
            let dragDelta = min(0, global.y - startGlobalY + 8)
            if isIdentity {
                let progress = min(max(-dragDelta / 140, 0), 1)
                identityPullUpProgress = 0
                if (progress > 0.35 && velocity.y <= 150) || velocity.y < -260 {
                    store.openPanel()
                    barHaptic(.lightImpact)
                }
            } else if navigation.spatialEnabled {
                if reduceMotion {
                    if dragDelta < -24 || velocity.y < -250 {
                        openDock()
                        barHaptic(.contextOpen)
                    }
                } else {
                    let container = FullBodyPanelMath.interactionDistance(
                        containerHeight: UIScreen.main.bounds.height)
                    let opens = FullBodyPanelMath.settlesOpen(
                        progress: SpatialNavigationCoordinator.dockDragProgress(
                            translation: dragDelta, container: container),
                        velocity: velocity.y,
                        edge: .bottom,
                        startingOpen: false
                    )
                    navigation.spatial.dockReleaseVelocity = velocity.y
                    if opens {
                        navigation.spatial.setDock(.open)
                        barHaptic(.contextOpen)
                    }
                    navigation.spatial.liveDockDrag = nil
                }
            } else if dragDelta < -PostGestureThresholds.commentSheetThreshold {
                openDock()
                barHaptic(.contextOpen)
            }
            dismissLens()
        }
    }

    private func handleArbiterCancelled() {
        arbiterPhase = .idle
        identityPullUpProgress = 0
        if navigation.spatial.liveDockDrag != nil {
            navigation.spatial.liveDockDrag = nil
        }
        dismissLens()
    }

    private func dismissLens() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.30, dampingFraction: 0.80)) {
            lensActive = false
            lensHoveredSlot = nil
            lensStretchX = 1.0
            lensSquashY = 1.0
        }
    }

    private func activateSlot(_ slotIndex: Int, fromScrub: Bool) {
        let tabs = navigation.visibleTabs
        let custom = TabBarCustomization.shared
        if slotIndex == tabs.count {
            store.collapse()
            navigation.select(.profile)
            barHaptic(.selection)
            return
        }
        guard tabs.indices.contains(slotIndex) else { return }
        let tab = tabs[slotIndex]
        if tab == .accessories {
            store.collapse()
            barHaptic(.selection)
            openDock()
        } else {
            if fromScrub && navigation.selectedTab == tab {
                // Scrubbing and releasing on the already-selected tab settles cleanly
                // without triggering an unintended scroll-to-top reselect.
                return
            }
            select(tab, custom: custom, fromScrub: fromScrub)
        }
    }

    @ViewBuilder
    private func capsuleTabSlot(_ tab: AppTab, slotIndex: Int, cellWidth: CGFloat,
                                badgeCounts: ModulaTabBarCounts, custom: TabBarCustomization,
                                hideGlyphForLens: Bool = false,
                                showSelectionPill: Bool = true) -> some View {
        let isAccessories = tab == .accessories
        let selected = !isAccessories && navigation.selectedTab == tab
        let hovered = lensHoveredSlot == slotIndex
        let effectiveSelected = settlingTab != nil ? (tab == settlingTab) : selected
        let showFilled = lensActive ? hovered : effectiveSelected
        let badge: ModulaTabBarBadgeKind = isAccessories
            ? .none
            : ModulaTabBarBadgeKind.kind(count: badgeCounts.count(for: tab), style: custom.badgeStyle(for: tab))
        let labelSize = ShellTabBarMetrics.labelSize(for: dynamicTypeSize)
        let boldText = legibilityWeight == .bold
        let iconTint = custom.tint(for: tab).color
        let iconColor: Color = iconTint
            ?? (showFilled ? Color.primary : Color.primary.opacity(scheme == .dark ? 0.70 : 0.68))

        VStack(spacing: 2) {
            ZStack(alignment: .topTrailing) {
                tabIcon(tab, selected: showFilled, custom: custom)
                    .foregroundStyle(iconColor)
                    .frame(width: ShellTabBarMetrics.iconBox, height: ShellTabBarMetrics.iconBox)
                ModulaTabBarBadge(kind: badge, selected: selected)
                    .offset(x: 10, y: -6)
            }
            if custom.showLabels {
                Text(tab.title)
                    .font(.system(size: labelSize,
                                  weight: showFilled ? (boldText ? .bold : .semibold)
                                                     : (boldText ? .semibold : .medium)))
                    .foregroundStyle(showFilled ? Color.primary : unselectedColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .opacity(hideGlyphForLens ? 0 : 1)
        .animation(nil, value: hideGlyphForLens)
        .scaleEffect(1.0)
        .frame(width: cellWidth, height: barHeight)
        .background {
            ModulaShellTabSelectionBackground(
                isSelected: showSelectionPill && effectiveSelected && !lensActive,
                namespace: selectionThumb,
                horizontalStretch: settlingTab != nil ? 1.0 : selectionStretch
            )
            .animation(settlingTab != nil ? nil : .default, value: effectiveSelected)
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.title)
        .accessibilityValue(isAccessories ? "" : badgeAccessibilityValue(badge))
        .accessibilityHint(isAccessories ? "Opens the Modules Dock" : "")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction {
            activateSlot(slotIndex, fromScrub: false)
        }
        .accessibilityAction(named: tab == .home && showsAccessory
                             ? (store.state == .tray ? "Hide accessory tray" : "Show accessory tray")
                             : "") {
            if tab == .home && showsAccessory {
                toggleAccessories()
            }
        }
        .accessibilityIdentifier("tab.\(tab.rawValue)")
    }

    private func identityInlineSlot(slotIndex: Int, cellWidth: CGFloat, includeAccessibility: Bool = true) -> some View {
        let selected = navigation.selectedTab == .profile
        let hovered = lensHoveredSlot == slotIndex
        let avatarSize: CGFloat = 30

        return ZStack {
            capsuleAvatar(size: avatarSize)
            focusDot
                .offset(x: avatarSize * 0.36, y: avatarSize * 0.36)
        }
        .scaleEffect(hovered && !reduceMotion ? 1.10 : 1.0)
        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.76), value: hovered)
        .frame(width: cellWidth, height: barHeight)
        .background {
            ModulaShellTabSelectionBackground(
                isSelected: selected && !lensActive,
                namespace: selectionThumb,
                horizontalStretch: selectionStretch
            )
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(capsuleAccessibilityLabel)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction {
            store.collapse()
            navigation.select(.profile)
        }
        .accessibilityAction(named: "Open identity panel") {
            store.openPanel()
        }
        .accessibilityAction(named: "Open Focus") {
            store.openFocus()
        }
        .accessibilityAction(named: showsSpacesGlyph ? "Switch space" : "") {
            if showsSpacesGlyph {
                store.toggleSpaces()
            }
        }
        .accessibilityIdentifier("tabbar.identityCapsule")
    }

    /// §1.1a, v2: the glyph opens the Spaces panel — switch only, over
    /// the one `ProfileAssemblyStore`, whose apply-on-switch is what
    /// re-scopes Board layout, tab set and modules. No second spaces UI:
    /// the rows are the management surface's own row label, the switching
    /// act is the store's `activate`, and create / rename / visibility /
    /// export / delete / fork stay in `ProfileProfilesView`, one footer
    /// row away. Glyph-only, like the reference's workspace mark; the name
    /// stays in the accessibility label and the panel. Shown only when it
    /// can actually switch — a single-space account sees no glyph, no
    /// panel, no disabled promise.
    private var spacesSegment: some View {
        let active = app.profileAssemblies.activeSummary
        return Button {
            store.toggleSpaces()
        } label: {
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(store.state == .spaces ? Color.primary : unselectedColor)
                .frame(width: ShellTabBarMetrics.spacesWidth, height: barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
        .accessibilityLabel(active.map { "Space: \($0.name)" } ?? "Space")
        .accessibilityHint(store.state == .spaces ? "Hides your spaces" : "Shows your spaces")
        .accessibilityIdentifier("tabbar.space")
    }

    /// The Spaces panel (v2 §3.5): the last sheet in the chrome, gone for
    /// switching. Plain rows under a small header — the frosted panels'
    /// content language at anchored scale — check on the current space,
    /// and only the metadata the switcher already shows: no invented
    /// member counts or activity, because a space is an arrangement, not
    /// a room. A space carries no art or image in the store, so none is
    /// invented here. The glass fits the measured rows and the list
    /// scrolls only past half the screen; the header and footer do not,
    /// so the swipe-down close lives on the header alone. Create,
    /// rename and the rest stay in the one management surface the
    /// footer opens -- no second, partial spaces UI.
    private var spacesPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ModulaSpacing.sm) {
                Text("Spaces")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($spacesHeaderFocused)
                Spacer(minLength: 4)
                Button {
                    store.dismiss()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(unselectedColor)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(scheme == .dark ? 0.10 : 0.06), in: Circle())
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
                .accessibilityLabel("Hide spaces")
                .accessibilityIdentifier("tabbar.spaces.close")
            }
            .modifier(PanelHeaderSwipeDown(enabled: true) { store.collapse() })
            // Content-fitted, then bounded: the rows measure themselves
            // and the scroll view is exactly that tall, up to half the
            // screen. No ViewThatFits, no maxHeight for a flexible scroll
            // view to claim -- that pair was the giant empty slab.
            ScrollView {
                spacesRows
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        spacesRowsHeight = height
                    }
            }
            .frame(height: SpacesPanelLayout.listHeight(
                measured: spacesRowsHeight,
                rowCount: app.profileAssemblies.profiles.count,
                screenHeight: UIScreen.main.bounds.height))
            .scrollBounceBehavior(.basedOnSize)
            if let spaceSwitchError {
                // Failure honesty, where the tap happened: the panel stays
                // open, the check stays on the space the server confirmed.
                Text(spaceSwitchError)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.top, ModulaSpacing.xs)
            }
            Divider()
                .padding(.top, ModulaSpacing.xs)
            Button {
                store.collapse()
                showsSpacesManagement = true
            } label: {
                HStack(spacing: ModulaSpacing.sm) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 22)
                    Text("Manage spaces")
                        .font(.body.weight(.medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.primary)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
            }
            .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
            .accessibilityIdentifier("tabbar.spaces.manage")
            .disabled(switchingSpaceId != nil)
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.vertical, ModulaSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Spaces")
        .accessibilityIdentifier("tabbar.spaces.panel")
        .accessibilityAction(.escape) { store.dismiss() }
        .onAppear { spacesHeaderFocused = true }
        .onChange(of: app.profileAssemblies.profiles.count) { _, _ in
            // A space arrived or left: re-measure rather than fit the
            // glass to a list that is no longer there.
            spacesRowsHeight = 0
        }
    }

    private var spacesRows: some View {
        let spaces = app.profileAssemblies
        return VStack(alignment: .leading, spacing: SpacesPanelLayout.rowSpacing) {
            ForEach(spaces.profiles) { space in
                let isActive = space.id == spaces.activeProfileId
                Button {
                    switchSpace(space, isActive: isActive)
                } label: {
                    HStack(spacing: ModulaSpacing.sm) {
                        ProfileAssemblyRowLabel(profile: space, isActive: isActive)
                        Spacer(minLength: 4)
                        if switchingSpaceId == space.id {
                            ProgressView()
                        } else if isActive {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(app.appearance.liveAccent)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, ModulaSpacing.xs)
                    .frame(minHeight: SpacesPanelLayout.rowMinimumHeight)
                    // The current space is a quiet accent pill inside the
                    // glass, never colour alone: the check, the Active
                    // subtitle and the selected trait all say it too.
                    // Accent and primary come from the live theme, so the
                    // pill is right on all eight, glass or opaque.
                    .background(
                        isActive ? app.appearance.liveAccent.opacity(contrast == .increased ? 0.24 : 0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
                .disabled(switchingSpaceId != nil)
                .accessibilityLabel("\(space.name), \(ProfileAssemblyRowLabel.subtitle(space, isActive: isActive))")
                .accessibilityValue(isActive ? "Current space" : "")
                .accessibilityAddTraits(isActive ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier("tabbar.spaces.row.\(space.id)")
            }
        }
    }

    /// The store's one switching act, the same call the management
    /// surface's Set Active makes: server activation, then the applier
    /// re-scopes Board, settings and shell tabs, so the chrome re-renders
    /// truthfully for the new space from the same stores. The panel stays
    /// until the server answers — collapsing first would hide a failure —
    /// and only collapses if it is still the panel standing, so a slow
    /// switch never closes something the user opened meanwhile.
    private func switchSpace(_ space: ProfileAssemblySummary, isActive: Bool) {
        guard switchingSpaceId == nil else { return }
        if isActive {
            store.dismiss()
            return
        }
        switchingSpaceId = space.id
        spaceSwitchError = nil
        Task {
            let switched = await app.profileAssemblies.activate(
                id: space.id, applier: app.profileApplier) != nil
            switchingSpaceId = nil
            guard store.state == .spaces else { return }
            if switched {
                store.collapse()
            } else {
                spaceSwitchError = app.profileAssemblies.lastError
                    ?? "Could not switch space. Try again."
            }
        }
    }

    private func tabStrip(cellWidth: CGFloat) -> some View {
        // Badge counts computed once per body pass, not per tab
        // (speed audit #11, same rule as RootView's system path).
        let badgeCounts = ModulaTabBarCounts.snapshot(app: app)
        return HStack(spacing: 0) {
            ForEach(navigation.visibleTabs) { tab in
                tabButton(tab, cellWidth: cellWidth, badgeCounts: badgeCounts)
                    .transition(reduceMotion
                        ? .opacity
                        : .asymmetric(
                            insertion: .scale(scale: 0.74).combined(with: .opacity),
                            removal: .scale(scale: 0.74).combined(with: .opacity)
                        ))
            }
        }
        .overlay(alignment: .top) { scrubBubble(cellWidth: cellWidth) }
        .simultaneousGesture(tabScrubGesture(cellWidth: cellWidth))
    }

    /// The scrubbed tab's name, above the finger that is covering the
    /// tab itself. Never clear glass -- a word over the live feed --
    /// and opaque under Reduce Transparency through the shared kit.
    /// Hidden from accessibility: the tabs themselves are the
    /// VoiceOver route, unchanged.
    @ViewBuilder
    private func scrubBubble(cellWidth: CGFloat) -> some View {
        if let scrubbedTab, let logical = navigation.visibleTabs.firstIndex(of: scrubbedTab) {
            Text(scrubbedTab.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .modulaGlass(in: Capsule(), interactive: false, neverClear: true)
                .offset(x: TabBarScrub.bubbleOffsetX(
                            visualIndex: TabBarScrub.visualIndex(
                                logical: logical, count: navigation.visibleTabs.count,
                                rightToLeft: layoutDirection == .rightToLeft),
                            cellWidth: cellWidth, count: navigation.visibleTabs.count),
                        y: -38)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Long-press, then drag (find 411): an accelerator over the plain
    /// tab buttons, never a replacement -- tap and VoiceOver reach
    /// every tab exactly as before, and a quick touch never meets this
    /// gesture at all because the long-press has not recognised.
    /// Simultaneous, so the buttons and the capsule's Modules lift
    /// keep their own arbitration; TabBarScrub decides once, at
    /// recognition, whether this touch is a scrub at all, and a clear
    /// upward drag hands the touch to the lift whole.
    private func tabScrubGesture(cellWidth: CGFloat) -> some Gesture {
        LongPressGesture(minimumDuration: TabBarScrub.longPressDuration,
                         maximumDistance: 10)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
            .onChanged { value in
                guard case .second(true, let drag?) = value else { return }
                let tabs = navigation.visibleTabs
                if !scrubTouchDecided {
                    scrubTouchDecided = true
                    guard let start = TabBarScrub.index(
                              atX: drag.startLocation.x, cellWidth: cellWidth,
                              count: tabs.count,
                              rightToLeft: layoutDirection == .rightToLeft),
                          TabBarScrub.canBeginScrub(start: tabs[start],
                                                          showsAccessory: showsAccessory,
                                                          state: store.state)
                    else {
                        scrubTouchCancelled = true
                        return
                    }
                    scrubReleaseSuppressed = true
                    scrubSuppressionGeneration += 1
                }
                guard !scrubTouchCancelled else { return }
                if TabBarScrub.yieldsToModulesLift(translation: drag.translation) {
                    scrubTouchCancelled = true
                    scrubbedTab = nil
                    return
                }
                guard TabBarScrub.isInScrubBand(y: drag.location.y, height: barHeight),
                      let index = TabBarScrub.index(
                          atX: drag.location.x, cellWidth: cellWidth, count: tabs.count,
                          rightToLeft: layoutDirection == .rightToLeft)
                else {
                    scrubbedTab = nil
                    return
                }
                if scrubbedTab != tabs[index] {
                    scrubbedTab = tabs[index]
                    // The Focus scrub's crossing haptic, same meaning.
                    barHaptic(.selection)
                }
            }
            .onEnded { value in
                // A fast flick can end without a final onChanged: judge
                // the release translation by the same lift rule.
                var cancelled = scrubTouchCancelled
                if case .second(true, let drag?) = value,
                   TabBarScrub.yieldsToModulesLift(translation: drag.translation) {
                    cancelled = true
                }
                let target = cancelled ? nil : scrubbedTab
                scrubbedTab = nil
                scrubTouchDecided = false
                scrubTouchCancelled = false
                if let target,
                   TabBarScrub.activates(scrubbed: target,
                                               selected: navigation.selectedTab) {
                    if target == .accessories {
                        store.collapse()
                        barHaptic(.selection)
                        openDock()
                    } else {
                        select(target, custom: TabBarCustomization.shared, fromScrub: true)
                    }
                }
                if scrubReleaseSuppressed {
                    // The starting button's touch-up, if it fires at
                    // all, lands with this release. A latch still set
                    // a beat later belongs to a button the finger had
                    // already left, and must not eat the next real tap.
                    let generation = scrubSuppressionGeneration
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(180))
                        if scrubSuppressionGeneration == generation {
                            scrubReleaseSuppressed = false
                        }
                    }
                }
            }
    }

    @ViewBuilder
    private func tabButton(_ tab: AppTab, cellWidth: CGFloat, badgeCounts: ModulaTabBarCounts) -> some View {
        let custom = TabBarCustomization.shared
        if tab == .accessories {
            // §1.2a: Accessories never becomes the selected tab and never
            // navigates — its tap opens the Modules Dock, the tappable
            // equivalent of the capsule's swipe-up. It is labelled like
            // every other cell; it simply never receives the pill, and
            // VoiceOver hears a button that opens the Dock, not a tab.
            Button {
                // A scrub that began here owns this release (find 411).
                if scrubReleaseSuppressed {
                    scrubReleaseSuppressed = false
                    return
                }
                store.collapse()
                barHaptic(.selection)
                openDock()
            } label: {
                tabCell(tab, selected: false, badge: .none, custom: custom, cellWidth: cellWidth)
            }
            .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
            .accessibilityLabel(tab.title)
            .accessibilityHint("Opens the Modules Dock")
            .accessibilityIdentifier("tab.\(tab.rawValue)")
        } else {
            let selected = navigation.selectedTab == tab
            let badge = ModulaTabBarBadgeKind.kind(count: badgeCounts.count(for: tab), style: custom.badgeStyle(for: tab))
            Button {
                select(tab, custom: custom)
            } label: {
                tabCell(tab, selected: selected, badge: badge, custom: custom, cellWidth: cellWidth)
            }
            .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
            .modifier(HomeAccessoriesDoor(
                enabled: tab == .home && showsAccessory,
                isOpen: app.appearance.accessoryBar.presentation == .onDemand
                    ? store.state == .tray : store.state == .accessories,
                isTray: app.appearance.accessoryBar.presentation == .onDemand,
                longPress: {
                    homeReleaseSuppressed = true
                    toggleAccessories()
                },
                toggle: { toggleAccessories() }
            ))
            .accessibilityLabel(tab.title)
            .accessibilityValue(badgeAccessibilityValue(badge))
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            .accessibilityIdentifier("tab.\(tab.rawValue)")
        }
    }

    private func toggleAccessories() {
        // The learned Home long-press, landing in the standing the
        // user chose: the tray on demand, the region in Always show.
        if app.appearance.accessoryBar.presentation == .onDemand {
            store.toggleTray()
        } else {
            store.toggleAccessories()
        }
        barHaptic(.selection)
    }

    private func badgeAccessibilityValue(_ badge: ModulaTabBarBadgeKind) -> String {
        switch badge {
        case .none: ""
        case .count(let count): "\(count) new"
        case .dot: "New"
        }
    }

    /// One cell, the same for every tab: icon over a small label, equal
    /// width, one shared baseline. Selection moves only the inner pill
    /// and the colours — no cell resizes, no label appears or disappears,
    /// no icon jumps. The old horizontal selected label consumed another
    /// tab's width and made the bar's geometry depend on selection and
    /// localisation; that is the crammed feeling, removed.
    ///
    /// The selected label is primary, not accent: a user accent on glass
    /// is not guaranteed contrast at 10 pt (the brand teal is not, in
    /// light mode). The accent carries the icon; pill + weight + colour
    /// together carry the state.
    private func tabCell(_ tab: AppTab, selected: Bool, badge: ModulaTabBarBadgeKind,
                         custom: TabBarCustomization, cellWidth: CGFloat) -> some View {
        let labelSize = ShellTabBarMetrics.labelSize(for: dynamicTypeSize)
        // Accessibility sizes on a narrow phone: five 13 pt labels cannot
        // fit, so the selected tab keeps its word and the rest are icons
        // — only there, with the label line still reserved so every icon
        // stays on one baseline, and VoiceOver names complete.
        let showsLabel = !dynamicTypeSize.isAccessibilitySize || selected || cellWidth >= 64
        let boldText = legibilityWeight == .bold
        // Find 411: where this cell stands to the scrubbing finger.
        let scrubbed = scrubbedTab == tab
        let scrubDistance: Int? = {
            guard let scrubbedTab,
                  let finger = navigation.visibleTabs.firstIndex(of: scrubbedTab),
                  let mine = navigation.visibleTabs.firstIndex(of: tab) else { return nil }
            return finger - mine
        }()
        // The user's labels choice, honoured live at last: off centres the
        // icon in the same cell at the same height — targets never shrink
        // because a label left, and VoiceOver names stay complete.
        return VStack(spacing: 2) {
            ZStack(alignment: .topTrailing) {
                tabIcon(tab, selected: selected, custom: custom)
                    // A per-tab colour the user chose wins over the neutral
                    // treatment; the label stays primary/unselected, so the
                    // word's contrast is never the tint's to spend.
                    .foregroundStyle(custom.tint(for: tab).color
                        ?? (selected ? app.appearance.liveAccent
                                     : scrubbed ? Color.primary : unselectedColor))
                    .frame(width: ShellTabBarMetrics.iconBox, height: ShellTabBarMetrics.iconBox)
                // Anchored to the icon; a badge never moves the icon or label.
                ModulaTabBarBadge(kind: badge, selected: selected)
                    .offset(x: 10, y: -6)
            }
            if custom.showLabels {
            Group {
                if showsLabel {
                    Text(tab.title)
                        .font(.system(size: labelSize,
                                      weight: selected ? (boldText ? .bold : .semibold)
                                                       : (boldText ? .semibold : .medium)))
                        .foregroundStyle(selected || scrubbed ? Color.primary : unselectedColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                } else {
                    Color.clear
                }
            }
            .frame(height: labelSize + 2)
            }
        }
        // Labels have no descenders in most tab names: one point above
        // mathematical centre is optical centre.
        .offset(y: -1)
        // Magnification is drawn, never laid out: the cell, its target
        // and its neighbours keep their exact frames (find 411).
        .scaleEffect(TabBarScrub.magnification(distance: scrubDistance,
                                                     reduceMotion: reduceMotion))
        .frame(width: cellWidth, height: barHeight)
        .background {
            ZStack {
                // The shared thumb from the segmented-control home, inset to
                // a pill inside the cell (52 pt tall at default type).
                ModulaShellTabSelectionBackground(
                    isSelected: selected,
                    namespace: selectionThumb,
                    horizontalStretch: selectionStretch
                )
                if scrubbed {
                    // The finger's pill: a rim as well as a wash, so it
                    // reads over bright media and beside the selected
                    // pill, and never by colour alone.
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(contrast == .increased ? 0.14 : 0.08))
                        .overlay(Capsule(style: .continuous)
                            .stroke(Color.primary.opacity(0.4), lineWidth: 1))
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func tabIcon(_ tab: AppTab, selected: Bool, custom: TabBarCustomization) -> some View {
        if tab == .profile {
            ProfileTabIcon(selected: selected, size: 24)
        } else {
            Image(systemName: custom.symbol(for: tab, selected: selected))
                .font(.system(size: custom.showLabels ? 20 : 22, weight: selected ? .semibold : .medium))
                .scaleEffect(selected && !reduceMotion ? 1.06 : 1.0)
        }
    }

    private func triggerSelectionStretch(from oldTab: AppTab, to newTab: AppTab) {
        guard !reduceMotion, oldTab != newTab else { return }
        let tabs = navigation.visibleTabs
        let distance: Int
        if let fromIdx = tabs.firstIndex(of: oldTab), let toIdx = tabs.firstIndex(of: newTab) {
            distance = abs(toIdx - fromIdx)
        } else {
            distance = 1
        }
        let peakStretch: CGFloat = min(1.12 + CGFloat(max(distance - 1, 0)) * 0.04, 1.22)
        selectionStretchTask?.cancel()
        withAnimation(.spring(response: 0.15, dampingFraction: 0.65)) {
            selectionStretch = peakStretch
        }
        selectionStretchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(105))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.68)) {
                selectionStretch = 1.0
            }
        }
    }

    /// Tab selection with the reselect semantics PR #477 fixed, shared with
    /// the system path: re-tapping the selected tab pops to root / scrolls
    /// to top / refreshes per Settings › Custom navigation › Reselect.
    /// `.refresh` needs RootView's rebuild token, which this bar does not
    /// own; it falls back to scroll-to-top, as the previous custom bar did.
    /// The user's tab-haptics choice is honoured here (v2): one selection
    /// haptic when a tap actually navigates or reselects, nothing when
    /// the chosen reselect is "nothing".
    private func select(_ tab: AppTab, custom: TabBarCustomization, fromScrub: Bool = false) {
        // The release after a Home long-press is the accessories door closing
        // its own gesture, not a tap: it must not reselect or pop Home.
        if tab == .home, homeReleaseSuppressed {
            homeReleaseSuppressed = false
            return
        }
        // The release after a scrub is the scrub closing its own
        // gesture, not a tap on the tab it began on (find 411). The
        // scrub's own landing comes through with fromScrub set.
        if !fromScrub, scrubReleaseSuppressed {
            scrubReleaseSuppressed = false
            return
        }
        store.collapse()
        if navigation.selectedTab == tab {
            if !navigation.path(for: tab).isEmpty {
                if custom.reselect != .nothing {
                    navigation.binding(for: tab).wrappedValue = []
                    barHaptic(.selection)
                }
            } else if custom.reselect == .scrollToTop || custom.reselect == .refresh {
                ModulaTabReselect.post(tab)
                barHaptic(.selection)
            }
        } else {
            navigation.select(tab)
            barHaptic(.selection)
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

    // MARK: Identity circle (DESIGN §2.1)

    /// A person, not a sixth tab: its own circular glass button, the
    /// identity image centred with visible air around it, the Focus dot
    /// on the image, and no chevron — a chevron adds no information a
    /// person-shaped button does not already carry, and at the screen
    /// edge it read as a third control. Tap opens the identity surface
    /// (Dec 9, not relitigated); the swipe up that BEGINS here opens the
    /// panel; the long-press goes straight to Focus by default (v2 —
    /// Focus stops being two gestures deep), or to the panel, or off, as
    /// the user chose in Custom navigation. All three live on this circle
    /// alone, disjoint from the capsule's summon drag (§3 origin rule),
    /// and sideways cycling stays refused: switching who you are acting
    /// as is always a panel and a tap.
    private func identityButton(diameter: CGFloat) -> some View {
        ZStack {
            capsuleAvatar(size: ShellTabBarMetrics.identityImage)
            focusDot
                // Centre on the image's lower-right 45° point, inside the
                // button — never clipped by the screen edge.
                .offset(x: ShellTabBarMetrics.identityImage * 0.354,
                        y: ShellTabBarMetrics.identityImage * 0.354)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .onTapGesture {
            store.collapse()
            navigation.select(.profile)
        }
        .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 10) {
            switch app.appearance.accessoryBar.identityLongPress {
            case .focus: store.openFocus()
            case .panel: store.openPanel()
            case .off: break
            }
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
        .modulaGlass(in: Circle(), interactive: true, neverClear: true)
        .overlay {
            let isIdentitySelected = navigation.selectedTab == .profile
            Circle()
                .strokeBorder(
                    isIdentitySelected
                        ? AnyShapeStyle(app.appearance.liveAccent.opacity(0.85))
                        : AnyShapeStyle(LinearGradient(
                            colors: scheme == .dark
                                ? [Color.white.opacity(contrast == .increased ? 0.34 : 0.22), Color.white.opacity(0.06)]
                                : [Color.white.opacity(0.90), Color.black.opacity(contrast == .increased ? 0.16 : 0.08)],
                            startPoint: .top,
                            endPoint: .bottom
                        )),
                    lineWidth: isIdentitySelected ? 1.75 : 0.75
                )
                .allowsHitTesting(false)
        }
        .shadow(
            color: Color.black.opacity(scheme == .dark ? 0.32 : 0.10),
            radius: 16,
            x: 0,
            y: 6
        )
        .modifier(ExpandableBarMorphID(id: "tab-bar-identity", active: !reduceMotion, namespace: glassMorph))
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
        // Both named actions whatever the long-press choice is: turning a
        // gesture off never strands Focus or the panel.
        .accessibilityAction(named: "Open Focus") {
            store.openFocus()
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

    /// The shared identity image (IdentityImageView), one resolution.
    private func capsuleAvatar(size: CGFloat) -> some View {
        IdentityImageView(actingName: store.actingIdentityName,
                          actingAvatarURL: store.actingIdentityAvatarURL,
                          size: size)
    }

    /// The Focus dot: the person's effective Focus, shape-coded (§§2.1, 4.3),
    /// never colour alone. Its ring is material, not a hard
    /// `systemBackground` disc — on clear glass over a photo that read as
    /// a punched hole.
    private var focusDot: some View {
        ZStack {
            Circle()
                .fill(.regularMaterial)
                .frame(width: 13, height: 13)
            Image(systemName: effectiveFocus.symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(effectiveFocus.tint)
        }
        .accessibilityHidden(true)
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
            if showsSpacesGlyph {
                Button {
                    store.toggleSpaces()
                    barHaptic(.selection)
                } label: {
                    HStack(spacing: ModulaSpacing.sm) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Spaces")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            if let activeName = app.profileAssemblies.activeSummary?.name {
                                Text(activeName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Switch space")
                .accessibilityIdentifier("tabbar.panel.spaces")
            }
            DimonWalletPanelRow(accountId: app.auth.account?.accountId) {
                store.collapse()
                showsDimonWallet = true
            }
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
                    capsuleAvatar(size: 44)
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
        // Swipe down on the header closes the panel whole (v2). Not at
        // AX3+, where the panel scrolls internally and the header is
        // inside that scroll: there, content scrolls and outside tap /
        // Escape close, rather than one drag meaning two things.
        .modifier(PanelHeaderSwipeDown(enabled: dynamicTypeSize < .accessibility3) {
            store.collapse()
        })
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
            // Only what acting-as can really hold: a bot row tried to
            // resolve an empty handle, and an unknown kind is not
            // offered on a guess.
            let identities = app.identities.identities.filter(\.isActableIdentity)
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
                            detail: "@\(identity.handle) · You",
                            shape: .circle, handle: identity.handle,
                            isCurrent: acting.actingActorId == nil
                        ) {
                            acting.setActingAsPrimary()
                            store.collapse()
                        }
                    } else {
                        identityRow(
                            name: identity.displayName,
                            detail: switcherDetail(for: identity),
                            shape: switcherPresentation(for: identity).markShape,
                            handle: identity.handle,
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
                        detail: "@\(page.handle) · \(PageCategory.label(for: page.category)) page · \(page.accessLabel)",
                        // The pages list carries no underlying kind, so
                        // the page seal stands rather than a guessed
                        // cluster.
                        shape: .seal, handle: page.handle,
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
    private func switcherPresentation(for identity: OwnedIdentity) -> IdentityPresentation {
        .resolve(rawKind: identity.kind,
                 pageCategory: app.actingActor.pageAccess(actorId: identity.actorId)?.category,
                 isPrimary: identity.isPrimary)
    }

    private func switcherDetail(for identity: OwnedIdentity) -> String {
        if let page = app.actingActor.pageAccess(actorId: identity.actorId) {
            return "@\(identity.handle) · \(switcherPresentation(for: identity).kindLabel) · \(page.accessLabel)"
        }
        return "@\(identity.handle) · \(identity.presentation.kindLabel) · Owner"
    }

    private func identityRow(name: String, detail: String, shape: IdentityMarkShape = .circle,
                             handle: String = "", isCurrent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.sm) {
                IdentityMarkView(shape: shape, name: name, handle: handle, size: 32)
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
                        barHaptic(.selection)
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
                        barHaptic(.selection)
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
                // The shared sound fence adopts the state the server
                // just confirmed, so Invisible quiets every Moliboo
                // cue now, not at the next account load.
                MolibooSoundFenceSession.shared.adoptConfirmedFocus(
                    focusSession.focus, accountID: app.auth.account?.accountId)
                // Selection haptic on the confirmed change only
                // (DESIGN §4.1): after the server confirmed, so a
                // failed apply — menu stays open — stays silent.
                barHaptic(.selection)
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
                barHaptic(.selection)
                dndOptionsOpen = false
                store.collapse()
            }
        }
    }
}


// MARK: - Unified Tab Bar Gesture Arbiter

private enum TabBarArbiterPhase: Equatable {
    case idle
    case pending(startSlot: Int, startLocal: CGPoint, startGlobal: CGPoint)
    case horizontalScrub
    case verticalPullUp(isIdentity: Bool, startGlobalY: CGFloat)
    case longPressed
}

/// Single UIKit gesture recognizer bridged via UIGestureRecognizerRepresentable
/// so touch-down lens lift, horizontal Liquid Glass scrubbing, interactive
/// vertical pull-up, and 0.45 s long-press never fight stacked SwiftUI gestures.
private struct TabBarGestureArbiter: UIGestureRecognizerRepresentable {
    var onBegan: (_ local: CGPoint, _ global: CGPoint) -> Void
    var onMoved: (_ local: CGPoint, _ global: CGPoint, _ velocity: CGPoint) -> Void
    var onLongPress: (_ local: CGPoint) -> Void
    var onEnded: (_ local: CGPoint, _ global: CGPoint, _ velocity: CGPoint) -> Void
    var onCancelled: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UITabBarArbiterGestureRecognizer {
        let gr = UITabBarArbiterGestureRecognizer()
        gr.cancelsTouchesInView = true
        gr.delaysTouchesBegan = false
        gr.delaysTouchesEnded = false
        gr.delegate = context.coordinator
        wire(gr)
        return gr
    }

    func updateUIGestureRecognizer(_ recognizer: UITabBarArbiterGestureRecognizer, context: Context) {
        wire(recognizer)
    }

    private func wire(_ gr: UITabBarArbiterGestureRecognizer) {
        gr.onBegan = onBegan
        gr.onMoved = onMoved
        gr.onLongPress = onLongPress
        gr.onEnded = onEnded
        gr.onCancelled = onCancelled
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // Block underlying scroll views and pan gestures from stealing a tap,
            // horizontal scrub, or upward swipe started on the tab bar.
            return false
        }
    }
}

private final class UITabBarArbiterGestureRecognizer: UIGestureRecognizer {
    var onBegan: ((_ local: CGPoint, _ global: CGPoint) -> Void)?
    var onMoved: ((_ local: CGPoint, _ global: CGPoint, _ velocity: CGPoint) -> Void)?
    var onLongPress: ((_ local: CGPoint) -> Void)?
    var onEnded: ((_ local: CGPoint, _ global: CGPoint, _ velocity: CGPoint) -> Void)?
    var onCancelled: (() -> Void)?

    private var trackedTouch: UITouch?
    private var startLocal: CGPoint = .zero
    private var lastLocal: CGPoint = .zero
    private var lastTime: TimeInterval = 0
    private var smoothedVelocity: CGPoint = .zero
    private var longPressTimer: Timer?
    private var movedPastSlop = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard trackedTouch == nil, let touch = touches.first, let view else { return }
        let local = touch.location(in: view)
        let global = touch.location(in: nil)
        // Stay clear of the bottom home-indicator edge
        let screenHeight = view.window?.bounds.height ?? UIScreen.main.bounds.height
        if global.y > screenHeight - 8 {
            state = .failed
            return
        }
        trackedTouch = touch
        startLocal = local
        lastLocal = local
        lastTime = touch.timestamp
        smoothedVelocity = .zero
        movedPastSlop = false
        state = .began
        onBegan?(local, global)

        longPressTimer?.invalidate()
        longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.trackedTouch != nil, !self.movedPastSlop else { return }
                self.onLongPress?(self.lastLocal)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let touch = trackedTouch, touches.contains(touch), let view else { return }
        let local = touch.location(in: view)
        let global = touch.location(in: nil)
        let dt = max(touch.timestamp - lastTime, 0.004)
        let vx = (local.x - lastLocal.x) / dt
        let vy = (local.y - lastLocal.y) / dt
        smoothedVelocity = CGPoint(
            x: smoothedVelocity.x * 0.45 + vx * 0.55,
            y: smoothedVelocity.y * 0.45 + vy * 0.55
        )
        if !movedPastSlop && hypot(local.x - startLocal.x, local.y - startLocal.y) >= 8 {
            movedPastSlop = true
            longPressTimer?.invalidate()
            longPressTimer = nil
        }
        lastLocal = local
        lastTime = touch.timestamp
        state = .changed
        onMoved?(local, global, smoothedVelocity)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let touch = trackedTouch, touches.contains(touch), let view else { return }
        let local = touch.location(in: view)
        let global = touch.location(in: nil)
        let vel = smoothedVelocity
        cleanup()
        state = .ended
        onEnded?(local, global, vel)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        cleanup()
        state = .cancelled
        onCancelled?()
    }

    override func reset() {
        super.reset()
        cleanup()
    }

    private func cleanup() {
        longPressTimer?.invalidate()
        longPressTimer = nil
        trackedTouch = nil
        movedPastSlop = false
        smoothedVelocity = .zero
    }
}
