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
    /// The two full-body panels' progress, held here because the screen
    /// behind them reads it as well: one number per panel drives its offset
    /// and the behind-content scale / shift / dim, so they can never drift
    /// apart mid-drag.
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

            // The screen behind a full-body panel: scaled down a touch,
            // dimmed, and drifted away from the arriving edge, all from the
            // same progress as the panel's offset. Transforms only, and
            // nothing at all under Reduce Motion but the dim.
            let panelProgress = max(FullBodyPanelMath.clamped(dockProgress),
                                    FullBodyPanelMath.clamped(searchProgress))
            let behindShift = FullBodyPanelMath.behindShift(progress: dockProgress, edge: .bottom)
                + FullBodyPanelMath.behindShift(progress: searchProgress, edge: .top)

            ZStack(alignment: .topTrailing) {
                if panelProgress > 0.001 {
                    // What the scaled-down screen reveals at its edges.
                    Color.black.ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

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
                    .overlay {
                        if panelProgress > 0.001 {
                            Color.black
                                .opacity(FullBodyPanelMath.behindDimOpacity(progress: panelProgress))
                                .ignoresSafeArea()
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .scaleEffect(reduceMotion ? 1 : FullBodyPanelMath.behindScale(progress: panelProgress))
                    .offset(y: reduceMotion ? 0 : behindShift)
                    .accessibilityHidden(presented || spatial.isDockOpen || spatial.isSearchOpen)

                if canOpenFromEdge {
                    // Right-edge strip below the top bar and above the bottom bar / accessory, so
                    // toolbar buttons and tabs keep their taps. The left edge stays the sidebar's
                    // (and the system Back gesture's).
                    Color.clear
                        .frame(width: SpatialSheetMetrics.edgeActivationWidth)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .padding(.top, insets.top + 52)
                        .padding(.bottom, insets.bottom + 120)
                        .ignoresSafeArea()
                        .highPriorityGesture(edgeOpenGesture(width: width))
                        .accessibilityHidden(true)
                }

                // Modules Dock is rendered exactly once, below, by SpatialDockLayer.
                // (A second dock — SpatialModulesDock — used to render here too and
                // stacked a second Modules sheet on top of the panel every time the
                // dock opened. It was deleted in the shared-sheet build; do not
                // re-add it: one dock, one coordinator.)

                if visible, let target = shownTarget ?? spatial.profileTarget ?? (openDrag != 0 ? .me : nil) {
                    scrim(progress: progress, width: width)
                        .zIndex(2)
                    sheet(target: target, width: width, insets: insets, progress: progress)
                        .offset(x: reduceMotion ? 0 : (1 - progress) * travel)
                        .opacity(reduceMotion ? progress : 1)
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

    private func sheet(target: SpatialProfileTarget, width: CGFloat, insets: EdgeInsets, progress: CGFloat) -> some View {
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
        .padding(.top, insets.top + SpatialSheetMetrics.verticalGap)
        .padding(.bottom, insets.bottom + SpatialSheetMetrics.verticalGap)
        .ignoresSafeArea()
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
              navigation.isAtTabRoot else { return false }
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
        // Always opaque: these are full-body panels and a near-full-width
        // sheet, not floating glass. At 0.94 over glass the screen behind
        // stayed readable through Search, the Modules Dock and the identity
        // sheet, which read as two screens overlapping.
        shape.fill(canvas)
        .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

// MARK: - Full-body panels: Modules up from the bottom, Search down from the top
//
// One panel, mirrored (Andrei, 2026-12-06, and again 2026-12-11: "not at all
// the same" as the ChatGPT sidebar he pointed at). What that reference
// actually does, read frame by frame: one plain surface that follows the
// finger 1:1, the screen behind it moving and dimming as it arrives, a
// velocity-carrying settle with no bounce and no intermediate stop, and
// inside it nothing but quiet section titles and icon-and-name rows. The
// doctrine here stays vertical and full body — Modules up from the bottom
// bar, Search down from the top, each covering the whole screen — so the
// feel is that sidebar turned ninety degrees, not a sidebar.
//
// What this replaces: Search growing out of the Dynamic Island as a morphing
// silhouette whose content faded in over the last third (the blank white
// panel in Andrei's video), and a Modules panel that could be dragged in
// but never dragged back out. Now both panels are laid out once at their
// settled full-body size and only ever transformed: offset for the panel,
// scale / shift / dim for the screen behind (owned by the container, which
// holds the progress). No animated blur, no animated frame, no shadow to
// re-rasterise, no detents, no scrim to tap — a full-body panel dismisses by
// dragging it back the way it came, its own close control, or Escape.

/// Where a panel's scroll view is, so a dismiss drag and a scroll never fight
/// over the same finger: the drag only takes a pull that the scroll view
/// cannot use (Modules pulled down from its top, Search pushed up from its
/// bottom or when its content does not scroll at all), or one that starts on
/// the fixed header. Everything else stays scrolling.
@MainActor @Observable
final class FullBodyPanelScrollState {
    var atTop = true
    var atBottom = true
    /// True while the panel drag owns the finger; the scroll view holds still.
    var dragEngaged = false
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
            .scrollDisabled(state?.dragEngaged ?? false)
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
            state?.headerHeight = height
        }
    }
}

extension View {
    /// A full-body panel's scroll view: reports its edges to the panel drag
    /// and holds still while that drag owns the finger. A no-op outside a
    /// panel (the same screen pushed, or in a system sheet).
    func fullBodyPanelScroll() -> some View { modifier(FullBodyPanelScrollModifier()) }

    /// A full-body panel's fixed header, measured: a dismiss drag starting
    /// anywhere on it is always the panel's, and one starting a point below
    /// it is the list's. A no-op outside a panel.
    func fullBodyPanelHeader() -> some View { modifier(FullBodyPanelHeaderModifier()) }
}

/// The shared full-body panel. `progress` lives in the container because the
/// screen behind reads it too; this view drives it — from the open state, a
/// summon drag, or the dismiss drag — and turns it into one offset.
private struct FullBodyPanel<Content: View>: View {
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
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Kept true while the panel animates out, so the slide plays.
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

    var body: some View {
        ZStack(alignment: .top) {
            if shown || isOpen {
                content
                    .environment(\.fullBodyPanelScrollState, scroll)
                    // The background covers the whole screen, status bar
                    // included; the content clears the Dynamic Island at
                    // the top and the home indicator — or the keyboard,
                    // which the bottom inset already carries — at the bottom.
                    .padding(.top, topInset)
                    .padding(.bottom, bottomInset)
                    // Laid out once, at the settled size. Everything after
                    // this is a transform.
                    .frame(width: containerWidth, height: containerHeight)
                    .background { SpatialSheetBackground(shape: Rectangle(), opaque: reduceTransparency) }
                    .overlay(alignment: edge == .bottom ? .top : .bottom) {
                        // The arriving edge, and the only chrome the panel
                        // wears: a hairline against the dimmed screen behind.
                        // No shadow — a full-screen shadow is a full-screen
                        // raster every frame it moves.
                        Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .ignoresSafeArea()
                    .offset(y: reduceMotion ? 0
                            : FullBodyPanelMath.offset(progress: progress, height: containerHeight, edge: edge))
                    .opacity(reduceMotion ? Double(FullBodyPanelMath.clamped(progress)) : 1)
                    .simultaneousGesture(dismissDrag)
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    // Modal only while open: a panel sliding out (or tracked
                    // in, not yet open) must not hold the accessibility tree.
                    .accessibilityHidden(!isOpen)
                    .accessibilityIdentifier(identifier)
                    .accessibilityAction(.escape) { close() }
                    .onKeyPress(.escape) {
                        close()
                        return .handled
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: isOpen) { _, open in
            if open {
                shown = true
                scroll.dragEngaged = false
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
            // unmounts it after the slide, like any other close.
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
                                                                  height: containerHeight, edge: edge),
            progress: progress, target: 1)
    }

    /// Leaves the panel mounted until the slide out has finished, then
    /// unmounts it off screen. The generation keeps an earlier close's timer
    /// from unmounting a panel that was reopened and closed again.
    private func scheduleHide() {
        hideGeneration += 1
        let generation = hideGeneration
        Task { @MainActor in
            // 700 ms, not 520: the spring's tail (and a slow
            // velocity-carrying settle) must finish off screen, not clipped.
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
                        translation: value.translation.height - dragAnchor,
                        height: containerHeight, edge: edge)
                }
            }
            .onEnded { value in
                let engaged = dragPhase == .engaged
                dragPhase = .idle
                scroll.dragEngaged = false
                guard engaged, isOpen else { return }
                let velocity = value.velocity.height
                let opens = FullBodyPanelMath.settlesOpen(progress: progress, velocity: velocity,
                                                          edge: edge, startingOpen: true)
                // Target first: the spring's velocity is relative to the
                // distance to it, and signed towards it.
                let settle = SpatialSheetMetrics.panelSettle(
                    progressVelocity: FullBodyPanelMath.progressVelocity(velocity: velocity,
                                                                          height: containerHeight, edge: edge),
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

    /// One decision per finger, taken once: vertical, towards closed, and
    /// either on the fixed header or a pull the scroll view cannot use.
    /// A rejected drag is never reconsidered halfway through, so a scroll
    /// that reaches its edge does not turn into a dismiss under the finger.
    private func decide(_ value: DragGesture.Value) {
        let dy = value.translation.height
        let dx = value.translation.width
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
        scroll.dragEngaged = true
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
                // Track it 1:1 and settle nothing until it lifts.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    progress = SpatialNavigationCoordinator.dockDragProgress(translation: drag,
                                                                              container: containerHeight)
                }
            } else if progress > 0 {
                // The finger lifted without opening: settle closed at the
                // speed it left, not at the tap spring's.
                let velocity = spatial.dockReleaseVelocity
                spatial.dockReleaseVelocity = 0
                withAnimation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade
                    : SpatialSheetMetrics.panelSettle(
                        progressVelocity: FullBodyPanelMath.progressVelocity(velocity: velocity,
                                                                              height: containerHeight,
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
/// never faded, scaled or clipped into place: the whole panel, already
/// laid out, slides in over a screen that dims and drifts down behind it.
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
            SearchScreen(route: .root(nil), presentation: .overlay,
                         overlay: SearchOverlayContext(
                            close: { close() },
                            openDestination: { route in
                                close()
                                app.navigation.open(route)
                            }
                         ))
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
