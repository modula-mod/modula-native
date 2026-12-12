import Observation
import SwiftUI

// MARK: - Spatial surfaces: the Profile sheet from the right
//
// The existing profile, unchanged, presented as a near full-width sheet that slides in from
// the right over a dimmed, lightly blurred Home. A 10 pt strip of Home stays visible on the
// left; tap it, swipe right, press Escape or the close button to dismiss. Drags only drive
// offset / opacity / blur (render properties), so tracking stays at display rate.

/// Context for views rendered inside a spatial sheet.
struct SpatialSheetContext: Equatable, Sendable {
    /// Root of the sheet's own stack (shows Close instead of the sidebar trigger).
    var isRoot: Bool
}

private struct SpatialSheetContextKey: EnvironmentKey {
    static let defaultValue: SpatialSheetContext? = nil
}

extension EnvironmentValues {
    var spatialSheetContext: SpatialSheetContext? {
        get { self[SpatialSheetContextKey.self] }
        set { self[SpatialSheetContextKey.self] = newValue }
    }
}

/// Horizontal drag tracking that locks to an axis once, so a vertical scroll never turns into
/// a dismiss halfway through (and vice versa).
struct SpatialDragTrack: Equatable {
    enum Axis: Equatable { case undecided, horizontal, rejected }
    var axis: Axis = .undecided
    var translation: CGFloat = 0
}

