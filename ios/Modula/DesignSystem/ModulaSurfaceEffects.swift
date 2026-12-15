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

// MARK: - Scroll edge warp (find 434)

/// Pure caps and gates for the edge warp, unit-tested. The audit found
/// edge blur (ModulaEdgeBlur, the panel fades, the tab rail mask) and a
/// pull-to-refresh warp, but nothing that lets a card be felt pulling
/// through a rail's edge. This is that cue and no more: a narrow band,
/// a few points of pull, no colour split and no blur, so a caption
/// crossing the band stays legible.
enum ModulaScrollEdgeWarpMetrics {
    /// The band the warp lives in, from each edge. The shader also caps
    /// it at a quarter of the rail, so a narrow rail never warps whole.
    static let band: CGFloat = 28
    /// Most a sample point may move inwards, at the edge itself.
    static let pull: CGFloat = 5
    /// Most the vertical pinch may move a sample point.
    static let pinch: CGFloat = 3
    /// The solid fade that replaces the warp under Reduce Transparency.
    static let solidFadeWidth: CGFloat = 18

    enum Treatment: Equatable { case plain, solidFade, warp }

    /// Reduce Motion is plain scroll, full stop. Reduce Transparency
    /// gets a solid edge fade rather than a distorted translucent one.
    /// Otherwise the one effects budget decides: Settings, Effects, Off
    /// removes it (the warp is optional, and that is the switch people
    /// already have), and Low Power pauses it with every other effect.
    static func treatment(reduceMotion: Bool, reduceTransparency: Bool,
                          budget: ModulaEffectsBudget) -> Treatment {
        if reduceMotion { return .plain }
        if reduceTransparency { return .solidFade }
        return budget.animated ? .warp : .plain
    }

    /// Which edges still hide content, from the scroll geometry alone.
    /// An edge with nothing beyond it is never warped or faded, so the
    /// first card at rest is drawn exactly as it was.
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

private struct ModulaScrollEdgeWarpModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue
    @ModulaLivePalette private var palette
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var hidden = ModulaRailFade()

    func body(content: Content) -> some View {
        let reduced = ModulaEffectGate.reduceMotion(systemReduceMotion)
        let opaque = ModulaGlassAccessibility.resolve(
            systemReduceTransparency: systemReduceTransparency,
            systemContrast: systemContrast, inApp: inAppContrastTransparency).opaque
        let treatment = ModulaScrollEdgeWarpMetrics.treatment(
            reduceMotion: reduced, reduceTransparency: opaque,
            budget: ModulaEffectsBudget.resolve(intensity: .stored(intensityRaw),
                                                reduceMotion: reduced,
                                                lowPower: ModulaPowerMonitor.shared.lowPower))
        content
            // Booleans only: the state changes when an edge starts or
            // stops hiding content, never per scroll frame.
            .onScrollGeometryChange(for: ModulaRailFade.self) { geometry in
                ModulaScrollEdgeWarpMetrics.hidden(
                    contentOffsetX: geometry.contentOffset.x,
                    containerWidth: geometry.containerSize.width,
                    contentWidth: geometry.contentSize.width,
                    insetLeading: geometry.contentInsets.leading,
                    insetTrailing: geometry.contentInsets.trailing)
            } action: { _, value in
                if value != hidden { hidden = value }
            }
            .distortionEffect(
                ShaderLibrary.modulaScrollEdgeWarp(
                    .boundingRect,
                    .float(Float(ModulaScrollEdgeWarpMetrics.band)),
                    .float(Float(ModulaScrollEdgeWarpMetrics.pull)),
                    .float(Float(ModulaScrollEdgeWarpMetrics.pinch)),
                    // The shader thinks in physical edges; the scroll
                    // geometry in leading and trailing.
                    .float((layoutDirection == .rightToLeft ? hidden.trailing : hidden.leading) ? 1 : 0),
                    .float((layoutDirection == .rightToLeft ? hidden.leading : hidden.trailing) ? 1 : 0)),
                maxSampleOffset: CGSize(width: ModulaScrollEdgeWarpMetrics.pull,
                                        height: ModulaScrollEdgeWarpMetrics.pinch),
                isEnabled: treatment == .warp && (hidden.leading || hidden.trailing))
            .overlay(alignment: .leading) {
                if treatment == .solidFade, hidden.leading {
                    solidFade(from: .leading, to: .trailing)
                }
            }
            .overlay(alignment: .trailing) {
                if treatment == .solidFade, hidden.trailing {
                    solidFade(from: .trailing, to: .leading)
                }
            }
    }

    private func solidFade(from: UnitPoint, to: UnitPoint) -> some View {
        LinearGradient(colors: [palette.canvas, palette.canvas.opacity(0)],
                       startPoint: from, endPoint: to)
            .frame(width: ModulaScrollEdgeWarpMetrics.solidFadeWidth)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Find 434 on one horizontal media rail: a subtle capped warp in a
    /// narrow band at each edge that still hides cards, a solid fade
    /// under Reduce Transparency, plain scroll under Reduce Motion,
    /// Effects Off or Low Power. Visual only -- hit testing, paging and
    /// VoiceOver keep the cards discrete, so callers still label each
    /// card with its position. Media rails only; never a text feed.
    func modulaScrollEdgeWarp() -> some View {
        modifier(ModulaScrollEdgeWarpModifier())
    }
}
