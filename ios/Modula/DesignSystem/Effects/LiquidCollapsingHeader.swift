import SwiftUI

// MARK: - Liquid collapsing header (original modula component, 2026-12-15)
//
// Two real surfaces — a title band that always stays and a summary band
// below it — melt into one compact bar as the list under them scrolls, and
// reform at the top. One scroll-scrubbed progress value, fully reversible,
// no time-based animation, no scroll hijacking.
//
// Hard rules baked in:
//  * No shaders, no blur metaballs, no layerEffect. Pure Path shapes as
//    BACKGROUND only; text lives in a normal layer above and is never
//    masked or clipped by them. No Menu or other control belongs in the
//    collapsing zone — a screen's controls stay in its navigation bar or
//    its list, where they were (the 2026-12-15 yellow-placeholder lesson).
//  * Progress state is an @Observable object read only by this header, so
//    a scroll frame never re-renders the list or recomputes its rows.
//  * A list that cannot scroll never claims to collapse: progress stays
//    at 0 and the summary simply stays. A list that can scroll only a
//    little collapses over the distance it really has, so the compact
//    state is always reachable — the distance is measured from the scroll
//    view's own geometry and only re-measured at the top, so a page
//    landing mid-scroll cannot re-expand the header under the finger.
//  * Reduce Motion, Settings > Effects Off and Low Power Mode remove the
//    deformation; every mode ends in the same compact layout.

/// How much the header may deform.
enum LiquidCollapsingHeaderMode: Equatable, Sendable {
    case liquid
    /// No bulge or neck; the summary crossfades and the bands join plainly.
    case reducedMotion
    /// Effects Off / Low Power: plain bands, no deformation at all.
    case plain

    nonisolated static func resolve(effectsOff: Bool, lowPower: Bool, reduceMotion: Bool) -> Self {
        if effectsOff || lowPower { return .plain }
        return reduceMotion ? .reducedMotion : .liquid
    }
}

/// Pure progress and geometry. This is the entire per-frame cost besides
/// rebuilding two small Paths.
enum LiquidCollapsingHeaderPolicy {
    nonisolated static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        guard b > a else { return x >= b ? 1 : 0 }
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    /// The distance the melt is scrubbed over: the preferred distance,
    /// shortened to what this list can really scroll. Nil when the list
    /// cannot scroll at all — there is nothing to collapse.
    nonisolated static func collapseDistance(preferred: CGFloat, maxOffset: CGFloat) -> CGFloat? {
        guard maxOffset > 0.5, preferred > 0 else { return nil }
        return min(preferred, maxOffset)
    }

    /// 0 expanded ... 1 compact, quantised to 1/240 so sub-pixel scroll
    /// noise does not re-render. Overscroll pins at 0.
    nonisolated static func progress(offset: CGFloat, distance: CGFloat?) -> Double {
        guard let distance, distance > 0 else { return 0 }
        let raw = min(1, max(0, Double(offset / distance)))
        return (raw * 240).rounded() / 240
    }

    struct Geometry: Equatable, Sendable {
        var gap: CGFloat
        var summaryHeight: CGFloat
        var bulge: CGFloat
        var summaryOpacity: Double
        var compactOpacity: Double
        var dividerOpacity: Double
        /// 1 while the bands are cards, 0 once the bar is full-bleed.
        var cardFraction: Double
    }

    /// The phases: the summary text yields first, the edges bulge toward
    /// each other before they touch (the centre meets first, so the gap
    /// survives as two side lobes), the gap closes, the summary band is
    /// absorbed, and only at the end do the cards go full-bleed with a
    /// hairline under the compact bar.
    nonisolated static func geometry(
        progress p: Double,
        mode: LiquidCollapsingHeaderMode,
        gap: CGFloat,
        summaryHeight: CGFloat
    ) -> Geometry {
        let p = min(1, max(0, p))
        let bulge: CGFloat
        if mode == .liquid {
            let t = smoothstep(0.30, 0.62, p)
            bulge = CGFloat(sin(t * .pi * 0.5) * (1 - smoothstep(0.62, 0.88, p)) * 13)
        } else {
            bulge = 0
        }
        return Geometry(
            gap: gap * CGFloat(1 - smoothstep(0.15, 0.78, p)),
            summaryHeight: summaryHeight * CGFloat(1 - smoothstep(0.35, 1, p)),
            bulge: bulge,
            summaryOpacity: 1 - smoothstep(0, 0.40, p),
            compactOpacity: smoothstep(0.75, 0.95, p),
            dividerOpacity: smoothstep(0.85, 1, p),
            cardFraction: 1 - smoothstep(0.80, 1, p)
        )
    }
}

/// Scroll progress for one header, owned apart from the screen so only the
/// header re-renders per scroll frame.
@MainActor @Observable
final class LiquidCollapsingHeaderState {
    private(set) var progress: Double = 0
    @ObservationIgnored private var distance: CGFloat?

    func update(offset: CGFloat, maxOffset: CGFloat, preferredDistance: CGFloat) {
        // Measure at the top (or the first time): a later page growing the
        // list mid-scroll must not change the distance under the finger.
        if offset <= 0.5 || distance == nil {
            distance = LiquidCollapsingHeaderPolicy.collapseDistance(
                preferred: preferredDistance, maxOffset: maxOffset)
        }
        let next = LiquidCollapsingHeaderPolicy.progress(offset: offset, distance: distance)
        if next != progress { progress = next }
    }
}

