import SwiftUI

// MARK: - Surface effects (Metal)
//
// Thin SwiftUI wrappers over `ModulaSurfaceEffects.metal`. Each wrapper:
// - freezes on a static frame (or disables itself) when Reduce Motion is on,
// - pauses its TimelineView when the effect is inactive,
// - wraps time into a small range so Float precision never degrades.

enum ModulaSurfaceClock {
    /// Seconds wrapped to keep shader math in Float range.
    static func seconds(_ date: Date) -> Float {
        Float(date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3_600))
    }
}

/// Light sweep + grain over a hero icon tile.
struct ModulaHeroSheenModifier: ViewModifier {
    var intensity: Double = 1
    var isActive: Bool = true
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    /// System Reduce Motion or Settings → Battery & Data → Extra motion reduction.
    private var reduceMotion: Bool { systemReduceMotion || ModulaPreferences.extraMotionReduction }

    func body(content: Content) -> some View {
        let animate = isActive && !reduceMotion
        // Effect-kit clock: also pauses off-screen and while the scene is inactive.
        ModulaEffectClock(isActive: animate, fps: 30, staticTime: animate ? nil : 2.2) { time in
            content.visualEffect { view, proxy in
                view.colorEffect(
                    ShaderLibrary.modulaHeroSheen(
                        .float2(proxy.size),
                        .float(time),
                        .float(Float(intensity))
                    )
                )
            }
        }
    }
}

extension View {
    /// Diagonal sheen and grain. Static under Reduce Motion.
    func modulaHeroSheen(intensity: Double = 1, isActive: Bool = true) -> some View {
        modifier(ModulaHeroSheenModifier(intensity: intensity, isActive: isActive))
    }

    /// Refraction ripple from the tap point. Disabled under Reduce Motion.
    func modulaTapRipple(amplitude: Double = 9) -> some View {
        modifier(ModulaTapRippleModifier(amplitude: amplitude))
    }
}

/// Live radar scope. `energy` 1 = sweeping, 0 = static scope (no sweep, no pulse).
struct ModulaRadarScope: View {
    var tint: Color
    var energy: Double
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// Perf: the 60 fps shader timeline stops while scrolled off-screen or the scene is inactive.
    @State private var visible = true
    /// System Reduce Motion or Settings → Battery & Data → Extra motion reduction.
    private var reduceMotion: Bool { systemReduceMotion || ModulaPreferences.extraMotionReduction }

    var body: some View {
        let animate = energy > 0 && !reduceMotion
        let running = animate && visible && scenePhase == .active
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !running)) { context in
            let time = animate ? ModulaSurfaceClock.seconds(context.date) : 0.9
            let shownEnergy = reduceMotion ? min(energy, 0.6) : energy
            Rectangle()
                .fill(Color.white)
                .visualEffect { view, proxy in
                    view.colorEffect(
                        ShaderLibrary.modulaStatusRadar(
                            .float2(proxy.size),
                            .float(time),
                            .color(tint),
                            .float(Float(shownEnergy))
                        )
                    )
                }
        }
        .aspectRatio(1, contentMode: .fit)
        .onScrollVisibilityChange(threshold: 0.02) { visible = $0 }
        .accessibilityHidden(true)
    }
}

struct ModulaTapRippleModifier: ViewModifier {
    var amplitude: Double
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    /// System Reduce Motion or Settings → Battery & Data → Extra motion reduction.
    private var reduceMotion: Bool { systemReduceMotion || ModulaPreferences.extraMotionReduction }
    @State private var origin: CGPoint = .zero
    @State private var trigger = 0

    func body(content: Content) -> some View {
        let point = origin
        let amp = amplitude
        if reduceMotion {
            content
        } else {
            content
                .keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, progress in
                    view.visualEffect { effect, proxy in
                        effect.layerEffect(
                            ShaderLibrary.modulaTapRipple(
                                .float2(point),
                                .float2(proxy.size),
                                .float(Float(progress)),
                                .float(Float(amp))
                            ),
                            maxSampleOffset: CGSize(width: amp, height: amp),
                            isEnabled: progress > 0 && progress < 1
                        )
                    }
                } keyframes: { _ in
                    MoveKeyframe(0.0)
                    LinearKeyframe(1.0, duration: 0.62, timingCurve: .easeOut)
                }
                .simultaneousGesture(
                    SpatialTapGesture().onEnded { value in
                        origin = value.location
                        trigger += 1
                    }
                )
        }
    }
}

