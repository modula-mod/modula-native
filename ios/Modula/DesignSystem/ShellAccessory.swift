import SwiftUI
import UIKit

// MARK: - Shell accessory configuration

struct ShellAccessoryAction: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let enabled: Bool
    let accessibilityIdentifier: String
}

struct ShellAccessoryConfiguration: Equatable {
    var title: String
    var symbol: String
    var actions: [ShellAccessoryAction]
    var showsSearch: Bool
    var showsMore: Bool

    @MainActor
    static func configuration(for route: AppRoute, activity: ActivityStore?, signedIn: Bool) -> Self {
        switch route {
        case .activity(let mode):
            let state = activity?.state(for: mode)
            let hasUnread = (state?.events.contains { !$0.isRead } ?? false)
                || ((state?.unreadCount ?? 0) > 0)
            return Self(
                title: "Activity",
                symbol: "bell",
                actions: [
                    ShellAccessoryAction(id: "summary", title: "Summary", symbol: "sparkles", enabled: signedIn, accessibilityIdentifier: "accessory.summary"),
                    ShellAccessoryAction(id: "filter", title: "Options", symbol: "line.3.horizontal.decrease", enabled: signedIn, accessibilityIdentifier: "accessory.filter"),
                    ShellAccessoryAction(id: "mark-read", title: "Mark All Read", symbol: "checkmark.circle", enabled: signedIn && hasUnread, accessibilityIdentifier: "accessory.mark-read")
                ],
                showsSearch: false,
                showsMore: true
            )
        case .home:
            return Self(
                title: "Tools",
                symbol: "house",
                actions: [
                    ShellAccessoryAction(id: "feeds", title: "Feeds", symbol: "number", enabled: true, accessibilityIdentifier: "accessory.feeds"),
                    ShellAccessoryAction(id: "summary", title: "Summary", symbol: "sparkles", enabled: true, accessibilityIdentifier: "accessory.summary"),
                    // One-tap refresh; feed options + Manage following live once, in Feeds (was a duplicate "Tools" sheet).
                    ShellAccessoryAction(id: "refresh", title: "Refresh", symbol: "arrow.clockwise", enabled: true, accessibilityIdentifier: "accessory.refresh")
                ],
                showsSearch: false,
                showsMore: false
            )
        case .discover(let scope):
            return Self(
                title: "Tools",
                symbol: "safari",
                actions: [
                    // Trending and Topics have no filters: never offer an empty Customise sheet.
                    ShellAccessoryAction(id: "customise", title: "Customise", symbol: "slider.horizontal.3", enabled: scope.hasFilters, accessibilityIdentifier: "accessory.customise"),
                    ShellAccessoryAction(id: "refresh", title: "Refresh", symbol: "arrow.clockwise", enabled: true, accessibilityIdentifier: "accessory.refresh")
                ],
                showsSearch: false,
                showsMore: true
            )
        case .search:
            return Self(title: "Search", symbol: "magnifyingglass", actions: [], showsSearch: false, showsMore: false)
        case .productHub:
            return Self(title: "Modules", symbol: "shippingbox", actions: [], showsSearch: true, showsMore: true)
        case .profile, .me:
            return Self(
                title: "Tools",
                symbol: "person.crop.circle",
                actions: [
                    ShellAccessoryAction(id: "edit", title: "Edit", symbol: "pencil", enabled: true, accessibilityIdentifier: "accessory.edit"),
                    ShellAccessoryAction(id: "share", title: "Share", symbol: "square.and.arrow.up", enabled: true, accessibilityIdentifier: "accessory.share")
                ],
                showsSearch: false,
                showsMore: false
            )
        default:
            return Self(title: "Modula", symbol: "m.circle", actions: [], showsSearch: true, showsMore: true)
        }
    }
}

/// Quick tabs: the minimised accessory pill's location (which feed / destination
/// you are on) and its edge-loop swipe. The expanded accessory no longer hosts
/// a quick-tabs page — feeds switch from the Home segmented control.
enum ShellQuickTab: String, CaseIterable, Identifiable {
    case following, forYou, discover, modules

    var id: String { rawValue }

    var title: String {
        switch self {
        case .following: "Following"
        case .forYou: "For You"
        case .discover: "Discover"
        case .modules: "Modules"
        }
    }

    var symbol: String {
        switch self {
        case .following: "person.2"
        case .forYou: "sparkles"
        case .discover: "safari"
        case .modules: "square.grid.2x2"
        }
    }

    /// Next / previous quick tab in bar order (no wrap-around).
    func neighbour(_ step: Int) -> ShellQuickTab? {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return nil }
        let target = index + step
        return all.indices.contains(target) ? all[target] : nil
    }

    static func current(_ route: AppRoute) -> ShellQuickTab? {
        switch route {
        case .home("following"): .following
        case .home("for-you"): .forYou
        case .discover: .discover
        case .productHub: .modules
        default: nil
        }
    }

    @MainActor
    func open(in navigation: NavigationCoordinator) {
        switch self {
        case .following, .forYou:
            navigation.select(.home)
            navigation.binding(for: .home).wrappedValue = []
            navigation.replaceContext(with: .home(self == .following ? "following" : "for-you"))
        case .discover:
            navigation.select(.discover)
        case .modules:
            navigation.select(.modules)
        }
    }
}

enum ShellIntelligenceChatMetrics {
    static let buttonSize: CGFloat = 48
    static let dockSpacing: CGFloat = 10
}

/// Detached circular AI control — same language as the Music-style side buttons.
struct ShellIntelligenceChatButton: View {
    var compact = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = 0

    static var symbolName: String {
        UIImage(systemName: "pencil.and.scribble") == nil ? "square.and.pencil" : "pencil.and.scribble"
    }

    var body: some View {
        let opaque = reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
        let size: CGFloat = compact ? 28 : ShellIntelligenceChatMetrics.buttonSize
        Button {
            pulse += 1
            PresentationCoordinator.present(.intelligenceChat, in: app.navigation)
            HapticEngine.shared.play(.contextOpen)
        } label: {
            Image(systemName: Self.symbolName)
                .font(.system(size: compact ? 15 : 17, weight: .semibold))
                .foregroundStyle(.primary)
                .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? 0 : pulse)
                .frame(width: size, height: size)
                .modifier(ShellIntelligenceChatChrome(compact: compact, opaque: opaque))
                .modifier(ShellIntelligenceShimmer(isActive: !compact && !opaque))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(IntelligenceChatIdentity.title)
        .accessibilityShowsLargeContentViewer {
            Label(IntelligenceChatIdentity.title, systemImage: Self.symbolName)
        }
        .accessibilityHint("Opens \(IntelligenceChatIdentity.subtitle.lowercased()) chat")
        .accessibilityIdentifier("accessory.intelligence.chat")
    }
}

private struct ShellIntelligenceChatChrome: ViewModifier {
    var compact: Bool
    var opaque: Bool

    func body(content: Content) -> some View {
        if compact {
            content
        } else {
            content.modulaChrome(in: Circle(), opaque: opaque)
        }
    }
}

private struct ShellIntelligenceShimmer: ViewModifier {
    var isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app
    /// Round 22 speed: the shimmer stops ticking while the app is in the background / app switcher.
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        if !isActive || reduceMotion {
            content
        } else {
            TimelineView(.animation(minimumInterval: 1 / 24, paused: scenePhase != .active)) { timeline in
                let period = app.appearance.motion == .calm ? 5.2 : 3.8
                let phase = timeline.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: period) / period
                content.overlay {
                    Circle()
                        .stroke(
                            AngularGradient(
                                stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: .clear, location: 0.58),
                                    .init(color: Color.white.opacity(0.72), location: 0.74),
                                    .init(color: app.appearance.liveAccent.opacity(0.55), location: 0.84),
                                    .init(color: .clear, location: 0.96)
                                ],
                                center: .center,
                                angle: .degrees(phase * 360)
                            ),
                            lineWidth: 1.5
                        )
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

/// Destination tools row. AI Mode lives in the pull-from-top actions.
struct ShellAccessoryDock: View {
    let route: AppRoute
    var toolsChrome = true

    var body: some View {
        ShellAccessoryHost(route: route, nativeHosted: !toolsChrome)
            .frame(maxWidth: .infinity, minHeight: ShellIntelligenceChatMetrics.buttonSize)
            .accessibilityElement(children: .contain)
    }
}

/// System accessory only — width stays with the tab view.
/// Inline vs expanded comes from `tabViewBottomAccessoryPlacement`.
@available(iOS 26.0, *)
struct ShellAccessorySystemSlot: View {
    let route: AppRoute
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        if placement == .inline {
            inlineAccessory
        } else {
            ShellAccessoryDock(route: route, toolsChrome: false)
                .background {
                    TabAccessoryPlatterController(hidesExpandedPlatter: false)  // keep the system Liquid Glass platter
                        .frame(width: 0, height: 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        }
    }

    private var inlineAccessory: some View {
        let config = ShellAccessoryConfiguration.configuration(
            for: route,
            activity: app.activity,
            signedIn: app.auth.isSignedIn
        )
        let quick = ShellQuickTab.current(route)
        let title = quick?.title ?? config.title
        // Minimised on scroll: the accessory compacts into a single pill naming where you are.
        return HStack(spacing: 7) {
            Image(systemName: quick?.symbol ?? config.symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(app.appearance.liveAccent.gradient, in: Circle())
                .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? "" : config.symbol)
                .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace))
            if title == "Modula" {
                ModulaWordmark(height: 14)
            } else {
                Text(title)
                    .lineLimit(1)
                    .contentTransition(.interpolate)
            }
            Image(systemName: "chevron.up")
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.secondary)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.leading, ModulaSpacing.xxs)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity)
        .transition(.blurReplace.combined(with: .scale(0.86)))
        .animation(.snappy(duration: 0.28), value: title)
        .contentShape(Capsule())
        .modifier(QuickTabSwipe(current: quick))
        .onLongPressGesture(minimumDuration: 0.5) { PresentationCoordinator.present(.commandCenter, in: app.navigation) }
        .modifier(AccessoryModulesLift())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityHint("Swipe up for modules, swipe left or right to switch feeds")
        .accessibilityIdentifier("tab.accessory")
        .accessibilityAdjustableAction { direction in
            guard let quick else { return }
            switch direction {
            case .increment: quick.neighbour(1)?.open(in: app.navigation)
            case .decrement: quick.neighbour(-1)?.open(in: app.navigation)
            @unknown default: break
            }
        }
    }
}

/// Swipe sideways on the minimised accessory to move between Following / For You / Discover /
/// Modules. The pill follows the finger (rubber-banded at the ends) and settles without bounce.
private struct QuickTabSwipe: ViewModifier {
    let current: ShellQuickTab?
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.26, bounce: 0)))
    private var drag: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: reduceMotion ? 0 : drag)
            .opacity(1 - min(abs(drag) / 240, 0.35))
            .simultaneousGesture(
                DragGesture(minimumDistance: 14)
                    .updating($drag) { value, state, transaction in
                        guard current != nil, abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
                        transaction.disablesAnimations = true
                        let dx = value.translation.width
                        let blocked = current?.neighbour(dx < 0 ? 1 : -1) == nil
                        state = blocked ? dx * 0.25 : dx * 0.6
                    }
                    .onEnded { value in
                        guard let current, abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
                        let dx = abs(value.predictedEndTranslation.width) > abs(value.translation.width) * 1.5
                            ? value.predictedEndTranslation.width : value.translation.width
                        guard abs(dx) > 44, let next = current.neighbour(dx < 0 ? 1 : -1) else { return }
                        HapticEngine.shared.play(.selection)
                        withAnimation(.snappy(duration: 0.24)) { next.open(in: app.navigation) }
                    }
            )
    }
}

/// Main-thread flag the sidebar sets while its drag is live so UIKit chrome
/// hooks and Home observers stop writing during the interactive transform.
@MainActor
enum ShellChromeFreeze {
    /// Posted once the card has fully settled, so frozen writers can re-sync their latest value.
    static let cardSpace = "modula.shell.card"
    static let didThaw = Notification.Name("ShellChromeFreeze.didThaw")
    private static var liveDrag = false
    /// Mirrors `NavigationCoordinator.sidebarPresented`; while open the feed keeps its layout locked.
    static var sidebarPresented = false
    private static var settleUntil: CFTimeInterval = 0
    private static var thawScheduled = false

    /// True while the card is being dragged AND for the whole release / settle animation that
    /// follows. A fast flick ends the drag almost immediately, but the spring then moves the card
    /// for ~0.6s; geometry writers must stay frozen for all of it or they feed back into layout.
    /// Speed audit #18: the freeze was held 0.75 s (padded past the spring), so the feed
    /// stayed visibly stale for ¾ s after closing the sidebar. Now 0.35 s.
    static var isSidebarDragging: Bool {
        get { liveDrag || CACurrentMediaTime() < settleUntil }
        set {
            liveDrag = newValue
            holdForSettle()
        }
    }

    /// Keeps the freeze for the settle animation (was 0.75 s; speed audit #18).
    static func holdForSettle(_ duration: CFTimeInterval = 0.35) {
        settleUntil = max(settleUntil, CACurrentMediaTime() + duration)
        scheduleThaw()
    }

    private static func scheduleThaw() {
        guard !thawScheduled else { return }
        thawScheduled = true
        let delay = max(0.05, settleUntil - CACurrentMediaTime() + 0.02)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            thawScheduled = false
            if isSidebarDragging { scheduleThaw(); return }
            NotificationCenter.default.post(name: didThaw, object: nil)
        }
    }
}

@available(iOS 26.0, *)
private struct TabAccessoryPlatterController: UIViewRepresentable {
    var hidesExpandedPlatter: Bool

    func makeUIView(context: Context) -> TabAccessoryPlatterHook {
        let hook = TabAccessoryPlatterHook()
        hook.hidesExpandedPlatter = hidesExpandedPlatter
        return hook
    }

    func updateUIView(_ hook: TabAccessoryPlatterHook, context: Context) {
        hook.hidesExpandedPlatter = hidesExpandedPlatter
        hook.applySoon()
    }
}

/// Strips the system accessory glass capsule without touching our hosting content.
private final class TabAccessoryPlatterHook: UIView {
    var hidesExpandedPlatter = true
    private var hiddenViews: [UIView] = []
    private var clearedEffects: [(UIVisualEffectView, UIVisualEffect?)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        backgroundColor = .clear
        NotificationCenter.default.addObserver(self, selector: #selector(thawed), name: ShellChromeFreeze.didThaw, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func thawed() { applySoon() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applySoon()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applySoon()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applySoon()
    }

    private var applyPending = false
    private var lastHidden: Bool?

    /// Coalesced: at most one queued pass. The old version ran apply three
    /// times per layoutSubviews, and apply itself dirtied layout, so any
    /// per-frame layout (sidebar drag transforms the whole TabView) flooded
    /// the main queue and hung the app.
    func applySoon() {
        guard !applyPending else { return }
        applyPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.applyPending = false
            self.apply()
        }
    }

    func apply() {
        guard window != nil, !ShellChromeFreeze.isSidebarDragging else { return }
        let hide = shouldHidePlatter()
        // Idempotent: only touch UIKit when the decision actually changes.
        if lastHidden == hide, !hide { return }
        lastHidden = hide
        if hide {
            neutralize()
        } else {
            restore()
        }
    }

