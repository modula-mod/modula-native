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
    /// Fraction of the height (from the outer edge) held at full strength before the ramp starts.
    /// Prefer `chrome`: a measured hold in points, which this view turns into the fraction from
    /// its own laid-out height, so no caller hand-picks a ratio.
    var solid: CGFloat = 0
    /// Points from the outer edge held at full strength: everything the chrome on this edge
    /// occupies (status bar + nav bar, a pinned bar, a composer). The one canonical fade
    /// (`restingFade`) then plays out below it. Wins over `solid` when set.
    var chrome: CGFloat? = nil
    /// An explicit caller override, which still wins outright. Nil (the default)
    /// follows Reduce Transparency from either source — the system setting or
    /// Modula's own Appearance choice — through the shared glass resolver, so a
    /// caller no longer has to hand-OR the two to be obeyed (find 218).
    var reduceTransparency: Bool? = nil
    @ModulaLivePalette private var palette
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
    /// Pinned tabs (8 + 38 + 8) plus the one canonical fade below them (Profile).
    static let pinnedShelfExtent: CGFloat = 54 + 30

    /// The measured hold as a fraction of `total`, capped where the ramp caps its hold
    /// so a fade below always remains.
    static func solidFraction(chrome: CGFloat, total: CGFloat) -> CGFloat {
        guard total > 0 else { return 0 }
        return min(max(chrome / total, 0), 0.95)
    }

    var body: some View {
        if let chrome {
            GeometryReader { proxy in
                layers(solid: Self.solidFraction(chrome: chrome, total: proxy.size.height))
            }
            .modifier(ModulaEdgeBlurSafeArea(edge: edge, extends: extendsIntoSafeArea))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else {
            layers(solid: solid)
                .modifier(ModulaEdgeBlurSafeArea(edge: edge, extends: extendsIntoSafeArea))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func layers(solid: CGFloat) -> some View {
        let tone = base.color(in: palette)
        let increased = accessibility.increasedContrast
        return ZStack {
            if reduceTransparency ?? accessibility.opaque {
                Rectangle().fill(tone).mask(ramp(ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.solidStops, solid: solid)))
            } else {
                Rectangle().fill(.ultraThinMaterial)
                    .mask(ramp(ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.materialStops(increasedContrast: increased), solid: solid)))
                Rectangle().fill(tone)
                    .mask(ramp(ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.baseStops(increasedContrast: increased), solid: solid)))
            }
        }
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

/// The one safe-area rule for every edge blur: the blur itself reaches the
/// physical edge (behind the status bar / home indicator). Call sites never
/// add their own `.ignoresSafeArea` to a blur.
private struct ModulaEdgeBlurSafeArea: ViewModifier {
    let edge: VerticalEdge
    let extends: Bool
    func body(content: Content) -> some View {
        content.ignoresSafeArea(.container, edges: extends ? (edge == .top ? Edge.Set.top : Edge.Set.bottom) : [])
    }
}

/// A `ModulaEdgeBlur` pinned to an edge and grown outward through that edge's
/// safe area by reading the safe area itself, so a blur asked for on a scroll
/// view laid out *below* the navigation bar starts at the physical top, behind
/// the bar, instead of below it. Held solid through the safe area (the chrome),
/// then the canonical `restingFade` inside it.
private struct ModulaSafeAreaReachingEdgeBlur: View {
    let edge: VerticalEdge
    let base: ModulaEdgeBlurBase
    let height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let safe = edge == .top ? proxy.safeAreaInsets.top : proxy.safeAreaInsets.bottom
            ModulaEdgeBlur(edge: edge, base: base, chrome: safe)
                .frame(height: safe + height)
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: edge == .top ? .top : .bottom)
        }
        .ignoresSafeArea(.container, edges: edge == .top ? .top : .bottom)
        .allowsHitTesting(false)
    }
}

/// The canonical backdrop behind a pinned bar (search field, chip strip,
/// confirm bar): held solid through the whole bar, then the one canonical
/// fade past its inner edge. The bar is measured, never a guessed ratio.
struct ModulaEdgeBlurBarBackdrop: View {
    var edge: VerticalEdge = .top
    var base: ModulaEdgeBlurBase = .canvas
    /// Also reach through the opposite outer safe area (a top bar under the nav bar: up behind it).
    var reachesOuterSafeArea = true

    var body: some View {
        GeometryReader { proxy in
            let bar = proxy.size.height
            let outer = reachesOuterSafeArea ? (edge == .top ? proxy.safeAreaInsets.top : proxy.safeAreaInsets.bottom) : 0
            ModulaEdgeBlur(edge: edge, base: base, chrome: outer + bar)
                .frame(height: outer + bar + ModulaEdgeBlur.restingFade)
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: edge == .top ? .top : .bottom)
        }
        .ignoresSafeArea(.container, edges: reachesOuterSafeArea ? (edge == .top ? Edge.Set.top : Edge.Set.bottom) : [])
        .allowsHitTesting(false)
    }
}

extension View {
    /// Pins the canonical progressive edge blur to `edge`: it reaches the physical
    /// edge of the screen, holds solid behind the chrome there, and fades over
    /// `height` (the canonical `ModulaEdgeBlur.restingFade` unless told otherwise).
    func modulaEdgeBlur(_ edge: VerticalEdge, height: CGFloat = ModulaEdgeBlur.restingFade,
                        base: ModulaEdgeBlurBase = .canvas) -> some View {
        overlay(alignment: edge == .top ? .top : .bottom) {
            ModulaSafeAreaReachingEdgeBlur(edge: edge, base: base, height: height)
        }
    }
}