struct SpatialSurfaceContainer<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Environment(\.shellChromeMetrics) private var chromeMetrics

    /// Edge-swipe open (negative = finger moving left from the right edge).
    @GestureState(resetTransaction: Transaction(animation: SpatialSheetMetrics.settleSpring))
    private var openDrag: CGFloat = 0
    @GestureState(resetTransaction: Transaction(animation: SpatialSheetMetrics.settleSpring))
    private var closeDrag = SpatialDragTrack()
    /// Keeps the outgoing profile on screen for the dismiss animation.
    @State private var shownTarget: SpatialProfileTarget?
    /// Own zoom namespace for the sheet's stack: the tab-root stacks get theirs
    // from RootView, but the sheet lives outside that injection, so without this
    // every hero source inside the sheet (grid tiles, cards) was a no-op.
    @Namespace private var sheetRouteTransitions
    /// The two full-body panels' progress: one number per panel drives its
    /// frosting, content offset, fade and de-blur, so they can never drift
    /// apart mid-drag. The app behind reads none of it — it never moves.
    @State private var dockProgress: CGFloat = 0
    @State private var searchProgress: CGFloat = 0

    private var spatial: SpatialNavigationCoordinator { app.navigation.spatial }
    private var reduceTransparency: Bool {
        systemReduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
    }

    var body: some View {
        let presented = spatial.isProfileOpen
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let fullWidth = geometry.size.width + insets.leading + insets.trailing
            let width = SpatialSheetMetrics.sheetWidth(for: fullWidth)
            let progress = currentProgress(presented: presented, width: width)
            let visible = presented || progress > 0.001
            let travel = width + SpatialSheetMetrics.travelPadding

            // The app behind a full-body panel is deliberately untouched
            // here: no scale, no shift, no black frame at its edges. Each
            // panel cross-fades one full-screen frosted material over it
            // in place (FullBodyPanelBackdrop), so Home's colours stay
            // where they were, only out of focus.

            ZStack(alignment: .topTrailing) {
                content
                    // Lightly frosted Home behind the sheet; opaque dim instead under Reduce Transparency.
                    // Speed: a GPU-composited material whose opacity follows the drag replaces
                    // `.blur(radius: 3 * progress)`, which re-rasterised all of Home every frame.
                    .overlay {
                        if !reduceTransparency, !reduceMotion, !ModulaGlassSettings.shared.lighter, progress > 0.001 {
                            Rectangle().fill(.ultraThinMaterial)
                                .opacity(min(progress * 0.55, 0.55))
                                .ignoresSafeArea()
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityHidden(presented || spatial.isDockOpen || spatial.isSearchOpen)

                if canOpenFromEdge {
                    // Right-edge strip below the top bar and above the bottom bar / accessory, so
                    // toolbar buttons and tabs keep their taps. The left edge stays the sidebar's
                    // (and the system Back gesture's).
                    // Minus any notch window cut into this edge (the
                    // Product Hub's district reel): inside that one
                    // bounded window the reel is the only claimant,
                    // above and below it this swipe is untouched.
                    SpatialEdgeActivationStrip(
                        width: SpatialSheetMetrics.edgeActivationWidth,
                        side: .right, window: spatial.edgeNotchWindow,
                        gesture: { edgeOpenGesture(width: width) })
                        .padding(.top, insets.top + 52)
                        // Derived, not the old magic 120: the accessory
                        // bar made the chrome taller, and the strip must
                        // end above whatever the shell actually drew.
                        // Geometry change, deliberate (2026-12-12): the
                        // metrics environment used to stop at the shell, so
                        // this container read 0 and the strip ran all the
                        // way down behind the bar. Now that RootView injects
                        // the real metrics around the spatial surfaces, the
                        // strip ends above the tab capsule, the accessory
                        // bar and the acting-as pill -- the right-edge
                        // profile swipe no longer starts in the chrome band,
                        // and the tabs keep every tap there.
                        .padding(.bottom, insets.bottom + chromeMetrics.reservedBottomHeight + ModulaSpacing.xs)
                        .ignoresSafeArea()
                }

                // Modules Dock is rendered exactly once, below, by SpatialDockLayer.
                // (A second dock — SpatialModulesDock — used to render here too and
                // stacked a second Modules sheet on top of the panel every time the
                // dock opened. It was deleted in the shared-sheet build; do not
                // re-add it: one dock, one coordinator.)

                if visible, let target = shownTarget ?? spatial.profileTarget ?? (openDrag != 0 ? .me : nil) {
                    scrim(progress: progress, width: width)
                        .zIndex(2)
                    sheet(target: target, width: width, progress: progress)
                        .offset(x: reduceMotion ? 0 : (1 - progress) * travel)
                        .opacity(reduceMotion ? progress : 1)
                        // Explicit, never SwiftUI's default fade
                        // (2026-12-12 video, 0:26-0:27): a tap-opened sheet
                        // was inserted already settled, so the default
                        // opacity transition ghosted the whole opaque
                        // identity surface over Home -- clock, Board and tab
                        // bar readable through it -- and ghosted it back out
                        // on close. It slides in and out as one opaque
                        // surface; a drag still drives `progress` directly,
                        // and Reduce Motion keeps the fade alone.
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                        .zIndex(3)
                }

                // Modules Dock: a full-body panel up from the bottom bar, same coordinator.
                SpatialDockLayer(progress: $dockProgress,
                                 containerHeight: geometry.size.height + insets.top + insets.bottom,
                                 containerWidth: fullWidth, topInset: insets.top,
                                 bottomInset: insets.bottom, reduceTransparency: reduceTransparency)

                // Search overlay: down from the Dynamic Island, same coordinator.
                SpatialSearchLayer(progress: $searchProgress,
                                   containerHeight: geometry.size.height + insets.top + insets.bottom,
                                   containerWidth: fullWidth, topInset: insets.top,
                                   bottomInset: insets.bottom,
                                   reduceTransparency: reduceTransparency)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .animation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade : SpatialSheetMetrics.sheetEntranceSpring, value: presented)
        .onChange(of: spatial.profileTarget) { _, target in
            if let target { shownTarget = target } else { scheduleClear() }
        }
        .onAppear { shownTarget = spatial.profileTarget }
    }

    // MARK: Pieces

    private func scrim(progress: CGFloat, width: CGFloat) -> some View {
        let base: Double = reduceTransparency ? 0.5 : (scheme == .dark ? 0.42 : 0.26)
        return Color.black
            .opacity(base * progress)
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .highPriorityGesture(closeGesture(width: width))
            .simultaneousGesture(TapGesture().onEnded { close(haptic: true) })
            .accessibilityLabel("Close profile")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("spatial.profile.scrim")
            .accessibilityHidden(!spatial.isProfileOpen)
    }

    private func sheet(target: SpatialProfileTarget, width: CGFloat, progress: CGFloat) -> some View {
        @Bindable var spatial = self.spatial
        // Floating card: all four corners rounded, inset a little from the top and bottom safe areas.
        let shape = RoundedRectangle(cornerRadius: SpatialSheetMetrics.cornerRadius, style: .continuous)
        return NavigationStack(path: $spatial.sheetPath) {
            ProfileView(userID: target.userID, section: target.section)
                .environment(\.spatialSheetContext, SpatialSheetContext(isRoot: true))
                .navigationDestination(for: AppRoute.self) { route in
                    RouteView(route: route)
                        .environment(\.spatialSheetContext, SpatialSheetContext(isRoot: false))
                }
        }
        // The sheet slides as one opaque surface. Fading and shrinking the
        // content inside it left the screen behind ghosting through the
        // identity card for the whole transition (2026-12-11 video).
        .environment(\.routeTransitionNamespace, sheetRouteTransitions)
        .id(target)
        .environment(\.shellChromeMetrics, ShellChromeMetrics.resolve(policy: .policy(for: target.route, isTabRoot: true)))
        .fontDesign(app.appearance.fontDesign)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background { SpatialSheetBackground(shape: shape, opaque: reduceTransparency) }
        .clipShape(shape)
        .overlay(alignment: .leading) { grabber }
        .shadow(color: .black.opacity(reduceTransparency ? 0 : 0.2), radius: 24, x: -6, y: 0)
        // In the container's safe area, like the panels: the gap is air
        // below the Dynamic Island and above the home indicator, not a
        // captured inset re-added and then refused (that pair cancelled
        // out and parked the sheet under the status bar).
        .padding(.vertical, SpatialSheetMetrics.verticalGap)
        // Root only: on a pushed screen a rightward swipe is the system Back gesture.
        .simultaneousGesture(closeGesture(width: width), including: spatial.sheetPath.isEmpty ? .all : .subviews)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("spatial.profile.sheet")
        .accessibilityAction(.escape) { close(haptic: true) }
        .accessibilityAction(named: "Close profile") { close(haptic: true) }
        .onKeyPress(.escape) {
            close(haptic: true)
            return .handled
        }
    }

    /// Small vertical handle on the exposed edge: reads as "this slides".
    private var grabber: some View {
        Capsule()
            .fill(Color.primary.opacity(0.18))
            .frame(width: 4, height: 44)
            .padding(.leading, ModulaSpacing.xxs)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: State

    private var canOpenFromEdge: Bool {
        let navigation = app.navigation
        guard navigation.spatialEnabled, spatial.isHome, navigation.presented == nil,
              navigation.isAtTabRoot, !navigation.sidebarPresented else { return false }
        // The sidebar is inside content, before this strip, so unlike
        // Modules and Search it cannot cover the strip itself: while it is
        // open the strip would steal a leftward dismiss starting in the
        // right edge and deaden the trailing edge of its rows.
        // The Edge Picker rail is gone, but its persisted side still defaults to `.right`; gating
        // on it disabled this edge (the Profile swipe) for every default install.
        // Profile tab root already is the profile.
        return navigation.selectedTab != .profile
    }

    private func currentProgress(presented: Bool, width: CGFloat) -> CGFloat {
        if presented {
            guard closeDrag.axis == .horizontal else { return 1 }
            return SpatialNavigationCoordinator.progress(translation: closeDrag.translation, width: width,
                                                         startOpen: true, fromTrailing: true)
        }
        guard openDrag != 0 else { return 0 }
        return SpatialNavigationCoordinator.progress(translation: openDrag, width: width,
                                                     startOpen: false, fromTrailing: true)
    }

    private func scheduleClear() {
        // Leave the content in place until the slide-out has finished.
        // 700 ms covers the step-5 entrance spring (response 0.45), which settles
        // slower than the old 0.3 s settle spring.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            if spatial.profileTarget == nil { shownTarget = nil }
        }
    }

    // MARK: Gestures

    private func edgeOpenGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($openDrag) { value, state, transaction in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                transaction.disablesAnimations = true
                state = min(0, value.translation.width)
            }
            .onEnded { value in
                let progress = SpatialNavigationCoordinator.progress(translation: value.translation.width, width: width,
                                                                     startOpen: false, fromTrailing: true)
                let predicted = SpatialNavigationCoordinator.progress(translation: value.predictedEndTranslation.width,
                                                                      width: width, startOpen: false, fromTrailing: true)
                let horizontal = abs(value.translation.width) > abs(value.translation.height)
                guard horizontal, spatial.canBegin(from: .trailingEdge, at: value.startLocation,
                                                   isAtStackRoot: app.navigation.isAtTabRoot,
                                                   systemSheetPresented: app.navigation.presented != nil,
                                                   enabled: app.navigation.spatialEnabled),
                      SpatialNavigationCoordinator.settlesOpen(progress: progress, predicted: predicted) else {
                    return
                }
                withAnimation(settle) { spatial.openProfile(.me) }
                HapticEngine.shared.play(.contextOpen)
            }
    }

    private func closeGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($closeDrag) { value, state, transaction in
                if state.axis == .undecided {
                    let dx = value.translation.width, dy = value.translation.height
                    guard max(abs(dx), abs(dy)) > 10 else { return }
                    let horizontal = abs(dx) > abs(dy) * 1.2 && dx > 0
                    state.axis = horizontal && !spatial.isExcluded(value.startLocation) && spatial.sheetPath.isEmpty
                        ? .horizontal : .rejected
                }
                guard state.axis == .horizontal else { return }
                transaction.disablesAnimations = true
                state.translation = max(0, value.translation.width)
            }
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                guard dx > 0, abs(dx) > abs(dy) * 1.2, !spatial.isExcluded(value.startLocation),
                      spatial.sheetPath.isEmpty else { return }
                let progress = SpatialNavigationCoordinator.progress(translation: dx, width: width,
                                                                     startOpen: true, fromTrailing: true)
                let predicted = SpatialNavigationCoordinator.progress(translation: value.predictedEndTranslation.width,
                                                                      width: width, startOpen: true, fromTrailing: true)
                if !SpatialNavigationCoordinator.settlesOpen(progress: progress, predicted: predicted) {
                    close(haptic: true)
                }
            }
    }

    private var settle: Animation {
        reduceMotion ? SpatialSheetMetrics.reduceMotionFade : SpatialSheetMetrics.settleSpring
    }

    private func close(haptic: Bool) {
        withAnimation(settle) { spatial.close(.profile) }
        if haptic { HapticEngine.shared.play(.navigation) }
    }
}

