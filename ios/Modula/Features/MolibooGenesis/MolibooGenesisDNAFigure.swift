import SwiftUI

// The resident's still figure, in its own SwiftUI-only file: the same
// resolve, evaluator and Canvas renderer every live surface uses, with an
// explicit cosmetic outfit. No account, navigation or UIKit.

// MARK: - Hex colour (server DNA palette values, e.g. "#FFD45C")

extension Color {
    /// Builds a colour from a server-provided "#RRGGBB" string. Falls back
    /// to a neutral secondary colour when the value is malformed — the
    /// palette swatch is decorative; the hex string itself is the data.
    init(genesisHex hex: String) {
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        var value: UInt64 = 0
        guard cleaned.count == 6, Scanner(string: cleaned).scanHexInt64(&value) else {
            self = .secondary
            return
        }
        self = Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// The resident's own figure, drawn only from server DNA (body,
/// silhouette, eyes, palette) — never a catalogue kind. This is the
/// honest A0 figure; A2's rig replaces the drawing, not the identity.
/// Unknown bodies render the plain DNA body, never another being.
struct MolibooGenesisDNAFigure: View {
    let dna: MolibooGenesisDNA
    var size: CGFloat = 180
    var smiling: Bool = true
    var outfit: ResidentOutfit = .bare
    /// A named rig expression clip for contact sheets / still surfaces.
    var expressionClip: String?
    /// A whole still pose in the behaviour vocabulary (locomotion plus
    /// expression, e.g. jump + laugh): mapped through the family's own
    /// clip names below, so a wisp glides and never walks, and a clip
    /// the rig does not carry is dropped by the evaluator, never faked.
    var poseClips: [MolibooRigPlaying]?
    var poseGaze: MolibooRigPoint?
    private var primary: Color { Color(genesisHex: dna.palettePrimary ?? "#8A6BE8") }
    private var secondary: Color { Color(genesisHex: dna.paletteSecondary ?? "#3A3FA8") }
    private var accent: Color { Color(genesisHex: dna.paletteAccent ?? "#FF8AC2") }
    private var dims: CGSize {
        switch dna.silhouette {
        case "tall": CGSize(width: 0.72, height: 0.96)
        case "wide": CGSize(width: 0.98, height: 0.74)
        case "small": CGSize(width: 0.68, height: 0.68)
        default: CGSize(width: 0.86, height: 0.84)
        }
    }
    var body: some View {
        // One being everywhere (2026-12-13): the same soft-shaded rig
        // renderer at a still pose when the family rig exists — Canvas,
        // no TimelineView — and the plain DNA drawing only for a body
        // with no rig yet, never a substitute being.
        if let figure = AliveMolibooResidentFigure.resolve(dna: dna),
           let identity = figure.style.identity, expressionClip == nil, poseClips == nil,
           let items = MolibooSpriteOutfit.resolve(outfit, family: identity.family) {
            // DNA v2 still figure is the same sprite as the stage, dressed
            // through the same no-drop gate; anything unresolvable falls
            // through to the rig below, outfit intact.
            MolibooSpriteDressedView(
                look: MolibooSpriteAdapter.look(identity),
                pose: smiling ? .rest : { var p = MolibooSpritePose.rest
                                          p.gazeY = 0.7; p.tiltDeg = 3; return p }(),
                itemIDs: items, drawsShadow: false)
                .frame(width: size * 1.25, height: size * 1.25)
                .accessibilityHidden(true)
        } else if let figure = AliveMolibooResidentFigure.resolve(dna: dna) {
            Canvas { context, canvasSize in
                let frame = MolibooRigEvaluator.evaluate(figure.rig, input: MolibooRigInput(
                    playing: poseClips.map { pose in
                        pose.map { MolibooRigPlaying(clip: figure.clipNames[$0.clip] ?? $0.clip,
                                                     time: $0.time, weight: $0.weight) }
                    } ?? [MolibooRigPlaying(clip: "idle", time: 0)]
                        + (expressionClip.map { [MolibooRigPlaying(clip: $0, time: 0.6)] }
                           ?? (smiling ? [] : [MolibooRigPlaying(clip: "shy", time: 0.6)])),
                    personality: figure.personality.patch, gaze: poseGaze))
                AliveMolibooRigRenderer.draw(rig: figure.rig, frame: frame, in: context,
                                             size: canvasSize, centreFraction: 0.5, facing: 1,
                                             style: figure.style, drawsGround: false,
                                             largeFigure: true, outfit: outfit)
            }
            .frame(width: size * 1.25, height: size * 1.25)
            .accessibilityHidden(true)
        } else {
        ZStack {
            if dna.body == "sprite" {
                Ellipse().fill(accent.opacity(0.55)).frame(width: size*0.42, height: size*0.2)
                    .rotationEffect(.degrees(-28)).offset(x: -size*0.34, y: -size*0.08)
                Ellipse().fill(accent.opacity(0.55)).frame(width: size*0.42, height: size*0.2)
                    .rotationEffect(.degrees(28)).offset(x: size*0.34, y: -size*0.08)
            }
            if dna.body == "cub" {
                Circle().fill(secondary).frame(width: size*0.24).offset(x: -size*0.3, y: -size*0.34)
                Circle().fill(secondary).frame(width: size*0.24).offset(x: size*0.3, y: -size*0.34)
            }
            if dna.body == "wisp" {
                Capsule().fill(secondary.opacity(0.8)).frame(width: size*0.2, height: size*0.42)
                    .offset(x: size*0.08, y: size*0.42)
            }
            Ellipse()
                .fill(LinearGradient(colors: [primary, secondary], startPoint: .top, endPoint: .bottom))
                .frame(width: size*dims.width, height: size*dims.height)
            Ellipse().fill(Color.white.opacity(0.35))
                .frame(width: size*dims.width*0.58, height: size*dims.height*0.42)
                .offset(y: size*0.16)
            if dna.body == "puff" || dna.body == "orb" {
                Circle().fill(accent).frame(width: size*0.12).offset(y: -size*dims.height*0.52)
            }
            HStack(spacing: size*0.2) {
                eye; eye
            }.offset(y: -size*0.06)
            Capsule().fill(Color.black.opacity(0.75))
                .frame(width: size*(smiling ? 0.16 : 0.08), height: size*0.035)
                .offset(y: size*0.1)
            Circle().fill(accent.opacity(0.65)).frame(width: size*0.1).offset(x: -size*0.26, y: size*0.07)
            Circle().fill(accent.opacity(0.65)).frame(width: size*0.1).offset(x: size*0.26, y: size*0.07)
        }
        .frame(width: size*1.25, height: size*1.25)
        .accessibilityHidden(true)
        }
    }
    @ViewBuilder private var eye: some View {
        if dna.eyes == "sleepy" {
            Capsule().fill(Color.black.opacity(0.8)).frame(width: size*0.1, height: size*0.03)
        } else {
            ZStack {
                Ellipse().fill(Color.black.opacity(0.88)).frame(width: size*0.09, height: size*0.13)
                Circle().fill(Color.white).frame(width: size*0.035)
                    .offset(x: size*0.015, y: -size*0.025)
            }
        }
    }
}
