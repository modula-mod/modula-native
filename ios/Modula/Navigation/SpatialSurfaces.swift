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

                // Modules Dock: up from the bottom bar, three detents, same coordinator.
                SpatialDockLayer(containerHeight: geometry.size.height + insets.top + insets.bottom,
                                 bottomInset: insets.bottom, reduceTransparency: reduceTransparency)

                // Search overlay: down from the Dynamic Island, same coordinator.
                SpatialSearchLayer(containerHeight: geometry.size.height + insets.top + insets.bottom,
                                   containerWidth: fullWidth, topInset: insets.top,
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
        // Motion step 5: the sheet content arrives with the slide — faint and
        // slightly small at the start, full as the sheet settles. Driven by the
        // same progress as the slide offset, so edge drags stay consistent.
        // Static under Reduce Motion (the outer sheet already fades with progress).
        .opacity(reduceMotion ? 1 : 0.55 + 0.45 * progress)
        .scaleEffect(reduceMotion ? 1 : 0.98 + 0.02 * progress)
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
        Group {
            if opaque {
                shape.fill(canvas)
            } else {
                shape.fill(canvas.opacity(0.94)).modulaGlass(in: shape, interactive: false)
            }
        }
        .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

// MARK: - Modules Dock

/// Collapsed = just the bar (nothing drawn here). Half = favourites + recently used. Expanded =
/// the full launcher (search, filters, sorting, pinned, long-press arrange). Content is the
/// registry-driven installed-modules panel; the height follows the finger and settles on the
/// nearest detent with the flick's projected end (no bounce).
private struct SpatialDockLayer: View {
    let containerHeight: CGFloat
    let bottomInset: CGFloat
    let reduceTransparency: Bool
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    /// Quick Access (U1, Q6): on regular width the dock caps at 600 pt and
    /// centres, instead of stretching full-width like a phone sheet. The
    /// scrim stays full-width; the ZStack's bottom alignment centres the
    /// capped panel horizontally.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @GestureState(resetTransaction: Transaction(animation: SpatialSheetMetrics.settleSpring))
    private var drag: CGFloat = 0
    /// Last open detent, kept while the dock animates closed.
    @State private var shownState: SpatialDockState = .half
    /// Last measured height of the panel's half-mode content (header + grid +
    /// explore banner + padding), reported by `InstalledModulesPanel`. Nil
    /// until the first measurement lands; the half detent then falls back to
    /// 46 % of the container.
    @State private var halfContentHeight: CGFloat?

    /// Measured full height of the half dock (handle zone + panel content +
    /// bottom inset), once the panel has reported its content height.
    private var measuredHalfHeight: CGFloat? {
        halfContentHeight.map { $0 + 28 + bottomInset }
    }

    /// Adopts the panel's half-mode content height; the dock's half detent
    /// follows it (capped at 46 % by `dockHeight`). Deduped so a steady
    /// measurement does not re-render the dock every layout pass.
    private func adoptHalfContentHeight(_ height: CGFloat) {
        guard height > 0, abs((halfContentHeight ?? -1) - height) > 0.5 else { return }
        halfContentHeight = height
    }

    private var spatial: SpatialNavigationCoordinator { app.navigation.spatial }

    var body: some View {
        let state = spatial.dockState
        let open = state != .collapsed
        let base = SpatialNavigationCoordinator.dockHeight(for: open ? state : .collapsed, container: containerHeight,
                                                               contentHeight: measuredHalfHeight)
        let maxHeight = SpatialNavigationCoordinator.dockHeight(for: .expanded, container: containerHeight)
        // Follow the finger while swiping up from the bottom bar: without this
        // the dock would only appear on release. liveDockDrag is negative while
        // dragging up (0 otherwise).
        let live = state == .collapsed ? -spatial.liveDockDrag : 0
        let height = min(max(base + live - drag, 0), maxHeight)
        let progress = maxHeight > 0 ? min(height / SpatialNavigationCoordinator.dockHeight(for: .half, container: containerHeight, contentHeight: measuredHalfHeight), 1) : 0
        let shape = UnevenRoundedRectangle(topLeadingRadius: SpatialSheetMetrics.cornerRadius,
                                           bottomLeadingRadius: 0, bottomTrailingRadius: 0,
                                           topTrailingRadius: SpatialSheetMetrics.cornerRadius, style: .continuous)
        ZStack(alignment: .bottom) {
            if open || drag != 0 || live > 0 {
                Color.black
                    .opacity((reduceTransparency ? 0.5 : (scheme == .dark ? 0.4 : 0.24)) * progress)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { collapse() }
                    .accessibilityLabel("Close Modules Dock")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("spatial.dock.scrim")
                    .transition(.opacity)

                VStack(spacing: 0) {
                    handle
                    InstalledModulesPanel(dockState: open ? state : shownState, onClose: collapse,
                                          onHalfContentHeight: adoptHalfContentHeight)
                        .environment(\.spatialSheetContext, SpatialSheetContext(isRoot: true))
                }
                .frame(height: max(height, 1), alignment: .top)
                .frame(maxWidth: horizontalSizeClass == .regular ? 600 : .infinity)
                .background { SpatialSheetBackground(shape: shape, opaque: reduceTransparency) }
                .clipShape(shape)
                .shadow(color: .black.opacity(reduceTransparency ? 0 : 0.18), radius: 20, y: -4)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityIdentifier("spatial.dock")
                .accessibilityAction(.escape) { collapse() }
                .accessibilityAction(named: "Expand Modules Dock") { set(.expanded) }
                .accessibilityAction(named: "Shrink Modules Dock") { set(.half) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(edges: .bottom)
        .animation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade : SpatialSheetMetrics.settleSpring, value: state)
        .onChange(of: state) { _, new in if new != .collapsed { shownState = new } }
        // A light tick each time the dock settles on a new detent.
        .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: state)
    }

    /// Grabber strip: the drag zone (the grid below keeps its own scroll and taps).
    /// The shared `ModulaSheetHandle` (with the one-time stretch cue) replaces the
    /// hand-drawn 40×5 capsule; the zone, gestures and identifiers are unchanged.
    private var handle: some View {
        ModulaSheetHandle()
            .frame(maxWidth: .infinity, minHeight: 28)
            .contentShape(Rectangle())
            // Tap the grabber to toggle half ↔ full height.
            .onTapGesture { set(spatial.dockState == .expanded ? .half : .expanded) }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .updating($drag) { value, state, transaction in
                        transaction.disablesAnimations = true
                        state = value.translation.height
                    }
                    .onEnded { value in
                        let target = SpatialNavigationCoordinator.settledDock(
                            from: spatial.dockState, translation: value.translation.height,
                            predicted: value.predictedEndTranslation.height, container: containerHeight,
                            contentHeight: measuredHalfHeight)
                        set(target)
                    }
            )
            .accessibilityLabel(spatial.dockState == .expanded ? "Shrink Modules Dock" : "Expand Modules Dock")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("spatial.dock.handle")
    }

    private func set(_ state: SpatialDockState) {
        let changed = state != spatial.dockState
        withAnimation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade : SpatialSheetMetrics.settleSpring) {
            spatial.setDock(state)
        }
        if changed { HapticEngine.shared.play(state == .collapsed ? .navigation : .selection) }
    }

    private func collapse() { set(.collapsed) }
}

