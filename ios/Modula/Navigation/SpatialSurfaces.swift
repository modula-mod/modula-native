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
                    .accessibilityHidden(presented)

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
                SpatialDockLayer(containerHeight: geometry.size.height + insets.top + insets.bottom,
                                 containerWidth: fullWidth, topInset: insets.top,
                                 bottomInset: insets.bottom, reduceTransparency: reduceTransparency)

                // Search overlay: down from the Dynamic Island, same coordinator.
                SpatialSearchLayer(containerHeight: geometry.size.height + insets.top + insets.bottom,
                                   containerWidth: fullWidth, topInset: insets.top,
                                   bottomInset: insets.bottom,
                                   reduceTransparency: reduceTransparency)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .animation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade : SpatialSheetMetrics.sheetEntranceSpring, value: presented)
        .animation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade : SpatialSheetMetrics.settleSpring, value: spatial.dockState)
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

// MARK: - Modules Dock

/// The Modules Dock is a FULL-BODY panel that slides up from the bottom and
/// covers the whole screen (Andrei, 2026-12-06) — not a detented sheet: no
/// half state, no handle, no drag-to-settle, no scrim, square corners. It is
/// the mirror of the Search panel (full body, down from the top): the panel
/// background covers the status bar, its content clears the Dynamic Island
/// at the top and the home indicator at the bottom, and dismissing it
/// slides it back down to the bottom bar it came from.
///
/// The one place the Search morph language does not carry over is the
/// summon: Search grows out of the Dynamic Island because that is where it
/// is summoned from; the Dock is summoned from the bottom bar — a tap, or
/// an upward drag on the bar (`AccessoryModulesLift`). While that drag is
/// live the panel tracks the finger (progress from the drag); on release
/// the drag settles open or closed with the same velocity-aware rule as
/// the profile sheet — there is no intermediate resting state. Once up,
/// the panel dismisses with its own Close button or Escape, like any
/// full-screen panel. Content is the registry-driven installed-modules
/// panel, unchanged: the full launcher, exactly as the old expanded detent
/// showed it.
private struct SpatialDockLayer: View {
    let containerHeight: CGFloat
    let containerWidth: CGFloat
    let topInset: CGFloat
    let bottomInset: CGFloat
    let reduceTransparency: Bool
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Kept true while the panel animates closed, so the slide-down plays
    /// (same pattern as the Search layer's `shown`). Also covers the summon
    /// drag's release: the panel stays mounted while it slides back down.
    @State private var shown = false

    private var spatial: SpatialNavigationCoordinator { app.navigation.spatial }

    /// Live progress of the bottom-bar summon drag (0 while no drag is live).
    private var dragProgress: CGFloat {
        SpatialNavigationCoordinator.dockDragProgress(translation: spatial.liveDockDrag, container: containerHeight)
    }

    /// 0 = parked below the screen, 1 = settled full body. The open state
    /// decides; while the summon drag is live and the dock is closed, the
    /// finger decides.
    private var progress: CGFloat {
        spatial.isDockOpen ? 1 : dragProgress
    }

    /// Full body: square corners everywhere — the panel meets the screen edges.
    private var shape: Rectangle { Rectangle() }

