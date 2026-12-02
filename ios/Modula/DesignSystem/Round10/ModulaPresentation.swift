import SwiftUI

/// Standard sheet detent sets. Always pair with `modulaSheetStyle()` so grabber,
/// scroll-first interaction and Liquid Glass stay consistent.
enum ModulaSheetPreset: String, CaseIterable, Sendable {
    /// Forms and settings: start mid-height, can grow.
    case form
    /// A short card (pickers, confirmations).
    case card
    /// Almost the full height (editors, media).
    case full

    var detents: Set<PresentationDetent> {
        switch self {
        case .form: [.medium, .large]
        case .card: [.medium]
        case .full: [.large]
        }
    }
}

private struct ModulaSheetPresetModifier: ViewModifier {
    var preset: ModulaSheetPreset

    func body(content: Content) -> some View {
        content
            .presentationDetents(preset.detents)
            .modulaSheetStyle()
    }
}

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
    /// Detents for this kind of sheet, plus the shared grabber and glass chrome.
    func modulaSheetPreset(_ preset: ModulaSheetPreset) -> some View {
        modifier(ModulaSheetPresetModifier(preset: preset))
    }

    /// Zoom source that reads the route namespace and honours Reduce Motion.
    func modulaMatchedSource(id: some Hashable) -> some View {
        modifier(ModulaEnvZoomSource(id: id))
    }

    /// Zoom destination that reads the route namespace and honours Reduce Motion.
    func modulaMatchedDestination(id: some Hashable) -> some View {
        modifier(ModulaEnvZoomDestination(id: id))
    }
}

extension ModulaSheetPreset {
    /// The shared-sheet sizing this preset folds into. `ModulaSheetSizing`
    /// replaces the preset; the enum itself is deleted in shared-sheet step 6.
    var sizing: ModulaSheetSizing {
        switch self {
        case .form: .form
        case .card: .card
        case .full: .full
        }
    }
}