// MARK: - Search overlay

/// Search as a fourth spatial layer: a top-anchored panel that morphs down out
/// of the Dynamic Island over the screen it was opened from. Closing it reveals
/// exactly that screen — there is no stack to pop and no tab to land on, which
/// is the fix for back-from-Search landing on Discover. The panel's height
/// follows the finger on the handle and settles on the nearest detent; the
/// keyboard drives the detents (up = full, down = peek).
private struct SpatialSearchLayer: View {
    let containerHeight: CGFloat
    let containerWidth: CGFloat
    let topInset: CGFloat
    let reduceTransparency: Bool
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    /// Live handle drag (positive = down, the panel grows). A plain state, not
    /// a gesture state, so the dismiss can snapshot the pulled morph before the
    /// drag resets instead of fighting it.
    @State private var dragOffset: CGFloat = 0
    /// Last open detent, kept while the panel animates closed (the coordinator's
    /// `searchState` falls back to peek when closed).
    @State private var shownState: SpatialSearchState = .full
    /// Last measured peek content height (header + chips + idle sections),
    /// reported by the Search screen. Nil until the first measurement lands.
    @State private var peekContentHeight: CGFloat?
    /// Entrance morph progress: 0 = the island capsule, 1 = the settled panel.
    @State private var morph: CGFloat = 0
    /// Kept true while the panel animates closed, so the dismiss morph plays.
    @State private var shown = false
    /// Keyboard height, from the show/hide notifications.
    @State private var keyboardHeight: CGFloat = 0
    /// True once the keyboard has been up during this open (guards the
    /// hide → peek settle against the open, when the keyboard never showed).
    @State private var keyboardWasUp = false
    /// Height the panel melts from on dismiss (frozen at close so the keyboard
    /// falling away mid-dismiss doesn't grow the panel back).
    @State private var dismissPanelHeight: CGFloat?