/// Sheet surface: Liquid Glass chrome under the profile's own canvas, or an opaque canvas
/// under Reduce Transparency. Warm white / soft coral in light, charcoal / muted glass in dark
/// come from the palette the profile already uses.
struct SpatialSheetBackground<S: Shape>: View {
    let shape: S
    var opaque: Bool
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let canvas = ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
        // Always opaque, and now the profile sheet only. The full-body
        // panels must NOT use this: sharing it is exactly why Search and
        // Modules read as opaque white pages in Andrei's 2026-12-11 video
        // (they have FullBodyPanelBackdrop, a real frosted material).
        shape.fill(canvas)
        .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

// MARK: - Full-body panels: Modules from the bottom, Search from the top
//
// One panel, mirrored (Andrei, 2026-12-06; corrected 2026-12-11 after his
// video: "Its blury in ChatGPT, and to be better Not an sheet"). The
// reference, frame by frame (PANELS-REFERENCE.md): the app blurs and dims
// IN PLACE over the whole screen — soft unreadable blooms, no push, no
// scale — while the menu arrives already blurred and faded, then sharpens.
// No stroke, shadow, rounded corners, grabber, detent or hard leading edge.
//
// #592 had the plain rows and the gestures, but still travelled an opaque
// full-screen slab (SpatialSheetBackground, always opaque) over a scaled,
// shifted app with a hairline edge — full height, still a sheet. Now:
//   - the backdrop is one full-screen system material from the first frame,
//     its opacity driven by progress, so the container edge does not exist;
//   - direction comes from the content alone: a modest 64 pt rise / descent
//     with fade and de-blur, synchronised to the same progress;
//   - a drag controls that progress continuously, so blur, tint, opacity
//     and offset track the finger and reverse cleanly;
//   - the app behind never moves. The current place goes out of focus and
//     another layer of the same place comes into focus.
// Performance: the full-screen frosting is a GPU-composited system material
// (one layer, opacity only), never a per-frame SwiftUI blur over the app.
// The only SwiftUI blur is the small, transition-only content de-blur,
// radius 0 at rest. A Debug build will still feel heavier than Release.

/// The frosted backdrop: a real system material over the live app, plus a
/// wash of Modula's own canvas so light mode is milky frost with the hero's
/// colour blooms still showing, and dark mode is charcoal glass, not solid
/// black. The material's blur is heavy enough that text behind is never
/// readable — shapes and colour only. Liquid Glass (glassEffect) is for
/// controls, not a whole screen of text, so the panel itself is material
/// and the fields inside it carry the glass. Reduce Transparency gets the
/// opaque canvas; increased contrast a thicker material and stronger wash;
/// Appearance glass intensity thins or thickens the frost.
private struct FullBodyPanelBackdrop: View {
    let reduceTransparency: Bool
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var material: Material {
        if contrast == .increased { return .thickMaterial }
        switch ModulaGlassSettings.shared.intensity {
        case .clear: return .thinMaterial
        case .standard: return .regularMaterial
        case .frosted: return .thickMaterial
        }
    }