extension View {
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

// MARK: - Full-body panel edge fades

/// Pure metrics for the little progressive blur at a full-body panel's
/// scroll edges (Andrei, 2026-12-13, on the sidebar: "it could have a
/// little bit of progressive blur top-bottom").
///
/// A fade shows only while content is actually hidden beyond that edge.
/// At the top there is nothing above the first row to dissolve, and at
/// the bottom the last row must rest fully readable -- so no inset is
/// added, no content is lost, and a list that fits is never washed.
enum FullBodyPanelEdgeFadeMetrics {
    /// A little, on purpose: long enough for a row to melt into the
    /// frost instead of hard-clipping behind the fixed header or
    /// footer, short enough that it never reads as a band.
    static let height: CGFloat = 28

    static func showsTop(contentOffsetY: CGFloat, contentInsetTop: CGFloat) -> Bool {
        contentOffsetY + contentInsetTop > 1
    }

    static func showsBottom(contentOffsetY: CGFloat, containerHeight: CGFloat,
                            contentHeight: CGFloat, contentInsetBottom: CGFloat) -> Bool {
        contentOffsetY + containerHeight < contentHeight + contentInsetBottom - 2
    }
}

/// One edge of that fade. The material is the panel's own
/// `FullBodyPanelBackdrop` -- system material by Glass Intensity with
/// the exact-theme canvas wash (Light, Paper, Standard, Dim, OLED,
/// Midnight, Forest and Plum alike), thicker under increased contrast,
/// opaque exact-theme canvas under Reduce Transparency -- masked by
/// the shared `ModulaEdgeBlurRamp`, the same construction the
/// Accessories region melts its top with. Never `ModulaEdgeBlur` over
/// frost: that settles to near-opaque canvas, which over a frosted
/// panel is a visible slab, worst on OLED and Paper.
struct FullBodyPanelEdgeFade: View {
    let edge: VerticalEdge
    /// Taller than the little panel fade when a panel header needs the blur to
    /// hold through it (the identity panel root's header + pinned shelf).
    var height: CGFloat = FullBodyPanelEdgeFadeMetrics.height
    /// Fraction of `height` held at full strength before the ramp starts.
    var solid: CGFloat = 0
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency

    var body: some View {
        let accessibility = ModulaGlassAccessibility.resolve(
            systemReduceTransparency: systemReduceTransparency,
            systemContrast: systemContrast,
            inApp: inAppContrastTransparency)
        let stops = ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.materialStops(), solid: solid)
        FullBodyPanelBackdrop(reduceTransparency: accessibility.opaque)
            .frame(height: height)
            .mask {
                LinearGradient(
                    stops: stops.map { Gradient.Stop(color: .black.opacity($0.opacity), location: $0.location) },
                    startPoint: edge == .top ? .top : .bottom,
                    endPoint: edge == .top ? .bottom : .top)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct FullBodyPanelEdgeFadesModifier: ViewModifier {
    let edges: Edge.Set
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = Shown()

    private struct Shown: Equatable {
        var top = false
        var bottom = false
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                // This scroll view draws its own theme-matched fade, so
                // the untintable iOS 26 system soft edge is hidden on
                // those edges rather than blurring the same rows twice.
                .modulaCustomScrollEdge(edges)
                .onScrollGeometryChange(for: Shown.self) { geometry in
                    Shown(
                        top: FullBodyPanelEdgeFadeMetrics.showsTop(
                            contentOffsetY: geometry.contentOffset.y,
                            contentInsetTop: geometry.contentInsets.top),
                        bottom: FullBodyPanelEdgeFadeMetrics.showsBottom(
                            contentOffsetY: geometry.contentOffset.y,
                            containerHeight: geometry.containerSize.height,
                            contentHeight: geometry.contentSize.height,
                            contentInsetBottom: geometry.contentInsets.bottom))
                } action: { _, value in
                    if value != shown { shown = value }
                }
                .overlay(alignment: .top) {
                    if edges.contains(.top) {
                        FullBodyPanelEdgeFade(edge: .top).opacity(shown.top ? 1 : 0)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.18),
                                       value: shown.top)
                    }
                }
                .overlay(alignment: .bottom) {
                    if edges.contains(.bottom) {
                        FullBodyPanelEdgeFade(edge: .bottom).opacity(shown.bottom ? 1 : 0)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.18),
                                       value: shown.bottom)
                    }
                }
                // Opacity only, on the fades themselves: the scroll
                // frame, header and footer never move.
        } else {
            content
        }
    }
}

extension View {
    /// A frosted full-body panel's scroll view: a little shared
    /// progressive blur at each edge that still hides content, so rows
    /// dissolve under the fixed header and footer instead of
    /// hard-clipping (the sidebar's Builder row, cut in half behind
    /// the footer in Andrei's video). `enabled: false` is the same
    /// screen outside a panel -- pushed Search, the central Modules
    /// sheet -- left exactly as it was.
    func fullBodyPanelEdgeFades(_ edges: Edge.Set = [.top, .bottom],
                                enabled: Bool = true) -> some View {
        modifier(FullBodyPanelEdgeFadesModifier(edges: edges, enabled: enabled))
    }
}
