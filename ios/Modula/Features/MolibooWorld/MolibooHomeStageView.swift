import SwiftUI
import UIKit

/// Moliboo Home, slice R1: the stage, rewritten (redesign proposal
/// 2026-12-19, §3). The previous arrangement proved coverage with a
/// mirrored copy of the painting below itself and staged the being
/// inside a fixed 408pt box; the box capped the figure at ~30% of
/// the screen, the mirror seamed, and neither earlier fix round
/// (#974, #977) could change either fact from inside that contract.
///
/// This file is the replacement, written clean:
/// - `MolibooHomeStageGeometry`: the stage as pure numbers, derived
///   from the screen and the scene -- the sheet's resting edge (the
///   collapsed detent), the ground on the painting's measured
///   standing fraction, and a figure canvas sized so the being's
///   drawn bounds are a hero fraction of the screen height.
/// - `MolibooHomeStageView`: the painted stage itself (painting,
///   ambience, DNA sky, care and Focus dimming), ground-anchored and
///   honestly cropped. No mirror, no extension, no seam.
/// - `MolibooBondStrip`: the pinned connection (proposal §3.3, the
///   Finch rule) -- when the facts sheet scrolls the being and its
///   identity strip away, the name and the Mood/Energy rings stay
///   pinned under the section bar.
///
/// What R1 deliberately does not touch: the paintings and their
/// measured ground bands (`MolibooHomeScenes`), the life driver and
/// rig (Slice 2), the day-part wash (the relight is R5), the cape
/// (R2), and every card in the facts sheet.

// MARK: - Geometry

/// Where the painted home art and the being stand, as pure numbers,
/// anchored to the GROUND the being stands on.
///
/// 1. The sheet rests first. The facts sheet's top edge rests at a
///    fixed fraction of the screen height -- the collapsed detent
///    (proposal §3.2: the stage owns the top ~62-66% of the screen,
///    the sheet collapsed is the bottom ~30%; the shell's chrome
///    floats over the stage's top, so the edge itself sits a little
///    lower than the stage's share alone suggests). At rest, that
///    edge shows the sheet's identity strip and nothing else needs
///    to: the being is the screen.
/// 2. The ground sits just above that edge, so the being stands on
///    the painting's ground with a strip of ground still visible
///    below its feet before the sheet begins. Each shipped painting
///    (1120x2240, measured on the actual art) carries the band its
///    ground occupies and the fraction inside that band where a
///    figure stands: the Studio rug runs 0.746-0.923 of the height
///    (standing 0.82), the Library rug 0.700-0.908 (standing 0.79),
///    the Meadow clearing 0.460-0.905 (standing 0.70). The art is
///    scaled no larger than full width needs (or than reaching the
///    top from the ground needs) and lifted so that standing
///    fraction lands exactly on the rig's contact shadow.
/// 3. Coverage is honest. A ground-anchored painting ends above the
///    bottom of a tall phone -- but that part of the screen is under
///    the facts sheet at rest and the sheet is opaque, so the art
///    only has to reach behind the sheet's resting edge. Nothing is
///    mirrored and there is no seam to hide.
enum MolibooHomeStageGeometry {
    /// Every home painting is 1120x2240.
    static let artHeightOverWidth: CGFloat = 2
    /// Above the stage: the header safe-area inset (44pt buttons,
    /// 4pt above, 8pt below, 8pt inset spacing) and the section bar
    /// (6pt above, 44pt). All fixed heights, so Dynamic Type does
    /// not move the ground. The shell's other tabs clear the same
    /// chrome (MolibooShellTabClearance reads these, so the two can
    /// never drift).
    static let headerInsetHeight: CGFloat = 64
    static let sectionBarHeight: CGFloat = 50

    /// The being's drawn height as a fraction of the screen height
    /// (proposal §3.3: 34-38% -- Draft 5's capped stage read ~30%,
    /// Draft 1's uncomposed stage ~55%). Drawn height is the rig's
    /// own bounds: crest to shadow, 1.46 figure units
    /// (AliveMolibooRigRenderer.figureBounds).
    static let figureHeightFraction: CGFloat = 0.36
    /// Where the facts sheet's top edge rests, as a fraction of the
    /// screen height: the collapsed detent.
    /// Pass 4 lowered this to 0.690, which pushed the resting identity
    /// (badge, name, trait pills) down behind the floating composer.
    /// 0.520 rests the whole identity strip above the composer.
    static let sheetRestTopFraction: CGFloat = 0.520
    /// The contact shadow rests this far above the sheet's resting
    /// edge, as a fraction of the screen height.
    static let groundClearanceFraction: CGFloat = 0.045

