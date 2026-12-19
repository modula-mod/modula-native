import SwiftUI
import UIKit

/// Directional pull-to-refresh: center refreshes, slide left opens Command Center, slide right opens Search, and a further slide right opens AI Mode.
enum ModulaPullDestination: String, CaseIterable, Equatable, Sendable {
    case command
    case refresh
    case search
    case ai

    var title: String {
        switch self {
        case .command: "Command"
        case .refresh: "Refresh"
        case .search: "Search"
        case .ai: "AI Mode"
        }
    }

    var symbol: String {
        switch self {
        case .command: "sparkles"
        case .refresh: "arrow.clockwise"
        case .search: "magnifyingglass"
        case .ai:
            UIImage(systemName: "pencil.and.scribble") == nil ? "square.and.pencil" : "pencil.and.scribble"
        }
    }

    /// `includeSearch` is the Gestures setting: with pull-to-search off the
    /// right-hand slide simply has no Search slot (refresh until the AI
    /// threshold), and the always-visible search controls are the route.
    /// One pull commits exactly one destination, so choosing Search can
    /// never also refresh or show a refresh spinner.
    static func resolve(horizontal: CGFloat, sideThreshold: CGFloat = 88, aiThreshold: CGFloat = 168,
                        includeSearch: Bool = true) -> Self {
        if horizontal <= -sideThreshold { return .command }
        if horizontal >= aiThreshold { return .ai }
        if includeSearch, horizontal >= sideThreshold { return .search }
        return .refresh
    }

    static func shown(includeSearch: Bool) -> [Self] {
        allCases.filter { includeSearch || $0 != .search }
    }
}

/// Live pull chrome so feed content can frost instead of leaving a dead void.
private struct ModulaPullProgressKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

private struct ModulaPullDistanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var modulaPullProgress: CGFloat {
        get { self[ModulaPullProgressKey.self] }
        set { self[ModulaPullProgressKey.self] = newValue }
    }

    var modulaPullDistance: CGFloat {
        get { self[ModulaPullDistanceKey.self] }
        set { self[ModulaPullDistanceKey.self] = newValue }
    }
}

struct ModulaPullActionsChooser: View {
    var destination: ModulaPullDestination
    var refreshing: Bool
    var progress: CGFloat = 1
    var liftsAboveContent = true
    var includeSearch = true

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var settle: CGFloat {
        let t = min(max(progress, refreshing ? 1 : 0), 1)
        return t * t * (3 - 2 * t)
    }

    var body: some View {
        let opaque = reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
        let frost = reduceMotion ? 0 : (1 - settle) * 12
        HStack(spacing: ModulaSpacing.hairline) {
            ForEach(ModulaPullDestination.shown(includeSearch: includeSearch), id: \.self) { item in
                slot(item)
            }
        }
        .padding(.horizontal, ModulaSpacing.xxs)
        .padding(.vertical, 3)
        .background {
            if !opaque {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .blur(radius: reduceMotion ? 0 : 14)
                    .opacity(0.35 + (0.45 * settle))
                    .padding(.horizontal, -12)
                    .padding(.vertical, -8)
            }
        }
        .modulaChrome(in: Capsule(), opaque: opaque)
        .shadow(color: .black.opacity((opaque ? 0.04 : 0.10) * settle), radius: 12, y: 6)
        .blur(radius: frost)
        .opacity(0.18 + (0.82 * settle))
        .scaleEffect(reduceMotion ? 1 : 0.90 + (0.10 * settle), anchor: .top)
        .padding(.horizontal, 20)
        // Sit on the frosted feed, just under the nav — never floating in a black hole.
        .offset(y: liftsAboveContent ? 16 : 12)
        .allowsHitTesting(false)
        .accessibilityIdentifier("pull.actions")
        .accessibilityLabel(destination.title)
    }