/// A surface whose one horizontal edge can bulge at the centre.
/// Background only, never a mask or a clip.
struct LiquidEdgeShape: Shape {
    enum Edge { case top, bottom }
    var edge: Edge
    var bulge: CGFloat
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard rect.width > 0, rect.height > 0 else { return path }
        let r = min(cornerRadius, rect.width / 2, rect.height / 2)
        let midX = rect.midX
        let c = rect.width * 0.28
        switch edge {
        case .bottom:
            let y = rect.maxY
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + r))
            path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY),
                              control: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r),
                              control: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: y - r))
            path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: y),
                              control: CGPoint(x: rect.maxX, y: y))
            path.addCurve(to: CGPoint(x: midX, y: y + bulge),
                          control1: CGPoint(x: midX + c, y: y),
                          control2: CGPoint(x: midX + c * 0.45, y: y + bulge))
            path.addCurve(to: CGPoint(x: rect.minX + r, y: y),
                          control1: CGPoint(x: midX - c * 0.45, y: y + bulge),
                          control2: CGPoint(x: midX - c, y: y))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: y - r),
                              control: CGPoint(x: rect.minX, y: y))
        case .top:
            let y = rect.minY
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY - r))
            path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.maxY),
                              control: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY - r),
                              control: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: y + r))
            path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: y),
                              control: CGPoint(x: rect.maxX, y: y))
            path.addCurve(to: CGPoint(x: midX, y: y - bulge),
                          control1: CGPoint(x: midX + c, y: y),
                          control2: CGPoint(x: midX + c * 0.45, y: y - bulge))
            path.addCurve(to: CGPoint(x: rect.minX + r, y: y),
                          control1: CGPoint(x: midX - c * 0.45, y: y - bulge),
                          control2: CGPoint(x: midX - c, y: y))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: y + r),
                              control: CGPoint(x: rect.minX, y: y))
        }
        path.closeSubpath()
        return path
    }
}

/// The header itself: a title that always stays, a real summary that is
/// absorbed, and a short truthful count that survives in the compact bar.
/// It holds no controls and invents no numbers; a screen with no real
/// summary does not use it. The full summary is the accessibility label in
/// every state, so nothing exists only mid-animation.
struct LiquidCollapsingHeader: View {
    let state: LiquidCollapsingHeaderState
    let title: String
    let symbol: String
    let summary: String
    let compact: String
    let titleHeight: CGFloat
    let summaryHeight: CGFloat
    var gap: CGFloat = 12

    @ModulaLivePalette private var palette
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue

    /// The height the screen reserves above its list, once and fixed, so
    /// the collapse can never feed back into the scroll inset.
    static func reservedHeight(titleHeight: CGFloat, summaryHeight: CGFloat, gap: CGFloat = 12) -> CGFloat {
        8 + titleHeight + gap + summaryHeight
    }

    private var mode: LiquidCollapsingHeaderMode {
        .resolve(effectsOff: ModulaEffectsIntensity.stored(intensityRaw) == .off,
                 lowPower: ModulaPowerMonitor.shared.lowPower,
                 reduceMotion: ModulaEffectGate.reduceMotion(systemReduceMotion))
    }

    var body: some View {
        let p = state.progress
        let g = LiquidCollapsingHeaderPolicy.geometry(
            progress: p, mode: mode, gap: gap, summaryHeight: summaryHeight)
        let radius = CGFloat(ModulaRadius.large * g.cardFraction)
        VStack(spacing: g.gap) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(compact)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .opacity(g.compactOpacity)
            }
            .padding(.horizontal, 16)
            .frame(height: titleHeight)
            .frame(maxWidth: .infinity)
            .background {
                ZStack {
                    LiquidEdgeShape(edge: .bottom, bulge: g.bulge, cornerRadius: radius)
                        .fill(palette.surface)
                    LiquidEdgeShape(edge: .bottom, bulge: g.bulge, cornerRadius: radius)
                        .stroke(Color.primary.opacity(ModulaLayout.hairlineOpacity * g.cardFraction))
                }
            }
            if g.summaryHeight > 0.5 {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: g.summaryHeight)
                    .opacity(g.summaryOpacity)
                    .background {
                        ZStack {
                            LiquidEdgeShape(edge: .top, bulge: g.bulge, cornerRadius: radius)
                                .fill(palette.surface)
                            LiquidEdgeShape(edge: .top, bulge: g.bulge, cornerRadius: radius)
                                .stroke(Color.primary.opacity(ModulaLayout.hairlineOpacity * g.cardFraction))
                        }
                    }
            }
        }
        .padding(.horizontal, 16 * CGFloat(g.cardFraction))
        .padding(.top, 8 * CGFloat(g.cardFraction))
        .overlay(alignment: .bottom) {
            Divider().opacity(g.dividerOpacity)
        }
        // The bands are opaque, so they must also take the touches: a row
        // scrolled underneath can never be tapped through the header.
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(summary)")
        .accessibilitySortPriority(1)
    }
}

extension View {
    /// Feed one scroll view's own geometry to a liquid header. Attach to
    /// the list itself; the sample is quantised so the action runs only
    /// when the offset really moves.
    func liquidCollapsingHeaderScroll(state: LiquidCollapsingHeaderState, preferredDistance: CGFloat) -> some View {
        onScrollGeometryChange(for: LiquidScrollSample.self) { geometry in
            LiquidScrollSample(
                offset: ((geometry.contentOffset.y + geometry.contentInsets.top) * 2).rounded() / 2,
                maxOffset: (geometry.contentSize.height + geometry.contentInsets.top
                    + geometry.contentInsets.bottom - geometry.containerSize.height).rounded()
            )
        } action: { _, sample in
            state.update(offset: sample.offset, maxOffset: sample.maxOffset,
                         preferredDistance: preferredDistance)
        }
    }
}

private struct LiquidScrollSample: Equatable, Sendable {
    var offset: CGFloat
    var maxOffset: CGFloat
}
