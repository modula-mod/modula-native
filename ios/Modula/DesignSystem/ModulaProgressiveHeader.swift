import SwiftUI

/// Clamps scroll-driven chrome progress into 0...1 for progressive headers.
enum ModulaScrollProgress {
    static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), 1)
    }

    /// Maps content offset into progress over a collapse distance (points).
    static func progress(offsetY: CGFloat, collapseDistance: CGFloat = 56) -> CGFloat {
        guard collapseDistance > 0 else { return 0 }
        return clamp(offsetY / collapseDistance)
    }

    /// Clamps a scroll offset to the band that drives chrome and snaps it to
    /// a step, for use INSIDE an onScrollGeometryChange transform: the action
    /// then fires once per step instead of once per scroll frame, so a root
    /// view holding the offset in @State does not re-run its whole body for
    /// every point scrolled. The band ends stay reachable exactly.
    static func quantised(offsetY: CGFloat, step: CGFloat = 4, lower: CGFloat, upper: CGFloat) -> CGFloat {
        let clamped = min(max(offsetY, lower), upper)
        guard step > 0, clamped > lower, clamped < upper else { return clamped }
        return min(max((clamped / step).rounded() * step, lower), upper)
    }

    /// Which top-edge dissolve path is active for acceptance recording.
    static var softEdgePathLabel: String {
        if #available(iOS 26.0, *) {
            return "native-soft-edge"
        }
        return "fallback-masked-material"
    }
}

private struct ModulaScrollOffsetKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

// The old ModulaProgressiveHeader (a masked ultra-thin material over
// canvas and black gradients) had no call site left and was deleted in
// the 2026-12-12 blur overhaul: ModulaEdgeBlur is the one custom edge,
// and plain scroll views keep the system soft edge below. The UI test
// that named its identifier only ever checked it "if it exists".

struct ModulaScrollProgressReader: View {
    var coordinateSpace: String = "modula.progressive"

    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: ModulaScrollOffsetKey.self,
                value: -proxy.frame(in: .named(coordinateSpace)).minY
            )
        }
        .frame(height: 0)
    }
}

extension View {
    /// Apply on the `ScrollView`; pair with `ModulaScrollProgressReader` at the top of content.
    func modulaScrollProgressTracking(
        coordinateSpace: String = "modula.progressive",
        collapseDistance: CGFloat = 56,
        progress: Binding<CGFloat>
    ) -> some View {
        self
            .coordinateSpace(name: coordinateSpace)
            .onPreferenceChange(ModulaScrollOffsetKey.self) { offset in
                progress.wrappedValue = ModulaScrollProgress.progress(offsetY: offset, collapseDistance: collapseDistance)
            }
    }

    /// Home’s progressive top blur. Apply on every page-level ScrollView / List / Form.
    ///
    /// Inside the tab shell the bottom half is suppressed by the shell
    /// itself (2026-12-11, Andrei: no blur on the bottom). That has to be
    /// an environment decision, not a per-call one: the shell applies this
    /// helper at the tab stack and every route, and most screens apply it
    /// again on their own scroll view, so passing `.top` at the shell alone
    /// would leave each screen quietly re-adding the system soft bottom
    /// under the floating bar. Outside the shell — sheets, chat, composers,
    /// page-owned bottom bars — nothing changes. An explicit `edges` wins
    /// over both.
    func modulaSoftScrollEdge(edges: Edge.Set? = nil) -> some View {
        modifier(ModulaSoftScrollEdgeModifier(edges: edges))
    }
}

private struct ModulaShellBottomScrollEdgeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Set by RootView on the tab stacks only: content scrolls sharp and
    /// fully opaque behind and between the tab capsule and identity circle.
    var modulaShellSuppressesBottomScrollEdge: Bool {
        get { self[ModulaShellBottomScrollEdgeKey.self] }
        set { self[ModulaShellBottomScrollEdgeKey.self] = newValue }
    }
}

private struct ModulaSoftScrollEdgeModifier: ViewModifier {
    var edges: Edge.Set?
    @Environment(\.modulaShellSuppressesBottomScrollEdge) private var shellSuppressesBottom

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let edges {
                content.scrollEdgeEffectStyle(.soft, for: edges)
            } else if shellSuppressesBottom {
                // Styling only the top does not turn the bottom off: it
                // would stay at the system automatic default. Hide the
                // bottom effect outright so content scrolls sharp behind
                // the floating bar (Andrei: no blur on the bottom).
                content
                    .scrollEdgeEffectStyle(.soft, for: .top)
                    .scrollEdgeEffectHidden(true, for: .bottom)
            } else {
                content.scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
            }
        } else {
            content
        }
    }
}

// MARK: - Scroll hygiene (rails, reaction lock)

extension View {
    /// Apply to every horizontal `ScrollView` rail. The tab shell sets
    /// `contentMargins(.bottom, accessoryClearance)` and a soft scroll-edge effect
    /// for the whole NavigationStack; both leaked into horizontal rails, adding an empty
    /// band under the cards with a grey soft-edge blur (the "clipping box" look).
    func modulaHorizontalRail() -> some View {
        modifier(ModulaHorizontalRailModifier(edgeToEdge: false, inset: 0))
    }

