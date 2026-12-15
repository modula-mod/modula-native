import Observation
import SwiftUI

// MARK: - Spatial navigation (Gesture Navigation System)
//
// Home is the anchor. Sidebar (from the left), Profile (from the right) and the Modules Dock
// (up from the in-app bottom bar) are temporary layers over it, never separate roots.
// This coordinator is the single owner of which layer is up, so only one primary sheet is
// ever open, every gesture has a button equivalent, and views never attach their own
// competing swipe handlers. Pure state + math: views read it and feed it drag values.

/// The panel doctrine, in every build (Andrei, 2026-12-12): Modules is a
/// full-body panel up from the bottom, Search a full-body panel down from
/// the top, and identity a full-body panel from the right — in Release
/// exactly as in Debug, never detented sheets or pushes by default.
/// The Settings switch remains the person's own choice: only an explicit
/// stored off turns gesture navigation off, an untouched switch is on.
enum SpatialNavigationFeature {
    static let enabledKey = "dev.spatialNavigation.enabled"

    /// Value used when the switch was never touched (Settings binds to the same key).
    static var defaultValue: Bool { true }

    static func enabled(defaults: UserDefaults = .standard) -> Bool {
        if ProcessInfo.processInfo.arguments.contains("--spatial-navigation-disabled") { return false }
        return defaults.object(forKey: enabledKey) as? Bool ?? defaultValue
    }
}

/// Whose profile the right-hand sheet shows.
struct SpatialProfileTarget: Hashable, Sendable {
    /// `nil` = the signed-in account (`.me`), unless
    /// `actingUnavailable` says an acting identity exists whose handle
    /// could not be resolved -- that panel says so, with a retry, and
    /// never silently shows the main account instead.
    var userID: String?
    var section: ProfileSection = .overview
    var actingUnavailable = false

    static let me = SpatialProfileTarget(userID: nil)
    static let actingUnavailableTarget = SpatialProfileTarget(userID: nil, actingUnavailable: true)

    /// Who the identity panel opens for the person themselves (Andrei,
    /// 2026-12-14: "when acting with another identity it should open
    /// the acting one"). No acting context is the primary identity;
    /// an acting context is that identity by its own handle, whatever
    /// its kind; an acting context with no resolvable handle is the
    /// honest unavailable target, never `.me`.
    static func current(actingActorID: String?, actingHandle: String?) -> SpatialProfileTarget {
        guard let actingActorID, !actingActorID.isEmpty else { return .me }
        guard let handle = actingHandle?.trimmingCharacters(in: .whitespaces),
              !handle.isEmpty else { return .actingUnavailableTarget }
        return SpatialProfileTarget(userID: handle)
    }

    var route: AppRoute {
        if let userID { return .profile(userID, section) }
        return .me(section)
    }

    /// Profile routes that open as the sheet. Edit and people lists stay pushed tasks.
    static func from(_ route: AppRoute) -> SpatialProfileTarget? {
        switch route {
        case .me(let section) where Self.sheetSections.contains(section):
            SpatialProfileTarget(userID: nil, section: section)
        case .profile(let id, let section) where Self.sheetSections.contains(section):
            SpatialProfileTarget(userID: id, section: section)
        default:
            nil
        }
    }

    static let sheetSections: Set<ProfileSection> = [.overview, .posts, .modules]
}

/// Modules Dock presentation: closed, or the full-body panel. There is no
/// in-between state — the dock covers the whole screen (Andrei, 2026-12-06),
/// so the old half / expanded detents are gone.
enum SpatialDockState: Int, CaseIterable, Comparable, Sendable {
    case collapsed, open
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The one primary layer allowed over Home at a time.
enum SpatialSheet: Hashable, Sendable {
    case sidebar
    case profile(SpatialProfileTarget)
    case dock(SpatialDockState)
    /// Search is a full-body panel (no detents): open or not, nothing in between.
    case search

    enum Kind: Hashable, Sendable { case sidebar, profile, dock, search }

