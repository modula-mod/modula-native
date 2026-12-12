import SwiftUI

/// What a progressive edge blur settles into. The blur has to end in the
/// colour actually behind it, so callers name that surface instead of
/// handing over a tint (or, as most used to, nothing at all — which meant
/// black in dark mode and white in light, whatever canvas was chosen).
enum ModulaEdgeBlurBase: Equatable {
    /// The page canvas. The usual case, and the default.
    case canvas
    /// A card / sheet surface the content scrolls under.
    case surface
    /// A raised surface (chip, field, pinned shelf).
    case elevated
    /// A colour the palette does not own, e.g. a Board wallpaper's tone.
    /// Pass an opaque colour: a translucent base cannot settle anything.
    case custom(Color)

    func color(in palette: ModulaPalette) -> Color {
        switch self {
        case .canvas: palette.canvas
        case .surface: palette.surface
        case .elevated: palette.elevated
        case .custom(let color): color
        }
    }
}

/// The one progressive (variable) edge blur for the whole app. Use it wherever content scrolls
/// under a floating header, composer or toolbar, instead of ad-hoc gradients, scrims or
/// material slabs — and hide the system scroll edge on that edge
/// (`modulaCustomScrollEdge`), so the two never stack.
///
/// Why it used to read grey (Andrei's identity screen, 2026-12-12: a grey
/// wash and a visible seam under the header on a black canvas): three
/// ultra-thin material layers were stacked, and a material lightens what
/// is under it, so the plateau was never the canvas. The tint meant to
/// settle it was 38% in dark mode and decayed faster than the material,
/// so halfway in, the grey was on its own. Callers that named no tint got
/// black or white, ignoring Dim and every tinted canvas, and increased
/// contrast was resolved and then thrown away.
///
/// Now: one material layer, with the base colour over it at 94% at the
/// outer edge, decaying no faster than the material underneath — so the
/// edge is the canvas, the middle is blurred content muted towards the
/// canvas, and there is no band where bare material shows. One layer
/// instead of three is also a third of the blur work on every scroll.
/// Reduce Transparency (the system setting or Modula's own Appearance
/// choice, find 218) is a solid base ramp; increased contrast goes fully
/// to the base at the edge over half-strength material.
///
/// Plain scroll views keep the iOS 26 system soft edge
/// (`modulaSoftScrollEdge`): Apple owns that blur and offers no tint, so
/// it cannot be matched to a canvas exactly — this component is for the
/// edges Modula draws itself.
struct ModulaEdgeBlur: View {
    var edge: VerticalEdge = .top
    /// The surface behind the blur, resolved from the live palette.
    var base: ModulaEdgeBlurBase = .canvas
    /// Extend into the safe area on this edge (status bar / home indicator), the usual case.
    var extendsIntoSafeArea = true
    /// Fraction of the height (from the outer edge) held at full strength before the ramp starts,
    /// e.g. ~0.45 when the blur sits behind a whole header (nav bar + search field) and then fades below it.
    var solid: CGFloat = 0
    /// An explicit caller override, which still wins outright. Nil (the default)
    /// follows Reduce Transparency from either source — the system setting or
    /// Modula's own Appearance choice — through the shared glass resolver, so a
    /// caller no longer has to hand-OR the two to be obeyed (find 218).
    var reduceTransparency: Bool? = nil
    @Environment(\.modulaPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency

    private var accessibility: ModulaGlassAccessibility {
        ModulaGlassAccessibility.resolve(systemReduceTransparency: systemReduceTransparency,
                                         systemContrast: systemContrast,
                                         inApp: inAppContrastTransparency)
    }

    /// Fade below a 44 pt bar while nothing is pinned under it (Profile, Settings, Discover).
    static let restingFade: CGFloat = 34
    /// Pinned tabs (8 + 38 + 8) plus a fade below them (Profile).
    static let pinnedShelfExtent: CGFloat = 54 + 30

    var body: some View {
        let tone = base.color(in: palette)
        let increased = accessibility.increasedContrast
        ZStack {
            if reduceTransparency ?? accessibility.opaque {
                Rectangle().fill(tone).mask(ramp(ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.solidStops, solid: solid)))
            } else {
                Rectangle().fill(.ultraThinMaterial)
                    .mask(ramp(ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.materialStops(increasedContrast: increased), solid: solid)))
                Rectangle().fill(tone)
                    .mask(ramp(ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.baseStops(increasedContrast: increased), solid: solid)))
            }
        }
        .ignoresSafeArea(edges: extendsIntoSafeArea ? (edge == .top ? Edge.Set.top : Edge.Set.bottom) : [])
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Opacity ramp from the outer edge (location 0) inwards.
    private func ramp(_ stops: [ModulaEdgeBlurRamp.Stop]) -> LinearGradient {
        LinearGradient(stops: stops.map { Gradient.Stop(color: .black.opacity($0.opacity), location: $0.location) },
                       startPoint: edge == .top ? .top : .bottom,
                       endPoint: edge == .top ? .bottom : .top)
    }
}

