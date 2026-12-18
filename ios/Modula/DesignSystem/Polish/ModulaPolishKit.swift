import SwiftUI
import UIKit

// Enhancements-50: shared micro-interaction / state primitives. Kept in their own file so
// feature streams only touch one-line call sites. Every primitive honours Reduce Motion
// (system + Modula's extra reduction) and Reduce Transparency, uses design tokens, and
// renders buttons through `modulaPrimaryCTA`.

// MARK: - Skeleton loader

/// Find 202: how long a load may run before the shared skeleton is worth showing.
/// A load that lands inside the threshold never flashes placeholder rows; one that
/// runs past it gets them. Pure timing, so the boundary is unit-testable without a
/// clock or a view. One constant on purpose — Andrei's phone check decides whether
/// 300 ms is the right feel, and tuning it must stay a one-line change.
enum ModulaSkeletonDelay {
    static let threshold: Duration = .milliseconds(300)

    /// Time still to wait before the skeleton may appear; zero once the threshold
    /// has passed. Negative elapsed (a clock read before the start mark) counts as
    /// no time passed, never as extra delay.
    static func remaining(after elapsed: Duration) -> Duration {
        let elapsed = max(elapsed, .zero)
        return elapsed >= threshold ? .zero : threshold - elapsed
    }

    static func isVisible(after elapsed: Duration) -> Bool {
        remaining(after: elapsed) == .zero
    }
}

/// Content-shaped placeholder rows with the shared shimmer. Static under Reduce Motion.
/// Replaces bare spinners so layout doesn't jump when real rows land (perceived performance).
///
/// Find 202: the rows stay invisible for ModulaSkeletonDelay.threshold, so a fast
/// (or cached) load that resolves inside it shows real content with no placeholder
/// flash. The rows still occupy their full height while invisible, so nothing below
/// them moves when they appear — the only change at the threshold is opacity, and
/// the shimmer clock does not run until then. Callers decide when loading is shown
/// at all, so cached content, error and empty states are untouched: this primitive
/// only delays its own placeholder, it never delays content. The accessibility
/// label is present from the first frame, so VoiceOver is never left in silence.
struct ModulaSkeletonList: View {
    var title: String = "Loading…"
    var rows: Int = 4
    var showsMedia: Bool = true
    @State private var isVisible = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
            ForEach(0..<rows, id: \.self) { index in
                ModulaSkeletonRow(
                    showsMedia: showsMedia && index % 2 == 0,
                    shimmerActive: isVisible
                )
            }
        }
        .opacity(isVisible ? 1 : 0)
        // A short fade so the rows arrive rather than pop; Reduce Motion (system or
        // Modula's extra reduction) gets them plainly, still fully static.
        .animation(
            ModulaEffectGate.reduceMotion(systemReduceMotion) ? nil : .easeOut(duration: 0.18),
            value: isVisible
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, ModulaSpacing.md)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.updatesFrequently)
        .task {
            // Cancelled by SwiftUI when the skeleton leaves the screen — a load that
            // resolves (or errors) inside the threshold simply never reveals it.
            let clock = ContinuousClock()
            let start = clock.now
            while !ModulaSkeletonDelay.isVisible(after: start.duration(to: clock.now)) {
                do {
                    try await Task.sleep(
                        for: ModulaSkeletonDelay.remaining(after: start.duration(to: clock.now))
                    )
                } catch {
                    return
                }
            }
            isVisible = true
        }
    }
}

struct ModulaSkeletonRow: View {
    var showsMedia = false
    /// Off while ModulaSkeletonList is inside its delay threshold, so no shimmer
    /// clock runs for rows nobody can see. Direct row callers keep the shimmer.
    var shimmerActive = true
    @ScaledMetric(relativeTo: .body) private var avatar: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var line: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(spacing: ModulaSpacing.sm) {
                Circle().frame(width: avatar, height: avatar)
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().frame(width: 140, height: line)
                    Capsule().frame(width: 90, height: line * 0.8)
                }
            }
            Capsule().frame(maxWidth: .infinity).frame(height: line)
            Capsule().frame(maxWidth: 220).frame(height: line)
            if showsMedia {
                RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous)
                    .frame(maxWidth: .infinity).frame(height: 160)
            }
        }
        .foregroundStyle(Color.secondary.opacity(0.18))
        .modulaShimmer(shimmerActive)
    }
}

