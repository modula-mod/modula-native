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
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { [visible] geometry in
                ModulaBackToTopVisibility.next(
                    visible: visible,
                    offset: geometry.contentOffset.y + geometry.contentInsets.top,
                    viewport: geometry.containerSize.height
                )
            } action: { _, show in
                guard show != visible else { return }
                withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? .easeInOut(duration: 0.15) : .snappy(duration: 0.28)) {
                    visible = show
                }
            }
            .overlay(alignment: .bottom) {
                if visible {
                    // Round 23: the shared `ModulaFloatingPill` (was its own ModulaBackToTopPill).
                    ModulaFloatingPill(title: "Back to top", symbol: "arrow.up", identifier: identifier) {
                        ModulaTabReselect.post(tab)
                    }
                    .transition(.modulaFloatingPill(edge: .bottom, reduceMotion: ModulaEffectGate.reduceMotion(reduceMotion)))
                    .padding(.bottom, bottomPadding)
                }
            }
    }
}