    /// A horizontal rail inside page content padded by `inset`: scrolls edge to edge (cards no
    /// longer clip at the page margins), the first/last card still align with the content inset,
    /// and glass/shadows aren't clipped vertically.
    func modulaEdgeToEdgeRail(inset: CGFloat = ModulaLayout.contentInset) -> some View {
        modifier(ModulaHorizontalRailModifier(edgeToEdge: true, inset: inset))
    }

    /// Find 634: a panel whose whole content is shorter than the space
    /// it is given sits in the middle instead of clinging to the top.
    /// Only the alignment role is set (iOS 18, the deployment target),
    /// so the initial offset and size-change behaviour stay the system
    /// defaults: content that does not fit starts at the top, scrolls
    /// normally, and a reader who has scrolled is never moved. Callers
    /// pass false while real rows or a form are showing, so lists and
    /// keyboards never float; chat and feeds do not use this at all.
    func modulaCentresShortContent(_ enabled: Bool = true) -> some View {
        modifier(ModulaCentresShortContent(enabled: enabled))
    }

    /// Apply to a vertical feed `ScrollView`: while any descendant reports
    /// `postReactionPickerPresented(true)` (hold-to-react picker / emoji scrub), the scroll
    /// view stops scrolling so the scrub drag can't also move the feed.
    func modulaFreezesScrollDuringReactions() -> some View {
        modifier(ModulaReactionScrollLock())
    }
}

private struct ModulaCentresShortContent: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.defaultScrollAnchor(.center, for: .alignment)
        } else {
            content
        }
    }
}

private struct ModulaHorizontalRailModifier: ViewModifier {
    let edgeToEdge: Bool
    let inset: CGFloat

    func body(content: Content) -> some View {
        // Vertical only: the parents' margins (shell accessory clearance, Profile's
        // full-bleed top/bottom margins, chat's bottom margin) are meant for the page scroll.
        // Horizontal margins a rail sets itself are left alone unless it opts into edge-to-edge.
        content
            .contentMargins(.vertical, 0, for: .scrollContent)
            .modifier(HorizontalRailEdgeEffect())
            .modifier(EdgeToEdgeRail(enabled: edgeToEdge, inset: inset))
    }
}

private struct EdgeToEdgeRail: ViewModifier {
    let enabled: Bool
    let inset: CGFloat
    func body(content: Content) -> some View {
        if enabled {
            content
                .contentMargins(.horizontal, inset, for: .scrollContent)
                .scrollClipDisabled()
                .padding(.horizontal, -inset)
        } else {
            content
        }
    }
}

private struct HorizontalRailEdgeEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}

private struct ModulaReactionScrollLock: ViewModifier {
    @State private var pickerPresented = false
    /// Watchdog for a latched lock: a picker that never reports closed (a row
    /// that stays mounted with stale state) would otherwise disable feed
    /// scrolling forever. The legitimate lock only needs to hold for a scrub
    /// (long-press 0.28s + drag), so a generous 10s bound is safe; worst case
    /// the feed becomes scrollable while a picker is still open, which
    /// self-heals when the row unmounts.
    @State private var lockWatchdog: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .scrollDisabled(pickerPresented)
            .onPreferenceChange(PostReactionPickerPresentedKey.self) { presented in
                if pickerPresented != presented {
                    pickerPresented = presented
                    lockWatchdog?.cancel()
                    if presented {
                        lockWatchdog = Task { @MainActor in
                            try? await Task.sleep(for: .seconds(10))
                            guard !Task.isCancelled else { return }
                            pickerPresented = false
                            // Close the picker itself too, or the swipe
                            // modifier keeps reading it as presented and
                            // posts stay unswipeable after scroll returns.
                            NotificationCenter.default.post(name: .modulaPostSwipeTookOver, object: nil)
                        }
                    } else {
                        lockWatchdog = nil
                    }
                }
            }
            .onDisappear { lockWatchdog?.cancel(); lockWatchdog = nil }
    }
}

// Round 20: ModulaTopProgressiveBlur was folded into the one shared edge blur, `ModulaEdgeBlur` (DesignSystem/Glass).

/// A stage colour carried far above its own top edge, so pulling a
/// scroll view down stretches the background instead of uncovering
/// the canvas as a hard-edged void (post detail, 2026-12-15: the
/// black media panel translated rigidly and up to 27% of the screen
/// went near-white). The identity cover solves the same ask by
/// scaling its photograph (`ProfileScrollMath`); a carousel, a video
/// and a processing stage must not distort, so here only the
/// background extends. Static, so it also holds under Reduce Motion:
/// no white, and no motion added. A stretched stage can paint over a
/// system refresh control (the Profile warning), so any host keeping
/// `.refreshable` must check its spinner on a phone.
private struct ModulaOverscrollBackingModifier: ViewModifier {
    let colour: Color
    /// Far past any bounce the scroll view allows, as Profile's mask is.
    private static let reach: CGFloat = 1200

    func body(content: Content) -> some View {
        content.background(alignment: .top) {
            colour
                .frame(height: Self.reach)
                .offset(y: -Self.reach + 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Extend this stage's background colour into the pull gap above it.
    func modulaOverscrollBacking(_ colour: Color) -> some View {
        modifier(ModulaOverscrollBackingModifier(colour: colour))
    }
}
