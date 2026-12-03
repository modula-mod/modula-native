import SwiftUI

private struct ModulaEnvZoomSource<ID: Hashable>: ViewModifier {
    var id: ID
    @Environment(\.routeTransitionNamespace) private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if ModulaEffectGate.reduceMotion(reduceMotion) {
            content
        } else {
            content.modulaZoomSource(id: id, namespace: namespace)
        }
    }
}

private struct ModulaEnvZoomDestination<ID: Hashable>: ViewModifier {
    var id: ID
    @Environment(\.routeTransitionNamespace) private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.modulaZoomDestination(
            id: id,
            namespace: namespace,
            reduceMotion: ModulaEffectGate.reduceMotion(reduceMotion)
        )
    }
}

extension View {
    /// Zoom source that reads the route namespace and honours Reduce Motion.
    func modulaMatchedSource(id: some Hashable) -> some View {
        modifier(ModulaEnvZoomSource(id: id))
    }

    /// Zoom destination that reads the route namespace and honours Reduce Motion.
    func modulaMatchedDestination(id: some Hashable) -> some View {
        modifier(ModulaEnvZoomDestination(id: id))
    }
}

