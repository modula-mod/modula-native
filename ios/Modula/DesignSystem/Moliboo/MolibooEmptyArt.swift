import SwiftUI

/// Glossy 2D Moliboo for empty states, the onboarding picker, Search and the Profile showcase.
///
/// Uses the public `ModulaMascotFigure` only (the figure itself is owned by the Moliboo stream).
/// The frame reserves the figure's full canvas plus its draw overscan, so ears, hats and tentacles are
/// never clipped. Premium kinds fall back to Pip unless entitled, so Premium stays gated.
struct MolibooEmptyArt: View {
    var kind: ModulaMascotKind? = nil
    var mood: MascotMood = .idle
    var size: CGFloat = 52
    /// Gentle idle loop. Frozen to a still pose under Reduce Motion (system or Modula's own).
    var animated = true
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    /// Round 21 speed: the idle loop stops ticking when the app is not active or the art is scrolled away.
    @Environment(\.scenePhase) private var scenePhase
    @State private var onScreen = true

    var body: some View {
        // Explicit kind = catalogue art the caller asked for. No kind =
        // the resident's DNA, or a plain pawprint: never a default Pip
        // and never whatever a preview last wrote (A0 fix).
        if kind == nil {
            if let dna = MolibooResidentCenter.shared.state.companion?.dna {
                MolibooGenesisDNAFigure(dna: dna, size: size * 1.6).accessibilityHidden(true)
            } else {
                Image(systemName: "pawprint.fill").font(.system(size: size)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        } else {
            catalogueArt
        }
    }
    @ViewBuilder private var catalogueArt: some View {
        let calm = ModulaEffectGate.reduceMotion(systemReduceMotion) || !animated
        let canvas = ModulaMascotFigure.canvas(size)
        let k = kind ?? .pip // catalogueArt runs only with an explicit kind
        let paused = calm || scenePhase != .active || !onScreen
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { ctx in
            ModulaMascotFigure(
                kind: k,
                pose: calm ? .still(mood) : MascotPose(t: ctx.date.timeIntervalSinceReferenceDate, mood: mood, amp: 0.6),
                size: size
            )
        }
        .frame(width: canvas.width * ModulaMascotFigure.drawOverscan, height: canvas.height * 1.08)
        .onScrollVisibilityChange(threshold: 0.05) { visible in
            if onScreen != visible { onScreen = visible }
        }
        .accessibilityHidden(true)
    }
}

/// Mood that suits an empty state's context symbol, so the Moliboo "acts out" the empty state.
enum MolibooEmptyMood {
    static func mood(for symbol: String) -> MascotMood {
        let s = symbol.lowercased()
        if s.contains("magnifyingglass") || s.contains("search") { return .curious }
        if s.contains("exclamationmark") || s.contains("wifi") || s.contains("xmark") { return .sad }
        if s.contains("bell") || s.contains("tray") || s.contains("clock") { return .sleepy }
        if s.contains("person") || s.contains("bubble") || s.contains("heart") { return .wave }
        if s.contains("sparkles") || s.contains("star") { return .excited }
        return .idle
    }
}