    var body: some View {
        let canvas = ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
        if reduceTransparency {
            Rectangle().fill(canvas)
        } else {
            Rectangle().fill(material)
                // A regular material over a dark canvas lightens towards
                // grey; at 0.20 the panel was frost-coloured, not
                // Modula-coloured, and on OLED it read as a grey page.
                // The wash is strong enough now that the frost keeps the
                // canvas's hue while the blooms behind still show.
                .overlay(canvas.opacity(contrast == .increased ? 0.65
                                        : scheme == .dark ? 0.38 : 0.18))
        }
    }
}

/// Where a panel's scroll view is, so a dismiss drag and a scroll never fight
/// over the same finger: the drag only takes a pull that the scroll view
/// cannot use (Modules pulled down from its top, Search pushed up from its
/// bottom or when its content does not scroll at all), or one that starts on
/// the fixed header. Everything else stays scrolling.
@MainActor @Observable
final class FullBodyPanelScrollState {
    var atTop = true
    var atBottom = true
    // No dragEngaged here on purpose (2026-12-11 snap): flipping
    // `.scrollDisabled` when the dismiss drag engaged made SwiftUI
    // re-propagate the top safe area into the panel on top of the manual
    // inset — the whole panel, fixed header included, jumped one top inset
    // in a single frame, in both Modules and Search, and jumped back on
    // release. Drag state must never reach a layout-affecting modifier;
    // the scroll view holds still at its edges by static configuration
    // instead (see FullBodyPanelScrollModifier).
    /// Measured height of the fixed header below the top inset, reported by
    /// the content itself. The header grows and shrinks with the data (a
    /// search field at 9+ modules, filter tabs only for real facets), so a
    /// hardcoded drag zone either hijacked scrolls that started on list
    /// rows or left part of the real header dead.
    var headerHeight: CGFloat = 0
}

private struct FullBodyPanelScrollStateKey: EnvironmentKey {
    static let defaultValue: FullBodyPanelScrollState? = nil
}

extension EnvironmentValues {
    var fullBodyPanelScrollState: FullBodyPanelScrollState? {
        get { self[FullBodyPanelScrollStateKey.self] }
        set { self[FullBodyPanelScrollStateKey.self] = newValue }
    }
}

private struct FullBodyPanelScrollModifier: ViewModifier {
    @Environment(\.fullBodyPanelScrollState) private var state

    private struct Edges: Equatable { var atTop: Bool; var atBottom: Bool }

