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

/// The one Back to top pill for tab-root scroll views that use `modulaScrollsToTopOnReselect`.
/// Liquid Glass, primary (black/white) label, never the accent; a plain fade with Reduce Motion.
struct ModulaBackToTopPill: View {
    let tab: AppTab
    var identifier: String = "backToTop"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            ModulaTabReselect.post(tab)
            HapticEngine.shared.play(.selection)
        } label: {
            Label("Back to top", systemImage: "arrow.up")
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .fixedSize()
                .padding(.horizontal, ModulaSpacing.md)
                .frame(minHeight: 36)
                .modulaGlass(in: Capsule(), interactive: true)
                .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .transition(ModulaEffectGate.reduceMotion(reduceMotion)
                    ? AnyTransition.opacity
                    : AnyTransition.move(edge: .bottom).combined(with: .opacity))
        .accessibilityIdentifier(identifier)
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
                    ModulaBackToTopPill(tab: tab, identifier: identifier)
                        .padding(.bottom, bottomPadding)
                }
            }
    }
}