    private var spatial: SpatialNavigationCoordinator { app.navigation.spatial }

    /// The island seed for this device (the panel's anchor).
    private var metrics: IslandBannerMetrics {
        IslandBannerMetrics.resolve(safeAreaTop: topInset, containerWidth: containerWidth)
    }
    /// Width rule is the profile sheet's: 95 % of the container, centred.
    private var panelWidth: CGFloat { SpatialSheetMetrics.sheetWidth(for: containerWidth) }
    /// Measured peek height: the screen's content plus the handle zone.
    private var measuredPeekHeight: CGFloat? { peekContentHeight.map { $0 + 28 } }
    /// Detent while open; the last open detent while animating closed.
    private var effectiveState: SpatialSearchState {
        spatial.isSearchOpen ? spatial.searchState : shownState
    }
    private var baseHeight: CGFloat {
        SpatialNavigationCoordinator.searchHeight(
            for: effectiveState, container: containerHeight,
            contentHeight: measuredPeekHeight, keyboardHeight: keyboardHeight)
    }
    /// Finger-tracked while dragging the handle down; upward drags melt back
    /// into the island via the morph pull (the toast's swipe-to-dismiss).
    private var panelHeight: CGFloat { baseHeight + max(0, dragOffset) }
    private var morphPanelHeight: CGFloat {
        spatial.isSearchOpen ? panelHeight : (dismissPanelHeight ?? panelHeight)
    }
    /// The toast's pull: dragging up pulls the morph back toward the island.
    private var pull: CGFloat {
        dragOffset < 0 ? max(0, 1 + dragOffset / 140) : 1
    }
    /// The morph actually rendered: the entrance/dismiss progress, pulled by
    /// the live handle drag.
    private var m: CGFloat { morph * pull }
    private var bodyRect: CGRect {
        SearchIslandMorphGeometry.bodyRect(metrics: metrics, containerWidth: containerWidth,
                                           panelWidth: panelWidth, panelHeight: morphPanelHeight, morph: m)
    }
    private var canvasColor: Color {
        ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
    }
    /// The panel's shape: square top edge, rounded bottom corners.
    private var shape: UnevenRoundedRectangle { SearchIslandMorphGeometry.panelShape() }
    /// Content fades/scales in with the morph, like the toast's content.
    private var contentOpacity: Double { Double(searchMorphSmoothstep(0.6, 0.92, m)) }
    private var contentBlur: CGFloat { (1 - searchMorphSmoothstep(0.6, 0.95, m)) * 6 }
    private var contentScale: CGFloat { 0.88 + 0.12 * searchMorphSmoothstep(0.5, 1, m) }
    /// The real panel background hands over from the entrance silhouette.
    private var backgroundOpacity: Double { Double(searchMorphSmoothstep(0.8, 1, m)) }