    private func shouldHidePlatter() -> Bool {
        if #available(iOS 26.0, *) {
            if traitCollection.tabAccessoryEnvironment == .inline { return false }
        }
        return hidesExpandedPlatter
    }

    private func neutralize() {
        let hosting = hostingAncestor()
        var current: UIView? = self
        var outsideHosting = hosting == nil
        while let view = current {
            if view is UITabBar || view is UIWindow { break }
            // Never climb past the tab bar controller's container into the
            // shell / sidebar card views.
            if view.next is UITabBarController { break }
            if let hosting, view === hosting {
                if view.backgroundColor != .clear { view.backgroundColor = .clear }
                if view.isOpaque { view.isOpaque = false }
                outsideHosting = true
                current = view.superview
                continue
            }
            guard outsideHosting else {
                current = view.superview
                continue
            }
            if view.backgroundColor != .clear { view.backgroundColor = .clear }
            if view.isOpaque { view.isOpaque = false }
            if let effectView = view as? UIVisualEffectView {
                clearEffect(effectView)
                for subview in effectView.subviews where subview !== effectView.contentView {
                    conceal(subview)
                }
            }
            if let parent = view.superview {
                for sibling in parent.subviews where sibling !== view {
                    concealChromeSibling(sibling)
                }
            }
            current = view.superview
        }
    }

    private func hostingAncestor() -> UIView? {
        var current: UIView? = self
        while let view = current {
            if String(describing: type(of: view)).localizedCaseInsensitiveContains("Hosting") {
                return view
            }
            current = view.superview
        }
        return nil
    }

    private func restore() {
        hiddenViews.forEach { $0.isHidden = false; $0.alpha = 1 }
        hiddenViews.removeAll()
        clearedEffects.forEach { $0.0.effect = $0.1 }
        clearedEffects.removeAll()
    }

    private func clearEffect(_ effectView: UIVisualEffectView) {
        guard effectView.effect != nil else { return }
        if !clearedEffects.contains(where: { $0.0 === effectView }) {
            clearedEffects.append((effectView, effectView.effect))
        }
        effectView.effect = nil
        effectView.backgroundColor = .clear
        effectView.isOpaque = false
    }

    private func concealChromeSibling(_ view: UIView) {
        if view is UITabBar { return }
        let name = String(describing: type(of: view))
        if name.localizedCaseInsensitiveContains("Hosting") { return }
        if name.localizedCaseInsensitiveContains("TabBar"),
           !name.localizedCaseInsensitiveContains("Accessory") {
            return
        }
        if isChrome(view) {
            conceal(view)
            return
        }
        view.subviews.forEach(concealChromeSibling)
    }

    private func isChrome(_ view: UIView) -> Bool {
        if view is UIVisualEffectView { return true }
        let name = String(describing: type(of: view)).lowercased()
        return ["glass", "effect", "platter", "backdrop", "material", "chrome", "visual"]
            .contains { name.contains($0) }
    }

    private func conceal(_ view: UIView) {
        guard !hiddenViews.contains(where: { $0 === view }) else { return }
        view.isHidden = true
        view.alpha = 0
        hiddenViews.append(view)
    }
}

// MARK: - Tab bar v2: the visible accessory bar and its panel
//
// The old accessory surface failed twice — an overlapping pill, then a
// tray hidden behind a Home long-press — and Andrei noticed it missing
// within the hour. This layer is part of Modula's home and must be seen:
// a slim glass capsule above the tab capsule showing one real context at
// a time, expandable into a bottom-anchored blurred region that pages
// between the enabled contexts. Glass only inside the shapes themselves; nothing
// behind or below them, and the full-body Search/Modules frost is a
// different tier this file does not touch.

/// The one catalogue behind the tray host, the accessory bar and its
/// panel: the existing wired actions, performed the existing way. No
/// surface re-implements a destination, and no action is listed that
/// cannot land somewhere real — Updates was verified at build time
/// (Product Hub's updates collection, `ProductHubView` segment), Summary
/// is Home's summary presentation, its only live entry.
@MainActor
enum ShellAccessoryActions {
    struct Item: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let accessibilityIdentifier: String
        let run: @MainActor () -> Void
    }

    static func items(context: AccessoryBarContext, route: AppRoute,
                      app: AppEnvironment) -> [Item] {
        switch context {
        case .tools:
            // Home only, by construction: the other routes' tray
            // configurations are unreachable live and duplicate controls
            // those screens already own, so v2 does not switch them on.
            guard case .home = route else { return [] }
            let config = ShellAccessoryConfiguration.configuration(
                for: route, activity: app.activity, signedIn: app.auth.isSignedIn)
            return config.actions.filter(\.enabled).map { action in
                Item(id: action.id, title: action.title, symbol: action.symbol,
                     accessibilityIdentifier: action.accessibilityIdentifier) {
                    perform(action, route: route, app: app)
                }
            }
        case .modules:
            return [
                Item(id: "hub", title: "Product Hub", symbol: "shippingbox",
                     accessibilityIdentifier: "accessory.hub") {
                    app.navigation.open(.productHub(.featured))
                },
                Item(id: "installed",
                     title: app.navigation.spatialEnabled ? "Modules Dock" : "Installed",
                     symbol: app.navigation.spatialEnabled ? "square.grid.3x3.square" : "checkmark.circle",
                     accessibilityIdentifier: "accessory.installed") {
                    if app.navigation.spatialEnabled {
                        app.navigation.spatial.openDock()
                    } else {
                        app.navigation.open(.productHub(.collection(.installed)))
                    }
                },
                Item(id: "updates", title: "Updates", symbol: "arrow.triangle.2.circlepath",
                     accessibilityIdentifier: "accessory.updates") {
                    app.navigation.open(.productHub(.collection(.updates)))
                }
            ]
        case .quick:
            return [
                Item(id: "search", title: "Search", symbol: "magnifyingglass",
                     accessibilityIdentifier: "accessory.search") {
                    app.navigation.open(.search(.root(nil)))
                },
                Item(id: "command", title: "Command Centre", symbol: "command",
                     accessibilityIdentifier: "accessory.command") {
                    PresentationCoordinator.present(.commandCenter, in: app.navigation)
                },
                Item(id: "saved", title: "Saved", symbol: "bookmark",
                     accessibilityIdentifier: "accessory.saved") {
                    app.navigation.open(.saved(.root))
                },
                Item(id: "drafts", title: "Drafts", symbol: "doc.text",
                     accessibilityIdentifier: "accessory.drafts") {
                    app.navigation.open(.drafts(.root))
                }
            ]
        }
    }

    static func perform(_ action: ShellAccessoryAction, route: AppRoute, app: AppEnvironment) {
        HapticEngine.shared.play(.selection)
        switch action.id {
        case "feeds":
            PresentationCoordinator.present(.homeFeeds, in: app.navigation)
        case "customise":
            PresentationCoordinator.present(.discoverFilter, in: app.navigation)
        case "summary":
            if case .home = route {
                PresentationCoordinator.present(.homeSummary, in: app.navigation)
            } else {
                PresentationCoordinator.present(.activitySummary, in: app.navigation)
            }
        case "tools":
            PresentationCoordinator.present(.homeFeedTools, in: app.navigation)
        case "filter":
            if case .activity = route {
                PresentationCoordinator.present(.activityFilter, in: app.navigation)
            } else {
                PresentationCoordinator.present(.discoverFilter, in: app.navigation)
            }
        case "mark-read":
            if case .activity(let mode) = route {
                Task { await app.activity.markAllRead(mode: mode) }
            }
        case "search":
            app.navigation.open(.search(.root(nil)))
            HapticEngine.shared.play(.navigation)
        case "refresh":
            if case .discover(let scope) = route {
                Task {
                    await ModulaToastCenter.shared.runRefresh { await app.discover.refresh(scope) }
                    HapticEngine.shared.play(.confirmation)
                }
            } else if case .home(let feedID) = route {
                Task {
                    await ModulaToastCenter.shared.runRefresh {
                        if let mode = HomeMode(rawValue: feedID) {
                            await app.home.refresh(mode, signedIn: app.auth.isSignedIn)
                        } else {
                            await app.feeds.refreshFeed(feedID)
                        }
                    }
                    HapticEngine.shared.play(.confirmation)
                }
            }
        case "edit":
            switch route {
            case .me:
                app.navigation.replaceContextOrTop(with: .me(.edit))
            case .profile(let id, _):
                app.navigation.replaceContextOrTop(with: .profile(id, .edit))
            default:
                app.navigation.open(.me(.edit))
            }
            HapticEngine.shared.play(.navigation)
        case "share":
            PresentationCoordinator.present(.share(route), in: app.navigation)
            HapticEngine.shared.play(.lightImpact)
        default:
            break
        }
    }
}

/// One recogniser's arbitration for the accessory bar, pure so it is
/// tested rather than hoped at: a drag's owner is decided by dominant
/// axis (the shared vertical-dominance ratio), upward opens the panel,
/// sideways steps one context, downward at rest is nobody's -- and on
/// the summoned tray, downward puts it away. Commit is 40 pt of travel
/// or a clear flick in the same direction; anything less returns to
/// resting with no action.
enum AccessoryBarGesture {
    enum Outcome: Equatable, Sendable {
        case switchContext(step: Int)
        case expand
        case dismiss
    }

    /// What a finished touch on the tray handle means. One recogniser
    /// judges tap and drag together, so a swipe can never also land as
    /// the tap that undoes it.
    enum HandleOutcome: Equatable, Sendable {
        case toggle, open, close
    }

    static let recognitionDistance: CGFloat = 14
    static let commitDistance: CGFloat = 40
    static let flickVelocity: CGFloat = 600

    private static func commits(travel: CGFloat, velocity: CGFloat) -> Bool {
        abs(travel) >= commitDistance
            || (abs(travel) >= recognitionDistance
                && abs(velocity) >= flickVelocity
                && (travel < 0) == (velocity < 0))
    }

    static func outcome(translation: CGSize, velocity: CGSize,
                        allowsDismiss: Bool = false) -> Outcome? {
        let dx = translation.width, dy = translation.height
        if abs(dy) > abs(dx) * PostGestureThresholds.verticalDominanceRatio {
            guard commits(travel: dy, velocity: velocity.height) else { return nil }
            if dy < 0 { return .expand }
            return allowsDismiss ? .dismiss : nil
        }
        guard abs(dx) > abs(dy), commits(travel: dx, velocity: velocity.width) else { return nil }
        // Swipe left for the next context, right for the previous.
        return .switchContext(step: dx < 0 ? 1 : -1)
    }

    /// The handle's own touch (2026-12-16). Origin is what keeps it
    /// conflict-free: the handle is a disjoint view above the capsule,
    /// so a drag that begins here is never the capsule's Modules lift,
    /// the identity circle's panel swipe, a tab scrub or the feed's
    /// scroll. A still touch is the tap, a clear pull up summons the
    /// tray, a clear push down puts it away, and anything sideways or
    /// under commit does nothing rather than guessing.
    static func handleOutcome(translation: CGSize, velocity: CGSize,
                              isOpen: Bool) -> HandleOutcome? {
        let dx = translation.width, dy = translation.height
        if abs(dx) < 10, abs(dy) < 10 { return .toggle }
        guard abs(dy) > abs(dx) * PostGestureThresholds.verticalDominanceRatio,
              commits(travel: dy, velocity: velocity.height) else { return nil }
        if dy < 0 { return isOpen ? nil : .open }
        return isOpen ? .close : nil
    }

    /// Swipe down on an open panel's header closes it. The header only:
    /// scrollable panel content scrolls, it never dismisses.
    static func closesPanel(translation: CGSize, velocity: CGSize) -> Bool {
        translation.height > 0
            && abs(translation.height) > abs(translation.width) * PostGestureThresholds.verticalDominanceRatio
            && commits(travel: translation.height, velocity: velocity.height)
    }
}

/// Shared colours for the accessory shapes: near-primary symbols on glass
/// over real content, full primary under Increase Contrast — the tab
/// capsule's rule, so the two capsules never disagree about legibility.
private struct AccessoryChrome {
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast
    var unselected: Color {
        contrast == .increased ? .primary : Color.primary.opacity(scheme == .dark ? 0.78 : 0.82)
    }
    var hairline: Color {
        contrast == .increased
            ? Color.primary.opacity(0.35)
            : (scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
    }
    var softCircle: Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
    }
}