    var body: some View {
        let rect = SpatialDockGeometry.panelRect(containerWidth: containerWidth,
                                                 containerHeight: containerHeight,
                                                 progress: progress)
        ZStack(alignment: .top) {
            if spatial.isDockOpen || shown || dragProgress > 0 {
                InstalledModulesPanel(dockState: .open, onClose: close)
                    .environment(\.spatialSheetContext, SpatialSheetContext(isRoot: true))
                    // The background covers the whole screen; the content
                    // starts below the Dynamic Island and ends above the
                    // home indicator (the Search panel's inset convention).
                    .padding(.top, topInset + SpatialSheetMetrics.verticalGap)
                    .padding(.bottom, bottomInset)
                    .frame(width: rect.width, height: max(rect.height, 1))
                    .background { SpatialSheetBackground(shape: shape, opaque: reduceTransparency) }
                    .clipShape(shape)
                    .shadow(color: .black.opacity(reduceTransparency ? 0 : 0.18), radius: 20, y: -4)
                    // The rect is the whole screen, insets included, but the
                    // container's GeometryReader sits inside the safe area:
                    // without this the panel started below the Dynamic Island
                    // and ran off the bottom, exactly as the profile sheet
                    // already avoided with its own ignoresSafeArea.
                    .ignoresSafeArea()
                    .offset(y: reduceMotion ? 0 : rect.minY)
                    .opacity(reduceMotion ? Double(progress) : 1)
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityIdentifier("spatial.dock")
                    .accessibilityAction(.escape) { close() }
                    .onKeyPress(.escape) {
                        close()
                        return .handled
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: spatial.isDockOpen) { _, open in
            if open { shown = true } else { scheduleHide() }
        }
        .onChange(of: spatial.liveDockDrag) { _, drag in
            // The summon drag mounts the panel; when it ends without opening,
            // the panel stays mounted for its slide back down.
            if drag < 0 { shown = true } else if !spatial.isDockOpen { scheduleHide() }
        }
        .onAppear { shown = spatial.isDockOpen }
        // A light tick as the dock opens or closes.
        .modulaSensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: spatial.isDockOpen)
    }

    /// Leaves the panel mounted until the slide-down has finished (the settle
    /// spring is 0.3 s; 400 ms covers it), then unmounts it off-screen.
    private func scheduleHide() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            if !spatial.isDockOpen, spatial.liveDockDrag == 0 { shown = false }
        }
    }

    private func close() {
        withAnimation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade : SpatialSheetMetrics.settleSpring) {
            spatial.setDock(.collapsed)
        }
        HapticEngine.shared.play(.navigation)
    }
}

// MARK: - Search overlay

/// Search as a fourth spatial layer: a FULL-BODY panel that slides down from
/// the Dynamic Island and covers the whole screen — not a detented sheet, not
/// a push. Closing it reveals exactly the screen it was opened from — there
/// is no stack to pop and no tab to land on, which is the fix for
/// back-from-Search landing on Discover. The island morph is the entrance
/// (and the dismiss melts back into the island); the panel itself has no
/// handle, no detents and no scrim — a full-screen surface dismisses with its
/// own Back control or Escape, like any full-screen panel.
private struct SpatialSearchLayer: View {
    let containerHeight: CGFloat
    let containerWidth: CGFloat
    let topInset: CGFloat
    let bottomInset: CGFloat
    let reduceTransparency: Bool
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    /// Entrance morph progress: 0 = the island capsule, 1 = the settled panel.
    @State private var morph: CGFloat = 0
    /// Kept true while the panel animates closed, so the dismiss morph plays.
    @State private var shown = false

    private var spatial: SpatialNavigationCoordinator { app.navigation.spatial }

    /// The island seed for this device (the panel's anchor).
    private var metrics: IslandBannerMetrics {
        IslandBannerMetrics.resolve(safeAreaTop: topInset, containerWidth: containerWidth)
    }
    /// Full body: the whole width and the whole height, covering the screen.
    private var panelWidth: CGFloat { containerWidth }
    private var panelHeight: CGFloat { containerHeight }
    /// The panel's content starts 8 pt below the island, so the header clears
    /// the hardware cutout (the panel background itself covers the status bar).
    private var contentTopInset: CGFloat {
        SearchIslandMorphGeometry.islandRect(metrics: metrics, containerWidth: containerWidth).maxY + 8
    }
    /// The morph actually rendered (the entrance/dismiss progress).
    private var m: CGFloat { morph }
    private var bodyRect: CGRect {
        SearchIslandMorphGeometry.bodyRect(metrics: metrics, containerWidth: containerWidth,
                                           panelWidth: panelWidth, panelHeight: panelHeight, morph: m)
    }
    private var canvasColor: Color {
        ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
    }
    /// Full body: square corners everywhere — the panel meets the screen edges.
    private var shape: Rectangle { Rectangle() }
    /// Content fades in with the morph; it is never scaled or blurred.
    private var contentOpacity: Double { Double(searchMorphSmoothstep(0.6, 0.92, m)) }