// MARK: - Scroll edge fade (find 434)

/// Pure caps and gates for the edge cue, unit-tested. Find 434 first
/// drew this as a distortion shader over the whole rail; the
/// whole-app audit (2026-12-15) removed that shape. A SwiftUI
/// ScrollView is UIKit-backed, its cards hold real Buttons, and a
/// filtered layer is exactly what drew Apple's yellow cannot-draw
/// placeholder over the post Menu -- a scroll view must never be
/// asked to render into one, enabled or not. The cue that survives
/// is plain SwiftUI: a canvas fade overlaid at each edge that still
/// hides cards, hit testing off, so scrolling, paging and the cards
/// themselves are never touched. Stated plainly, the cards no
/// longer bend through the edge; they fade under it, as the tab
/// rail's own edge fade already does.
enum ModulaScrollEdgeFadeMetrics {
    /// The band the soft fade lives in, from each edge -- the tab
    /// rail's fade width, so rails agree.
    static let band: CGFloat = ModulaRailFade.width
    /// The narrower solid fade under Reduce Transparency.
    static let solidFadeWidth: CGFloat = 18

    enum Treatment: Equatable {
        case plain, solidFade, softFade

        /// Overlay width, or nil when nothing is drawn over the rail.
        var width: CGFloat? {
            switch self {
            case .plain: nil
            case .softFade: ModulaScrollEdgeFadeMetrics.band
            case .solidFade: ModulaScrollEdgeFadeMetrics.solidFadeWidth
            }
        }
    }

    /// Reduce Motion is plain scroll, full stop. Reduce Transparency
    /// gets the solid edge fade. Otherwise the one effects budget
    /// decides: Settings, Effects, Off removes the cue (it is
    /// optional, and that is the switch people already have), and
    /// Low Power pauses it with every other effect.
    static func treatment(reduceMotion: Bool, reduceTransparency: Bool,
                          budget: ModulaEffectsBudget) -> Treatment {
        if reduceMotion { return .plain }
        if reduceTransparency { return .solidFade }
        return budget.animated ? .softFade : .plain
    }

    /// Which logical edge a fade band sits on.
    enum Edge: Equatable {
        case leading, trailing
    }

    /// The gradient's points for one band: opaque at the edge
    /// itself, clear at the band's inner side.
    ///
    /// Layout direction has to be answered here, because only half
    /// of this flips on its own (review 6354604566). An overlay's
    /// leading alignment moves to the physical right in
    /// right-to-left, but `UnitPoint.leading` and `.trailing` are
    /// fixed unit coordinates -- x 0 and x 1 -- and a
    /// `LinearGradient` does not flip for layout direction. Left
    /// unanswered, the right-to-left band was opaque on its inner
    /// side and clear at the edge: a hard inner stripe instead of a
    /// fade, on both edges.
    static func gradientPoints(edge: Edge,
                               layoutDirection: LayoutDirection) -> (start: UnitPoint, end: UnitPoint) {
        // Is this logical edge the physical left?
        let physicalLeft = (edge == .leading) == (layoutDirection == .leftToRight)
        return physicalLeft ? (start: .leading, end: .trailing)
                            : (start: .trailing, end: .leading)
    }

    /// Which edges still hide content, from the scroll geometry alone.
    /// An edge with nothing beyond it is never faded, so the first
    /// card at rest is drawn exactly as it was.
    static func hidden(contentOffsetX: CGFloat, containerWidth: CGFloat,
                       contentWidth: CGFloat, insetLeading: CGFloat,
                       insetTrailing: CGFloat) -> ModulaRailFade {
        let start = -insetLeading
        let end = contentWidth + insetTrailing - containerWidth
        guard end > start + 1 else { return ModulaRailFade() }
        return ModulaRailFade(leading: contentOffsetX > start + 1,
                              trailing: contentOffsetX < end - 1)
    }
}

private struct ModulaScrollEdgeFadeModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency
    @Environment(\.layoutDirection) private var layoutDirection
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue
    @ModulaLivePalette private var palette
    @State private var hidden = ModulaRailFade()

    func body(content: Content) -> some View {
        let reduced = ModulaEffectGate.reduceMotion(systemReduceMotion)
        let opaque = ModulaGlassAccessibility.resolve(
            systemReduceTransparency: systemReduceTransparency,
            systemContrast: systemContrast, inApp: inAppContrastTransparency).opaque
        let treatment = ModulaScrollEdgeFadeMetrics.treatment(
            reduceMotion: reduced, reduceTransparency: opaque,
            budget: ModulaEffectsBudget.resolve(intensity: .stored(intensityRaw),
                                                reduceMotion: reduced,
                                                lowPower: ModulaPowerMonitor.shared.lowPower))
        content
            // Booleans only: the state changes when an edge starts or
            // stops hiding content, never per scroll frame.
            .onScrollGeometryChange(for: ModulaRailFade.self) { geometry in
                ModulaScrollEdgeFadeMetrics.hidden(
                    contentOffsetX: geometry.contentOffset.x,
                    containerWidth: geometry.containerSize.width,
                    contentWidth: geometry.contentSize.width,
                    insetLeading: geometry.contentInsets.leading,
                    insetTrailing: geometry.contentInsets.trailing)
            } action: { _, value in
                if value != hidden { hidden = value }
            }
            // Overlays only. The alignment is logical and flips in
            // right-to-left; the gradient inside it does not, so its
            // points are chosen for the layout direction as well
            // (see `gradientPoints`). No shader, mask or filter ever
            // wraps the scroll view itself.
            .overlay(alignment: .leading) {
                edgeFade(treatment, hidden: hidden.leading, edge: .leading)
            }
            .overlay(alignment: .trailing) {
                edgeFade(treatment, hidden: hidden.trailing, edge: .trailing)
            }
    }

    @ViewBuilder
    private func edgeFade(_ treatment: ModulaScrollEdgeFadeMetrics.Treatment,
                          hidden: Bool, edge: ModulaScrollEdgeFadeMetrics.Edge) -> some View {
        if hidden, let width = treatment.width {
            let points = ModulaScrollEdgeFadeMetrics.gradientPoints(
                edge: edge, layoutDirection: layoutDirection)
            LinearGradient(colors: [palette.canvas, palette.canvas.opacity(0)],
                           startPoint: points.start, endPoint: points.end)
                .frame(width: width)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Find 434 on one horizontal media rail: a canvas fade in a
    /// narrow band at each edge that still hides cards, the solid
    /// fade under Reduce Transparency, plain scroll under Reduce
    /// Motion, Effects Off or Low Power. Overlay only -- never a
    /// shader or filter around the scroll view -- so hit testing,
    /// paging and VoiceOver keep the cards discrete, and callers
    /// still label each card with its position. Media rails only;
    /// never a text feed.
    func modulaScrollEdgeFade() -> some View {
        modifier(ModulaScrollEdgeFadeModifier())
    }
}

/// The plain-text tab rows' one progressive edge blur (Andrei,
/// 2026-12-16: Home's words were cut hard at both edges, and the
/// identity row the same). Home's quiet tabs and the identity tabs
/// share this modifier rather than each keeping a copy of the
/// geometry, mask and gates.
///
/// A band stands only on a side whose scroll geometry says tabs are
/// still hidden beyond it, so a row that fits, and either end of a
/// row that does not, rest whole. The words themselves fade through
/// a mask -- no painted canvas wash, so the page, a pinned
/// progressive blur and a panel frost all show through in light and
/// dark alike -- and one narrow ultra-thin material band over that
/// fade blurs what is passing under it. Two 32-point bands, never a
/// filter over the whole row, and the state is two booleans that
/// change only when an edge starts or stops hiding tabs, so scroll
/// pays for no per-frame work here. The bands never take a touch:
/// scrolling, tab taps and any menu the row opens keep every hit.
///
/// This is a functional cue, not ambient motion, so Reduce Motion,
/// Low Power and Effects Off keep the still fade and blur (only the
/// band's own animation stops) -- gating it on the animated effects
/// budget is how the earlier fade could vanish altogether and leave
/// the hard cut Andrei filmed. Reduce Transparency or increased
/// contrast, resolved through the shared glass resolver so modula's
/// own Appearance choice counts too, keeps the plain clipped row at
/// full strength: tab titles are never attenuated there.
private struct ModulaTabRowEdgeBlurModifier: ViewModifier {
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var hidden = ModulaRailFade()

    static let band: CGFloat = 32

    private var plain: Bool {
        let accessibility = ModulaGlassAccessibility.resolve(
            systemReduceTransparency: systemReduceTransparency,
            systemContrast: systemContrast, inApp: inAppContrastTransparency)
        return accessibility.opaque || accessibility.increasedContrast
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                .onScrollGeometryChange(for: ModulaRailFade.self) { geometry in
                    ModulaScrollEdgeFadeMetrics.hidden(
                        contentOffsetX: geometry.contentOffset.x,
                        containerWidth: geometry.containerSize.width,
                        contentWidth: geometry.contentSize.width,
                        insetLeading: geometry.contentInsets.leading,
                        insetTrailing: geometry.contentInsets.trailing)
                } action: { _, value in
                    if value != hidden { hidden = value }
                }
                .mask { edgeMask }
                .overlay(alignment: .leading) { blurBand(.leading, shown: hidden.leading) }
                .overlay(alignment: .trailing) { blurBand(.trailing, shown: hidden.trailing) }
                .animation(ModulaEffectGate.reduceMotion(systemReduceMotion)
                           ? nil : .easeOut(duration: 0.18), value: hidden)
        } else {
            content
        }
    }

    @ViewBuilder
    private var edgeMask: some View {
        if plain {
            Color.black
        } else {
            HStack(spacing: 0) {
                fadeBand(.leading, shown: hidden.leading)
                Color.black
                fadeBand(.trailing, shown: hidden.trailing)
            }
        }
    }

    /// Clear at the edge itself, whole at the band's inner side.
    /// The points come from the shared metrics, because an HStack
    /// flips in right-to-left and a LinearGradient does not.
    private func fadeBand(_ edge: ModulaScrollEdgeFadeMetrics.Edge,
                          shown: Bool) -> some View {
        let points = ModulaScrollEdgeFadeMetrics.gradientPoints(
            edge: edge, layoutDirection: layoutDirection)
        return LinearGradient(colors: [.clear, .black],
                              startPoint: points.start, endPoint: points.end)
            .frame(width: shown ? Self.band : 0)
    }

    /// The blur over the fade: full material at the edge, gone at
    /// the band's inner side, so a word melts instead of meeting a
    /// frosted stripe. Hit testing off, always.
    @ViewBuilder
    private func blurBand(_ edge: ModulaScrollEdgeFadeMetrics.Edge,
                          shown: Bool) -> some View {
        if shown, !plain {
            let points = ModulaScrollEdgeFadeMetrics.gradientPoints(
                edge: edge, layoutDirection: layoutDirection)
            Rectangle()
                .fill(.ultraThinMaterial)
                .frame(width: Self.band)
                .mask {
                    LinearGradient(colors: [.black, .clear],
                                   startPoint: points.start, endPoint: points.end)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// One horizontal plain-text tab row: the shared progressive
    /// edge blur above, inside the row's own slot, so plain actions
    /// beside the row are never covered by it.
    func modulaTabRowEdgeBlur(enabled: Bool = true) -> some View {
        modifier(ModulaTabRowEdgeBlurModifier(enabled: enabled))
    }
}