/// The accessory capsule: labelled context button, that context's
/// real actions, and the expand chevron. One view for both standings
/// -- the permanent bar in Always show, and the compact tray summoned
/// on demand -- so the contexts, actions, customisation and gestures
/// cannot drift between them. The tray is only smaller, dismissible
/// downward, and put away by the action it was summoned for. Every
/// gesture on it has a visible door — the context button cycles, the
/// chevron expands, Quick holds Command Center — and a VoiceOver
/// action by name.
struct AccessoryBarView: View {
    let route: AppRoute
    let contexts: [AccessoryBarContext]
    let current: AccessoryBarContext
    let onSelect: (AccessoryBarContext) -> Void
    let onExpand: () -> Void
    /// The summoned tray rather than the permanent bar.
    var isTray = false
    /// Swipe down on the tray. Nil on the permanent bar, where
    /// downward stays nobody's.
    var onDismiss: (() -> Void)? = nil
    /// Run before a tray action lands, so the tray is never left
    /// standing over the destination (or over a refreshed feed).
    var onAction: (() -> Void)? = nil

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.legibilityWeight) private var legibilityWeight

    private var chrome: AccessoryChrome { AccessoryChrome(scheme: scheme, contrast: contrast) }
    private var height: CGFloat {
        isTray ? ShellTabBarMetrics.accessoryTrayHeight(for: dynamicTypeSize)
               : ShellTabBarMetrics.accessoryBarHeight(for: dynamicTypeSize)
    }
    private var labelSize: CGFloat { ShellTabBarMetrics.labelSize(for: dynamicTypeSize) }
    /// Labels off (the user's choice, honoured live) or accessibility
    /// sizes: icons centred in the same cells, heights unchanged — a
    /// target never shrinks because a label left. The context button
    /// keeps its name either way; a context you cannot name is a
    /// mystery glyph.
    private var showsActionLabels: Bool {
        TabBarCustomization.shared.showLabels && !dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        HStack(spacing: 0) {
            contextButton
            Rectangle()
                .fill(chrome.hairline)
                .frame(width: 0.5, height: 28)
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(ShellAccessoryActions.items(context: current, route: route, app: app)) { item in
                    Button {
                        onAction?()
                        item.run()
                    } label: {
                        actionCell(item)
                    }
                    .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
                    .accessibilityLabel(item.title)
                    .accessibilityShowsLargeContentViewer {
                        Label(item.title, systemImage: item.symbol)
                    }
                    .accessibilityIdentifier(item.accessibilityIdentifier)
                }
            }
            .id(current)
            .transition(.opacity)
            expandButton
        }
        .frame(maxWidth: isTray ? ShellTabBarMetrics.accessoryTrayMaximumWidth
                                : ShellTabBarMetrics.accessoryMaximumWidth)
        .frame(height: height)
        .contentShape(Capsule())
        // Origin decides owner: this drag begins on the accessory bar, so
        // it is the bar's — the Modules summon stays on the tab capsule
        // only, the 6 pt gap between them carries no hit area, and no
        // drag is ever re-decided mid-flight. Once recognised, the
        // gesture also owns the whole touch: high priority, never
        // simultaneous, because a flick commits at the 14 pt recognition
        // distance, well inside a 63-86 pt action cell, and a
        // simultaneous drag or hold would still fire the button under
        // the finger on release — the Home door needs its release latch
        // for exactly that behaviour. The long-press is exclusive before
        // the drag: it fails past its 10 pt tolerance, before the drag
        // recognises at 14 pt, so a hold, a drag and a tap each have one
        // owner. A recognised drag cancels the button even when it ends
        // inside the cell or under commit (returning to resting is no
        // action, not a tap), a recognised hold opens Command Center
        // only — or, while Quick is disabled, nothing rather than a
        // delayed tap — and a touch that recognises neither is the
        // button's plain tap. Ownership is the recognisers', scoped to the touch
        // itself, so no latch can swallow the next genuine tap.
        .highPriorityGesture(
            LongPressGesture(minimumDuration: 0.45)
                .onEnded { _ in
                    // The tray's long-press, kept — but only while Quick is
                    // enabled, so the gesture always has its visible door.
                    guard contexts.contains(.quick) else { return }
                    onAction?()
                    PresentationCoordinator.present(.commandCenter, in: app.navigation)
                }
                .exclusively(before:
                    DragGesture(minimumDistance: AccessoryBarGesture.recognitionDistance)
                        .onEnded { value in
                            switch AccessoryBarGesture.outcome(translation: value.translation,
                                                               velocity: value.velocity,
                                                               allowsDismiss: onDismiss != nil) {
                            case .expand:
                                onExpand()
                            case .dismiss:
                                onDismiss?()
                            case .switchContext(let step):
                                if let next = AccessoryBarCustomization.neighbour(
                                    of: current, step: step, in: contexts) {
                                    onSelect(next)
                                }
                            case nil:
                                break
                            }
                        }
                )
        )
        // neverClear, matching the tab capsule: labels over live
        // media must stay legible even under Clear intensity
        // (2026-12-15 QA: both bars turned blue/black with the feed).
        .modulaGlass(in: Capsule(), interactive: false, neverClear: true)
        .animation(ModulaMotion.animation(.selection, personality: app.appearance.motion,
                                          reduceMotion: reduceMotion),
                   value: current)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(current.title)
        .accessibilityIdentifier("tab.accessory")
    }

    private var contextButton: some View {
        Button {
            if let next = AccessoryBarCustomization.cycled(after: current, in: contexts) {
                onSelect(next)
            }
        } label: {
            VStack(spacing: 1) {
                Image(systemName: current.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .frame(height: 20)
                Text(current.title)
                    .font(.system(size: labelSize,
                                  weight: legibilityWeight == .bold ? .bold : .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(height: labelSize + 2)
            }
            .frame(width: ShellTabBarMetrics.accessoryContextWidth, height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
        .accessibilityLabel("\(current.title) context")
        .accessibilityHint(contexts.count > 1 ? "Double tap to change" : "")
        .accessibilityIdentifier("tab.accessory.context")
        .accessibilityActions {
            ForEach(contexts.filter { $0 != current }) { context in
                Button(context.title) { onSelect(context) }
            }
            if contexts.contains(.quick) {
                Button("Command Centre") {
                    onAction?()
                    PresentationCoordinator.present(.commandCenter, in: app.navigation)
                }
            }
        }
    }

    private func actionCell(_ item: ShellAccessoryActions.Item) -> some View {
        VStack(spacing: 1) {
            Image(systemName: item.symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(chrome.unselected)
                .frame(height: 20)
            if showsActionLabels {
                Text(item.title)
                    .font(.system(size: labelSize,
                                  weight: legibilityWeight == .bold ? .semibold : .medium))
                    .foregroundStyle(chrome.unselected)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(height: labelSize + 2)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .contentShape(Rectangle())
    }

    private var expandButton: some View {
        Button {
            onExpand()
        } label: {
            Image(systemName: "chevron.up")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(chrome.unselected)
                .frame(width: 30, height: 30)
                .background(chrome.softCircle, in: Circle())
                .frame(width: ShellTabBarMetrics.accessoryExpandWidth, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
        .accessibilityLabel("Show all tools")
        .accessibilityIdentifier("tab.accessory.expand")
    }
}

/// The on-demand handle (Andrei, 2026-12-16): one small liquid pill
/// above the tab capsule, where the permanent second bar used to
/// stand. Tap it, or pull it up, and the compact tray melts out of
/// the bar; while the tray is open the same pill rides above it,
/// chevron down, and a tap or a push down puts it away. It is a
/// disjoint view with its own hit area -- the capsule's Modules lift,
/// the tab scrub, the Spaces glyph, the identity circle's swipe and
/// long-press, and the feed's scroll all keep their touches whole,
/// because none of them begins here. The glass is the shared kit's,
/// so Reduce Transparency is the opaque answer at identical geometry
/// and Clear intensity never washes the chevron out over media.
struct AccessoryTrayHandle: View {
    let isOpen: Bool
    /// The contexts actually enabled on this route, for the hint:
    /// the handle never promises a context that is not there.
    let contexts: [AccessoryBarContext]
    let onToggle: () -> Void
    let onOpen: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var chrome: AccessoryChrome { AccessoryChrome(scheme: scheme, contrast: contrast) }

    var body: some View {
        Image(systemName: isOpen ? "chevron.down" : "chevron.up")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(chrome.unselected)
            .frame(width: ShellTabBarMetrics.accessoryHandleWidth,
                   height: ShellTabBarMetrics.accessoryHandleHeight)
            .modulaGlass(in: Capsule(), interactive: true, neverClear: true)
            // A full touch target around a small pill, bottom-aligned:
            // the glass sits one accessory gap above what it summons
            // from, and the clear air above it is the only extra room
            // the handle ever takes.
            .frame(width: ShellTabBarMetrics.accessoryHandleTouchWidth,
                   height: ModulaLayout.minimumTouch, alignment: .bottom)
            .contentShape(Rectangle())
            // One recogniser for tap and drag (AccessoryBarGesture):
            // a swipe up can never also land as the tap that closes
            // what it just opened.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        switch AccessoryBarGesture.handleOutcome(
                            translation: value.translation, velocity: value.velocity,
                            isOpen: isOpen) {
                        case .toggle: onToggle()
                        case .open: onOpen()
                        case .close: onClose()
                        case nil: break
                        }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isOpen ? "Hide accessory tray" : "Show accessory tray")
            .accessibilityHint(isOpen ? "" : contexts.map(\.title).joined(separator: ", "))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onToggle() }
            .accessibilityIdentifier("tab.accessory.handle")
    }
}

/// Pure sizing for the blurred Accessories region, tested rather than
/// hoped at. One stable height for every tab (Andrei, 2026-12-13,
/// video-measured: "when I change the tabs... it resizes as well the
/// height, which isn't right" -- the header and blur snapped 148 px
/// Modules to Quick and 174 px Modules to Tools in one frame, because
/// the height was the current page's measurement and the header sat
/// inside the scroll, so a drag could scroll it away entirely). The
/// height is now computed once from the tallest enabled page, the
/// header is pinned outside the scroll, and a shorter page is simply
/// top-aligned in the same region while a longer one scrolls inside
/// it. The cap exists so accessibility Dynamic Type scrolls inside
/// the blur instead of taking the whole screen (Andrei, 2026-12-13:
/// "Blurred like the sidebar, search, etc" -- "But not full screen").
enum AccessoriesRegionLayout {
    /// The progressive top fade: long enough that the frost melts into
    /// the sharp app with no readable edge, short enough that the app
    /// above a compact page is plainly still there.
    static let fadeHeight: CGFloat = 64
    /// Sharp app always left above the fade, even at the largest type.
    static let minimumSharpApp: CGFloat = 72

    /// Tallest the composed content may be before it scrolls. Never the
    /// screen: the fade and a strip of sharp app stay above it, and the
    /// tab bar it rises from stays below it.
    static func contentCap(containerHeight: CGFloat, bottomClearance: CGFloat) -> CGFloat {
        // No floor: a 160 pt minimum exceeded a very short container
        // (landscape, split view) and took the sharp strip with it.
        // A short container gets a short scroll, never full screen.
        max(0, containerHeight - bottomClearance - fadeHeight - minimumSharpApp)
    }

    /// What one enabled page holds, as numbers the height can be
    /// computed from before any page is drawn. Frozen by the panel at
    /// open: a catalogue landing mid-open makes the Modules page
    /// scroll, it never moves the header under a finger.
    struct Page: Equatable {
        var itemCount: Int
        /// Prominent tiles lead their page (Quick's Search and Command
        /// Centre), so a row is prominent while its first tile is.
        var leadingProminentCount: Int = 0
        /// Items whose tile actually draws its caption detail line at
        /// open (the pure `detail` condition below, evaluated per
        /// item by the panel). A detailed tile is taller than its
        /// minimum, so ignoring this made the tallest page clip in
        /// portrait at default type: Modules with a known catalogue
        /// carries a detail in both rows (the installed count, then
        /// Up to date), about 24 pt the old estimate never allowed.
        var detailedItemIndices: Set<Int> = []
        var includesInstalledRail: Bool = false
    }

    /// Pages frozen for one open, tagged with that open's generation.
    /// The host keeps the panel mounted for its 700 ms close and
    /// replaces the snapshot on a quick reopen without changing the
    /// panel's identity, so untagged state kept the previous open's
    /// pages against the new route and context count. A generation
    /// mismatch is never used -- the live pages stand in until the
    /// panel refreezes -- while a matching generation ignores live
    /// changes, so data landing mid-open still cannot move the header.
    struct FrozenPages: Equatable {
        let generation: Int
        let pages: [Page]
    }

    static func freeze(generation: Int, live: [Page]) -> FrozenPages {
        FrozenPages(generation: generation, pages: live)
    }

    static func pages(frozen: FrozenPages?, generation: Int, live: [Page]) -> [Page] {
        if let frozen, frozen.generation == generation { return frozen.pages }
        return live
    }

    /// The text lines the tiles and rail actually draw, per Dynamic
    /// Type size: Apple's leading for callout (the tile title),
    /// caption (its detail) and caption2 (the rail name, one point
    /// of rounding room at ordinary sizes). Spelled out per size
    /// rather than scaled from one number, because Dynamic Type
    /// does not scale linearly and the detail line only exists on
    /// some tiles.
    static func lineHeights(typeSize: DynamicTypeSize)
        -> (title: CGFloat, detail: CGFloat, railName: CGFloat) {
        switch typeSize {
        case .xSmall: return (18, 13, 14)
        case .small: return (19, 13, 14)
        case .medium: return (20, 13, 14)
        case .large: return (21, 16, 14)
        case .xLarge: return (23, 19, 19)
        case .xxLarge: return (25, 21, 21)
        case .xxxLarge: return (28, 23, 23)
        case .accessibility1: return (32, 28, 26)
        case .accessibility2: return (39, 32, 31)
        case .accessibility3: return (46, 39, 36)
        case .accessibility4: return (52, 44, 42)
        case .accessibility5: return (60, 51, 49)
        @unknown default: return typeSize.isAccessibilitySize ? (60, 51, 49) : (21, 16, 14)
        }
    }

    /// One tile as drawn, never just its minimum: 12 pt padding top
    /// and bottom, the icon chip (38, prominent 42), 8 pt spacing,
    /// the callout title (two lines allowed at accessibility sizes,
    /// where the tile is a single column and a long title wraps),
    /// and -- only when this tile has one -- 1 pt plus the caption
    /// detail. The tile's own minimum (96, prominent 108) still
    /// floors it. At default type a detailed ordinary tile is
    /// 12 + 38 + 8 + 21 + 1 + 16 + 12 = 108 pt, not 96.
    static func tileHeight(prominent: Bool, includesDetail: Bool = false,
                           typeSize: DynamicTypeSize) -> CGFloat {
        let lines = lineHeights(typeSize: typeSize)
        let title = lines.title * (typeSize.isAccessibilitySize ? 2 : 1)
        let drawn = 2 * ModulaSpacing.sm + (prominent ? 42 : 38) + ModulaSpacing.xs
            + title + (includesDetail ? 1 + lines.detail : 0)
        return max(prominent ? 108 : 96, drawn)
    }

    /// The pinned header: the 44 pt round buttons at ordinary sizes;
    /// at accessibility sizes the buttons' row plus the stacked pager,
    /// except in a compact-height container (landscape), where the
    /// pager stays a row -- the width is there, and a stacked header
    /// would take the whole capped region and leave nothing to scroll.
    static func headerHeight(contextCount: Int, typeSize: DynamicTypeSize,
                             compactHeight: Bool) -> CGFloat {
        guard typeSize.isAccessibilitySize else { return ModulaLayout.minimumTouch }
        let segment: CGFloat = 48
        if compactHeight || contextCount <= 1 {
            return compactHeight ? segment + 6
                : ModulaLayout.minimumTouch + ModulaSpacing.xs + segment
        }
        let pager = CGFloat(contextCount) * segment
            + CGFloat(contextCount - 1) * ModulaSpacing.hairline + 6
        return ModulaLayout.minimumTouch + ModulaSpacing.xs + pager
    }

    static func pageHeight(_ page: Page, typeSize: DynamicTypeSize) -> CGFloat {
        let columns = typeSize.isAccessibilitySize ? 1 : 2
        var rows: [CGFloat] = []
        var index = 0
        while index < page.itemCount {
            // A row is its tallest tile: a detail line on either
            // tile makes the whole row that tall (HStack, top-aligned).
            let row = index..<min(index + columns, page.itemCount)
            rows.append(row.map {
                tileHeight(prominent: $0 < page.leadingProminentCount,
                           includesDetail: page.detailedItemIndices.contains($0),
                           typeSize: typeSize)
            }.max() ?? 0)
            index += columns
        }
        if page.includesInstalledRail {
            // 52 pt artwork, 5 pt spacing, its caption2 name at this
            // type size, and the rail's own vertical padding.
            rows.append(52 + 5 + lineHeights(typeSize: typeSize).railName
                        + 2 * ModulaSpacing.xs)
        }
        guard !rows.isEmpty else { return 0 }
        return rows.reduce(0, +) + CGFloat(rows.count - 1) * ModulaSpacing.sm
    }

    /// The one height, for a given viewport and Dynamic Type: top
    /// padding, the pinned header, the tallest enabled page and the
    /// scroll's bottom padding, capped so the fade and a strip of
    /// sharp app always stay above it. The current tab is not an
    /// input, so no tab change can resize it.
    static func stableContentHeight(pages: [Page], contextCount: Int,
                                    typeSize: DynamicTypeSize, compactHeight: Bool,
                                    containerHeight: CGFloat,
                                    bottomClearance: CGFloat) -> CGFloat {
        let tallest = pages.map { pageHeight($0, typeSize: typeSize) }.max() ?? 0
        let preferred = ModulaSpacing.xs
            + headerHeight(contextCount: contextCount, typeSize: typeSize,
                           compactHeight: compactHeight)
            + ModulaSpacing.sm + tallest + ModulaSpacing.xs
        return min(preferred, contentCap(containerHeight: containerHeight,
                                         bottomClearance: bottomClearance))
    }

    /// Fraction of the blurred region (from the bottom) held at full
    /// frost before `ModulaEdgeBlurRamp` plays the fade over the rest.
    /// The ramp itself caps the hold at 0.95, so a very tall region
    /// fades over slightly more than `fadeHeight` rather than ending
    /// in a hard edge.
    static func solidFraction(contentHeight: CGFloat, bottomClearance: CGFloat,
                              bottomInset: CGFloat) -> CGFloat {
        let solid = contentHeight + bottomClearance + bottomInset
        let total = solid + fadeHeight
        guard total > 0 else { return 0 }
        return solid / total
    }

    static func regionHeight(contentHeight: CGFloat, bottomClearance: CGFloat,
                             bottomInset: CGFloat) -> CGFloat {
        contentHeight + bottomClearance + bottomInset + fadeHeight
    }

    /// The page actually shown: the requested context while it is still
    /// enabled for this route, otherwise the first enabled one (order
    /// is the default, exactly as the resting bar resolves it).
    static func selected(_ requested: AccessoryBarContext?,
                         in contexts: [AccessoryBarContext]) -> AccessoryBarContext? {
        if let requested, contexts.contains(requested) { return requested }
        return contexts.first
    }

    /// The one truth condition for every catalogue claim in the
    /// region -- counts and the installed rail alike. `loaded` alone
    /// is not it: the store sets it when the catalogue lands, before
    /// installations are fetched, so a user with installs could be
    /// told "0 installed" in that window (and after a transient
    /// installations failure). Signed in, catalogue loaded, and the
    /// installations fetch itself actually succeeded.
    static func catalogueKnown(loaded: Bool, installationsLoaded: Bool,
                               signedIn: Bool) -> Bool {
        loaded && installationsLoaded && signedIn
    }

    /// One honest live line for a tile, or none. A count is said only
    /// when the store behind it is actually known; zero drafts and an
    /// unknown catalogue say nothing rather than filler.
    static func detail(actionID: String, catalogueKnown: Bool, installedCount: Int,
                       updateCount: Int, draftCount: Int) -> String? {
        switch actionID {
        case "installed":
            return catalogueKnown ? "\(installedCount) installed" : nil
        case "updates":
            guard catalogueKnown else { return nil }
            if updateCount > 0 { return updateCount == 1 ? "1 available" : "\(updateCount) available" }
            return installedCount > 0 ? "Up to date" : nil
        case "drafts":
            return draftCount > 0 ? (draftCount == 1 ? "1 draft" : "\(draftCount) drafts") : nil
        default:
            return nil
        }
    }
}

/// Accessories, open: not a card at all (Andrei, 2026-12-13, looking at
/// the pale slab this replaces: "Can you enhance this one? ... And how
/// about to make it blurred? And not a panel? ... Blurred like the
/// sidebar, search, etc" -- "But not full screen").
///
/// The material is the full-body family's own, reused, not a lookalike:
/// `FullBodyPanelBackdrop` (system material by Glass Intensity, exact-
/// theme canvas wash from the live palette, thicker under increased
/// contrast, opaque canvas under Reduce Transparency), masked by
/// `ModulaEdgeBlurRamp` -- the #708 progressive ramp -- held at full
/// frost over the content and melting out over one soft fade at the
/// top. No stroke, shadow, rounded corners, grabber or detent; the
/// region bleeds to both screen edges and behind the tab bar, and the
/// app above the fade stays visible and sharp. Liquid Glass is only on
/// the controls themselves -- the segmented header, the tiles, the
/// round buttons -- through the shared `modulaGlass` kit, the way the
/// Search and Modules panels carry it.
///
/// Why the old card was mostly dead air: its content sat in
/// `ViewThatFits { sections; ScrollView { sections } }` under
/// `.frame(maxHeight: UIScreen.main.bounds.height * 0.6)`. A maxHeight
/// frame is flexible up to its cap, and the bottom-anchored shell
/// proposed the whole screen, so the frame always took the full 60%
/// and centred the shorter stack in it -- dead space above and below,
/// whatever the contexts held. Measuring the current page fixed the
/// dead air and brought the next fault (Andrei's video, same day):
/// every tab had its own height, so the header and blur snapped, and
/// the header inside the scroll could be dragged away. Now the
/// height is computed once from the tallest enabled page
/// (`AccessoriesRegionLayout.stableContentHeight`), the header is
/// pinned above the scroll, and pages are top-aligned inside it --
/// no screen fraction, no centring, no resize.
///
/// One header, and it does something: the segmented control pages
/// between the enabled contexts in the user's order (the old header
/// named the contexts and then repeated them as section titles over
/// every action at once). The tab bar stays cleanly present in front
/// of the blur -- this rose from the accessory capsule directly above
/// it, so hiding the bar would move the one fixed point the gesture
/// started from; the frost runs behind the capsule instead, so the
/// two read as one growing surface with no sliver of sharp content
/// between them.
struct AccessoryBarPanel: View {
    let route: AppRoute
    let contexts: [AccessoryBarContext]
    let current: AccessoryBarContext
    /// Which open this snapshot is. The host bumps it on every open,
    /// including a quick reopen while this panel is still mounted
    /// for its close, so the frozen pages can never be the previous
    /// open's. Paging does not bump it.
    let openGeneration: Int
    /// Safe-area height the content must clear: the tab capsule, its
    /// offset, the gap, and the acting-as pill while one is shown.
    let bottomClearance: CGFloat
    let containerHeight: CGFloat
    let bottomInset: CGFloat
    /// 0 = sharp app alone, 1 = frost settled. The full-body panels'
    /// one progress number, so backdrop, fade, offset and de-blur can
    /// never drift apart.
    let progress: CGFloat
    /// Pages the region and sets the resting bar's context. Unlike the
    /// old card it does not close: the segment is a pager now, and the
    /// chevron, a swipe down and the sharp app above are the closes.
    let onSelectContext: (AccessoryBarContext) -> Void
    let onClose: () -> Void
    /// Collapses before the tile's action runs, so the frost never sits
    /// under Search's or the Dock's own, and Refresh never leaves a
    /// region open over refreshing content.
    let onAction: (@MainActor () -> Void) -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @AccessibilityFocusState private var headerFocused: Bool
    /// The enabled pages as they stood at open, frozen so data
    /// landing mid-open (the catalogue, an install) makes a page
    /// scroll instead of moving the header. Viewport and Dynamic
    /// Type are not frozen: a rotation re-caps the same pages.
    @State private var frozenPages: AccessoriesRegionLayout.FrozenPages?

    private var chrome: AccessoryChrome { AccessoryChrome(scheme: scheme, contrast: contrast) }
    private var reduceTransparency: Bool {
        systemReduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
    }
    /// The Accessories tab's own Custom navigation tint while the user
    /// chose one, otherwise the live accent -- honoured live, like the
    /// capsule below.
    private var accent: Color {
        TabBarCustomization.shared.tint(for: .accessories).color ?? app.appearance.liveAccent
    }
    /// Accessibility sizes stack the pager, except in a compact-height
    /// container (landscape), where the width is there and a stacked
    /// header would take the whole capped region.
    private var stacksHeader: Bool {
        dynamicTypeSize.isAccessibilitySize && verticalSizeClass != .compact
    }
    /// The one detail line a tile draws, shared by the tile itself
    /// and the height, so the estimate can never miss a line that
    /// is on screen (or allow for one that is not).
    private func detailLine(for actionID: String) -> String? {
        AccessoriesRegionLayout.detail(
            actionID: actionID,
            catalogueKnown: catalogueKnown,
            installedCount: installed.count,
            updateCount: installed.filter {
                ProductHubCatalogue.hasUpdate($0, installations: app.catalogue.installations)
            }.count,
            draftCount: app.drafts.posts.count + app.drafts.stories.count)
    }
    private var livePages: [AccessoriesRegionLayout.Page] {
        contexts.map { context in
            let items = ShellAccessoryActions.items(context: context, route: route, app: app)
            return AccessoriesRegionLayout.Page(
                itemCount: items.count,
                leadingProminentCount: context == .quick
                    ? items.filter { $0.id == "search" || $0.id == "command" }.count : 0,
                detailedItemIndices: Set(items.indices.filter {
                    detailLine(for: items[$0].id) != nil
                }),
                includesInstalledRail: context == .modules && catalogueKnown && !installed.isEmpty)
        }
    }
    /// The one height every tab shares. The current tab is not an
    /// input, so paging can never resize the region or move the header.
    private var visibleContent: CGFloat {
        AccessoriesRegionLayout.stableContentHeight(
            pages: AccessoriesRegionLayout.pages(
                frozen: frozenPages, generation: openGeneration, live: livePages),
            contextCount: contexts.count,
            typeSize: dynamicTypeSize, compactHeight: verticalSizeClass == .compact,
            containerHeight: containerHeight, bottomClearance: bottomClearance)
    }
    private var installed: [CatalogueProduct] {
        app.catalogue.products.filter { app.catalogue.installedIDs.contains($0.moduleId) }
    }
    /// Counts and rail share this; see `AccessoriesRegionLayout.catalogueKnown`.
    private var catalogueKnown: Bool {
        AccessoriesRegionLayout.catalogueKnown(
            loaded: app.catalogue.loaded,
            installationsLoaded: app.catalogue.installationsLoaded,
            signedIn: app.auth.isSignedIn)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            frost
            // The content's own ground absorbs taps: a gap between
            // tiles is inside the region, not a close. Only the fade
            // and the sharp app above it reach the host's catcher.
            // The chrome is in front of this layer, so the capsule
            // keeps its taps over the clearance below.
            Color.clear
                .frame(height: visibleContent + bottomClearance)
                .contentShape(Rectangle())
                .onTapGesture {}
                .accessibilityHidden(true)
            // The composed block, low and tight above the capsule. It
            // arrives the full-body way: a modest rise, faded and
            // blurred, then sharp -- direction from the content, never
            // a travelling slab. Reduce Motion keeps only the fade.
            // One fixed frame for every tab: the header is pinned in
            // it and only the page scrolls, so the entrance offset is
            // the last time the header ever moves.
            content
            .frame(height: max(visibleContent, 1))
            .padding(.bottom, bottomClearance)
            .offset(y: reduceMotion ? 0 : FullBodyPanelMath.contentOffset(progress: progress, edge: .bottom))
            .blur(radius: reduceMotion ? 0 : FullBodyPanelMath.contentBlurRadius(progress: progress))
            .opacity(FullBodyPanelMath.contentOpacity(progress: progress))
        }
        .accessibilityElement(children: .contain)
        // The full-body family's own containment: modal while open
        // (the host hides it from the tree the moment it closes), so
        // VoiceOver never wanders into the app under the frost or the
        // tap catcher above it.
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel(contexts.map(\.title).joined(separator: ", "))
        .accessibilityIdentifier("tab.accessory.panel")
        .accessibilityAction(.escape) { onClose() }
        .onAppear {
            if frozenPages?.generation != openGeneration {
                frozenPages = AccessoriesRegionLayout.freeze(
                    generation: openGeneration, live: livePages)
            }
            headerFocused = true
        }
        // A quick reopen replaces the host's snapshot while this
        // panel is still mounted for its 700 ms close: onAppear
        // does not fire again, so the new generation refreezes
        // here. Until it does, the height already reads the live
        // pages (a mismatched generation is never used), so no
        // frame is ever sized by the previous open.
        .onChange(of: openGeneration) { _, generation in
            frozenPages = AccessoriesRegionLayout.freeze(
                generation: generation, live: livePages)
            headerFocused = true
        }
    }

    /// The shared full-body frost, bottom-anchored and one stable height,
    /// masked by the shared progressive ramp. Reduce Transparency is
    /// the backdrop's own opaque exact-theme canvas; the mask still
    /// softens its top, so the region is solid where the controls are
    /// and melts rather than ending in a ruled line.
    private var frost: some View {
        let solid = AccessoriesRegionLayout.solidFraction(
            contentHeight: visibleContent, bottomClearance: bottomClearance,
            bottomInset: bottomInset)
        let stops = ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.materialStops(), solid: solid)
        return FullBodyPanelBackdrop(reduceTransparency: reduceTransparency)
            .frame(height: AccessoriesRegionLayout.regionHeight(
                contentHeight: visibleContent, bottomClearance: bottomClearance,
                bottomInset: bottomInset))
            .mask {
                LinearGradient(
                    stops: stops.map { Gradient.Stop(color: .black.opacity($0.opacity), location: $0.location) },
                    startPoint: .bottom, endPoint: .top)
            }
            .opacity(FullBodyPanelMath.backdropOpacity(progress: progress))
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            // Pinned, outside the scroll: it never moves on a tab
            // change and can never be scrolled away (both, in Andrei's
            // video, while it sat inside the measured scroll).
            header
            ScrollView {
                page
                    .padding(.bottom, ModulaSpacing.xs)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            // The panel family's little edge fades: a page longer than
            // the one height dissolves under the pinned header rather
            // than hard-clipping, and rests readable at both ends.
            .fullBodyPanelEdgeFades()
            // A fresh scroll per tab, top-aligned: no page inherits
            // another's offset, and a shorter page sits at the top of
            // the same region, never centred in dead air.
            .id(current)
            .transition(.opacity)
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.top, ModulaSpacing.xs)
        .frame(maxWidth: ShellTabBarMetrics.accessoryMaximumWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The page crossfade only. The frame around this is the one
        // stable height, identical for every tab, so there is no
        // resize for an animation to play.
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: current)
    }

    // MARK: Header -- one segmented pager, customise, close

    private var header: some View {
        Group {
            if stacksHeader {
                // Three segments plus two 44 pt buttons in one row
                // compress and truncate at accessibility sizes, so
                // the buttons keep their row and the pager stacks
                // full width under them. Same controls, no smaller
                // text; the content scrolls inside the blur.
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    HStack(spacing: ModulaSpacing.xs) {
                        Spacer(minLength: 4)
                        headerButtons
                    }
                    contextPager
                }
            } else {
                // No spacer: the pager shares whatever width the round
                // buttons leave (the one-context name stretches the
                // same way), so a narrow phone gives the segments the
                // points a spacer would have held empty.
                HStack(spacing: ModulaSpacing.xs) {
                    contextPager
                    headerButtons
                }
            }
        }
        .contentShape(Rectangle())
        // High priority for the bar's reason: a flick commits at 14 pt,
        // inside a segment or a round button, and a simultaneous drag
        // would also tap the button it ends in. Down closes; sideways
        // pages one context, the resting bar's own arbitration and
        // no-wrap rule. The header only: tile and scroll drags below
        // are never re-decided.
        .highPriorityGesture(
            DragGesture(minimumDistance: AccessoryBarGesture.recognitionDistance)
                .onEnded { value in
                    if AccessoryBarGesture.closesPanel(translation: value.translation,
                                                       velocity: value.velocity) {
                        onClose()
                    } else if case .switchContext(let step) = AccessoryBarGesture.outcome(
                        translation: value.translation, velocity: value.velocity),
                        let next = AccessoryBarCustomization.neighbour(
                            of: current, step: step, in: contexts) {
                        onSelectContext(next)
                    }
                }
        )
    }


    @ViewBuilder
    private var contextPager: some View {
        if contexts.count > 1 {
            // THE segmented control, not a header of its own: the
            // sliding thumb, glass track, Reduce Motion and VoiceOver
            // traits are the shared ones every tab row uses. Only the
            // selected context carries its symbol, as this header
            // always drew it, and the per-context identifiers are the
            // ones the panel shipped with. The selection haptic stays
            // the bar's -- onSelectContext gates it by the Custom
            // navigation choice and the paging drag fires the same
            // one. At accessibility sizes it stacks full width (the
            // header already gives it its own row), so no context
            // scrolls out of reach under the header drag.
            let control = ModulaSegmentedControl(
                segments: contexts.map { context in
                    ModulaSegmentedControl<AccessoryBarContext>.Segment(
                        id: context, title: context.title,
                        systemImage: context == current ? context.symbol : nil)
                },
                selection: Binding(get: { current }, set: { onSelectContext($0) }),
                accessibilityLabel: "Accessories context",
                identifier: { "tab.accessory.panel.context.\($0.rawValue)" })
                .withoutSelectionHaptic()
            if stacksHeader {
                control.stacked()
            } else {
                control
            }
        } else if let only = contexts.first {
                // One enabled context is not a pager: its name, plainly,
                // in the same place the segments would be.
                HStack(spacing: 6) {
                    Image(systemName: only.symbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(accent)
                    Text(only.title)
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, ModulaSpacing.sm)
                .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch,
                       alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(only.title) context")
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("tab.accessory.panel.context.\(only.rawValue)")
            }
    }

    private var headerButtons: some View {
        HStack(spacing: ModulaSpacing.xs) {
            roundButton(symbol: "slider.horizontal.3", label: "Custom navigation",
                        identifier: "tab.accessory.panel.customise") {
                // The real Settings route, registered and implemented
                // (SettingsRegistry: appearance tabBar). The old card
                // claimed no verified deep link existed; it does.
                onAction { app.navigation.open(.settings(.appearance(.tabBar))) }
            }
            roundButton(symbol: "chevron.down", label: "Hide tools",
                        identifier: "tab.accessory.panel.close", action: onClose)
                .accessibilityFocused($headerFocused)
        }
    }

    private func roundButton(symbol: String, label: String, identifier: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(chrome.unselected)
                .frame(width: 36, height: 36)
                .modulaGlass(in: Circle(), interactive: true)
                .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    // MARK: The page -- glass tiles, real lines only

    @ViewBuilder
    private var page: some View {
        let items = ShellAccessoryActions.items(context: current, route: route, app: app)
        let columns = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        let rows = stride(from: 0, to: items.count, by: columns).map {
            Array(items[$0..<min($0 + columns, items.count)])
        }
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            // Eager rows, never a LazyVGrid: there are at most four
            // tiles, and a lazy grid realising and estimating inside
            // the fixed scroll is exactly how a first frame flashes.
            // Eager rows are true on the first layout. An odd last
            // tile takes its
            // row; one column at accessibility sizes.
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                    ForEach(row) { item in
                        tile(item).frame(maxWidth: .infinity)
                    }
                }
            }
            if current == .modules, catalogueKnown, !installed.isEmpty {
                installedRail
            }
        }
    }

    /// Icon-chip colour per action, from the Custom navigation tint
    /// palette's own system colours -- colour with a job (the tiles are
    /// findable at a glance), not a rainbow skin. Search and Command
    /// Centre carry the user's accent: they are Quick's doors to
    /// everything else, and they sit first and largest in its grid.
    private func chipColor(_ item: ShellAccessoryActions.Item) -> Color {
        switch item.id {
        case "search", "command": accent
        case "hub": Color(uiColor: .systemIndigo)
        case "installed": Color(uiColor: .systemTeal)
        case "updates": Color(uiColor: .systemOrange)
        case "feeds": Color(uiColor: .systemBlue)
        case "summary": Color(uiColor: .systemPurple)
        case "refresh": Color(uiColor: .systemGreen)
        case "saved": Color(uiColor: .systemPink)
        case "drafts": Color(uiColor: .systemMint)
        default: accent
        }
    }

    private func tile(_ item: ShellAccessoryActions.Item) -> some View {
        let detail = detailLine(for: item.id)
        let prominent = current == .quick && (item.id == "search" || item.id == "command")
        return Button {
            onAction(item.run)
        } label: {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Image(systemName: item.symbol)
                    .font(.system(size: prominent ? 19 : 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: prominent ? 42 : 38, height: prominent ? 42 : 38)
                    .background(
                        LinearGradient(colors: [chipColor(item), chipColor(item).opacity(0.78)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(0.85)
                    if let detail {
                        Text(detail)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(ModulaSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: prominent ? 108 : 96, alignment: .topLeading)
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous),
                         interactive: true)
        }
        .buttonStyle(ModulaPressStyle(haptic: nil))
        .accessibilityLabel(detail.map { "\(item.title), \($0)" } ?? item.title)
        .accessibilityIdentifier(item.accessibilityIdentifier)
    }

    /// The installed things themselves, real icons, opening through
    /// the Dock's one guarded choke point (`openInstalledModule`:
    /// runnable and cached launches, a downloaded panel opens its
    /// fail-closed surface, anything else lands on its Product Hub
    /// page). Absent entirely while nothing is installed -- no empty
    /// shelf, and no separate panels section to be empty in.
    private var installedRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: ModulaSpacing.sm) {
                ForEach(installed) { product in
                    Button {
                        onAction {
                            app.openInstalledModule(product.moduleId)
                            if TabBarCustomization.shared.haptics {
                                HapticEngine.shared.play(.navigation)
                            }
                        }
                    } label: {
                        VStack(spacing: 5) {
                            ProductArtwork(product: product, size: 52)
                            Text(product.name)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .frame(width: 68)
                        .padding(.vertical, ModulaSpacing.xs)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ModulaPressStyle(haptic: nil))
                    .accessibilityLabel(product.name)
                    .accessibilityHint("Opens \(product.name)")
                    .accessibilityIdentifier("tab.accessory.panel.installed.\(product.moduleId)")
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}


/// Destination-scoped tool accessory. Modes stay on the context rail.
struct ShellAccessoryHost: View {
    let route: AppRoute
    var nativeHosted = false
    /// The tab bar's tools tray (2026-12-11 shell redesign): no surface
    /// or grabber of its own — the card the bar hosts it in is the
    /// surface — and every action carries its name, because a tray the
    /// user opened on purpose has the width to say what things are. The
    /// standalone form (Settings preview, system slot) is unchanged.
    var embedded = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var iconPulse: [String: Int] = [:]
    /// Swipeable contexts: 0 = this route's tools, 1 = Modules, 2 = Quick actions.
    /// The quick-tabs page (Following / For You / Discover / Modules) was removed:
    /// feeds switch from the Home segmented control now, so the accessory no
    /// longer duplicates it. The minimised pill still names the current feed
    /// and its swipe still switches feeds (edge loop, `ShellQuickTab`).
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Internal (not private) so tests can pin the page list.
    static let pageTitles = ["Tools", "Modules", "Quick"]

    /// Every route opens on its tools: the quick-tabs page is gone, so there is
    /// no feed page to default to. Kept as a function (rather than a literal 0
    /// at the call sites) so a future page can pick its own default again.
    static func defaultPage(for route: AppRoute) -> Int {
        0
    }

    var body: some View {
        let config = ShellAccessoryConfiguration.configuration(
            for: route,
            activity: app.activity,
            signedIn: app.auth.isSignedIn
        )
        HStack(spacing: ModulaSpacing.xs) {
            switch page {
            case 0: toolsRow(config)
            default: contextRow(page)
            }
            pageDots
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, minHeight: embedded ? 58 : ShellIntelligenceChatMetrics.buttonSize)
        .modulaAccessorySurface(
            nativeHosted: nativeHosted || embedded,
            opaque: reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
        )
        // Quick Access (U1): the pull-up cue — a small grabber at the top
        // centre of the bar, marking the swipe-up that opens the Modules
        // Dock. Visual only; the gesture keeps ownership.
        .overlay(alignment: .top) { if !embedded { QuickAccessBarGrabber() } }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .contentTransition(.interpolate)
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: page)
        .animation(.snappy(duration: 0.28), value: config.title)
        .contentShape(Rectangle())
        // Horizontal swipe pages between contexts (Tools / Modules / Quick).
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) * 1.5,
                  abs(value.translation.width) > 40 else { return }
            let next = value.translation.width < 0 ? page + 1 : page - 1
            page = (next + Self.pageTitles.count) % Self.pageTitles.count
            HapticEngine.shared.play(.selection)
        })
        // Long-press anywhere on the Tools accessory: Command Center.
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            PresentationCoordinator.present(.commandCenter, in: app.navigation)
        })
        .modifier(AccessoryModulesLift())
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Next context") { page = (page + 1) % Self.pageTitles.count }
        .accessibilityAction(named: "Installed modules") {
            app.navigation.openModulesDock()
        }
        // Gesture Navigation System: every swipe has a VoiceOver / Switch Control equivalent here.
        .accessibilityAction(named: "Open profile") {
            if app.navigation.spatialEnabled { app.navigation.spatial.openProfile(app.navigation.identityPanelTarget) } else { app.navigation.open(.me(.overview)) }
        }
        .accessibilityAction(named: "Open sidebar") { app.navigation.presentSidebar() }
        .accessibilityAction(named: "Command Centre") { PresentationCoordinator.present(.commandCenter, in: app.navigation) }
        // Embedded, the tray shows dots only — VoiceOver still gets the
        // current page name.
        .accessibilityValue(Self.pageTitles[page])
        .accessibilityIdentifier("tab.accessory")
        .onChange(of: route) { _, next in page = Self.defaultPage(for: next) }
        .onAppear { page = Self.defaultPage(for: route) }
    }

    /// One accessory action: icon-only in the standalone bar, icon over
    /// its name in the tools tray.
    @ViewBuilder
    private func itemLabel(_ symbol: String, title: String, pulse: Int) -> some View {
        if embedded {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? 0 : pulse)
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        } else {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? 0 : pulse)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
    }

    private var pageDots: some View {
        HStack(spacing: ModulaSpacing.xxs) {
            ForEach(0..<Self.pageTitles.count, id: \.self) { i in
                Capsule()
                    .fill(i == page ? Color.primary : Color.secondary.opacity(0.35))
                    .frame(width: i == page ? 12 : 5, height: 5)
            }
        }
        .padding(.trailing, ModulaSpacing.xxs)
        .fixedSize()
        .layoutPriority(1)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func contextRow(_ page: Int) -> some View {
        if !embedded {
            Text(Self.pageTitles[page])
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 6)
        }
        ForEach(ShellAccessoryActions.items(context: page == 1 ? .modules : .quick,
                                            route: route, app: app)) { item in
            Button {
                iconPulse[item.id, default: 0] += 1
                HapticEngine.shared.play(.navigation)
                item.run()
            } label: {
                itemLabel(item.symbol, title: item.title, pulse: iconPulse[item.id, default: 0])
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.title)
            .accessibilityIdentifier(item.accessibilityIdentifier)
        }
    }

    @ViewBuilder
    private func toolsRow(_ config: ShellAccessoryConfiguration) -> some View {
        if !embedded {
            Image(systemName: config.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 24, height: 24)
                .background(app.appearance.liveAccent.opacity(0.12), in: Circle())
                .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? "" : config.symbol)
                .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace))
            if config.title == "Modula" {
                ModulaWordmark(height: 13)
            } else {
                Text(config.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
        }
            ForEach(config.actions) { action in
                if action.enabled {
                    Button {
                        iconPulse[action.id, default: 0] += 1
                        perform(action)
                    } label: {
                        itemLabel(action.symbol, title: action.title, pulse: iconPulse[action.id, default: 0])
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(action.title)
                    .accessibilityShowsLargeContentViewer {
                        Label(action.title, systemImage: action.symbol)
                    }
                    .accessibilityIdentifier(action.accessibilityIdentifier)
                }
            }
            if config.showsSearch {
                Button {
                    iconPulse["search", default: 0] += 1
                    app.navigation.open(.search(.root(nil)))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    itemLabel("magnifyingglass", title: "Search", pulse: iconPulse["search", default: 0])
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search Modula")
                .accessibilityShowsLargeContentViewer {
                    Label("Search", systemImage: "magnifyingglass")
                }
                .accessibilityIdentifier("accessory.search")
            }
            if config.showsMore {
                moreMenu
            }
    }

    private var moreMenu: some View {
        Menu {
            if case .activity = route {
                Section("Activity") {
                    Button("Notification Settings", systemImage: "bell.badge") {
                        app.navigation.open(.settings(.notifications(.root)))
                    }
                }
            }
            Section("Quick Access") {
                Button("Command Centre", systemImage: "command") {
                    PresentationCoordinator.present(.commandCenter, in: app.navigation)
                    HapticEngine.shared.play(.contextOpen)
                }
                Button("Settings", systemImage: "gearshape") { app.navigation.open(.settings(.root)) }
                Button("Appearance", systemImage: "paintpalette") { app.navigation.open(.settings(.appearance(.root))) }
                Button("Account", systemImage: "person.crop.circle") {
                    if app.auth.account == nil {
                        app.navigation.requestAuthentication(returningTo: .settings(.account(.root)))
                    } else {
                        app.navigation.open(.settings(.account(.root)))
                    }
                }
                Button("Saved", systemImage: "bookmark") { app.navigation.open(.saved(.root)) }
                Button("Drafts", systemImage: "doc.text") { app.navigation.open(.drafts(.root)) }
            }
            Section("Modules") {
                Button("Product Hub", systemImage: "shippingbox") { app.navigation.open(.productHub(.featured)) }
                Button("Installed Modules", systemImage: "checkmark.circle") {
                    app.navigation.open(.productHub(.collection(.installed)))
                }
                Button("Updates", systemImage: "arrow.triangle.2.circlepath") {
                    app.navigation.open(.productHub(.collection(.updates)))
                }
            }
            Section("Privacy & Information") {
                Button("Privacy & Security", systemImage: "lock.shield") { app.navigation.open(.settings(.privacy(.root))) }
                Button("About Modula", systemImage: "info.circle") { app.navigation.open(.settings(.about(.root))) }
                Button("Share Modula", systemImage: "square.and.arrow.up") {
                    PresentationCoordinator.present(.share(route), in: app.navigation)
                }
            }
            #if DEBUG
            Divider()
            Button("Component Catalog", systemImage: "square.grid.3x3") { app.navigation.open(.developer(.components)) }
            #endif
        } label: {
            itemLabel("ellipsis", title: "More", pulse: iconPulse["more", default: 0])
        }
        .simultaneousGesture(TapGesture().onEnded {
            iconPulse["more", default: 0] += 1
        })
        .accessibilityLabel("More")
        .accessibilityIdentifier("accessory.more")
    }

    private func perform(_ action: ShellAccessoryAction) {
        ShellAccessoryActions.perform(action, route: route, app: app)
    }
}

/// Shell-owned bottom chrome for iOS versions without system tab accessories.
struct ModulaBottomChrome: View {
    let route: AppRoute
    var showsAccessory = true
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(spacing: 0) {
            if showsAccessory {
                ShellAccessoryDock(route: route)
                    .padding(.horizontal, ModulaSpacing.xs)
                    .padding(.top, ModulaSpacing.xxs)
                    .padding(.bottom, ModulaSpacing.hairline)
            }
            ModulaTabBar(embedded: true)
                .modifier(AccessoryModulesLift())
        }
        .padding(.horizontal, ModulaSpacing.xs)
        .padding(.bottom, ModulaSpacing.xxs)
        .padding(.top, ModulaSpacing.hairline)
        .modulaMaterial(
            .control,
            in: RoundedRectangle(cornerRadius: app.appearance.interfaceShape.radius(for: .control) + 10, style: .continuous),
            depth: .floating
        )
        .padding(.horizontal, ModulaSpacing.xs)
        .padding(.top, ModulaSpacing.xxs)
        .padding(.bottom, ModulaSpacing.xxs)
    }
}