    func body(content: Content) -> some View {
        content
            // Static, never toggled (2026-12-11 snap): the dismiss drag
            // only ever takes a pull this scroll view cannot use — at its
            // edge, or on the fixed header outside it. SwiftUI has no
            // bounce-never case; basedOnSize is the closest static one
            // (content that fits never bounces; a longer list may still
            // rubber-band at its edge, a phone check), and no
            // mid-gesture state flip can re-lay the panel out. The old
            // `.scrollDisabled(dragEngaged)` was the snap: one extra top
            // safe-area inset, applied and removed with no animation.
            .scrollBounceBehavior(state == nil ? .automatic : .basedOnSize)
            .onScrollGeometryChange(for: Edges.self) { geometry in
                Edges(
                    atTop: geometry.contentOffset.y + geometry.contentInsets.top <= 1,
                    atBottom: geometry.contentOffset.y + geometry.containerSize.height
                        >= geometry.contentSize.height + geometry.contentInsets.bottom - 2
                )
            } action: { _, edges in
                state?.atTop = edges.atTop
                state?.atBottom = edges.atBottom
            }
    }
}

private struct FullBodyPanelHeaderModifier: ViewModifier {
    @Environment(\.fullBodyPanelScrollState) private var state

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            // Rounded + guarded: an unrounded write to the observed panel
            // state invalidated the panel for sub-point geometry noise.
            let rounded = height.rounded()
            if state?.headerHeight != rounded { state?.headerHeight = rounded }
        }
    }
}

private struct FullBodyPanelClearContainerModifier: ViewModifier {
    let clear: Bool
    func body(content: Content) -> some View {
        if clear {
            content.containerBackground(.clear, for: .navigation)
        } else {
            content
        }
    }
}

extension View {
    /// A full-body panel's scroll view: reports its edges to the panel drag
    /// and bounces only when its content is longer than the panel
    /// (SwiftUI offers no bounce-never). Outside a
    /// panel both are a no-op (the same screen pushed, or in a system
    /// sheet, bounces as usual; the state is present or not for the whole
    /// mount, so this never flips under a finger).
    func fullBodyPanelScroll() -> some View { modifier(FullBodyPanelScrollModifier()) }

    /// A navigation container inside a full-body panel, painting nothing:
    /// its default opaque background would cover the frosting. A no-op
    /// when the same screen is hosted by a system sheet.
    func fullBodyPanelClearContainer(_ clear: Bool) -> some View {
        modifier(FullBodyPanelClearContainerModifier(clear: clear))
    }

    /// A full-body panel's fixed header, measured: a dismiss drag starting
    /// anywhere on it is always the panel's, and one starting a point below
    /// it is the list's. A no-op outside a panel.
    func fullBodyPanelHeader() -> some View { modifier(FullBodyPanelHeaderModifier()) }
}

/// The shared full-body panel. This view drives `progress` — from the open
/// state, a summon drag, or the dismiss drag — and turns it into the
/// backdrop's frosting and the content's offset, fade and de-blur.
struct FullBodyPanel<Content: View>: View {
    let edge: FullBodyPanelEdge
    let isOpen: Bool
    @Binding var progress: CGFloat
    let containerHeight: CGFloat
    let containerWidth: CGFloat
    let topInset: CGFloat
    let bottomInset: CGFloat
    let reduceTransparency: Bool
    let identifier: String
    /// State only (plus its haptic): the animation is this view's, so every
    /// caller — button, Escape, route change — gets the same motion.
    let close: () -> Void
    /// A summon drag's release velocity (pt/s), consumed once, so a flicked
    /// panel keeps the finger's speed. Zero for a tap.
    var consumeReleaseVelocity: () -> CGFloat = { 0 }
    /// A summon finger is still down, even at progress 0: the panel stays
    /// mounted under it instead of unmounting and remounting mid-drag.
    var isSummonTracking: Bool = false
    /// The dismiss drag took or released the finger. For side effects only
    /// (the sidebar's chrome freeze) — never for layout: state flips in
    /// layout-affecting modifiers are what snapped the panels.
    var onDragEngagedChange: (Bool) -> Void = { _ in }
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Kept true while the panel animates out, so the fade plays.
    @State private var shown = false
    @State private var scroll = FullBodyPanelScrollState()
    @State private var dragPhase: DragPhase = .idle
    /// Translation where the drag engaged, subtracted so the panel starts
    /// from where it is instead of jumping the gesture's minimum distance.
    @State private var dragAnchor: CGFloat = 0
    /// The dismiss drag is already animating the close with the finger's
    /// velocity; the open-state change must not re-animate it.
    @State private var settlingFromDrag = false
    @State private var hideGeneration = 0

    private enum DragPhase { case idle, engaged, rejected }

    /// Finger distance for the whole focus change (see the math).
    private var interactionDistance: CGFloat {
        FullBodyPanelMath.interactionDistance(container: edge.isHorizontal ? containerWidth : containerHeight)
    }

