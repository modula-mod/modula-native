import SwiftUI

/// Round 13: when the floating "Back to top" pill shows. Hysteresis (show past two screens,
/// hide under one) so it doesn't flicker while you scroll around the threshold.
enum ModulaBackToTopVisibility {
    static let showAfterScreens: CGFloat = 2
    static let hideUnderScreens: CGFloat = 1

    static func next(visible: Bool, offset: CGFloat, viewport: CGFloat) -> Bool {
        guard viewport > 0 else { return false }
        let screens = offset / viewport
        if visible { return screens > hideUnderScreens }
        return screens > showAfterScreens
    }

    /// How long the pill stays after scrolling settles. Filmed
    /// 2026-12-14 it sat over the comment pill, the content and the
    /// menus for as long as the page was deep. It is a scrolling
    /// affordance, not furniture: it appears while you scroll deep,
    /// lingers long enough to tap, then leaves the content alone.
    /// Any new scroll brings it straight back.
    static let lingerSeconds: Double = 2.8

    static func shows(deep: Bool, settled: Bool) -> Bool { deep && !settled }
}

extension View {
    /// Tracks the scroll offset (writes state only when visibility flips) and floats the
    /// Back to top pill at the bottom once you're a couple of screens down.
    func modulaBackToTop(_ tab: AppTab, identifier: String, bottomPadding: CGFloat = 96) -> some View {
        modifier(ModulaBackToTopModifier(tab: tab, identifier: identifier, bottomPadding: bottomPadding))
    }
}

private struct ModulaBackToTopModifier: ViewModifier {
    let tab: AppTab
    let identifier: String
    let bottomPadding: CGFloat
    @State private var deep = false
    @State private var settled = false
    @State private var settleTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visible: Bool { ModulaBackToTopVisibility.shows(deep: deep, settled: settled) }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { [deep] geometry in
                ModulaBackToTopVisibility.next(
                    visible: deep,
                    offset: geometry.contentOffset.y + geometry.contentInsets.top,
                    viewport: geometry.containerSize.height
                )
            } action: { _, show in
                guard show != deep else { return }
                withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? .easeInOut(duration: 0.15) : .snappy(duration: 0.28)) {
                    deep = show
                    if show { settled = false }
                }
            }
            .onScrollPhaseChange { _, phase, _ in
                if phase == .idle {
                    settleTask?.cancel()
                    settleTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(ModulaBackToTopVisibility.lingerSeconds))
                        guard !Task.isCancelled else { return }
                        withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? .easeInOut(duration: 0.15) : .snappy(duration: 0.28)) {
                            settled = true
                        }
                    }
                } else {
                    settleTask?.cancel()
                    if settled { settled = false }
                }
            }
            .overlay(alignment: .bottom) {
                if visible {
                    // Round 23: the shared `ModulaFloatingPill` (was its own ModulaBackToTopPill).
                    // The caller passes the real chrome clearance, so the
                    // pill rests above the bar instead of at a fixed 96 pt
                    // that knew nothing about the dock or the acting pill.
                    ModulaFloatingPill(title: "Back to top", symbol: "arrow.up", identifier: identifier) {
                        ModulaTabReselect.post(tab)
                    }
                    .transition(.modulaFloatingPill(edge: .bottom, reduceMotion: ModulaEffectGate.reduceMotion(reduceMotion)))
                    .padding(.bottom, bottomPadding)
                }
            }
    }
}