    private func slot(_ item: ModulaPullDestination) -> some View {
        let selected = destination == item
        let accent = app.appearance.liveAccent
        let appear = slotAppear(item)
        return VStack(spacing: ModulaSpacing.hairline) {
            if refreshing, item == .refresh {
                ProgressView()
                    .controlSize(.regular)
                    .tint(accent)
            } else {
                Image(systemName: item.symbol)
                    .font(.system(size: 16, weight: selected ? .semibold : .medium))
                    .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? false : selected)
            }
            Text(item.title)
                .font(.caption2.weight(selected ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .foregroundStyle(selected ? accent : .secondary)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background {
            if selected {
                Capsule()
                    .fill(accent.opacity(0.14 * appear))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
            }
        }
        .blur(radius: reduceMotion ? 0 : (1 - appear) * 7)
        .opacity(0.12 + (0.88 * appear))
        .accessibilityHidden(true)
        .accessibilityIdentifier("pull.actions.\(item.rawValue)")
    }

    private func slotAppear(_ item: ModulaPullDestination) -> CGFloat {
        let delay: CGFloat = switch item {
        case .command: 0
        case .refresh: 0.08
        case .search: 0.16
        case .ai: 0.24
        }
        return min(max((settle - delay) / max(1 - delay, 0.01), 0), 1)
    }
}

struct ModulaPullActionsModifier: ViewModifier {
    var onRefresh: () async -> Void
    var onCommand: () -> Void
    var onSearch: () -> Void
    var onAI: () -> Void
    var liftsAboveContent = true

    @State private var pull: CGFloat = 0
    @State private var horizontal: CGFloat = 0
    @State private var armed = false
    @State private var destination: ModulaPullDestination = .refresh
    @State private var refreshing = false
    @State private var atTop = true
    @State private var interacting = false
    @State private var anchorY: CGFloat = 0
    @State private var frozenAnchorY: CGFloat?
    @State private var ownerID = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppEnvironment.self) private var app
    /// Gestures setting. Off removes only the Search slot from this pull;
    /// Search itself stays one tap away on every screen that pulls.
    @AppStorage("settings.gestures.pullToSearch") private var pullToSearch = true

    private let revealDistance: CGFloat = 48
    private let armDistance: CGFloat = 108
    private let commitDistance: CGFloat = 96
    private let cancelDistance: CGFloat = 52
    private let sideThreshold: CGFloat = 88

    private var progress: CGFloat {
        // The finger's pull only: once committed the island owns the
        // state and the content rests at full size again.
        min(max(pull / armDistance, 0), 1)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.modulaPullProgress, progress)
            .environment(\.modulaPullDistance, pull)
            .onScrollGeometryChange(for: PullMetrics.self) { geometry in
                let overscroll = -(geometry.contentOffset.y + geometry.contentInsets.top)
                return PullMetrics(
                    pull: max(0, overscroll),
                    atTop: geometry.contentOffset.y + geometry.contentInsets.top <= 4
                )
            } action: { _, metrics in
                atTop = metrics.atTop
                if refreshing { return }
                pull = metrics.pull
                if pull >= armDistance {
                    armed = true
                } else if interacting, armed, pull < cancelDistance {
                    cancelArm()
                }
            }
            .onScrollPhaseChange { _, phase in
                let touching = phase == .interacting || phase == .tracking
                interacting = touching
                guard !refreshing else { return }
                if !touching {
                    if armed, pull >= commitDistance {
                        commit()
                    } else if armed {
                        reset()
                    }
                }
            }
            .gesture(directionGesture)
            .scrollClipDisabled()
            // The frost + chooser render at the app root (ModulaPullOverlayHost) so the blur
            // covers the whole screen — header, tab bar, Tools bar and edge rail included.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { if !ShellChromeFreeze.isSidebarDragging { anchorY = $0 } else { frozenAnchorY = $0 } }
            .onReceive(NotificationCenter.default.publisher(for: ShellChromeFreeze.didThaw)) { _ in
                if let frozenAnchorY { anchorY = frozenAnchorY }
                frozenAnchorY = nil
            }
            .onChange(of: overlayState) { _, state in publish(state) }
            .onDisappear { ModulaPullOverlayCenter.shared.clear(owner: ownerID) }
            // With pull-to-search off the Search action is not registered at
            // all — a VoiceOver user is never offered an action that does
            // nothing. Search stays one visible tap away on every screen.
            .accessibilityActions {
                Button("Refresh") { Task { await runRefresh() } }
                Button("Command Centre") { onCommand() }
                if pullToSearch {
                    Button("Search") { onSearch() }
                }
                Button("AI Mode") { onAI() }
            }
    }