extension View {
    /// Shows skeleton rows instead of `self` while `isLoading`.
    @ViewBuilder func modulaSkeleton(_ isLoading: Bool, rows: Int = 3, title: String = "Loading…") -> some View {
        if isLoading { ModulaSkeletonList(title: title, rows: rows) } else { self }
    }
}

// MARK: - Error / retry

/// Which recovery screen an error message maps to. Pure, so it is unit-testable.
enum ModulaRecoveryKind: Equatable {
    case offline, signedOut, unavailable, failed

    static func classify(message: String, isOnline: Bool) -> ModulaRecoveryKind {
        if !isOnline { return .offline }
        if message == APIError.unauthenticated.userFacingMessage { return .signedOut }
        let unavailable: Set<String> = [
            APIError.unconfigured.userFacingMessage,
            APIError.invalidResponse.userFacingMessage,
            APIError.rejected(503, "SERVER_UNAVAILABLE").userFacingMessage,
        ]
        return unavailable.contains(message) ? .unavailable : .failed
    }

    var title: String {
        switch self {
        case .offline: "You're offline"
        case .signedOut: "You're signed out"
        case .unavailable: "Not available right now"
        case .failed: "Something went wrong"
        }
    }

    var symbol: String {
        switch self {
        case .offline: "wifi.slash"
        case .signedOut: "person.crop.circle.badge.exclamationmark"
        case .unavailable: "server.rack"
        case .failed: "exclamationmark.triangle"
        }
    }

    func detail(for message: String) -> String {
        switch self {
        case .offline: "We'll retry automatically when you're back online."
        case .signedOut: "Sign in again to see this. Nothing on this iPhone was deleted."
        case .unavailable: "Modula couldn't load this part right now. Your connection looks fine — try again in a moment."
        case .failed: message
        }
    }
}

/// Error state with an accent retry CTA, an in-flight spinner, offline-aware copy and an
/// automatic retry when connectivity returns. Signed-out and server-unavailable errors get
/// their own recovery copy (and a Sign In action). VoiceOver announces the failure once.
struct ModulaRetryState: View {
    var message: String
    var retry: (() -> Void)?
    @State private var net = Lab30Connectivity.shared
    @State private var retrying = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    private var kind: ModulaRecoveryKind { .classify(message: message, isOnline: net.isOnline) }

    var body: some View {
        let kind = kind
        ContentUnavailableView {
            Label(kind.title, systemImage: kind.symbol)
                .symbolEffect(.bounce, options: .nonRepeating, isActive: !ModulaEffectGate.reduceMotion(reduceMotion))
        } description: {
            Text(kind.detail(for: message))
        } actions: {
            if kind == .signedOut, let app {
                Button {
                    HapticEngine.shared.play(.lightImpact)
                    app.navigation.open(.auth(.login))
                } label: {
                    HStack(spacing: ModulaSpacing.xs) {
                        Image(systemName: "person.crop.circle")
                        Text("Sign In")
                    }
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, ModulaSpacing.lg)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .modulaPrimaryCTA()
                .accessibilityIdentifier("recovery.signIn")
            } else if let retry {
                Button {
                    HapticEngine.shared.play(.lightImpact)
                    retrying = true
                    retry()
                    Task { try? await Task.sleep(for: .seconds(1.2)); retrying = false }
                } label: {
                    HStack(spacing: ModulaSpacing.xs) {
                        if retrying { ProgressView().tint(Color.modulaOnPrimary) } else { Image(systemName: "arrow.clockwise") }
                        Text("Try Again")
                    }
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, ModulaSpacing.lg)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .modulaPrimaryCTA()
                .disabled(retrying)
                .accessibilityHint("Reloads this content")
            }
        }
        .accessibilityIdentifier("recovery.\(String(describing: kind))")
        .onAppear {
            HapticEngine.shared.play(.warning)
            UIAccessibility.post(notification: .announcement, argument: "\(kind.title). \(kind.detail(for: message))")
        }
        .onChange(of: net.isOnline) { _, online in
            if online, let retry { retry() }
        }
    }
}

