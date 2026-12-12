import SwiftUI

/// The one progressive (variable) edge blur for the whole app. Use it wherever content scrolls
/// under a floating header, tab bar, composer or toolbar, instead of ad-hoc gradients, scrims or
/// material slabs.
///
/// How it works: three ultra-thin material layers are stacked, each masked by a smooth ramp that
/// reaches a little less far in from the edge. Behind the innermost part only one faint layer
/// shows, and at the outer edge all three add up. So the blur ramps from 0 to full with no hard
/// line. A last tint layer settles into `tint` (a wallpaper tone) or follows light/dark, so it
/// never reads as a grey band. With Reduce Transparency (the system setting or Modula's own
/// Appearance choice, find 218) it's a solid tint ramp, still with no hard edge.
struct ModulaEdgeBlur: View {
    var edge: VerticalEdge = .top
    /// The colour the outer edge settles into (e.g. the Board wallpaper's tone). Nil follows the appearance.
    var tint: Color? = nil
    /// 0…1 multiplier for the tint layer (1 = default strength, 0 = blur only).
    var tintStrength: Double = 1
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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency

    private var opaqueRamp: Bool {
        reduceTransparency ?? ModulaGlassAccessibility.resolve(
            systemReduceTransparency: systemReduceTransparency,
            systemContrast: systemContrast,
            inApp: inAppContrastTransparency).opaque
    }

    /// Fade below a 44 pt bar while nothing is pinned under it (Profile, Settings, Discover).
    static let restingFade: CGFloat = 34
    /// Pinned tabs (8 + 38 + 8) plus a fade below them (Profile).
    static let pinnedShelfExtent: CGFloat = 54 + 30

    var body: some View {
        let dark = scheme == .dark
        let tone = tint ?? (dark ? Color.black : Color.white)
        ZStack {
            if opaqueRamp {
                Rectangle().fill(tone).mask(ramp(ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.solidStops, solid: solid)))
            } else {
                ForEach(0..<ModulaEdgeBlurRamp.layers, id: \.self) { index in
                    Rectangle().fill(.ultraThinMaterial)
                        .mask(ramp(ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.layerStops(index), solid: solid)))
                }
                Rectangle()
                    .fill(tone.opacity(ModulaEdgeBlurRamp.tintOpacity(dark: dark) * max(0, min(1, tintStrength))))
                    .mask(ramp(ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.tintStops, solid: solid)))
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

/// The ramp maths (pure, unit-tested).
enum ModulaEdgeBlurRamp {
    struct Stop: Equatable { var location: CGFloat; var opacity: Double }

    static let layers = 3
    /// How far in from the outer edge each blur layer reaches (fraction of the height).
    static let reach: [CGFloat] = [1.0, 0.72, 0.46]
    static let samples = 8

    static func smoothstep(_ t: Double) -> Double {
        let x = max(0, min(1, t))
        return x * x * (3 - 2 * x)
    }

    /// Opaque at the outer edge, easing to 0 at `reach[index]`, so there's no hard line anywhere.
    static func layerStops(_ index: Int) -> [Stop] {
        let end = reach[max(0, min(reach.count - 1, index))]
        return (0...samples).map { step in
            let t = Double(step) / Double(samples)
            return Stop(location: end * CGFloat(t), opacity: 1 - smoothstep(t))
        }
    }

    /// The tint eases in more gently than the blur (it sits mostly at the very edge).
    static var tintStops: [Stop] {
        (0...samples).map { step in
            let t = Double(step) / Double(samples)
            return Stop(location: CGFloat(t), opacity: pow(1 - smoothstep(t), 1.6))
        }
    }

    /// Reduce Transparency: a solid tone that still ramps out over the inner 40 %.
    static var solidStops: [Stop] {
        [Stop(location: 0, opacity: 1), Stop(location: 0.6, opacity: 0.92), Stop(location: 0.8, opacity: 0.45), Stop(location: 1, opacity: 0)]
    }

    static func tintOpacity(dark: Bool) -> Double { dark ? 0.38 : 0.5 }

    /// Holds full strength over the first `solid` of the height, then plays `stops` over the rest.
    static func held(_ stops: [Stop], solid: CGFloat) -> [Stop] {
        let hold = max(0, min(0.95, solid))
        guard hold > 0 else { return stops }
        let squeezed = stops.map { Stop(location: hold + (1 - hold) * $0.location, opacity: $0.opacity) }
        return [Stop(location: 0, opacity: 1)] + squeezed
    }
}

extension View {
    /// Pins a `ModulaEdgeBlur` of `height` (points inside the safe area) to `edge`, above this view.
    func modulaEdgeBlur(_ edge: VerticalEdge, height: CGFloat, tint: Color? = nil, tintStrength: Double = 1) -> some View {
        overlay(alignment: edge == .top ? .top : .bottom) {
            ModulaEdgeBlur(edge: edge, tint: tint, tintStrength: tintStrength)
                .frame(height: height)
        }
    }
}