    private var overlayState: ModulaPullOverlayState? {
        // On commit the chooser collapses and the island session owns
        // refreshing (2026-12-16): no frost, no detached spinner under
        // the Dynamic Island. Scroll geometry and arming are untouched.
        guard !refreshing, progress > 0.05 else { return nil }
        return ModulaPullOverlayState(
            progress: progress,
            chooserVisible: pull >= revealDistance || refreshing,
            chooserProgress: refreshing ? 1 : min(max((pull - revealDistance) / max(armDistance - revealDistance, 1), 0), 1),
            destination: destination,
            refreshing: refreshing,
            interacting: interacting,
            anchorY: anchorY,
            liftsAboveContent: liftsAboveContent,
            includeSearch: pullToSearch
        )
    }

    private func publish(_ state: ModulaPullOverlayState?) {
        let center = ModulaPullOverlayCenter.shared
        if let state {
            center.show(state, owner: ownerID) { reset() }
        } else {
            center.clear(owner: ownerID)
        }
    }

    private var directionGesture: ModulaSimultaneousDrag {
        // UIKit simultaneous, never a SwiftUI DragGesture on the scroll
        // view itself: on iOS 26 that starves the scroll pan it is
        // supposed to observe (2026-12-13 P0).
        ModulaSimultaneousDrag(minimumDistance: 28, onChanged: { value in
                guard !refreshing else { return }
                guard atTop || pull > 24 else { return }
                // Never claim a drag that began in the swipe-back edge.
                guard value.startLocation.x >= 28 else { return }
                guard value.translation.height > 36 || pull > 40 else { return }
                horizontal = value.translation.width
                let next = ModulaPullDestination.resolve(horizontal: horizontal, sideThreshold: sideThreshold, includeSearch: pullToSearch)
                if next != destination {
                    destination = next
                    HapticEngine.shared.play(.selection)
                }
        }, onEnded: { _ in
            if !interacting, armed, pull >= commitDistance {
                commit()
            } else if !interacting {
                reset()
            }
        })
    }

    private func commit() {
        guard armed, !refreshing else {
            reset()
            return
        }
        armed = false
        let chosen = destination
        horizontal = 0
        switch chosen {
        case .refresh:
            Task { await runRefresh() }
        case .command:
            reset()
            HapticEngine.shared.play(.contextOpen)
            onCommand()
        case .search:
            reset()
            HapticEngine.shared.play(.navigation)
            onSearch()
        case .ai:
            reset()
            HapticEngine.shared.play(.contextOpen)
            onAI()
        }
    }

    private func runRefresh() async {
        refreshing = true
        destination = .refresh
        pull = 0
        HapticEngine.shared.play(.confirmation)
        await ModulaToastCenter.shared.runRefresh { await onRefresh() }
        refreshing = false
        reset()
    }

    private func cancelArm() {
        armed = false
        horizontal = 0
        destination = .refresh
    }

    private func reset() {
        cancelArm()
        if !refreshing {
            pull = 0
        }
    }
}

private struct PullMetrics: Equatable {
    var pull: CGFloat
    var atTop: Bool
}

struct ModulaShellPullActionsModifier: ViewModifier {
    var onRefresh: () async -> Void
    var liftsAboveContent = true
    @Environment(AppEnvironment.self) private var app

    func body(content: Content) -> some View {
        content.modulaPullActions(
            onRefresh: onRefresh,
            onCommand: {
                // The pull's Command slot opens the one Command Center (the sheet).
                PresentationCoordinator.present(.commandCenter, in: app.navigation)
            },
            onSearch: {
                app.navigation.open(.search(.root(nil)))
            },
            onAI: {
                PresentationCoordinator.present(.intelligenceChat, in: app.navigation)
            },
            liftsAboveContent: liftsAboveContent
        )
    }
}

extension View {
    func modulaPullActions(
        onRefresh: @escaping () async -> Void,
        onCommand: @escaping () -> Void,
        onSearch: @escaping () -> Void,
        onAI: @escaping () -> Void,
        liftsAboveContent: Bool = true
    ) -> some View {
        modifier(ModulaPullActionsModifier(
            onRefresh: onRefresh,
            onCommand: onCommand,
            onSearch: onSearch,
            onAI: onAI,
            liftsAboveContent: liftsAboveContent
        ))
    }

    func modulaShellPullActions(
        liftsAboveContent: Bool = true,
        onRefresh: @escaping () async -> Void
    ) -> some View {
        modifier(ModulaShellPullActionsModifier(onRefresh: onRefresh, liftsAboveContent: liftsAboveContent))
    }