struct ModulaTabBar: View {
    var embedded = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ModulaPreferences.Key.focusFilterActive) private var focusFilterActive = false
    @AppStorage(ModulaPreferences.Key.focusHideBadges) private var focusHideBadges = false
    @AppStorage(ModulaPreferences.Key.focusAllowMentions) private var focusAllowMentions = true
    /// Blob edges in tab units. The leading edge of travel moves first and the
    /// trailing edge follows, so the glass stretches across and settles (liquid morph).
    @State private var blobLead: CGFloat = -1
    @State private var blobTrail: CGFloat = -1

    var body: some View {
        @Bindable var navigation = app.navigation
        // Observe Focus keys so badge counts refresh when Quiet Hours / Focus change.
        let _ = (focusFilterActive, focusHideBadges, focusAllowMentions)
        let custom = TabBarCustomization.shared
        let compact = custom.size == .compact
        let badgeStyle = custom.badgeStyle
        let badgeCounts = ModulaTabBarCounts.snapshot(app: app)
        HStack(spacing: ModulaSpacing.hairline) {
            ForEach(navigation.visibleTabs) { tab in
                let selected = navigation.selectedTab == tab
                let tint = custom.tint(for: tab).color
                Button {
                    if selected {
                        // Reselect parity with the system TabView binding in RootView:
                        // re-tapping the current tab was a no-op here, so the user's
                        // Custom navigation › Reselect setting silently did nothing
                        // on the custom chrome (iOS < 26 / Experimental chrome).
                        // `.refresh` needs RootView's rebuild token, which this bar
                        // does not own; it falls back to scroll-to-top here.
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
                } label: {
                    VStack(spacing: ModulaSpacing.hairline) {
                        ZStack(alignment: .topTrailing) {
                            if tab == .profile {
                                ProfileTabIcon(selected: selected, size: 26)
                            } else {
                                Image(systemName: custom.symbol(for: tab, selected: selected))
                                    .font(.system(size: custom.showLabels ? 16 : 19, weight: selected ? .semibold : .medium))
                                    .symbolEffect(.bounce, value: reduceMotion ? false : selected)
                                    .contentTransition(reduceMotion ? ContentTransition.opacity : ContentTransition.symbolEffect(.replace))
                                    .foregroundStyle(tint ?? (selected ? app.appearance.liveAccent : .secondary))
                                    .opacity(tint != nil && !selected ? 0.75 : 1)
                            }
                            ModulaTabBarBadge(
                                kind: ModulaTabBarBadgeKind.kind(count: badgeCounts.count(for: tab), style: badgeStyle),
                                selected: selected
                            )
                            .offset(x: 10, y: -8)
                        }
                        .scaleEffect(selected && !reduceMotion ? 1.06 : 1)
                        .animation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.28), value: selected)
                        if custom.showLabels && !compact {
                            Text(tab.title)
                                .font(.caption2.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? app.appearance.liveAccent : .secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: compact ? 36 : 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if custom.longPressMenu {
                        Button { navigation.select(tab) } label: { Label("Open \(tab.title)", systemImage: tab.icon) }
                        Button {
                            navigation.select(tab)
                            navigation.binding(for: tab).wrappedValue = []
                        } label: { Label("Back to start", systemImage: "arrow.uturn.backward") }
                        Button { ModulaTabReselect.post(tab) } label: { Label("Scroll to top", systemImage: "arrow.up.to.line") }
                        Divider()
                        Button { navigation.open(.settings(.appearance(.tabBar))) } label: { Label("Customise tab bar", systemImage: "slider.horizontal.3") }
                    }
                }
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("tab.\(tab.rawValue)")
            }
        }
        .background { tabBlob(selectedIndex: tabIndex(navigation.selectedTab)) }
        .padding(.horizontal, embedded ? 2 : 4)
        .padding(.vertical, embedded ? 2 : 3)
        .frame(maxWidth: 560)
        .onAppear {
            let index = tabIndex(navigation.selectedTab)
            blobLead = index
            blobTrail = index
        }
        .onChange(of: navigation.selectedTab) { old, new in
            morphBlob(from: tabIndex(old), to: tabIndex(new))
        }
        .modifier(TabBarChrome(embedded: embedded, opaque: reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency))
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Global navigation")
    }
}

extension ModulaTabBar {
    fileprivate func tabIndex(_ tab: AppTab) -> CGFloat {
        CGFloat(app.navigation.visibleTabs.firstIndex(of: tab) ?? 0)
    }

    fileprivate func morphBlob(from: CGFloat, to: CGFloat) {
        guard from != to else { return }
        if reduceMotion || ModulaPreferences.extraMotionReduction {
            withAnimation(.easeOut(duration: 0.15)) { blobLead = to; blobTrail = to }
            return
        }
        // Front edge snaps toward the new tab, back edge follows a beat later: stretch → settle.
        withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
            if to > from { blobTrail = to } else { blobLead = to }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
            withAnimation(.spring(response: 0.46, dampingFraction: 0.7)) {
                blobLead = to
                blobTrail = to
            }
        }
    }

    @ViewBuilder
    fileprivate func tabBlob(selectedIndex: CGFloat) -> some View {
        let lead = blobLead < 0 ? selectedIndex : blobLead
        let trail = blobTrail < 0 ? selectedIndex : blobTrail
        let accent = app.appearance.liveAccent
        ModulaTabBlobShape(lead: lead, trail: trail, count: CGFloat(max(app.navigation.visibleTabs.count, 1)))
            .fill(accent.opacity(0.15))
            .overlay {
                ModulaTabBlobShape(lead: lead, trail: trail, count: CGFloat(max(app.navigation.visibleTabs.count, 1)))
                    .stroke(
                        LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.75
                    )
            }
            .shadow(color: accent.opacity(0.18), radius: 8, y: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Capsule spanning tab `lead`…`trail` (fractional while animating). Squeezes a little
/// vertically while stretched so the glass reads as liquid rather than a sliding pill.
struct ModulaTabBlobShape: Shape {
    var lead: CGFloat
    var trail: CGFloat
    var count: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(lead, trail) }
        set { lead = newValue.first; trail = newValue.second }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        guard count > 0 else { return Path() }
        let slot = rect.width / count
        let low = min(lead, trail), high = max(lead, trail)
        let stretch = min(high - low, 1.5)
        let inset: CGFloat = 5
        let squeeze = stretch * 2.5
        let frame = CGRect(
            x: rect.minX + low * slot + inset,
            y: rect.minY + 3 + squeeze,
            width: max((high - low + 1) * slot - inset * 2, 1),
            height: max(rect.height - 6 - squeeze * 2, 1)
        )
        return Capsule(style: .continuous).path(in: frame)
    }
}

private struct TabBarChrome: ViewModifier {
    var embedded: Bool
    var opaque: Bool

    func body(content: Content) -> some View {
        if embedded {
            content
        } else {
            content
                .modulaChrome(in: Capsule(), opaque: opaque)
                .shadow(color: .black.opacity(0.08), radius: 10, y: 5)
        }
    }
}

/// Swipe-up on the in-app bottom bar (Tools accessory / Modula tab bar) opens the Modules Dock
/// (Gesture Navigation System), tracking the finger; with the flag off it opens the installed
/// modules sheet as before. Vertical-only so tab taps, accessory buttons, Edge Picker, and feed
/// scroll keep ownership. Starts on Modula's own bar, never the system home-indicator edge.
struct AccessoryModulesLift: ViewModifier {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// This finger passed arbitration and owns the summon drag. Held until
    /// it lifts, so coming back to (or past) the start is still tracking —
    /// never a stale value, never a settle under a finger still down.
    @State private var summonEngaged = false

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 16, coordinateSpace: .global)
                    .onChanged { value in
                        // Reduce Motion never tracks a partial panel: the
                        // swipe opens like a tap on release, below.
                        guard spatial, !reduceMotion else { return }
                        let dy = value.translation.height
                        let dx = value.translation.width
                        if !summonEngaged {
                            guard app.navigation.spatial.canBegin(from: .bottomBar, at: value.startLocation,
                                                                   isAtStackRoot: true,
                                                                   systemSheetPresented: app.navigation.presented != nil,
                                                                   enabled: true),
                                  !app.navigation.spatial.isDockOpen,
                                  dy < 0, abs(dy) > abs(dx) * PostGestureThresholds.verticalDominanceRatio
                            else { return }
                            summonEngaged = true
                        }
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        // Anchored at the gesture's minimum distance, so
                        // the frosting starts from nothing under the finger
                        // instead of jumping the first 16 pt.
                        withTransaction(transaction) { app.navigation.spatial.liveDockDrag = min(0, dy + 16) }
                    }
                    .onEnded { value in
                        let dy = value.translation.height
                        let dx = value.translation.width
                        if spatial {
                            if reduceMotion {
                                // Tap-equivalent: a clear upward swipe opens
                                // the panel with the fade, tracking nothing.
                                guard dy < 0, abs(dy) > abs(dx) * PostGestureThresholds.verticalDominanceRatio,
                                      !app.navigation.spatial.isDockOpen,
                                      app.navigation.spatial.canBegin(from: .bottomBar, at: value.startLocation,
                                                                       isAtStackRoot: true,
                                                                       systemSheetPresented: app.navigation.presented != nil,
                                                                       enabled: true) else { return }
                                present()
                                return
                            }
                            let tracked = summonEngaged
                            summonEngaged = false
                            // Same interaction distance the layer tracks
                            // with, so the release judges the progress the
                            // finger actually saw.
                            let container = FullBodyPanelMath.interactionDistance(
                                containerHeight: UIScreen.main.bounds.height)
                            // Binary settle on the shared panel rule: a flick
                            // wins, otherwise a fifth of the interaction
                            // distance is enough
                            // — no intermediate height exists. The layer owns
                            // the animation and consumes the release velocity,
                            // so the panel keeps the finger's speed either way.
                            let opens = tracked && FullBodyPanelMath.settlesOpen(
                                progress: SpatialNavigationCoordinator.dockDragProgress(
                                    translation: app.navigation.spatial.liveDockDrag ?? 0, container: container),
                                velocity: value.velocity.height, edge: .bottom, startingOpen: false)
                            app.navigation.spatial.dockReleaseVelocity = tracked ? value.velocity.height : 0
                            if opens { app.navigation.spatial.setDock(.open) }
                            // Nil, not 0: the finger lifted. That is the
                            // only signal the layer settles on.
                            app.navigation.spatial.liveDockDrag = nil
                            if opens { HapticEngine.shared.play(.contextOpen) }
                            return
                        }
                        guard dy < -PostGestureThresholds.commentSheetThreshold else { return }
                        guard abs(dy) > abs(dx) * PostGestureThresholds.verticalDominanceRatio else { return }
                        present()
                    }
            )
            .accessibilityAction(named: spatial ? "Modules Dock" : "Installed modules", present)
    }

    private var spatial: Bool { app.navigation.spatialEnabled }

    private func present() {
        HapticEngine.shared.play(.contextOpen)
        if spatial {
            // State only: the panel layer owns the motion.
            app.navigation.spatial.openDock()
        } else {
            PresentationCoordinator.present(.installedModules, in: app.navigation)
        }
    }
}