    var kind: Kind {
        switch self {
        case .sidebar: .sidebar
        case .profile: .profile
        case .dock: .dock
        case .search: .search
        }
    }
}

/// Where a drag started, for arbitration.
enum SpatialDragOrigin: Hashable, Sendable {
    case leadingEdge
    case trailingEdge
    case bottomBar
}

/// One bounded window in a physical screen edge that a content
/// control owns -- today the Product Hub's district notch, cut into
/// the edge itself. The shell's activation strip on that side is
/// built as the segments either side of the window, so inside it the
/// control is the only claimant and everywhere else the edge swipe
/// behaves precisely as before. Measured, never assumed: the control
/// registers its real global span, the strip measures its own frame,
/// and the hole is the difference.
struct SpatialEdgeNotchWindow: Equatable, Sendable {
    enum Side: Equatable, Sendable { case left, right }
    struct Segment: Equatable, Identifiable {
        let top: CGFloat
        let height: CGFloat
        var id: CGFloat { top }
    }
    /// Whose window it is, so one screen leaving can never clear
    /// another screen's.
    let owner: String
    let side: Side
    let minY: CGFloat
    let maxY: CGFloat

    /// The pieces of an edge strip that stay the shell's: the whole
    /// strip, unless a notch window on this side overlaps it, and
    /// then what is above and below the window. Never a segment of
    /// no height, never a hole on the other side.
    static func segments(stripFrame: CGRect, side: Side,
                         window: SpatialEdgeNotchWindow?) -> [Segment] {
        guard stripFrame.height > 0 else { return [] }
        let whole = [Segment(top: 0, height: stripFrame.height)]
        guard let window, window.side == side else { return whole }
        let holeTop = min(max(window.minY - stripFrame.minY, 0), stripFrame.height)
        let holeBottom = min(max(window.maxY - stripFrame.minY, 0), stripFrame.height)
        guard holeBottom > holeTop else { return whole }
        var segments: [Segment] = []
        if holeTop > 0 { segments.append(Segment(top: 0, height: holeTop)) }
        if holeBottom < stripFrame.height {
            segments.append(Segment(top: holeBottom, height: stripFrame.height - holeBottom))
        }
        return segments
    }
}

/// A shell edge activation strip, minus any notch window cut into
/// that edge. Segments are real views with the real gesture, not a
/// hit-test shape with a hole in it, so what yields is exactly what
/// is not built.
struct SpatialEdgeActivationStrip<EdgeGesture: Gesture>: View {
    let width: CGFloat
    let side: SpatialEdgeNotchWindow.Side
    let window: SpatialEdgeNotchWindow?
    let gesture: () -> EdgeGesture

    var body: some View {
        // GeometryReader, never @State + onGeometryChange: the reader's
        // size is its proposal, so the fixed-height segments inside can
        // never feed back into the measured frame (2026-12-12 launch
        // watchdog: the stateful version re-laid the shell out forever).
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.clear.allowsHitTesting(false)
                ForEach(SpatialEdgeNotchWindow.segments(
                    stripFrame: proxy.frame(in: .global), side: side, window: window)) { segment in
                    Color.clear
                        .frame(width: width, height: segment.height)
                        .contentShape(Rectangle())
                        .offset(y: segment.top)
                        .highPriorityGesture(gesture())
                }
            }
        }
        .frame(width: width)
        .accessibilityHidden(true)
    }
}

/// Last change, so views can animate a replace (e.g. Dock → Profile) as close-then-open.
struct SpatialTransition: Equatable, Sendable {
    var from: SpatialSheet?
    var to: SpatialSheet?
    var replaced: Bool { from != nil && to != nil && from?.kind != to?.kind }
}