    // The rig's own landmarks (AliveMolibooRigRenderer), so the
    // shadow the rig draws IS the ground anchor -- there is no
    // second, hand-tuned shadow to drift from it. The figure unit
    // sizes the canvas (the unit is 0.64 of the canvas height and at
    // most 0.72 of its width, largeFigure), the centre sits at 0.57
    // of the canvas height, the contact shadow's centre rests
    // 0.455 + 0.105/2 units below the centre at rest, and the drawn
    // bounds run 0.84 above and 0.62 below the centre.
    static let figureUnitPerCanvasHeight: CGFloat = 0.64
    static let figureUnitPerCanvasWidth: CGFloat = 0.72
    static let centreYFraction: CGFloat = 0.57
    static let shadowCentreBelowCentre: CGFloat = 0.455 + 0.105 / 2
    static let boundsAboveCentre: CGFloat = 0.84
    static let boundsBelowCentre: CGFloat = 0.62
    static var boundsHeightPerUnit: CGFloat { boundsAboveCentre + boundsBelowCentre }

    /// The measured ground band of a scene's painting, as fractions
    /// of the art height, and where in it the being stands.
    /// Bands are measured on each painting in `MolibooHomeScene`.
    static func groundBand(_ scene: MolibooHomeScene) -> ClosedRange<CGFloat> {
        scene.groundBand
    }
    static func standingFraction(_ scene: MolibooHomeScene) -> CGFloat {
        scene.standingFraction
    }

    struct Placement {
        /// The full-screen container the stage is laid out in.
        let container: CGSize
        /// Where the shell's chrome ends and the stage begins.
        let stageTop: CGFloat
        /// The facts sheet's top edge at rest (the collapsed detent).
        let sheetRestTop: CGFloat
        /// Where the rig's contact shadow centres at rest: the ground.
        let groundY: CGFloat
        /// The rig's figure unit at this size.
        let figureUnit: CGFloat
        /// The figure canvas, in container coordinates. Its shadow
        /// centre (0.57 down the canvas, then the shadow's offset
        /// below the centre) is exactly groundY.
        let figureCanvas: CGRect
        /// The painting, in container coordinates: ground-anchored,
        /// sky cropped from the top, never mirrored.
        let art: CGRect

        /// The stage window's height inside the home scroller: the
        /// clear span the facts sheet rests below.
        var windowHeight: CGFloat { sheetRestTop - stageTop }
        /// The figure canvas's top inside the stage window.
        var canvasTopInWindow: CGFloat { figureCanvas.minY - stageTop }
    }

    static func placement(container: CGSize, safeAreaTop: CGFloat,
                          scene: MolibooHomeScene) -> Placement {
        let stageTop = safeAreaTop + headerInsetHeight + sectionBarHeight
        let sheetRestTop = container.height * sheetRestTopFraction
        let groundY = sheetRestTop - container.height * groundClearanceFraction
        // Hero scale, from the screen: the drawn bounds are the
        // target fraction of the screen height, unless the canvas
        // width would cap the rig's unit first (a very tall, narrow
        // container) -- then the unit is the width's, and the canvas
        // height follows it, so the rig's own sizing lands on the
        // same unit this geometry promises.
        let figureUnit = min(container.height * figureHeightFraction / boundsHeightPerUnit,
                             container.width * figureUnitPerCanvasWidth)
        let canvasHeight = figureUnit / figureUnitPerCanvasHeight
        let shadowCentreInCanvas = canvasHeight * centreYFraction
            + figureUnit * shadowCentreBelowCentre
        let figureCanvas = CGRect(x: 0, y: groundY - shadowCentreInCanvas,
                                  width: container.width, height: canvasHeight)
        let standing = standingFraction(scene)
        // No larger than needed: full width at the art's own aspect,
        // unless reaching the top from the ground needs more.
        let artHeight = max(container.width * artHeightOverWidth, groundY / standing)
        let artWidth = artHeight / artHeightOverWidth
        let art = CGRect(x: (container.width - artWidth) / 2,
                         // min(0,...): when artHeight is groundY/standing
                         // the subtraction can land a few 1e-14 above the
                         // top in floating point, leaving a hairline gap.
                         y: min(0, groundY - standing * artHeight),
                         width: artWidth, height: artHeight)
        return Placement(container: container, stageTop: stageTop,
                         sheetRestTop: sheetRestTop, groundY: groundY,
                         figureUnit: figureUnit, figureCanvas: figureCanvas,
                         art: art)
    }
}

// MARK: - Metrics

/// The stage's measured container: the full-screen size and the
/// device's top safe-area inset, reported by the stage's own reader
/// (MolibooHomeStageMetricsReader). The placement the stage view and
/// the scroll window share is derived from these numbers, so the
/// painting and the being can never be anchored to two different
/// screens.
struct MolibooHomeStageMetrics: Equatable, Sendable {
    var size: CGSize
    var safeAreaTop: CGFloat

    /// The first frame's answer, before the reader has reported: the
    /// active window scene's bounds and its key window's top inset.
    /// The reader corrects it in the same layout pass, and because
    /// the stage and the window both read the one placement, a
    /// correction moves them together.
    static var fallback: MolibooHomeStageMetrics {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        return MolibooHomeStageMetrics(
            size: scene?.coordinateSpace.bounds.size ?? .zero,
            safeAreaTop: window?.safeAreaInsets.top ?? 0)
    }
}

/// Measures the full screen for the stage geometry and reports it.
/// Invisible, untouchable, and outside the accessibility tree: its
/// one job is the numbers. Like the scene bleed it replaces, this
/// reader ignores the safe area, so its insets are the device's.
struct MolibooHomeStageMetricsReader: View {
    let onMetrics: (MolibooHomeStageMetrics) -> Void