/// Sheet of modules the signed-in account actually has installed. Opens `/module/:id`.
/// Generic host: only catalogue metadata (name, publisher, kind, icon) — never a module's own UI.
struct InstalledModulesPanel: View {
    /// Set when hosted by the spatial Modules Dock instead of a system sheet.
    /// The dock is a full-body panel, so a dock-hosted panel always shows the
    /// full launcher — there is no reduced peek mode.
    var dockState: SpatialDockState? = nil
    var onClose: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var filter: InstalledModulesFilter = .all
    @AppStorage(ModulesDockPrefs.sortKey) private var sortRaw = ModulesDockSort.standard.rawValue
    @AppStorage(ModulesDockPrefs.pinnedKey) private var pinnedRaw = ""
    @AppStorage(ModulesDockPrefs.orderKey) private var orderRaw = ""
    @AppStorage(ModulesDockPrefs.foldersKey) private var foldersRaw = ""
    @State private var showsAllPins = false
    @ScaledMetric(relativeTo: .subheadline) private var compactMinimumWidth: CGFloat = 150
    @State private var newFolderFor: String?
    @State private var newFolderName = ""
    @State private var confirmsLayoutReset = false
    private var folders: [ModulesDockFolder] { ModulesDockPrefs.decodeFolders(foldersRaw) }
    /// The custom-order grids (All, a folder, a small library's rest)
    /// arrange only where the order on screen is the custom order. Pinned
    /// is not gated by this: pin order is what it always shows, whatever
    /// the sort or filter, so its drag reorders pins and nothing else.
    /// Search is ranked, so it never arranges.
    private var canArrangeCustom: Bool {
        sort == .standard && !isSearching && (installed.count < ModulesDockSectionData.largeThreshold || {
            if case .folder = filter { return true }
            return filter == .all
        }())
    }
    @FocusState private var searchFocused: Bool