    var body: some View {
        ZStack(alignment: .top) {
            if shown {
                // Scrim (the dock's numbers), tap-to-close.
                Color.black
                    .opacity((reduceTransparency ? 0.5 : (scheme == .dark ? 0.4 : 0.24)) * Double(m))
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { close() }
                    .accessibilityLabel("Close Search")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("spatial.search.scrim")
                    .transition(reduceMotion ? .opacity : .identity)

                // Entrance silhouette: the panel growing out of the island.
                // Hands over to the real background as it settles (same rect,
                // same colour family). Fade only under Reduce Motion.
                if !reduceMotion {
                    SearchIslandMorph(metrics: metrics, containerWidth: containerWidth,
                                      panelWidth: panelWidth, panelHeight: morphPanelHeight,
                                      fill: canvasColor, morph: m)
                        .opacity(1 - backgroundOpacity)
                        .allowsHitTesting(false)
                }

                // The panel itself.
                VStack(spacing: 0) {
                    SearchScreen(route: .root(nil), presentation: .overlay,
                                 overlay: SearchOverlayContext(
                                    close: { close() },
                                    openDestination: { route in
                                        close()
                                        app.navigation.open(route)
                                    }
                                )) { height in
                        adoptPeekContentHeight(height)
                    }
                    .opacity(contentOpacity)
                    .blur(radius: contentBlur)
                    .scaleEffect(contentScale, anchor: .top)
                    handle
                }
                .frame(width: bodyRect.width, height: max(bodyRect.height, 1))
                .background { SpatialSheetBackground(shape: shape, opaque: reduceTransparency).opacity(backgroundOpacity) }
                .clipShape(shape)
                .shadow(color: .black.opacity(reduceTransparency ? 0 : 0.18), radius: 20, x: 0, y: 6)
                .offset(y: bodyRect.minY)
                .transition(reduceMotion ? .opacity : .identity)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityIdentifier("spatial.search")
                .accessibilityAction(.escape) { close() }
                .accessibilityAction(named: "Expand Search") { set(.full) }
                .accessibilityAction(named: "Shrink Search") { set(.peek) }
                .onKeyPress(.escape) {
                    close()
                    return .handled
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade : SpatialSheetMetrics.settleSpring, value: spatial.searchState)
        .animation(reduceMotion ? SpatialSheetMetrics.reduceMotionFade : SpatialSheetMetrics.settleSpring, value: keyboardHeight)
        .onChange(of: spatial.searchState) { _, new in
            if spatial.isSearchOpen { shownState = new }
        }
        .onChange(of: spatial.isSearchOpen) { _, open in
            if open {
                keyboardWasUp = false
                keyboardHeight = 0
                dragOffset = 0
                dismissPanelHeight = nil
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
                dismissPanelHeight = panelHeight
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
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            keyboardHeight = keyboardHeight(from: note)
            keyboardWasUp = true
            // Tapping the field again (or the keyboard rising for any reason)
            // returns to full; opening already lands on full, so this is a no-op there.
            if spatial.isSearchOpen, spatial.searchState == .peek {
                spatial.setSearch(.full)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardHeight = 0
            // Dismissing the keyboard settles to peek; the panel stays open.
            // `keyboardWasUp` guards the open, when the keyboard never showed.
            if keyboardWasUp, spatial.isSearchOpen, spatial.searchState == .full {
                spatial.setSearch(.peek)
            }
            keyboardWasUp = false
        }
    }

    /// Grabber strip at the panel's bottom edge (the free edge, opposite the
    /// island anchor): drag up to melt back into the island, down to expand;
    /// tap toggles peek ↔ full. The shared `ModulaSheetHandle`, as the dock's.
    private var handle: some View {
        ModulaSheetHandle()
            .frame(maxWidth: .infinity, minHeight: 28)
            .contentShape(Rectangle())
            .onTapGesture { set(spatial.searchState == .full ? .peek : .full) }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .onChanged { value in dragOffset = value.translation.height }
                    .onEnded { value in
                        let target = SpatialNavigationCoordinator.settledSearch(
                            from: spatial.searchState, translation: value.translation.height,
                            predicted: value.predictedEndTranslation.height, container: containerHeight,
                            contentHeight: measuredPeekHeight, keyboardHeight: keyboardHeight)
                        if let target {
                            let changed = target != spatial.searchState
                            withAnimation(settle) {
                                dragOffset = 0
                                spatial.setSearch(target)
                            }
                            if changed { HapticEngine.shared.play(.selection) }
                        } else {
                            // Melt back into the island from the pulled position
                            // (the toast snapshots the pulled morph on dismiss).
                            // Reset the drag first so the pull is 1 when the
                            // snapshot lands — otherwise it applies twice.
                            let endPull = value.translation.height < 0
                                ? max(0, 1 + value.translation.height / 140) : 1
                            dragOffset = 0
                            morph = morph * endPull
                            close()
                        }
                    }
            )
            .accessibilityLabel(spatial.searchState == .full ? "Shrink Search" : "Expand Search")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("spatial.search.handle")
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

    /// Adopts the panel's peek content height; the peek detent follows it
    /// (capped at 55 % by `searchHeight`). Deduped like the dock's.
    private func adoptPeekContentHeight(_ height: CGFloat) {
        guard height > 0, abs((peekContentHeight ?? -1) - height) > 0.5 else { return }
        peekContentHeight = height
    }

    private func keyboardHeight(from note: Notification) -> CGFloat {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return 0 }
        return max(0, containerHeight - frame.minY)
    }

    private func set(_ state: SpatialSearchState) {
        let changed = state != spatial.searchState
        withAnimation(settle) { spatial.setSearch(state) }
        if changed { HapticEngine.shared.play(.selection) }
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