@MainActor @Observable
final class SpatialNavigationCoordinator {
    /// The open layer; `nil` = Home (or whichever tab) with nothing over it.
    private(set) var activeSheet: SpatialSheet? {
        didSet {
            guard oldValue != activeSheet else { return }
            // Instruments: one event per layer change (sidebar / profile / dock / search) to line up with hitches.
            ModulaSignpost.event("SpatialSheet", "\(String(describing: oldValue)) → \(String(describing: activeSheet))")
            lastTransition = SpatialTransition(from: oldValue, to: activeSheet)
            sheetPath = []
            onTransition?(oldValue, activeSheet)
        }
    }
    private(set) var lastTransition = SpatialTransition(from: nil, to: nil)
    /// Screens pushed from inside the profile sheet stay inside it (own back stack).
    var sheetPath: [AppRoute] = []
    /// Live upward drag on the bottom bar (negative = finger moving up) so the dock tracks the
    /// finger before it settles. Nil means no finger is tracking: 0 is a real
    /// tracked position (the finger came back to where it started), and the
    /// layer must never settle the panel while that finger is still down.
    var liveDockDrag: CGFloat?
    /// The summon drag's release velocity (pt/s, positive = finger moving
    /// down), left here for the dock layer to consume once: a flicked panel
    /// settles at the finger's speed, a tapped one at the panel spring's.
    var dockReleaseVelocity: CGFloat = 0
    /// Called on every change (NavigationCoordinator mirrors the sidebar freeze flags).
    @ObservationIgnored var onTransition: (@MainActor (SpatialSheet?, SpatialSheet?) -> Void)?
    /// Global frames of inner horizontal galleries / module surfaces that own horizontal drags.
    /// Not observed: written from geometry callbacks while scrolling.
    @ObservationIgnored private(set) var exclusionRegions: [String: CGRect] = [:]
    /// The one notch window currently cut into an edge, if any.
    /// Observed, unlike the exclusions: the strip on that side must
    /// rebuild around it, and rebuild whole when it goes.
    private(set) var edgeNotchWindow: SpatialEdgeNotchWindow?

    // MARK: Queries

    var isHome: Bool { activeSheet == nil }
    var isSidebarOpen: Bool { activeSheet == .sidebar }
    var isProfileOpen: Bool { activeSheet?.kind == .profile }
    var profileTarget: SpatialProfileTarget? {
        if case .profile(let target) = activeSheet { return target }
        return nil
    }
    var dockState: SpatialDockState {
        if case .dock(let state) = activeSheet { return state }
        return .collapsed
    }
    var isDockOpen: Bool { dockState != .collapsed }
    var isSearchOpen: Bool { activeSheet?.kind == .search }
    /// Bumped every time Search is (re-)opened so the panel refocuses its field
    /// even when it was already open (opening while open is a no-op plus focus).
    private(set) var searchFocusToken = 0

    // MARK: Transitions (one primary sheet at a time)

    /// Opens `sheet`, replacing whatever was up. Opening Profile while the Dock is open closes
    /// the Dock first: there is never more than one value, so that's structural.
    func open(_ sheet: SpatialSheet) {
        if case .dock(.collapsed) = sheet { close(); return }
        activeSheet = sheet
    }

    func openSidebar() { open(.sidebar) }
    func openProfile(_ target: SpatialProfileTarget = .me) { open(.profile(target)) }
    /// Opens the Modules Dock full-body over the current screen.
    func openDock() { open(.dock(.open)) }

    /// Opens Search over the current route (never a push, never a tab switch).
    /// The panel is full body, so opening always lands focused; opening while
    /// open refocuses the field instead of stacking a second layer (Search over
    /// Search replaces).
    func openSearch() {
        searchFocusToken &+= 1
        open(.search)
    }

    /// Closes only the search layer (a stale close can't dismiss a newer sheet).
    func closeSearch() { close(.search) }

    func toggleSearch() { isSearchOpen ? closeSearch() : openSearch() }

    /// Opens the dock full-body, or dismisses it (collapsed). Opening replaces
    /// any other layer, like every spatial surface.
    func setDock(_ state: SpatialDockState) {
        if state == .collapsed {
            if activeSheet?.kind == .dock { close() }
            return
        }
        open(.dock(state))
    }

    func toggleSidebar() { isSidebarOpen ? close() : openSidebar() }

    /// Back to Home.
    func close() { activeSheet = nil }

    /// Closes only if `kind` is the open layer (stale gesture ends can't close a newer sheet).
    func close(_ kind: SpatialSheet.Kind) {
        if activeSheet?.kind == kind { close() }
    }

    /// Back inside the profile sheet: pops its stack, or dismisses at the root.
    func back() {
        if isProfileOpen, !sheetPath.isEmpty { sheetPath.removeLast(); return }
        close()
    }

    func pushInSheet(_ route: AppRoute) {
        guard isProfileOpen else { return }
        if sheetPath.last == route { return }
        if route == profileTarget?.route, sheetPath.isEmpty { return }
        sheetPath.append(route)
    }

    // MARK: Gesture arbitration

    func setEdgeNotchWindow(_ window: SpatialEdgeNotchWindow) {
        if edgeNotchWindow != window { edgeNotchWindow = window }
    }