// MARK: - Bounded loading (the loading-state law)

/// The loading-state law, as one pure timing rule (audit B3): a surface may
/// show a skeleton while its load runs, but not forever. Past this limit the
/// surface owes the person the shared error state with a way out — the load
/// itself keeps running, and if it lands, content replaces the error on its
/// own. One constant on purpose, like ModulaSkeletonDelay: tuning the feel
/// stays a one-line change. A single request is already bounded at 20 s
/// inside GreenfieldClient, but a surface load can stack a shared token
/// refresh, a 401 refresh-and-retry and a coalesced GET on top of each
/// other, so the surface — not the request — is where the bound has to live.
enum ModulaLoadTimeout {
    static let limit: Duration = .seconds(15)

    /// Time still to wait before the load counts as timed out; zero once
    /// the limit has passed. Negative elapsed (a clock read before the
    /// start mark) counts as no time passed, never as extra delay.
    static func remaining(after elapsed: Duration) -> Duration {
        let elapsed = max(elapsed, .zero)
        return elapsed >= limit ? .zero : limit - elapsed
    }

    static func hasTimedOut(after elapsed: Duration) -> Bool {
        remaining(after: elapsed) == .zero
    }

    /// The plain words every timed-out surface shares.
    static let message = "This is taking longer than usual. Check your connection, or try again."
}

/// The timeout half of the law as a small value the view drives: pure, so
/// the transitions (timeout → error, retry → loading again) are unit-tested
/// without a clock or a view. Monotonic on purpose: once a load has timed
/// out it stays timed out until it is started again — a late tick from the
/// old clock must never un-show the error the person is reading.
struct ModulaLoadWatch: Equatable {
    private(set) var hasTimedOut = false

    /// A load (or a retry of it) starts: the clock and the verdict reset.
    mutating func start() { hasTimedOut = false }

    /// Time has passed on the current load. Only the first crossing of the
    /// limit matters; later ticks change nothing.
    mutating func elapse(_ elapsed: Duration) {
        guard !hasTimedOut else { return }
        hasTimedOut = ModulaLoadTimeout.hasTimedOut(after: elapsed)
    }

    /// The person tapped Try Again: reset the watch, then run the load.
    /// The action runs exactly once, synchronously, so a test can count it.
    mutating func retry(performing action: () -> Void) {
        start()
        action()
    }

    var showsError: Bool { hasTimedOut }
}

/// Shows `placeholder` (a surface's skeleton) while a load runs — and, past
/// ModulaLoadTimeout.limit, the shared error state with a Try Again that
/// re-runs the load and restarts the clock. Place it exactly where the
/// unbounded skeleton used to sit (inside the surface's loading branch):
/// when the load lands or fails, the surface's own state machine moves on
/// and this view leaves with the branch, error and all. No surface may sit
/// on a skeleton or spinner without this bound again (audit B3).
struct ModulaBoundedLoading<Placeholder: View>: View {
    var message: String = ModulaLoadTimeout.message
    var onRetry: () -> Void
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var watch = ModulaLoadWatch()
    @State private var attempt = 0