    var body: some View {
        ZStack(alignment: .top) {
            if shown || isOpen {
                // Whole screen from the first frame, status bar included:
                // no rectangle arrives, so no edge, corner or shadow can
                // read as a sheet. Hit testing is stable for as long as the
                // panel is mounted (2026-12-11 snap): flipping it when a
                // summon drag opened the panel was the other half of the
                // safe-area jump, so a closing panel keeps the finger for
                // its short fade rather than re-laying itself out.
                FullBodyPanelBackdrop(reduceTransparency: reduceTransparency)
                    .ignoresSafeArea()
                    .opacity(FullBodyPanelMath.backdropOpacity(progress: progress))
                    .accessibilityHidden(true)

                content
                    .environment(\.fullBodyPanelScrollState, scroll)
                    // Safe area from exactly one source: the system one
                    // this panel already lives in (2026-12-12 phone video).
                    // The previous construction refused it twice --
                    // `ignoresSafeArea()` inside the manual top/bottom
                    // padding and again around a fixed full-screen frame --
                    // which cancelled the captured insets back out: the
                    // sidebar wordmark sat under the Dynamic Island with
                    // its greeting colliding with the status bar, and the
                    // Search field was hidden behind the Island, tabs hard
                    // against it. Only Modules looked right, because its
                    // NavigationStack re-added the window inset the panel
                    // had cancelled. Content now simply stays in the safe
                    // area the container was given: Dynamic Island, home
                    // indicator, landscape notch and the keyboard are all
                    // the same one inset, a NavigationStack placed at the
                    // safe top adds nothing further, and no captured
                    // number can drift from the window. `topInset` remains
                    // only as the dismiss drag's global header-zone origin.
                    // Anchored to the top (never centre, which let a height
                    // change move the header half the difference), painting
                    // no background of its own: rows float on the frosting.
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    // The whole panel takes the dismiss drag, including
                    // the clear space between rows over the frosting.
                    .contentShape(Rectangle())
                    // Direction from the content, not a travelling slab:
                    // it rises / descends a little while it fades in and
                    // sharpens, all from the backdrop's one progress.
                    // Reduce Motion keeps only the fade.
                    .offset(x: edge.isHorizontal && !reduceMotion
                                ? FullBodyPanelMath.contentOffset(progress: progress, edge: edge) : 0,
                            y: !edge.isHorizontal && !reduceMotion
                                ? FullBodyPanelMath.contentOffset(progress: progress, edge: edge) : 0)
                    .blur(radius: reduceMotion ? 0
                          : FullBodyPanelMath.contentBlurRadius(progress: progress))
                    .opacity(FullBodyPanelMath.contentOpacity(progress: progress))
                    // No allowsHitTesting(isOpen): stable while mounted,
                    // see the backdrop. The dismiss drag itself refuses a
                    // finger while the panel is not open.
                    .simultaneousGesture(dismissDrag)
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    // Modal only while open: a panel on its way out (or
                    // tracked in, not yet open) must not hold the tree.
                    .accessibilityHidden(!isOpen)
                    .accessibilityIdentifier(identifier)
                    .accessibilityAction(.escape) { close() }
                    .onKeyPress(.escape) {
                        close()
                        return .handled
                    }

                if !isOpen {
                    // Actions gated, layout untouched: a closing or
                    // part-summoned panel stays mounted for its fade, and
                    // without this its rows, buttons and the Search field
                    // still fire under a tap aimed at what is behind it.
                    // A separate clear shield above the content takes the
                    // finger instead -- no allowsHitTesting, scroll or
                    // safe-area flip ever lands on the content or its
                    // scroll view, which is what snapped the panels.
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: isOpen) { _, open in
            if open {
                shown = true
                dragPhase = .idle
                let velocity = consumeReleaseVelocity()
                withAnimation(entryAnimation(releaseVelocity: velocity)) { progress = 1 }
            } else {
                // The keyboard leaves with the panel, not after it.
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                to: nil, from: nil, for: nil)
                if settlingFromDrag {
                    settlingFromDrag = false
                } else {
                    withAnimation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade
                                               : SpatialSheetMetrics.panelSpring) { progress = 0 }
                }
                scheduleHide()
            }
        }
        .onChange(of: progress) { _, value in
            // A summon drag mounts the panel; one that falls back closed
            // unmounts it after the fade, like any other close.
            if value > 0 { shown = true } else if !isOpen, !isSummonTracking { scheduleHide() }
        }
        .onChange(of: isSummonTracking) { _, tracking in
            if !tracking, !isOpen, progress == 0 { scheduleHide() }
        }
        .onAppear {
            if isOpen { shown = true; progress = 1 }
        }
    }

    private func entryAnimation(releaseVelocity: CGFloat) -> Animation {
        if reduceMotion { return SpatialSheetMetrics.reduceMotionFade }
        guard releaseVelocity != 0 else { return SpatialSheetMetrics.panelSpring }
        return SpatialSheetMetrics.panelSettle(
            progressVelocity: FullBodyPanelMath.progressVelocity(velocity: releaseVelocity,
                                                                  distance: interactionDistance, edge: edge),
            progress: progress, target: 1)
    }

    /// Leaves the panel mounted until it has fully lost focus, then
    /// unmounts it. The generation keeps an earlier close's timer
    /// from unmounting a panel that was reopened and closed again.
    private func scheduleHide() {
        hideGeneration += 1
        let generation = hideGeneration
        Task { @MainActor in
            // 700 ms, not 520: the spring's tail (and a slow
            // velocity-carrying settle) must finish, not be clipped.
            try? await Task.sleep(for: .milliseconds(700))
            if generation == hideGeneration, !isOpen, progress == 0 { shown = false }
        }
    }