    func clearEdgeNotchWindow(owner: String) {
        if edgeNotchWindow?.owner == owner { edgeNotchWindow = nil }
    }

    func setExclusion(_ id: String, frame: CGRect?) {
        if let frame, !frame.isEmpty { exclusionRegions[id] = frame } else { exclusionRegions[id] = nil }
    }

    /// True when a drag starting at `point` (global) belongs to an inner gallery or module.
    func isExcluded(_ point: CGPoint) -> Bool {
        exclusionRegions.values.contains { $0.contains(point) }
    }

    /// Whether a drag from `origin` may start a layer. Inner galleries win; nothing opens over
    /// a system sheet; edge opens only happen with nothing else up and on a stack root (the
    /// leading edge on a pushed screen belongs to the system Back gesture).
    func canBegin(
        from origin: SpatialDragOrigin,
        at point: CGPoint,
        isAtStackRoot: Bool,
        systemSheetPresented: Bool,
        enabled: Bool
    ) -> Bool {
        guard !systemSheetPresented, !isExcluded(point) else { return false }
        switch origin {
        case .leadingEdge:
            return isHome && isAtStackRoot
        case .trailingEdge:
            return enabled && isHome && isAtStackRoot
        case .bottomBar:
            return enabled && (isHome || activeSheet?.kind == .dock)
        }
    }

    // MARK: Summon math
    //
    // Identity used to carry its own horizontal progress and predicted-end
    // settle here. It is a FullBodyPanel now, so the one shared
    // FullBodyPanelMath below owns every edge, trailing included.

    /// Converts the bottom-bar summon drag into dock progress: 0 while the
    /// finger is at rest, 1 once it has travelled the panel interaction
    /// distance (`FullBodyPanelMath.interactionDistance`, passed as
    /// `container` — a focus change, not a full-screen slab, so the finger
    /// never has to cross the whole phone). The release decision itself is
    /// the shared `settlesOpen` rule — open or closed, nothing between.
    nonisolated static func dockDragProgress(translation: CGFloat, container: CGFloat) -> CGFloat {
        guard container > 0 else { return 0 }
        return min(max(-translation / container, 0), 1)
    }
}

// MARK: - Modules Dock geometry

/// The Modules Dock is full body at every progress (Andrei, 2026-12-06 and
/// 2026-12-11): the frosted backdrop covers the whole screen from the first
/// frame and only its opacity changes. Progress never moves or resizes a
/// rectangle, so there is no leading edge, inset or detent to read as a sheet.
enum SpatialDockGeometry {
    static func panelRect(containerWidth: CGFloat, containerHeight: CGFloat, progress: CGFloat) -> CGRect {
        _ = progress
        return CGRect(x: 0, y: 0, width: containerWidth, height: containerHeight)
    }
}

// MARK: - Full-body panel math (Modules up, Search down)

/// Which screen edge a full-body panel's content arrives from: Modules
/// rises from the bottom, Search descends from the top (Andrei, 2026-12-06),
/// the sidebar comes in from the left (2026-12-11, the whole sidebar redone
/// the same blurry full-body way), and identity from the right (2026-12-13:
/// Andrei filmed it sliding in as an opaque slab over a sharp Home while
/// every other panel frosted the app in place). One math for all four,
/// mirrored — the feel must be identical whichever edge it is.
enum FullBodyPanelEdge: Sendable {
    case bottom, top, leading, trailing

    /// The sidebar and identity travel and drag along x; Modules and
    /// Search along y.
    var isHorizontal: Bool { self == .leading || self == .trailing }

    /// Sign of a translation (or velocity) along the panel's axis that
    /// moves towards closed: down for Modules and right for identity are
    /// positive, up for Search and left for the sidebar negative. Every
    /// mirrored rule below reads this one sign instead of testing a
    /// single edge, which is exactly how a naive `.trailing` case would
    /// have moved and dismissed the wrong way.
    var towardClosedSign: CGFloat {
        switch self {
        case .bottom, .trailing: 1
        case .top, .leading: -1
        }
    }
}