    var body: some View {
        ZStack(alignment: .top) {
            if shown {
                // Entrance silhouette: the panel growing out of the island.
                // Hands over to the real background as it settles (same rect,
                // same colour family). Fade only under Reduce Motion.
                if !reduceMotion {
                    SearchIslandMorph(metrics: metrics, containerWidth: containerWidth,
                                      panelWidth: panelWidth, panelHeight: panelHeight,
                                      fill: canvasColor, morph: m)
                        .allowsHitTesting(false)
                }

                // The panel itself: full body, covering the whole screen.
                VStack(spacing: 0) {
                    SearchScreen(route: .root(nil), presentation: .overlay,
                                 overlay: SearchOverlayContext(
                                    close: { close() },
                                    openDestination: { route in
                                        close()
                                        app.navigation.open(route)
                                    }
                                ))
                    .opacity(contentOpacity)
                }
                .padding(.top, contentTopInset)
                .padding(.bottom, bottomInset)
                // Laid out once, at the settled full-body size, then clipped
                // by the morphing rect. Laying Search out IN the morphing
                // frame (and scaling it) reflowed it every frame: the field
                // read "earch people…", the scope chips ran off the edge and
                // the keyboard arrived over a half-sized panel.
                .frame(width: panelWidth, height: panelHeight)
                .frame(width: bodyRect.width, height: max(bodyRect.height, 1), alignment: .top)
                .background { SpatialSheetBackground(shape: shape, opaque: reduceTransparency) }
                .clipShape(shape)
                .shadow(color: .black.opacity(reduceTransparency ? 0 : 0.18), radius: 20, x: 0, y: 6)
                // As the Dock: the rect includes the insets, the container
                // does not, and `bottomInset` already carries the keyboard.
                .ignoresSafeArea()
                .offset(y: bodyRect.minY)
                .transition(reduceMotion ? .opacity : .identity)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityIdentifier("spatial.search")
                .accessibilityAction(.escape) { close() }
                .onKeyPress(.escape) {
                    close()
                    return .handled
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: spatial.isSearchOpen) { _, open in
            if open {
                morph = 0
                if reduceMotion {
                    withAnimation(SpatialSheetMetrics.reduceMotionFade) {
                        shown = true
                        morph = 1
                    }
                } else {
                    shown = true
                    withAnimation(morphAnimation) { morph = 1 }
                }
                HapticEngine.shared.play(.contextOpen)
            } else {
                if reduceMotion {
                    withAnimation(SpatialSheetMetrics.reduceMotionFade) {
                        shown = false
                        morph = 0
                    }
                } else {
                    withAnimation(dismissAnimation) { morph = 0 }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(460))
                        if !spatial.isSearchOpen { shown = false }
                    }
                }
            }
        }
        .onAppear {
            if spatial.isSearchOpen { shown = true; morph = 1 }
        }
    }

    private var settle: Animation {
        reduceMotion ? SpatialSheetMetrics.reduceMotionFade : SpatialSheetMetrics.settleSpring
    }

    private var morphAnimation: Animation? {
        ModulaMotion.animation(.morph, personality: app.appearance.motion, reduceMotion: reduceMotion)
    }

    /// The toast's dismiss curve: the panel melts back into the island.
    private var dismissAnimation: Animation {
        .spring(response: 0.42, dampingFraction: 0.92)
    }

    private func close() {
        withAnimation(settle) { spatial.closeSearch() }
        HapticEngine.shared.play(.navigation)
    }
}

/// Smoothstep for the search layer's morph-driven opacities (the toast file's
/// helper is private to that file).
private func searchMorphSmoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
    return t * t * (3 - 2 * t)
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