    // MARK: Dismiss drag

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                if dragPhase == .idle { decide(value) }
                guard dragPhase == .engaged else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    progress = FullBodyPanelMath.dismissProgress(
                        translation: axis(value.translation) - dragAnchor,
                        distance: interactionDistance, edge: edge)
                }
            }
            .onEnded { value in
                let engaged = dragPhase == .engaged
                dragPhase = .idle
                if engaged { onDragEngagedChange(false) }
                guard engaged, isOpen else { return }
                let velocity = axis(value.velocity)
                let opens = FullBodyPanelMath.settlesOpen(progress: progress, velocity: velocity,
                                                          edge: edge, startingOpen: true)
                // Target first: the spring's velocity is relative to the
                // distance to it, and signed towards it.
                let settle = SpatialSheetMetrics.panelSettle(
                    progressVelocity: FullBodyPanelMath.progressVelocity(velocity: velocity,
                                                                          distance: interactionDistance, edge: edge),
                    progress: progress, target: opens ? 1 : 0)
                if opens {
                    withAnimation(settle) { progress = 1 }
                } else {
                    settlingFromDrag = true
                    withAnimation(settle) {
                        progress = 0
                        close()
                    }
                }
            }
    }

    /// A gesture size along the panel's axis: x for the sidebar, y for
    /// Modules and Search.
    private func axis(_ size: CGSize) -> CGFloat {
        edge.isHorizontal ? size.width : size.height
    }

    /// One decision per finger, taken once. Vertical panels: vertical,
    /// towards closed, and either on the fixed header or a pull the scroll
    /// view cannot use. The sidebar: a leftward horizontal drag, which a
    /// vertical list can never use, so it is the panel's wherever it starts.
    /// A rejected drag is never reconsidered halfway through, so a scroll
    /// that reaches its edge does not turn into a dismiss under the finger.
    private func decide(_ value: DragGesture.Value) {
        let dy = value.translation.height
        let dx = value.translation.width
        if edge.isHorizontal {
            guard isOpen, !reduceMotion, dx < 0, abs(dx) > abs(dy) * 1.2 else {
                dragPhase = .rejected
                return
            }
            dragPhase = .engaged
            dragAnchor = dx
            onDragEngagedChange(true)
            return
        }
        let towardClosed = edge == .bottom ? dy > 0 : dy < 0
        let onHeader = scroll.headerHeight > 0
            && value.startLocation.y <= topInset + scroll.headerHeight
        let scrollCannotUse = edge == .bottom ? scroll.atTop : scroll.atBottom
        guard isOpen, !reduceMotion, towardClosed, abs(dy) > abs(dx) * 1.2,
              onHeader || scrollCannotUse else {
            dragPhase = .rejected
            return
        }
        dragPhase = .engaged
        dragAnchor = dy
        onDragEngagedChange(true)
    }
}

// MARK: - Panel chrome: quiet titles, text tabs, plain rows

/// A section title inside a full-body panel: small, secondary, and the only
/// hierarchy the list needs. The panels used to shout every section in
/// headline bold over cards; the reference Andrei pointed at whispers them.
struct PanelSectionTitle: View {
    let title: String
    var identifier: String?

    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            // One centred 44 pt line, no asymmetric padding: the title
            // aligns with a Clear or menu button beside it in an HStack,
            // and both keep a full-size target.
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .overlayAccessibilityIdentifier(identifier)
    }
}

/// A panel row under the finger: the row itself highlights, nothing else
/// moves. Plain rows with no press state felt dead — the reference
/// highlights the row, and a tap should answer before it navigates.
struct PanelRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(configuration.isPressed ? 0.08 : 0)))
    }
}

extension ButtonStyle where Self == PanelRowButtonStyle {
    static var panelRow: PanelRowButtonStyle { PanelRowButtonStyle() }
}

/// One plain navigation row: an icon in a fixed column, a name, nothing else.
/// No card, no pill, no chevron, no glass — a list of these is one surface.
struct PanelNavRow: View {
    let symbol: String
    let title: String
    var identifier: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(.primary)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.panelRow)
        .accessibilityLabel(title)
        .overlayAccessibilityIdentifier(identifier)
    }
}

/// Scopes and filters as text, not a second bar: the selected word is
/// primary and underlined, the rest are secondary. This is the panels'
/// replacement for the segmented glass control that sat under the field.
struct PanelTextTabs<T: Hashable>: View {
    struct Item: Identifiable {
        let id: T
        let title: String
        var identifier: String?
    }

    let items: [Item]
    @Binding var selection: T
    let label: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: ModulaSpacing.md) {
                ForEach(items) { item in
                    let selected = item.id == selection
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { selection = item.id }
                        HapticEngine.shared.play(.selection)
                    } label: {
                        VStack(spacing: 5) {
                            Text(item.title)
                                .font(.subheadline.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Color.primary : Color.secondary)
                                .lineLimit(1)
                            Capsule()
                                .fill(selected ? Color.primary : Color.clear)
                                .frame(height: 2)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .overlayAccessibilityIdentifier(item.identifier)
                    .id(item.id)
                }
            }
        }
        .scrollClipDisabled()
        .onChange(of: selection) { _, selected in
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                proxy.scrollTo(selected, anchor: .center)
            }
        }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

// MARK: - Modules Dock