/// Pure drag / settle / focus math for the full-body panels. Progress is
/// the single number everything reads: 0 = the app sharp and alone, 1 = the
/// app frosted in place behind a sharp panel, a little over 1 while a
/// dismiss drag rubber-bands past settled. The backdrop is always the whole
/// screen; progress only cross-fades one system material and moves / fades /
/// sharpens the content over it. The app behind never scales, shifts or
/// reflows — the current place goes out of focus, it is not pushed away.
enum FullBodyPanelMath {
    /// A release faster than this (pt/s, either way) is a flick and wins over
    /// distance: a short fast swipe dismisses, a long slow drag let go
    /// gently can still come back.
    static let flickVelocity: CGFloat = 450
    /// Slow-drag distance rules, with hysteresis, as fractions of
    /// `interactionDistance`: dragging a settled panel more than 28 % of
    /// that distance out dismisses it, a summon drag past 22 % opens it.
    static let dismissProgress: CGFloat = 0.72
    static let openProgress: CGFloat = 0.22
    /// How far the content itself travels while it comes into focus. Modest
    /// on purpose: direction is legible, but no slab crosses the screen and
    /// no hard edge ever crosses sharp UI.
    static let contentTravel: CGFloat = 64
    /// Content blur at progress 0, gone at 1. Small and transition-only
    /// (radius 0 at rest); the expensive full-screen frosting behind it is
    /// a system material, never a SwiftUI blur over the app hierarchy.
    static let maxContentBlur: CGFloat = 8
    /// Rubber band past the settled edge never gives more than this.
    static let rubberBandLimit: CGFloat = 48
    /// A travelling surface's leading corners at full morph (Andrei,
    /// 2026-12-13 22:24: "when opening the profile ( swipe right ) I want
    /// to open nicely, some rounded corners, more nicer effect"). Close
    /// to the phone's own corner, so the page reads as a second screen
    /// sliding over the first, never as a card or a sheet detent.
    static let surfaceCornerRadius: CGFloat = 38
    /// How far a travelling surface pulls in from the top and bottom
    /// while it is in flight, melting back to full bleed as it settles.
    /// Clip only -- the page inside never re-lays itself out.
    static let surfaceVerticalInset: CGFloat = 10
    /// The last fraction of travel over which corners and inset melt
    /// away. Short enough that the corners are plainly there for almost
    /// the whole journey, long enough that they never pop off at rest.
    static let surfaceMorphSpan: CGFloat = 0.22

    static func clamped(_ progress: CGFloat) -> CGFloat { min(max(progress, 0), 1) }

    /// Finger distance that maps to the whole focus change. Shorter than
    /// the screen — the panel is not a slab being hauled its own height —
    /// but long enough that blur, tint and content track the finger with
    /// room to change your mind. Bounded so iPad and landscape feel alike.
    static func interactionDistance(containerHeight: CGFloat) -> CGFloat {
        interactionDistance(container: containerHeight)
    }

    /// The same distance along whichever axis the panel travels: the
    /// sidebar passes its width, Modules and Search their height.
    static func interactionDistance(container: CGFloat) -> CGFloat {
        min(360, max(220, container * 0.42))
    }

    /// Content offset from its settled place, along the panel's axis:
    /// Modules a little below, Search a little above, the sidebar a little
    /// to the left, identity a little to the right, exactly settled at 1.
    /// Progress over 1 (rubber band) carries it a few points past settled.
    static func contentOffset(progress: CGFloat, edge: FullBodyPanelEdge) -> CGFloat {
        (1 - max(progress, 0)) * contentTravel * edge.towardClosedSign
    }

    /// Progress while an edge summon drag tracks the finger, anchored at
    /// the gesture's minimum distance so the frosting starts from nothing
    /// under the finger. `translation` is along the panel's axis, so
    /// identity summoned leftwards is the exact mirror of the sidebar
    /// summoned rightwards; a finger that comes back to where it started
    /// is honestly 0, which is what makes the summon cancellable.
    static func summonProgress(translation: CGFloat, distance: CGFloat,
                               edge: FullBodyPanelEdge,
                               minimumDistance: CGFloat = 8) -> CGFloat {
        guard distance > 0 else { return 0 }
        let towardOpen = -translation * edge.towardClosedSign
        return clamped((towardOpen - minimumDistance) / distance)
    }

    /// The full-screen frosted material, cross-faded over the sharp app:
    /// opacity is what ramps the blur, so the GPU composites one material
    /// layer instead of re-rasterising the app at a new radius every frame.
    static func backdropOpacity(progress: CGFloat) -> Double { Double(clamped(progress)) }