/// The ramp maths (pure, unit-tested). The invariant the tests hold: the
/// base, normalised to its own edge opacity, is at or above the material
/// at every point — the colour never leaves before the blur does.
enum ModulaEdgeBlurRamp {
    struct Stop: Equatable { var location: CGFloat; var opacity: Double }

    static let samples = 8
    /// How much of the base colour sits at the outer edge. Near-opaque, so
    /// the header band is the canvas; not quite 1, so a bright photo
    /// scrolling under still registers as movement rather than a slab.
    static func baseEdgeOpacity(increasedContrast: Bool) -> Double { increasedContrast ? 1 : 0.94 }
    /// Increased contrast halves the material: less frost, more canvas.
    static func materialEdgeOpacity(increasedContrast: Bool) -> Double { increasedContrast ? 0.5 : 1 }

    static func smoothstep(_ t: Double) -> Double {
        let x = max(0, min(1, t))
        return x * x * (3 - 2 * x)
    }

    /// The one material layer: full at the outer edge, easing to 0 inwards.
    static func materialStops(increasedContrast: Bool = false) -> [Stop] {
        (0...samples).map { step in
            let t = Double(step) / Double(samples)
            return Stop(location: CGFloat(t),
                        opacity: materialEdgeOpacity(increasedContrast: increasedContrast) * (1 - smoothstep(t)))
        }
    }

    /// The base colour over it. The 0.8 power keeps it above the material
    /// ramp all the way in (the old tint used 1.6, which is exactly the
    /// grey band), and both still reach 0 together, so no seam.
    static func baseStops(increasedContrast: Bool = false) -> [Stop] {
        (0...samples).map { step in
            let t = Double(step) / Double(samples)
            return Stop(location: CGFloat(t),
                        opacity: baseEdgeOpacity(increasedContrast: increasedContrast) * pow(1 - smoothstep(t), 0.8))
        }
    }

    /// Reduce Transparency: a solid tone that still ramps out over the inner 40 %.
    static var solidStops: [Stop] {
        [Stop(location: 0, opacity: 1), Stop(location: 0.6, opacity: 0.92), Stop(location: 0.8, opacity: 0.45), Stop(location: 1, opacity: 0)]
    }

    /// Holds the ramp's own edge opacity over the first `solid` of the
    /// height, then plays `stops` over the rest. (It used to hold 1
    /// whatever the ramp started at.)
    static func held(_ stops: [Stop], solid: CGFloat) -> [Stop] {
        let hold = max(0, min(0.95, solid))
        guard hold > 0, let first = stops.first else { return stops }
        let squeezed = stops.map { Stop(location: hold + (1 - hold) * $0.location, opacity: $0.opacity) }
        return [Stop(location: 0, opacity: first.opacity)] + squeezed
    }
}

extension View {
    /// Pins a `ModulaEdgeBlur` of `height` (points inside the safe area) to `edge`, above this view.
    func modulaEdgeBlur(_ edge: VerticalEdge, height: CGFloat, base: ModulaEdgeBlurBase = .canvas) -> some View {
        overlay(alignment: edge == .top ? .top : .bottom) {
            ModulaEdgeBlur(edge: edge, base: base)
                .frame(height: height)
        }
    }

    /// This scroll view draws its own `ModulaEdgeBlur` on `edges`, so the
    /// iOS 26 system soft edge is hidden there rather than blurring the
    /// same content a second time underneath it. Other edges keep
    /// whatever the shell or the screen asked for.
    func modulaCustomScrollEdge(_ edges: Edge.Set) -> some View {
        modifier(ModulaCustomScrollEdgeModifier(edges: edges))
    }
}

private struct ModulaCustomScrollEdgeModifier: ViewModifier {
    let edges: Edge.Set

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: edges)
        } else {
            content
        }
    }
}