    private var pinned: [String] { ModulesDockPrefs.decode(pinnedRaw) }
    private var sort: ModulesDockSort { ModulesDockSort(rawValue: sortRaw) ?? .standard }

    private func closePanel() {
        if let onClose { onClose() } else { dismiss() }
    }

    private var installed: [CatalogueProduct] {
        app.catalogue.products.filter { app.catalogue.installedIDs.contains($0.moduleId) }
    }

    /// Chips only for facets the data actually has (no empty "Favorites").
    private var filters: [InstalledModulesFilter] {
        let all = installed
        var chips: [InstalledModulesFilter] = [.all]
        let ids = Set(all.map(\.moduleId))
        if ProductHubRecents.load().contains(where: ids.contains) { chips.append(.recent) }
        if all.contains(where: { ProductHubCatalogue.hasUpdate($0, installations: app.catalogue.installations) }) {
            chips.append(.updates)
        }
        let kinds = Array(Set(all.map(\.productKind))).sorted()
        if kinds.count > 1 { chips.append(contentsOf: kinds.map { .kind($0) }) }
        // Folders that hold at least one installed module.
        for folder in folders where folder.moduleIDs.contains(where: ids.contains) {
            chips.append(.folder(id: folder.id, name: folder.name))
        }
        return chips
    }