    static func contentOpacity(progress: CGFloat) -> Double { Double(clamped(progress)) }

    static func contentBlurRadius(progress: CGFloat) -> CGFloat {
        maxContentBlur * (1 - clamped(progress))
    }

    // MARK: Travelling surface (identity)
    //
    // The frost-in-place crossfade above is right for menus -- the
    // sidebar, Modules, Search -- where plain rows coming into focus
    // over a blurred app is the reference Andrei pointed at. Filmed on
    // identity (2026-12-13, build 11c2d52f) the same maths was a double
    // exposure: a cover, a name and a grid of cards at half opacity,
    // 32 pt from home, with Home's own text still sharp through them,
    // because content opacity and backdrop opacity ramped together and
    // the page painted no surface of its own. A page is not a menu. So
    // a horizontal panel may instead travel as one opaque surface: the
    // same one progress, the same drag, settle and cancel rules, but
    // the surface itself crosses the screen with the finger, its
    // leading corners rounded in flight and melting to full bleed as
    // it lands, the app behind frosting and dimming in place. Content
    // opacity is 1 at every progress, so ghost text is impossible by
    // construction, not by tuning. Mirrored for the leading edge, so
    // the sidebar can take it the day Andrei asks; today it keeps the
    // blurry in-place treatment he asked for by name.

    /// Finger distance for a travelling surface: its own width, so the
    /// leading edge stays under the finger one for one, summon and
    /// dismiss alike -- the interactive-pop feel, not a focus change
    /// mapped over a shorter distance.
    static func surfaceInteractionDistance(container: CGFloat) -> CGFloat {
        max(container, 1)
    }

    /// Surface offset from settled, along the panel's axis: a whole
    /// container out at 0, exactly settled at 1, and clamped there --
    /// a spring's overshoot or a rubber-banded over-drag must never
    /// pull the surface past settled and open a gap at its own edge.
    static func surfaceOffset(progress: CGFloat, edge: FullBodyPanelEdge,
                              container: CGFloat) -> CGFloat {
        (1 - clamped(progress)) * max(container, 0) * edge.towardClosedSign
    }

    /// 1 in flight, 0 settled: how much of the corner-and-inset morph
    /// is on. Full until the last `surfaceMorphSpan` of travel, then a
    /// smoothstep to nothing, so the melt has no kink at either end.
    static func surfaceMorph(progress: CGFloat) -> CGFloat {
        let remaining = min(max((1 - clamped(progress)) / surfaceMorphSpan, 0), 1)
        return remaining * remaining * (3 - 2 * remaining)
    }

    static func surfaceCornerRadius(progress: CGFloat) -> CGFloat {
        surfaceCornerRadius * surfaceMorph(progress: progress)
    }

    static func surfaceVerticalInset(progress: CGFloat) -> CGFloat {
        surfaceVerticalInset * surfaceMorph(progress: progress)
    }

    /// The travelling surface is opaque at every progress. Named, and
    /// held by a test, because the filmed fault was exactly this number
    /// ramping with the backdrop's.
    static func surfaceOpacity(progress: CGFloat) -> Double { 1 }

    /// Frost over the app behind a travelling surface: ahead of the
    /// surface, so Home is already soft where it is still visible,
    /// and full well before the surface lands.
    static func surfaceBackdropOpacity(progress: CGFloat) -> Double {
        Double(min(clamped(progress) * 1.6, 1))
    }

    /// Depth dim over that frost, so the surface's shadow has something
    /// to fall on and an opaque Reduce Transparency backdrop still
    /// reads as behind the page, not as the page.
    static func surfaceDimOpacity(progress: CGFloat) -> Double {
        0.22 * Double(clamped(progress))
    }

    /// Shadow strength follows the morph: a settled full-bleed page
    /// casts nothing, a page in flight floats.
    static func surfaceShadowOpacity(progress: CGFloat) -> Double {
        0.35 * Double(surfaceMorph(progress: progress))
    }

    /// Resistance past the settled edge: the first points give almost
    /// freely, then it stiffens, and it never reaches `rubberBandLimit`.
    /// 30 pt of finger gives ~10 pt of panel, 120 pt gives 24.
    static func rubberBandedOvershoot(_ overshoot: CGFloat) -> CGFloat {
        guard overshoot > 0 else { return 0 }
        return rubberBandLimit * overshoot / (overshoot + 120)
    }