    var body: some View {
        GeometryReader { _ in
            Color.clear
                .onGeometryChange(for: MolibooHomeStageMetrics.self) { geo in
                    MolibooHomeStageMetrics(size: geo.size,
                                            safeAreaTop: geo.safeAreaInsets.top)
                } action: { _, metrics in
                    onMetrics(metrics)
                }
        }
        .ignoresSafeArea(.all)
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Stage view

/// The Moliboo home stage: the resident's chosen scene, in the
/// original painted portrait art made for it, edge to edge and under
/// the header, with the place's own air, the DNA sky, care dimming
/// and Focus dimming composed on top exactly as they were on the old
/// bleed. What changed is the art's placement and what is NOT here:
/// no mirrored extension below the painting (the facts sheet covers
/// the rest of the screen, honestly), and no stage box -- the being
/// stands in the scroll window above this view, on the same
/// placement's ground.
struct MolibooHomeStageView: View {
    let scene: MolibooHomeScene
    let period: MolibooTimeOfDay
    let dnaSky: MolibooStageSky?
    let careDimAmount: Double
    let focusDimAmount: Double
    let ambienceAnimating: Bool
    let placement: MolibooHomeStageGeometry.Placement

    var body: some View {
        // Top-leading, and every layer sized outright, so the
        // placement is exactly the pure geometry: the painting's
        // standing fraction on the contact shadow.
        ZStack(alignment: .topLeading) {
            Color(uiColor: .systemBackground)
                .frame(width: placement.container.width,
                       height: placement.container.height)
            Image(scene.assetName)
                .resizable().interpolation(.high)
                .frame(width: placement.art.width, height: placement.art.height)
                .offset(x: placement.art.minX, y: placement.art.minY)
            // The place's own air and the device's real time of
            // day, under the DNA sky. One 12 fps Canvas, paused
            // outright off screen, in Low Power and under Reduce
            // Motion; the painting never moves, so nothing jumps.
            // Calm atmospheric vignette so the illustrated backdrop harmonizes with Matei instead of competing
            RadialGradient(
                gradient: Gradient(stops: [
                    .init(color: .clear, location: 0.40),
                    .init(color: Color.black.opacity(0.18), location: 1.0)
                ]),
                center: .center,
                startRadius: placement.container.width * 0.18,
                endRadius: max(placement.container.width, placement.container.height) * 0.72
            )
            .frame(width: placement.container.width,
                   height: placement.container.height)
            MolibooSceneAmbience(scene: scene, period: period,
                                 animating: ambienceAnimating)
                .frame(width: placement.container.width,
                       height: placement.container.height)
            if let dnaSky {
                MolibooStageParticleField(sky: dnaSky)
                    .frame(width: placement.container.width,
                           height: placement.container.height)
            }
            // Care reflection (§1.2/§1.3): a companion whose care
            // has lapsed sits in a little dimmer light — at most
            // ~8 points of black, never a grey punishment world.
            if careDimAmount > 0 {
                Color.black.opacity(careDimAmount)
                    .frame(width: placement.container.width,
                           height: placement.container.height)
            }
            // Presence S3 (§2.1): Focus dims the home a step, on
            // top of any care dimming — the two truths compose.
            if focusDimAmount > 0 {
                Color.black.opacity(focusDimAmount)
                    .frame(width: placement.container.width,
                           height: placement.container.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .ignoresSafeArea(.all)
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Bond strip

/// The pinned connection between the being and its facts (proposal
/// §3.3, the Finch rule): when the sheet is dragged up over the
/// stage, what connects the two stays pinned. Finch keeps its energy
/// bar on top; modula keeps the being's name and its Mood/Energy
/// rings, directly under the section bar, live while the facts
/// scroll. Read-only: it reports the bond, it is not a control.
struct MolibooBondStrip: View {
    let name: String
    let mood: Double
    let energy: Double

    var body: some View {
        HStack(spacing: ModulaSpacing.sm) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
                    .shadow(color: Color.green.opacity(0.6), radius: 4)
                Text(name)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: ModulaSpacing.sm)
            MolibooBondRing(value: mood, symbol: "heart.fill", tint: .pink)
            MolibooBondRing(value: energy, symbol: "bolt.fill", tint: .orange)
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .frame(maxWidth: 420)
        .modulaGlass(in: Capsule(), interactive: false, specular: true)
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), mood \(Int(mood.rounded())) percent, energy \(Int(energy.rounded())) percent")
        .accessibilityIdentifier("world.bondStrip")
    }
}

/// One mini-ring of the bond strip: a care value as a small ring
/// with its glyph, and the number beside it. The ring is the glance;
/// the number is the fact.
struct MolibooBondRing: View {
    /// A care value on the care state's own 0...100 scale.
    let value: Double
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.15), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: max(0, min(1, value / 100)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(tint)
            }
            .frame(width: 24, height: 24)
            Text("\(Int(value.rounded()))%")
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .monospacedDigit()
        }
        .accessibilityHidden(true)
    }
}