    private var shown: [CatalogueProduct] {
        var list = installed
        // Speed audit #18: recents were re-read from UserDefaults three times
        // per pass (filter, sort, quick list) — load once here.
        let recentsOrder = ProductHubRecents.load()
        // Categories only exist for a large library; a small one is one
        // grid whatever filter a bigger library left behind.
        let effectiveFilter: InstalledModulesFilter = list.count >= ModulesDockSectionData.largeThreshold ? filter : .all
        switch effectiveFilter {
        case .all:
            break
        case .recent:
            // Speed audit #18: was order × list.first — an O(n·m) scan per open.
            let byID = Dictionary(list.map { ($0.moduleId, $0) }, uniquingKeysWith: { first, _ in first })
            list = recentsOrder.compactMap { byID[$0] }
        case .updates:
            list = list.filter { ProductHubCatalogue.hasUpdate($0, installations: app.catalogue.installations) }
        case .kind(let kind):
            list = list.filter { $0.productKind == kind }
        case .folder(let id, _):
            let members = folders.first { $0.id == id }?.moduleIDs ?? []
            list = list.filter { members.contains($0.moduleId) }
        }
        if effectiveFilter != .recent {
            switch sort {
            case .standard:
                let order = ModulesDockPrefs.decode(orderRaw)
                if !order.isEmpty { list = ModulesDockPrefs.pinnedFirst(list, pins: order, id: \.moduleId) }
            case .name: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            case .recent:
                // Speed audit #18: was firstIndex(of:) inside the comparator —
                // O(n²) on large installed sets. Precompute the rank map once.
                let rank = Dictionary(recentsOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
                list.sort { (rank[$0.moduleId] ?? .max) < (rank[$1.moduleId] ?? .max) }
            }
        }
        // Sort orders the All / Your modules grid only: Pinned keeps pin
        // order and Recently used keeps time order, so pins no longer
        // silently reorder this list. Search is its own ranked path.
        return list
    }

    private func togglePin(_ id: String) {
        var pins = pinned
        if let index = pins.firstIndex(of: id) { pins.remove(at: index) } else { pins.append(id) }
        pinnedRaw = ModulesDockPrefs.encode(pins)
        HapticEngine.shared.play(.selection)
    }

    /// Drop `dragged` onto `target` in one named section: a Pinned drop
    /// reorders pins only, a custom-grid drop the custom order only —
    /// never both, so neither order can silently reset the other. False
    /// when either module is not in that section (an unpinned tile
    /// dropped on Pinned, a pinned tile outside the folder on screen),
    /// so the drop is refused instead of accepted and ignored.
    private func arrange(_ dragged: String, onto target: String,
                         in section: ModulesDockArrangeSection) -> Bool {
        let pins = pinned
        let order = ModulesDockPrefs.decode(orderRaw)
        guard let result = ModulesDockPrefs.arrange(section: section, dragged: dragged,
                                                     onto: target, pins: pins, order: order,
                                                     installed: installed.map(\.moduleId))
        else { return false }
        if result.pins != pins { pinnedRaw = ModulesDockPrefs.encode(result.pins) }
        if result.order != order { orderRaw = ModulesDockPrefs.encode(result.order) }
        HapticEngine.shared.play(.selection)
        return true
    }

    private func addToFolder(_ moduleID: String, folderID: String) {
        var all = folders
        guard let index = all.firstIndex(where: { $0.id == folderID }) else { return }
        if !all[index].moduleIDs.contains(moduleID) { all[index].moduleIDs.append(moduleID) }
        foldersRaw = ModulesDockPrefs.encodeFolders(all)
        HapticEngine.shared.play(.selection)
    }

    private func removeFromFolder(_ moduleID: String, folderID: String) {
        var all = folders
        guard let index = all.firstIndex(where: { $0.id == folderID }) else { return }
        all[index].moduleIDs.removeAll { $0 == moduleID }
        if all[index].moduleIDs.isEmpty { all.remove(at: index) }
        foldersRaw = ModulesDockPrefs.encodeFolders(all)
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let moduleID = newFolderFor, !name.isEmpty else { return }
        var all = folders
        all.append(ModulesDockFolder(id: UUID().uuidString, name: String(name.prefix(30)), moduleIDs: [moduleID]))
        foldersRaw = ModulesDockPrefs.encodeFolders(all)
        newFolderFor = nil
        newFolderName = ""
        HapticEngine.shared.play(.success)
    }

    private var hasCustomLayout: Bool {
        !pinned.isEmpty || !ModulesDockPrefs.decode(orderRaw).isEmpty
            || !folders.isEmpty || sort != .standard
    }

    /// Pins, custom order, folders and sort, on this iPhone only. Installed
    /// modules and recents are untouched; the panel returns to All.
    private func resetLayout() {
        pinnedRaw = ""
        orderRaw = ""
        foldersRaw = ""
        sortRaw = ModulesDockSort.standard.rawValue
        filter = .all
        showsAllPins = false
        HapticEngine.shared.play(.selection)
    }

    @ViewBuilder private var sortMenuContent: some View {
        Picker("Sort", selection: $sortRaw) {
            ForEach(ModulesDockSort.allCases, id: \.rawValue) { option in
                Text(option.title).tag(option.rawValue)
            }
        }
        if hasCustomLayout {
            Divider()
            Button("Reset Modules layout", systemImage: "arrow.counterclockwise", role: .destructive) {
                confirmsLayoutReset = true
            }
            .accessibilityIdentifier("accessory.modules.resetLayout")
        }
    }

    private func movePin(_ id: String, by delta: Int) {
        pinnedRaw = ModulesDockPrefs.encode(ModulesDockPrefs.move(pinned, id: id, by: delta))
        HapticEngine.shared.play(.selection)
    }

    var body: some View {
        NavigationStack {
            // One plain surface, now an icon launcher (2026-12-11 icon
            // ask): a fixed quiet header the dismiss drag can always take
            // hold of, search on top, icon grids on the same frost, and
            // nothing fixed at the bottom. No hero, no card, no
            // second bar — the panel, its blur and its drag are unchanged;
            // only what is drawn inside it changed.
            VStack(spacing: 0) {
                // Measured as one header: the dismiss drag's zone is
                // exactly what is fixed here, field and tabs included
                // only while they show.
                VStack(spacing: 0) {
                    header
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .padding(.top, ModulaSpacing.sm)
                    if app.auth.isSignedIn {
                        searchField
                            .padding(.horizontal, ModulaLayout.contentInset)
                            .padding(.top, ModulaSpacing.xs)
                    }
                }
                .fullBodyPanelHeader()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if isSearching {
                            // A query replaces every section: the rest of
                            // the panel is not an answer to a query.
                            searchContent
                        } else if !app.auth.isSignedIn {
                            QuickAccessMolibooRow(closePanel: closePanel)
                            QuickAccessNewChatButton(closePanel: closePanel)
                            content
                        } else {
                            content
                            if showsLauncherExtras {
                                QuickAccessModulaGrid(closePanel: closePanel)
                                QuickAccessRecentChats(closePanel: closePanel)
                                updatesSection
                                // One Discover group for the real doors
                                // that used to float loose under the grid:
                                // downloadable modules when the registry
                                // has any, the labelled add path when it
                                // does not, and Connect. Nothing here is
                                // filler -- with one installed module and
                                // nothing downloadable, the panel is
                                // honestly short rather than padded with
                                // invented tiles (2026-12-14 phone QA).
                                PanelSectionTitle(title: "Discover",
                                                  identifier: "accessory.modules.discover.title")
                                exploreSection
                                if exploreProducts.isEmpty {
                                    exploreRowLink
                                }
                                ConnectDockTile {
                                    closePanel()
                                    app.navigation.open(.module(ConnectPreview.moduleID, localPath: nil))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.bottom, ModulaSpacing.lg)
                }
                .fullBodyPanelScroll()
                .scrollDismissesKeyboard(.immediately)
                // The panel family's little edge fades, dock-hosted
                // only: the launcher dissolves under the fixed header
                // and at the bottom edge instead of hard-clipping.
                // The central sheet keeps its own presentation.
                // No identity or Settings footer (Andrei, 2026-12-14:
                // "what's the point in having them, while we already
                // have it in settings"): the scroll owns the full body,
                // and identity and Settings stay where they already
                // live -- the tab bar's identity circle and Settings.
                .fullBodyPanelEdgeFades(enabled: dockState != nil)
            }
            // Dock-hosted, the navigation container must paint nothing:
            // its default opaque background would cover the frosted
            // backdrop and bring the white page straight back. The central
            // sheet path keeps its own presentation background.
            .fullBodyPanelClearContainer(dockState != nil)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    ModulaCloseButton(style: .toolbar) { closePanel() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        sortMenuContent
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                    .accessibilityLabel("Sort modules")
                    .accessibilityIdentifier("accessory.modules.sort")
                }
            }
            .toolbar(dockState == nil ? .visible : .hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            // Speed audit #18: was an unconditional full catalogue load on
            // every dock open — only load when nothing is loaded or loading.
            .task { if !app.catalogue.loaded && !app.catalogue.loading { await app.catalogue.load() } }
            .onChange(of: filters) { _, chips in
                if !chips.contains(filter) { filter = .all }
            }
        }
        // No sheet chrome here: the host owns presentation — the dock layer
        // presents the panel full-body, the central path's ModulaSheet sizes
        // the sheet. The toolbar above stays: it is the central path's close +
        // sort (the dock hides the nav bar, so it never shows there).
        .alert("New Folder", isPresented: Binding(get: { newFolderFor != nil }, set: { if !$0 { newFolderFor = nil } })) {
            TextField("Name", text: $newFolderName)
            Button("Create", action: createFolder)
            Button("Cancel", role: .cancel) { newFolderFor = nil; newFolderName = "" }
        }
        .alert("Reset Modules layout?", isPresented: $confirmsLayoutReset) {
            Button("Reset Layout", role: .destructive, action: resetLayout)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Pins, your custom order, folders and sort on this iPhone are cleared. Installed modules and recents stay.")
        }
        .accessibilityIdentifier("accessory.modules.panel")
    }

    /// The fixed header: the panel's name, sort, and close. Nothing filled,
    /// nothing counted — "2 installed modules" under a list of two modules,
    /// a Moliboo card and a green New chat pill were the clutter Andrei
    /// filmed. Those destinations are rows in the list now, at the same
    /// weight as everything else. Sort lives here because the toolbar sort
    /// is hidden while dock-hosted.
    private var header: some View {
        HStack(spacing: ModulaSpacing.xs) {
            Text("Modules")
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if dockState == .open {
                sortMenu
            }
            if dockState != nil {
                ModulaCloseButton(title: "Close Modules Dock", style: .inline, foreground: .secondary,
                                  identifier: "spatial.dock.close") { closePanel() }
            }
        }
        .frame(minHeight: 44)
    }

    /// Sort, in the dock header. Same picker as the toolbar one (central
    /// path); only one renders at a time.
    private var sortMenu: some View {
        Menu {
            sortMenuContent
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Sort modules")
        .accessibilityIdentifier("accessory.modules.sort")
    }

    private var isSearching: Bool {
        app.auth.isSignedIn && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Modula, chats and Explore join a panel that has something true to
    /// say about modules — loaded (even empty) or showing a cached
    /// library — never under a loading skeleton; an error keeps the destinations.
    private var showsLauncherExtras: Bool {
        app.auth.isSignedIn
            && (app.catalogue.loaded || !installed.isEmpty || app.catalogue.error != nil)
    }

    private var searchField: some View {
        HStack(spacing: ModulaSpacing.xs) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search modules", text: $query)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            ModulaClearFieldButton(isVisible: !query.isEmpty) { query = "" }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        // The one control surface in the panel: a glass capsule on the
        // frosting (material fallback pre-iOS 26 / Reduce Transparency).
        .modulaGlass(in: Capsule(), interactive: false)
        .accessibilityIdentifier("accessory.modules.search")
    }

    @ViewBuilder
    private var content: some View {
        let installed = self.installed
        if let error = app.catalogue.error, installed.isEmpty {
            ModulaErrorState(message: error) {
                Task { await app.catalogue.load() }
            }
        } else if !app.auth.isSignedIn {
            ModulaEmptyState(
                title: "Sign in to see modules",
                message: "Installed Product Hub modules appear here for your account.",
                symbol: "shippingbox"
            )
        } else if installed.isEmpty, app.catalogue.loaded {
            ModulaEmptyState(
                title: "No modules installed",
                message: "Install something from Product Hub and it will show up here.",
                symbol: "shippingbox"
            )
        } else if installed.isEmpty {
            // Skeleton in the grid's shape instead of a bare spinner.
            ModulesDockGrid {
                ForEach(0..<8, id: \.self) { _ in
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 56 * 0.24, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                            .frame(width: 56, height: 56)
                        Capsule().fill(Color.primary.opacity(0.06)).frame(width: 48, height: 9)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .modulaShimmer()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading modules")
        } else {
            sectionsView
        }
    }

    /// The launcher sections a library of this size has earned. Section
    /// data is computed once per render (speed audit #18 discipline).
    private var sectionsView: some View {
        let data = ModulesDockSections.make(installed: installed, pins: pinned,
                                            recents: ProductHubRecents.load())
        return VStack(alignment: .leading, spacing: 0) {
            // Installed panels first, only when one is actually installed
            // — no empty shelf. A tile opens the full-body panel surface
            // through the one launch choke point.
            let panels = installed.filter { $0.productKind == "panel" }
            if !panels.isEmpty {
                PanelSectionTitle(title: "Panels", identifier: "accessory.modules.panels.title")
                moduleGrid(panels, arrangeable: false, identifierPrefix: "accessory.panel")
            }
            if data.showsPinned {
                pinnedSection(data)
            }
            if data.showsRecentBand {
                recentSection(data)
            }
            if data.showsAll {
                allSection(data)
            } else if data.showsPinned {
                // Small library, some pins: the rest under its own honest
                // title — unpinned modules are never labelled Pinned, and
                // nothing installed is hidden behind a section threshold.
                let pinnedIDs = Set(data.pinned.map(\.moduleId))
                let rest = shown.filter { !pinnedIDs.contains($0.moduleId) }
                if !rest.isEmpty {
                    PanelSectionTitle(title: "Your modules", identifier: "accessory.modules.yours.title")
                    moduleGrid(rest, arrangeable: canArrangeCustom)
                }
            } else {
                PanelSectionTitle(title: "Your modules", identifier: "accessory.modules.yours.title")
                moduleGrid(shown, arrangeable: canArrangeCustom)
            }
        }
    }

    private func pinnedSection(_ data: ModulesDockSectionData) -> some View {
        let visible = showsAllPins ? data.pinned
            : Array(data.pinned.prefix(ModulesDockSectionData.pinnedPreviewCount))
        return VStack(alignment: .leading, spacing: 0) {
            ModulesDockSectionHeader(title: "Pinned", identifier: "accessory.modules.pinned.title") {
                if data.pinned.count > ModulesDockSectionData.pinnedPreviewCount {
                    Button(showsAllPins ? "Show less" : "Show all") {
                        withAnimation(.snappy(duration: 0.22)) { showsAllPins.toggle() }
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("accessory.modules.pinned.showAll")
                }
            }
            ModulesDockGrid {
                ForEach(visible) { product in
                    moduleTile(product, identifier: "accessory.modules.pinned.\(product.moduleId)", section: .pinned)
                }
            }
        }
    }

    /// Real recents, time order, pinned modules included — a time band,
    /// not a set difference. This iPhone only; the copy never implies sync.
    private func recentSection(_ data: ModulesDockSectionData) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSectionTitle(title: "Recently used", identifier: "accessory.modules.recent.title")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: compactMinimumWidth), spacing: 12)],
                      alignment: .leading, spacing: 4) {
                ForEach(data.recents) { product in
                    ModulesDockRecentRow(product: product,
                                         openedLabel: recentOpenedLabel(for: product.moduleId),
                                         hasUpdate: hasUpdate(product),
                                         installation: app.catalogue.installations[product.moduleId]) {
                        openModule(product)
                    }
                    .contextMenu { moduleContextMenu(product) } preview: { modulePreview(product) }
                }
            }
            .padding(.bottom, ModulaSpacing.sm)
        }
    }

    /// The full installed grid with the Category menu. Choosing a category
    /// filters this grid in place — Pinned and Recently used above stay.
    private func allSection(_ data: ModulesDockSectionData) -> some View {
        let title = filter == .all ? (data.showsPinned ? "All" : "Your modules") : filter.title
        let groups = filter == .all
            ? ModulesDockSections.categoryGroups(installed: installed, folders: folders) : []
        let products = shown
        return VStack(alignment: .leading, spacing: 0) {
            ModulesDockSectionHeader(title: title, identifier: "accessory.modules.all.title") {
                categoryMenu
            }
            if !groups.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: compactMinimumWidth), spacing: 12)],
                          alignment: .leading, spacing: 12) {
                    ForEach(groups) { group in
                        ModulesDockCategoryTile(group: group) {
                            filter = group.filter
                            HapticEngine.shared.play(.selection)
                        }
                    }
                }
                .padding(.bottom, ModulaSpacing.sm)
            }
            if products.isEmpty {
                Text("Nothing in \(filter.title).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            } else {
                moduleGrid(products, arrangeable: canArrangeCustom)
            }
        }
    }

    /// All, each kind present, each folder, Updates, Recent — the old
    /// filter tabs' facets, re-homed from a second bar to one menu.
    private var categoryMenu: some View {
        Menu {
            ForEach(filters, id: \.self) { facet in
                Button {
                    filter = facet
                } label: {
                    if facet == filter {
                        Label(facet.title, systemImage: "checkmark")
                    } else {
                        Text(facet.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text("Category")
                    .font(.footnote.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.secondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Category, \(filter.title)")
        .accessibilityIdentifier("accessory.modules.category.menu")
    }

    private func moduleGrid(_ products: [CatalogueProduct], arrangeable: Bool,
                            identifierPrefix: String = "accessory.module") -> some View {
        // The ids actually on screen in this grid, captured once: a drop
        // here arranges exactly these, in this order — a folder's members
        // or a small library's unpinned rest, never a list nobody saw.
        let section: ModulesDockArrangeSection? = arrangeable
            ? .custom(visible: products.map(\.moduleId)) : nil
        return ModulesDockGrid {
            ForEach(products) { product in
                moduleTile(product, identifier: "\(identifierPrefix).\(product.moduleId)",
                           section: section)
            }
        }
    }

    /// Search: installed matches as icons, available matches as rows, both
    /// ranked by the Hub's search. No matches keeps the honest empty and
    /// the everything-search hand-off.
    @ViewBuilder
    private var searchContent: some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = ModulesDockSections.search(installed: installed,
                                                 products: app.catalogue.products,
                                                 installedIDs: app.catalogue.installedIDs,
                                                 query: needle)
        if results.yours.isEmpty && results.available.isEmpty {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Text("No modules match “\(query)”.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                Button {
                    closePanel()
                    app.navigation.open(.search(.root(needle)))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    HStack(spacing: ModulaSpacing.sm) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(app.appearance.liveAccent)
                        Text("Search everything for “\(needle)”")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search everything for \(needle)")
                .accessibilityIdentifier("accessory.modules.searchEverything")
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if !results.yours.isEmpty {
                    PanelSectionTitle(title: "Your modules", identifier: "accessory.modules.search.yours.title")
                    moduleGrid(results.yours, arrangeable: false)
                }
                if !results.available.isEmpty {
                    PanelSectionTitle(title: "Available", identifier: "accessory.modules.search.available.title")
                    ForEach(results.available) { product in exploreRow(product) }
                }
            }
        }
    }

    /// Installed modules with a real, downloadable newer release, in
    /// the open instead of only a dot on a tile. The one update
    /// definition the Hub uses; no updates, no section. A row opens the
    /// module's Product Hub page, where updating actually happens.
    @ViewBuilder
    private var updatesSection: some View {
        let updates = installed.filter { hasUpdate($0) }
        if !updates.isEmpty {
            PanelSectionTitle(title: "Updates", identifier: "accessory.modules.updates.title")
            ForEach(updates) { product in
                Button { openModulePage(product) } label: {
                    moduleRowLabel(product, hint: product.latestVersion.map { "Version \($0) available" }
                                   ?? "Update available")
                }
                .buttonStyle(.panelRow)
                .accessibilityLabel("\(product.name), update available")
                .accessibilityHint("Opens \(product.name) in Product Hub")
                .accessibilityIdentifier("accessory.modules.update.\(product.moduleId)")
            }
        }
    }

    @ViewBuilder
    private var exploreSection: some View {
        let products = exploreProducts
        if !products.isEmpty {
            ForEach(products) { product in exploreRow(product) }
            browseAllRow
        }
    }

    /// Discoverable modules for Discover: real registry art first, then
    /// the rest of what is genuinely downloadable. Artless modules used
    /// to be hidden outright, so a downloadable module could exist and
    /// this panel still say nothing was there; ProductArtwork's neutral
    /// initial is honest, absence was not. Registry order within each
    /// half, honestly labelled: there is no recommendation signal, so
    /// nothing here says Recommended.
    private var exploreProducts: [CatalogueProduct] {
        let discoverable = ProductHubCatalogue.discoverable(app.catalogue.products, installed: app.catalogue.installedIDs)
        return ModulesDockSections.explore(discoverable) {
            app.moduleArtwork($0.moduleId, product: $0).icon != nil
        }
    }

    /// One line of purpose for lists: the registry description, trimmed to a
    /// single line. Blank when the registry carries no description - never
    /// invented copy.
    private func purposeLine(for product: CatalogueProduct) -> String {
        product.description.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
    }

    /// "Opened today" / "Opened yesterday" / "Opened 2 days ago", from the
    /// timestamp recorded when the module was launched. Nil for modules
    /// opened before timestamps landed - no hint rather than a guess.
    /// Find 494 static evidence: this label is built inside the
    /// recents ForEach, so a formatter per row per body pass was the
    /// exact WWDC25 session 306 example. Fixed locale and style, so
    /// one cached formatter is behaviour-identical. No millisecond
    /// claim: the physical-iPhone runbook measures it.
    @MainActor private static let recentOpenedFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.locale = Locale(identifier: "en-GB")
        return formatter
    }()

    private func recentOpenedLabel(for id: String) -> String? {
        guard let date = ProductHubRecents.lastOpened(id) else { return nil }
        let relative = Self.recentOpenedFormatter.localizedString(for: date, relativeTo: Date())
        return "Opened " + relative.prefix(1).uppercased() + relative.dropFirst()
    }

    /// Opens an installed module through the one guarded choke point:
    /// runnable and cached launches (and only that notes a recent);
    /// disabled, transitioning or uncached goes to the Product Hub page.
    private func openModule(_ product: CatalogueProduct) {
        closePanel()
        app.openInstalledModule(product.moduleId)
        HapticEngine.shared.play(.navigation)
    }

    /// Opens a not-installed module's page in Product Hub. Looking at a
    /// store page is not a launch, so no recent is noted.
    private func openModulePage(_ product: CatalogueProduct) {
        closePanel()
        app.navigation.open(.productHub(.module(product.moduleId, .overview)))
        HapticEngine.shared.play(.navigation)
    }

    /// One module row, everywhere in the panel: its real icon in a fixed
    /// column, its name, and one quiet line only where the line earns its
    /// place. No tile, no card, no chevron.
    private func moduleRowLabel(_ product: CatalogueProduct, hint: String?) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            ProductArtwork(product: product, size: 32)
                .overlay(alignment: .topTrailing) {
                    if hasUpdate(product) {
                        Circle().fill(app.appearance.liveAccent)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 1.5))
                            .offset(x: 2, y: -2)
                            .accessibilityHidden(true)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(product.name)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let hint, !hint.isEmpty {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }

    private func hasUpdate(_ product: CatalogueProduct) -> Bool {
        ProductHubCatalogue.hasUpdate(product, installations: app.catalogue.installations)
    }

    private func exploreRow(_ product: CatalogueProduct) -> some View {
        Button { openModulePage(product) } label: {
            moduleRowLabel(product, hint: purposeLine(for: product))
        }
        .buttonStyle(.panelRow)
        .accessibilityLabel(hasUpdate(product) ? "\(product.name), update available" : product.name)
        .accessibilityHint("Opens \(product.name) in Product Hub")
        .accessibilityIdentifier("accessory.modules.explore.\(product.moduleId)")
    }

    private var browseAllRow: some View {
        PanelNavRow(symbol: "shippingbox", title: "Browse all in Product Hub",
                    identifier: "accessory.modules.explore.all", action: openHub)
    }

    /// One installed tile, everywhere in the grids: long-press manage
    /// menu with preview, and drag-to-arrange only in a named section
    /// (Pinned, or a custom-order grid). No section — search, a ranked
    /// or sorted grid — means no drag and no drop target at all.
    @ViewBuilder
    private func moduleTile(_ product: CatalogueProduct, identifier: String,
                            section: ModulesDockArrangeSection?) -> some View {
        let tile = ModulesDockTile(product: product,
                                   hasUpdate: hasUpdate(product),
                                   installation: app.catalogue.installations[product.moduleId],
                                   identifier: identifier) {
            openModule(product)
        }
        .contextMenu { moduleContextMenu(product) } preview: { modulePreview(product) }
        if let section {
            tile
                .draggable(product.moduleId) {
                    ProductArtwork(product: product, size: 56)
                        .environment(app)
                }
                .dropDestination(for: String.self) { items, _ in
                    guard let dragged = items.first else { return false }
                    var accepted = false
                    withAnimation(.snappy(duration: 0.22)) {
                        accepted = arrange(dragged, onto: product.moduleId, in: section)
                    }
                    return accepted
                }
                // Find 549 coverage: the drag this tile already offers a
                // finger, named for assistive technology with the real
                // module name, only on this branch where the touch drag
                // and drop actually exist. A drop takes the target's
                // place (ModulesDockPrefs.arrange), so the words say
                // "on", not before or after. Long-press Move Earlier /
                // Later stays the non-drag way for pinned modules.
                .accessibilityDragPoint(.center,
                                        description: Text(verbatim: "Drag \(product.name)"))
                .accessibilityDropPoint(.center,
                                        description: Text(verbatim: "Drop on \(product.name)"))
        } else {
            tile
        }
    }

    /// The long-press manage menu, shared by installed and recent rows.
    @ViewBuilder
    private func moduleContextMenu(_ product: CatalogueProduct) -> some View {
        let isPinned = pinned.contains(product.moduleId)
        Button(isPinned ? "Unpin from Dock" : "Pin to Dock",
               systemImage: isPinned ? "pin.slash" : "pin") { togglePin(product.moduleId) }
        if isPinned {
            Button("Move Earlier", systemImage: "arrow.left") { movePin(product.moduleId, by: -1) }
            Button("Move Later", systemImage: "arrow.right") { movePin(product.moduleId, by: 1) }
        }
        Menu("Add to Folder", systemImage: "folder.badge.plus") {
            ForEach(folders) { folder in
                Button(folder.name) { addToFolder(product.moduleId, folderID: folder.id) }
            }
            Button("New Folder…", systemImage: "plus") { newFolderFor = product.moduleId }
        }
        if case .folder(let id, let name) = filter {
            Button("Remove from \(name)", systemImage: "folder.badge.minus") {
                removeFromFolder(product.moduleId, folderID: id)
            }
        }
        Button("Open", systemImage: "arrow.up.forward.app") { openModule(product) }
    }

    private func modulePreview(_ product: CatalogueProduct) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            ProductArtwork(product: product, size: 58)
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text(product.name).font(.headline)
                Text(product.publisherName).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(ModulaSpacing.md)
        .frame(width: 280, alignment: .leading)
        .environment(app)   // preview host has no app environment (ProductArtwork reads it)
    }

    /// The add path as a row like every other: it was a gradient glass
    /// banner at the bottom of a list of cards.
    private var exploreRowLink: some View {
        PanelNavRow(symbol: "shippingbox", title: "Explore Modules",
                    identifier: "accessory.modules.explore", action: openHub)
    }

    private func openHub() {
        closePanel()
        app.navigation.open(.productHub(.featured))
        HapticEngine.shared.play(.navigation)
    }
}

/// A user folder in the Modules Dock: a name and registry module IDs (no module special cases).
struct ModulesDockFolder: Codable, Hashable, Identifiable {
    let id: String
    var name: String
    var moduleIDs: [String]
}

/// Modules Dock sort order.
enum ModulesDockSort: String, CaseIterable {
    case standard, name, recent
    var title: String {
        switch self {
        case .standard: return "Default"
        case .name: return "Name"
        case .recent: return "Recently Used"
        }
    }
}

/// Which section a drag landed in. The section, not the module, decides
/// what a drop may reorder: the same module can sit in Pinned and in All
/// at once, under two different orders the user made separately.
enum ModulesDockArrangeSection: Equatable {
    case pinned
    /// A custom-order grid and the ids it was showing, in screen order.
    case custom(visible: [String])
}

/// Pinned dock modules: an ordered list of registry module IDs (no module special cases).
enum ModulesDockPrefs {
    static let pinnedKey = "modules.dock.pinned.v1"
    static let sortKey = "modules.dock.sort.v1"
    static let orderKey = "modules.dock.order.v1"
    static let foldersKey = "modules.dock.folders.v1"

    static func decodeFolders(_ raw: String) -> [ModulesDockFolder] {
        guard !raw.isEmpty, let data = raw.data(using: .utf8),
              let folders = try? JSONDecoder().decode([ModulesDockFolder].self, from: data) else { return [] }
        return folders
    }

    static func encodeFolders(_ folders: [ModulesDockFolder]) -> String {
        guard let data = try? JSONEncoder().encode(folders) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func decode(_ raw: String) -> [String] {
        raw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    static func encode(_ ids: [String]) -> String {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }.joined(separator: "\n")
    }

    static func move(_ ids: [String], id: String, by delta: Int) -> [String] {
        guard let index = ids.firstIndex(of: id) else { return ids }
        let target = min(max(index + delta, 0), ids.count - 1)
        guard target != index else { return ids }
        var copy = ids
        copy.remove(at: index)
        copy.insert(id, at: target)
        return copy
    }

    /// One section-aware drag, pure. Pinned reorders the pin list alone
    /// and hands the custom order back untouched; a custom grid reorders
    /// the ids it showed and hands the pins back untouched, splicing the
    /// result into the slots those ids already held in the full custom
    /// order — so a folder or a small library's rest moves nothing that
    /// was not on screen, and pins interleaved in the full order keep
    /// their places. Nil when either id is not in the section dropped on,
    /// or a tile is dropped on itself: the drop is refused, never
    /// accepted and ignored. Saved order ids no longer installed keep
    /// their trailing places rather than being dropped by a drag.
    static func arrange(section: ModulesDockArrangeSection, dragged: String, onto target: String,
                        pins: [String], order: [String], installed: [String])
        -> (pins: [String], order: [String])? {
        guard dragged != target else { return nil }
        switch section {
        case .pinned:
            guard let reordered = moving(uniqued(pins), dragged: dragged, onto: target)
            else { return nil }
            return (reordered, order)
        case .custom(let visible):
            let shownIDs = uniqued(visible)
            guard let reordered = moving(shownIDs, dragged: dragged, onto: target)
            else { return nil }
            let full = pinnedFirst(uniqued(installed), pins: order, id: { $0 })
            let installedSet = Set(full)
            guard shownIDs.allSatisfy(installedSet.contains) else { return nil }
            let shownSet = Set(shownIDs)
            var next = reordered.makeIterator()
            let spliced = full.map { shownSet.contains($0) ? (next.next() ?? $0) : $0 }
            return (pins, spliced + uniqued(order).filter { !installedSet.contains($0) })
        }
    }

    /// `dragged` takes `target`'s place; nil unless both are in the list.
    private static func moving(_ ids: [String], dragged: String, onto target: String) -> [String]? {
        guard let from = ids.firstIndex(of: dragged), let to = ids.firstIndex(of: target)
        else { return nil }
        var copy = ids
        copy.remove(at: from)
        copy.insert(dragged, at: to)
        return copy
    }

    private static func uniqued(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    static func pinnedFirst<T>(_ items: [T], pins: [String], id: (T) -> String) -> [T] {
        let rank = Dictionary(pins.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let head = items.filter { rank[id($0)] != nil }.sorted { (rank[id($0)] ?? 0) < (rank[id($1)] ?? 0) }
        let tail = items.filter { rank[id($0)] == nil }
        return head + tail
    }
}

enum InstalledModulesFilter: Hashable {
    case all, recent, updates, kind(String)
    case folder(id: String, name: String)

    var title: String {
        switch self {
        case .all: return "All"
        case .recent: return "Recent"
        case .updates: return "Updates"
        case .folder(_, let name):
            return name
        case .kind(let kind):
            if kind == "module" { return "Modules" }
            if kind == "game" { return "Games" }
            return kind.prefix(1).uppercased() + String(kind.dropFirst())
        }
    }
}

/// Compatibility alias — prefer `ShellAccessoryHost`.
typealias ModulaTabAccessory = ShellAccessoryHost