    /// Progress while a settled panel is dragged. `translation` is the
    /// gesture's value along the panel's axis (positive = finger moving
    /// down, or right for the sidebar and identity), already
    /// anchored where the drag engaged, so the panel follows the finger
    /// continuously towards closed and rubber-bands the other way.
    static func dismissProgress(translation: CGFloat, distance: CGFloat, edge: FullBodyPanelEdge) -> CGFloat {
        guard distance > 0 else { return 1 }
        let towardClosed = translation * edge.towardClosedSign
        if towardClosed >= 0 { return max(0, 1 - towardClosed / distance) }
        return 1 + rubberBandedOvershoot(-towardClosed) / distance
    }

    /// Whether a released drag settles open. `velocity` is the gesture's
    /// velocity along the panel's axis in pt/s (positive = moving down, or
    /// right for the sidebar and identity). A flick decides
    /// first; otherwise the distance rules above, by where the drag started.
    static func settlesOpen(progress: CGFloat, velocity: CGFloat,
                            edge: FullBodyPanelEdge, startingOpen: Bool) -> Bool {
        let towardClosed = velocity * edge.towardClosedSign
        if towardClosed > flickVelocity { return false }
        if towardClosed < -flickVelocity { return true }
        return startingOpen ? progress > dismissProgress : progress > openProgress
    }

    /// Gesture velocity (pt/s) as progress per second, for a settle spring
    /// that leaves at the speed the finger left it.
    static func progressVelocity(velocity: CGFloat, distance: CGFloat, edge: FullBodyPanelEdge) -> CGFloat {
        guard distance > 0 else { return 0 }
        let towardClosed = velocity * edge.towardClosedSign
        return min(max(-towardClosed / distance, -4), 4)
    }

    /// Progress velocity in the units `interpolatingSpring` actually takes:
    /// whole remaining distances per second, positive towards the target.
    /// Passing absolute progress/s was wrong twice over — a dismiss flick
    /// (negative progress velocity, target below) started the spring moving
    /// back open, and a settle-open from 0.85 was understated by the 0.15
    /// still to travel. No distance left means no velocity to express.
    static func relativeSpringVelocity(progressVelocity: CGFloat,
                                       progress: CGFloat, target: CGFloat) -> CGFloat {
        let distance = target - progress
        guard abs(distance) > 0.001 else { return 0 }
        return min(max(progressVelocity / distance, -8), 8)
    }

}

// MARK: - Layout tokens

/// Identity panel geometry and the panels' shared motion. Identity joined
/// the full-body doctrine on 2026-12-12: no Home strip, no floating-card
/// corners, no vertical gap — the whole safe area, like Modules and Search.
enum SpatialSheetMetrics {
    /// Wide enough to catch a casual thumb swipe from the right bezel (20 pt missed often).
    static let edgeActivationWidth: CGFloat = 28

    /// Quick and crisp, no bounce at rest; same curve as the sidebar so both sheets feel alike.
    static var settleSpring: Animation { .spring(duration: 0.3, bounce: 0) }
    /// A full-body panel opened or closed by a tap: the app losing focus
    /// while the content gains it, damped enough never to bounce.
    static var panelSpring: Animation { .spring(response: 0.38, dampingFraction: 0.94) }
    /// The same panel released from a drag, leaving at the finger's speed.
    /// Mass 1, stiffness (2pi/0.38)^2 and damping 2 * 0.94 * 2pi/0.38 are
    /// the tap spring's response and damping exactly, so a drag let go at
    /// rest and a tap are the same motion. The velocity is converted to
    /// relative units here, where progress and target are both known, so
    /// no caller can hand the spring absolute progress/s again.
    static func panelSettle(progressVelocity: CGFloat, progress: CGFloat, target: CGFloat) -> Animation {
        .interpolatingSpring(stiffness: 273.44, damping: 31.09,
                             initialVelocity: Double(FullBodyPanelMath.relativeSpringVelocity(
                                progressVelocity: progressVelocity, progress: progress, target: target)))
    }
    static var reduceMotionFade: Animation { .easeInOut(duration: 0.2) }
}