    func modulaPullContentEffects() -> some View {
        modifier(ModulaPullContentEffectsModifier())
    }
}

/// Blurs and lifts the live feed into the overscroll so Command/Refresh/Search/AI sit on content, not a hole.
private struct ModulaPullContentEffectsModifier: ViewModifier {
    @Environment(\.modulaPullProgress) private var progress
    @Environment(\.modulaPullDistance) private var pull
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let t = min(max(progress, 0), 1)
        content
            .opacity(1 - t * 0.06)
            .scaleEffect(reduceMotion ? 1 : 1 - t * 0.02, anchor: .top)
            .offset(y: reduceMotion ? 0 : -min(pull * 0.68, 88))
    }
}

struct ModulaPullOverlayState: Equatable {
    var progress: CGFloat
    var chooserVisible: Bool
    var chooserProgress: CGFloat
    var destination: ModulaPullDestination
    var refreshing: Bool
    var interacting: Bool
    var anchorY: CGFloat
    var liftsAboveContent: Bool
    var includeSearch: Bool
}

/// Shared pull-menu state so the frost can live above the whole shell.
@MainActor @Observable
final class ModulaPullOverlayCenter {
    static let shared = ModulaPullOverlayCenter()
    private(set) var state: ModulaPullOverlayState?
    /// Set when the user taps outside during a refresh; hides the chrome until the pull cycle ends.
    private(set) var dismissed = false
    @ObservationIgnored private var owner: UUID?
    @ObservationIgnored private var onDismiss: (() -> Void)?

    func show(_ state: ModulaPullOverlayState, owner: UUID, onDismiss: @escaping () -> Void) {
        if self.owner != owner { dismissed = false }
        self.owner = owner
        self.onDismiss = onDismiss
        if self.state != state { self.state = state }
    }

    func clear(owner: UUID) {
        guard self.owner == owner else { return }
        state = nil
        dismissed = false
        self.owner = nil
        onDismiss = nil
    }

    func dismiss() {
        dismissed = true
        onDismiss?()
    }
}

/// The pull's island seed, as pure measures.
///
/// One black capsule whose top edge and centre never leave the
/// hardware cutout: it starts at the cutout's exact size and the
/// finger grows it downwards and outwards, so there is no frame
/// in which a separate pill exists below the island. The visual
/// stretch saturates well before the arm distance -- the arm is
/// deliberately long so a sideways slide can choose Command,
/// Search or AI, and a seed that only finished growing at the
/// arm looked like nothing happening for most of a real pull
/// (Andrei, 2026-12-17). Thresholds, destinations and commit
/// are untouched; only what the finger sees arrives sooner.
///
/// No Live Activity and no claim of one: Apple gives an app no
/// drawing inside the hardware island, so this is the app's own
/// black seed aligned on the cutout (see IslandToastGeometry).
///
/// Growth budget (2026-12-18, corrected 2026-12-19): the seed
/// is the real ~125 pt cutout and growth is capped at +36 wide
/// / +36 tall, so the shape peaks at ~161 pt wide. The
/// 2026-12-18 budget was computed against a 168 pt seed in the
/// belief that 168 was the cutout; 168 × 37 is in fact the
/// Minimal Live Activity footprint (cutout + side slots), and
/// the first version's 126 pt seed was the true cutout class
/// all along (Andrei's researched dimensions, 2026-12-19). At
/// 168 + 36 the black shape peaked around 204 pt wide -- a
/// blob dwarfing the island, not the island stretching
/// (Andrei's 2026-12-18 video: "the one you've made is
/// bigger"). The destination mark needs the grown band below
/// the cutout, not a second, larger pill around the hardware.
enum ModulaPullIslandGeometry {
    /// Pull progress at which the seed is visually whole. The
    /// finger may travel on to the arm; the island has already
    /// answered.
    static let visualSaturation: CGFloat = 0.62
    static let grownExtraWidth: CGFloat = 36
    static let grownExtraHeight: CGFloat = 36

    struct Layout: Equatable {
        var frame: CGRect
        var stretch: CGFloat
        /// Centre of the destination mark: inside the grown part
        /// below the cutout, never under the hardware itself.
        var markCenter: CGPoint
        var markOpacity: CGFloat
    }