    var body: some View {
        Group {
            if watch.showsError {
                ModulaErrorState(message: message) {
                    watch.retry { attempt += 1; onRetry() }
                }
                .accessibilityIdentifier("loading.timedOut")
            } else {
                placeholder()
            }
        }
        .task(id: attempt) {
            // Cancelled by SwiftUI when the branch leaves the screen or a
            // retry bumps the attempt — a stale clock never fires.
            let clock = ContinuousClock()
            let start = clock.now
            while !watch.hasTimedOut {
                do {
                    try await Task.sleep(
                        for: ModulaLoadTimeout.remaining(after: start.duration(to: clock.now))
                    )
                } catch {
                    return
                }
                watch.elapse(start.duration(to: clock.now))
            }
        }
    }
}

// MARK: - Tab reselect → scroll to top

enum ModulaTabReselect {
    static let notification = Notification.Name("modula.tab.reselected")
    /// Posts a "scroll to top" request for the given tab (keyboard ⌘↑ or tab re-tap).
    @MainActor static func post(_ tab: AppTab) {
        NotificationCenter.default.post(name: notification, object: tab.rawValue)
    }
}

/// Drop inside a ScrollView's content. Finds the enclosing UIScrollView and scrolls it to the
/// top when its tab is re-tapped while already at the root (status-bar style, Jakob's law).
private struct ScrollTopHook: UIViewRepresentable {
    var tab: AppTab
    var reduceMotion: Bool
    func makeUIView(context: Context) -> HookView { HookView() }
    func updateUIView(_ view: HookView, context: Context) {
        view.tab = tab
        view.animated = !reduceMotion
    }

    final class HookView: UIView {
        var tab: AppTab = .home
        var animated = true
        private var token: NSObjectProtocol?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            if window != nil, token == nil {
                token = NotificationCenter.default.addObserver(forName: ModulaTabReselect.notification, object: nil, queue: .main) { [weak self] note in
                    let raw = note.object as? String
                    MainActor.assumeIsolated { self?.handle(raw) }
                }
            } else if window == nil, let token {
                NotificationCenter.default.removeObserver(token)
                self.token = nil
            }
        }
        private func handle(_ raw: String?) {
            guard raw == tab.rawValue, let window else { return }
            var node: UIView? = superview
            while let current = node, !(current is UIScrollView) { node = current.superview }
            guard let scroll = node as? UIScrollView else { return }
            let frame = scroll.convert(scroll.bounds, to: window)
            guard frame.intersects(window.bounds), !scroll.isHidden else { return }
            let top = CGPoint(x: scroll.contentOffset.x, y: -scroll.adjustedContentInset.top)
            guard scroll.contentOffset.y > top.y + 1 else { return }
            scroll.setContentOffset(top, animated: animated)
            HapticEngine.shared.play(.selection)
        }
    }
}

private struct ScrollTopModifier: ViewModifier {
    var tab: AppTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.background(
            ScrollTopHook(tab: tab, reduceMotion: ModulaEffectGate.reduceMotion(reduceMotion))
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        )
    }
}

extension View {
    /// Apply to the content *inside* a tab-root ScrollView.
    func modulaScrollsToTopOnReselect(_ tab: AppTab) -> some View { modifier(ScrollTopModifier(tab: tab)) }
}

// MARK: - Draft autosave indicator

/// "Saving…" → "Saved · 12s ago" pill. The relative time ticks (Zeigarnik: visible progress
/// on unfinished work reassures without nagging). Static text under Reduce Motion.
struct ModulaAutosaveIndicator: View {
    var savedAt: Date?
    var saving: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if saving {
                Label("Saving…", systemImage: "arrow.triangle.2.circlepath")
            } else if let savedAt {
                TimelineView(.periodic(from: .now, by: 10)) { context in
                    Label(Self.copy(savedAt, now: context.date), systemImage: "checkmark.icloud")
                }
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
        .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .numericText())
        .accessibilityElement(children: .combine)
    }

    static func copy(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 5 { return "Saved" }
        if seconds < 60 { return "Saved · \(seconds)s ago" }
        let minutes = seconds / 60
        if minutes < 60 { return "Saved · \(minutes)m ago" }
        return "Saved · \(date.formatted(date: .omitted, time: .shortened))"
    }
}