/// Modules, up from the bottom bar. A tap opens it with the panel spring; an
/// upward drag on the bar (`AccessoryModulesLift`) tracks the finger and
/// hands its release velocity to the settle, so a flick and a slow lift
/// land differently. Once up it drags back down the same way.
private struct SpatialDockLayer: View {
    @Binding var progress: CGFloat
    let containerHeight: CGFloat
    let containerWidth: CGFloat
    let topInset: CGFloat
    let bottomInset: CGFloat
    let reduceTransparency: Bool
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var spatial: SpatialNavigationCoordinator { app.navigation.spatial }

    var body: some View {
        FullBodyPanel(edge: .bottom, isOpen: spatial.isDockOpen, progress: $progress,
                      containerHeight: containerHeight, containerWidth: containerWidth,
                      topInset: topInset, bottomInset: bottomInset,
                      reduceTransparency: reduceTransparency,
                      identifier: "spatial.dock",
                      close: close,
                      consumeReleaseVelocity: {
                          let velocity = spatial.dockReleaseVelocity
                          spatial.dockReleaseVelocity = 0
                          return velocity
                      },
                      isSummonTracking: spatial.liveDockDrag != nil) {
            InstalledModulesPanel(dockState: .open, onClose: close)
                .environment(\.spatialSheetContext, SpatialSheetContext(isRoot: true))
        }
        .onChange(of: spatial.liveDockDrag) { _, drag in
            guard !spatial.isDockOpen else { return }
            if let drag {
                // A finger is down, wherever it is — including back at 0.
                // Track it continuously and settle nothing until it lifts.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    progress = SpatialNavigationCoordinator.dockDragProgress(
                        translation: drag,
                        container: FullBodyPanelMath.interactionDistance(containerHeight: containerHeight))
                }
            } else if progress > 0 {
                // The finger lifted without opening: settle closed at the
                // speed it left, not at the tap spring's.
                let velocity = spatial.dockReleaseVelocity
                spatial.dockReleaseVelocity = 0
                withAnimation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade
                    : SpatialSheetMetrics.panelSettle(
                        progressVelocity: FullBodyPanelMath.progressVelocity(
                            velocity: velocity,
                            distance: FullBodyPanelMath.interactionDistance(containerHeight: containerHeight),
                            edge: .bottom),
                        progress: progress, target: 0)) {
                    progress = 0
                }
            }
        }
        // A light tick as the dock opens or closes.
        .modulaSensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: spatial.isDockOpen)
    }

    private func close() {
        spatial.setDock(.collapsed)
        HapticEngine.shared.play(.navigation)
    }
}

// MARK: - Search overlay

/// Search, down from the top: the mirror of Modules. Closing it reveals
/// exactly the screen it was opened from — there is no stack to pop and no
/// tab to land on, which is the fix for back-from-Search landing on
/// Discover. The field is there from the first frame and the content is
/// never faded, scaled or clipped into place: the content, already
/// laid out, descends into focus over the app frosted in place.
private struct SpatialSearchLayer: View {
    @Binding var progress: CGFloat
    let containerHeight: CGFloat
    let containerWidth: CGFloat
    let topInset: CGFloat
    let bottomInset: CGFloat
    let reduceTransparency: Bool
    @Environment(AppEnvironment.self) private var app

    private var spatial: SpatialNavigationCoordinator { app.navigation.spatial }

    var body: some View {
        FullBodyPanel(edge: .top, isOpen: spatial.isSearchOpen, progress: $progress,
                      containerHeight: containerHeight, containerWidth: containerWidth,
                      topInset: topInset, bottomInset: bottomInset,
                      reduceTransparency: reduceTransparency,
                      identifier: "spatial.search",
                      close: close) {
            SearchScreen(route: app.navigation.spatialSearchRoute, presentation: .overlay,
                         overlay: SearchOverlayContext(
                            close: { close() },
                            openDestination: { route in
                                close()
                                app.navigation.open(route)
                            }
                         ))
            // A new request is a new screen state: its query and section,
            // never whatever the previous visit left in the field.
            .id(app.navigation.spatialSearchRequest)
        }
        .onChange(of: spatial.isSearchOpen) { _, open in
            if open { HapticEngine.shared.play(.contextOpen) }
        }
    }

    private func close() {
        spatial.closeSearch()
        HapticEngine.shared.play(.navigation)
    }
}

// MARK: - Gesture priority regions

/// Marks a horizontal gallery / module surface whose drags must win over spatial sheet
/// gestures when they start inside it.
private struct SpatialGesturePriorityModifier: ViewModifier {
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    /// Only galleries inside a spatial sheet register (the hidden Profile tab copy must not).
    @Environment(\.spatialSheetContext) private var sheet
    @State private var id = UUID().uuidString

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                guard sheet != nil else { return }
                app?.navigation.spatial.setExclusion(id, frame: frame)
            }
            .onDisappear { app?.navigation.spatial.setExclusion(id, frame: nil) }
    }
}

extension View {
    /// Profile sheet over the shell (Gesture Navigation System).
    func modulaSpatialSurfaces() -> some View {
        SpatialSurfaceContainer { self }
    }

    /// Inner horizontal gestures here take precedence over spatial sheet swipes.
    func spatialGesturePriority() -> some View {
        modifier(SpatialGesturePriorityModifier())
    }
}