    static func resolve(metrics: IslandBannerMetrics, containerWidth: CGFloat,
                        progress: CGFloat) -> Layout {
        let raw = min(max(progress, 0), 1)
        let t = min(raw / visualSaturation, 1)
        let stretch = t * t * (3 - 2 * t)
        let width = metrics.seedWidth + grownExtraWidth * stretch
        let height = metrics.seedHeight + grownExtraHeight * stretch
        let frame = CGRect(x: (containerWidth - width) / 2, y: metrics.topPadding,
                           width: width, height: height)
        // The mark lives in the part the finger grew, centred
        // between the cutout's foot and the seed's foot.
        let cutoutBottom = metrics.topPadding + metrics.seedHeight
        return Layout(
            frame: frame,
            stretch: stretch,
            markCenter: CGPoint(x: containerWidth / 2,
                                y: (cutoutBottom + frame.maxY) / 2),
            markOpacity: min(max((stretch - 0.25) / 0.45, 0), 1))
    }
}

/// Full-screen frost + pull chooser, mounted at the app root above all chrome.
struct ModulaPullOverlayHost: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    private var center = ModulaPullOverlayCenter.shared

    var body: some View {
        if let state = center.state, !center.dismissed {
            let p = min(max(state.progress, 0), 1)
            let opaque = reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
            ZStack(alignment: .top) {
                Group {
                    if opaque {
                        // No translucency: a solid-ish dim instead of a blur.
                        Color.black.opacity((colorScheme == .dark ? 0.55 : 0.28) * p)
                    } else {
                        ZStack {
                            Rectangle()
                                .fill(.ultraThinMaterial)
                                // Reduce Motion: no progressive ramp, just present.
                                .opacity(reduceMotion ? 0.9 : Double(min(0.2 + p * 0.75, 0.95)))
                            Color.black.opacity((colorScheme == .dark ? 0.22 : 0.08) * (reduceMotion ? 1 : p))
                        }
                    }
                }
                .ignoresSafeArea()
                .contentShape(Rectangle())
                // While the finger drives the pull, let touches reach the scroll view; once released
                // (e.g. refreshing) the frost is a tap-to-dismiss surface.
                .allowsHitTesting(!state.interacting)
                .onTapGesture { center.dismiss() }
                .accessibilityLabel("Dismiss")
                .accessibilityAddTraits(.isButton)

                // The island itself answers the finger. One black
                // capsule anchored on the cutout (see
                // ModulaPullIslandGeometry): the finger grows the
                // island, the current destination's mark sits in
                // the grown part below the hardware, and on a
                // refresh commit the toast session takes over the
                // same silhouette. It shows for every destination,
                // not only Refresh -- sliding sideways used to
                // make the island vanish mid-pull -- and it is not
                // gated on decorative-motion policy, because a
                // shape under the person's own finger is direct
                // manipulation, not decoration; Reduce Motion only
                // stills the mark's turn. No system spinner.
                let islandMetrics = IslandBannerMetrics.resolve(
                    safeAreaTop: ModulaToastWindow.effectiveSafeAreaTop(0),
                    containerWidth: UIScreen.main.bounds.width)
                if islandMetrics.style == .island {
                    let seed = ModulaPullIslandGeometry.resolve(
                        metrics: islandMetrics,
                        containerWidth: UIScreen.main.bounds.width,
                        progress: state.progress)
                    ZStack(alignment: .topLeading) {
                        Capsule(style: .continuous).fill(.black)
                            .frame(width: seed.frame.width, height: seed.frame.height)
                            .position(x: seed.frame.midX, y: seed.frame.midY)
                        if seed.markOpacity > 0 {
                            Image(systemName: state.destination.symbol)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .rotationEffect(.degrees(
                                    state.destination == .refresh
                                        && !ModulaEffectGate.reduceMotion(reduceMotion)
                                        ? Double(seed.stretch) * 180 : 0))
                                .opacity(Double(seed.markOpacity))
                                .position(seed.markCenter)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }

                if state.chooserVisible {
                    ModulaPullActionsChooser(
                        destination: state.destination,
                        refreshing: state.refreshing,
                        progress: state.chooserProgress,
                        liftsAboveContent: state.liftsAboveContent,
                        includeSearch: state.includeSearch
                    )
                    .padding(.top, max(state.anchorY, 0) + 6)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
            .transition(.opacity)
        }
    }
}