// MARK: - Downsampled thumbnail

/// Thumbnail that decodes at display size (ImageIO downsampling + shared memory cache)
/// instead of `AsyncImage`'s full-resolution decode. Cuts memory and scroll hitches.
struct ModulaDownsampledImage: View {
    var url: URL?
    /// Longest side in points; decoded at points × screen scale.
    var pointSize: CGFloat
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let pixels = max(64, pointSize * displayScale)
        ModulaRemoteImage(url: url, cacheKey: "thumb:\(Int(pixels)):\(url?.absoluteString ?? "-")", maximumPixelSize: pixels) { phase in
            switch phase {
            case .success(let image):
                Image(uiImage: image).resizable().scaledToFill()
            case .loading:
                Rectangle().fill(Color.primary.opacity(0.08)).modulaShimmer()
            case .failure:
                Rectangle().fill(Color.primary.opacity(0.08))
                    .overlay(Image(systemName: "photo").foregroundStyle(.tertiary))
            }
        }
    }
}

// MARK: - Person context menu + follow CTA

private struct PersonContextMenu: ViewModifier {
    var name: String
    var handle: String
    var isFollowing: Bool
    var onOpen: () -> Void
    var onFollow: () -> Void

    func body(content: Content) -> some View {
        content.contextMenu {
            Button("View Identity", systemImage: "person.crop.circle", action: onOpen)
            Button(isFollowing ? "Unfollow" : "Follow", systemImage: isFollowing ? "person.badge.minus" : "person.badge.plus", action: onFollow)
            Button("Copy Handle", systemImage: "at") {
                UIPasteboard.general.string = "@\(handle)"
                HapticEngine.shared.play(.success)
                ModulaToastCenter.shared.show("Copied @\(handle)", symbol: "doc.on.doc")
            }
        }
        .accessibilityAction(named: "Copy handle") {
            UIPasteboard.general.string = "@\(handle)"
            ModulaToastCenter.shared.show("Copied @\(handle)", symbol: "doc.on.doc")
        }
    }
}

private struct FollowCTA: ViewModifier {
    var isFollowing: Bool
    func body(content: Content) -> some View {
        if isFollowing {
            content.foregroundStyle(.primary).modulaGlass(in: Capsule(), interactive: true)
        } else {
            content.modulaPrimaryCTA()
        }
    }
}

extension View {
    /// Long-press menu for a person cell: View Identity, Follow/Unfollow, Copy Handle.
    func modulaPersonContextMenu(name: String, handle: String, isFollowing: Bool, onOpen: @escaping () -> Void, onFollow: @escaping () -> Void) -> some View {
        modifier(PersonContextMenu(name: name, handle: handle, isFollowing: isFollowing, onOpen: onOpen, onFollow: onFollow))
    }
    /// Follow buttons: accent CTA when it is the primary action, quiet glass once following.
    func modulaFollowCTA(isFollowing: Bool) -> some View { modifier(FollowCTA(isFollowing: isFollowing)) }
}

// MARK: - Refresh with feedback

extension View {
    /// `refreshable` with the island owning the state: a Dynamic Island
    /// session while the real work runs, ending neutrally (never an
    /// unproved "Updated").
    func modulaRefreshable(_ action: @escaping @MainActor @Sendable () async -> Void) -> some View {
        // Round 8: a soft sparkle drops in at the top when the refresh lands (ModulaRefreshEffect).
        modifier(ModulaRefreshEffect(action: action))
    }
}


/// Skips body re-evaluation while `key` is unchanged (`.equatable()`); closures in `content` are
/// treated as equivalent when the key is equal, so put everything they depend on into the key.
struct ModulaEquatableRow<Key: Equatable & Sendable, Content: View>: View, Equatable {
    let key: Key
    @ViewBuilder let content: () -> Content

    var body: some View { content() }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }
}
