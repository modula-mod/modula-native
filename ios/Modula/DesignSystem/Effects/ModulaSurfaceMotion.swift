import SwiftUI

/// Shared surface motion for the v3 surfaces (Profile showcase, Settings cards, Activity
/// grouping, Search scopes, onboarding picker). One spring family keeps transitions
/// predictable (Jakob's law); under Reduce Motion everything becomes a short cross-fade.
enum ModulaSurfaceMotion {
    static func animation(reduce: Bool) -> Animation {
        reduce ? .easeOut(duration: 0.16) : .spring(response: 0.42, dampingFraction: 0.84)
    }

    /// Find 438: the shapes were already asymmetric, the timing was not
    /// -- both sides rode whatever animation the caller wrapped the
    /// change in, so the leaving surface lingered as long as the
    /// arriving one. Each side now carries its own, from the one
    /// ModulaMotion table (Standard: reveal 0.30, dismiss 0.19), and
    /// Reduce Motion stays a plain opacity swap.
    static func transition(reduce: Bool) -> AnyTransition {
        reduce
            ? .opacity
            : .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)).combined(with: .offset(y: 6))
                    .animation(.spring(duration: ModulaMotion.duration(.reveal, personality: .standard), bounce: 0.08)),
                removal: .opacity
                    .animation(.easeOut(duration: ModulaMotion.duration(.dismiss, personality: .standard)))
            )
    }
}

private struct ModulaSurfaceAnimationModifier<V: Equatable>: ViewModifier {
    let value: V
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    func body(content: Content) -> some View {
        content.animation(ModulaSurfaceMotion.animation(reduce: ModulaEffectGate.reduceMotion(systemReduceMotion)), value: value)
    }
}

private struct ModulaSurfaceTransitionModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    func body(content: Content) -> some View {
        content.transition(ModulaSurfaceMotion.transition(reduce: ModulaEffectGate.reduceMotion(systemReduceMotion)))
    }
}

extension View {
    /// Animates changes to `value` with the surface spring, or a cross-fade under Reduce Motion.
    func modulaSurfaceAnimation<V: Equatable>(value: V) -> some View {
        modifier(ModulaSurfaceAnimationModifier(value: value))
    }

    /// Insertion/removal transition that respects Reduce Motion.
    func modulaSurfaceTransition() -> some View {
        modifier(ModulaSurfaceTransitionModifier())
    }
}
