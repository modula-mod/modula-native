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


/// Opt-in idle motion for the resident's still figure (council session 2).
/// The default is today's still everywhere: a surface must ask by name,
/// and a named expression or pose always outranks motion below, so
/// contact sheets and still poses can never start breathing by accident.
enum MolibooResidentIdle: Equatable, Sendable {
    case still
    /// The being's own idle clip plus its own blink, at one absolute time.
    case breath(at: Double)
    /// Today's still pose with, at most, the eyes closed. No breath,
    /// travel, wave, ambient cycle or whole-body squash: the Board ceiling.
    case blinkOnly(closed: Bool)
}

/// The one pure policy behind empty-state breath and the Board blink, so
/// fences, timing and poses are testable without a view, a clock or DNA.
/// Motion comes only from the resolved being's own body, tempo and blink
/// interval. No mood is read here: a wifi symbol does not make a Moliboo
/// sad and a bell does not make it sleepy. A body with neither a sprite
/// nor a rig stays the plain DNA still in the view below, and a rig with
/// no blink bones is left still by the evaluator; neither is faked with
/// a squash and neither is replaced by a catalogue being. That limit is
/// real: some bodies will feel less alive than others until their art
/// carries the motion.
enum MolibooResidentIdlePolicy {
    /// `AliveMolibooBehaviour.blink` closes the eyes for this long.
    static let blinkSeconds = 0.14
    /// The lowest nominal timeline rate that lands both authored motion
    /// and the blink: half the blink window, and well under the shortest
    /// idle hold at the fastest clamped tempo (0.26 s / 1.4). Catalogue
    /// art's 30 fps is deliberately not copied. Structural, not a
    /// battery or frame-cost measurement; no such claim is made.
    static let breathTickSeconds = 0.07

    /// Every fence, in one place. Low Power is still, the honest default
    /// for decoration; Reduce Motion here is the caller's combined system
    /// and Modula decision. Focus and Do Not Disturb are not fences on an
    /// idle breath in the shipped behaviour plan either: they stop
    /// greeting, teasing and roaming, none of which exists here.
    static func allowsMotion(animated: Bool = true, reduceMotion: Bool,
                             lowPower: Bool, sceneActive: Bool,
                             onScreen: Bool) -> Bool {
        animated && !reduceMotion && !lowPower && sceneActive && onScreen
    }

    static func blinkClosed(at time: Double, interval: Double) -> Bool {
        AliveMolibooBehaviour.blink(at: time, interval: interval, enabled: true) > 0
    }

    struct BlinkWindow: Equatable, Sendable {
        var delay: Double
        var duration: Double
    }

    /// The next blink from any appearance time. This is the Board fix in
    /// one function: the old periodic timeline differed by exactly its
    /// own period, so its phase never moved and the figure either never
    /// blinked or stayed squashed. Here the delay is derived from the
    /// absolute phase, a blink already under way finishes rather than
    /// restarting, and every window both starts and ends.
    static func nextBlink(at time: Double, interval: Double) -> BlinkWindow? {
        guard time.isFinite, interval.isFinite, interval > blinkSeconds else { return nil }
        let phase = time.truncatingRemainder(dividingBy: interval)
        let inCycle = phase < 0 ? phase + interval : phase
        if inCycle < blinkSeconds {
            return BlinkWindow(delay: 0, duration: blinkSeconds - inCycle)
        }
        return BlinkWindow(delay: interval - inCycle, duration: blinkSeconds)
    }

    /// Sprite pose for one idle value. Blink is the clips' own overlay,
    /// which only ever closes open eyes, so it can never fight a drawn
    /// expression. `blinkOnly` starts from exactly today's still pose.
    static func spritePose(_ idle: MolibooResidentIdle, family: String,
                           tempo: Double, blinkInterval: Double,
                           smiling: Bool) -> MolibooSpritePose {
        let still: MolibooSpritePose = {
            guard !smiling else { return .rest }
            var p = MolibooSpritePose.rest
            p.gazeY = 0.7; p.tiltDeg = 3
            return p
        }()
        switch idle {
        case .still:
            return still
        case .blinkOnly(let closed):
            var p = still
            if closed, p.eyes == "open" { p.eyes = "blink" }
            return p
        case .breath(let time):
            var p = MolibooSpriteClips.pose(
                state: .idle, family: family, at: time, tempo: tempo,
                blink: blinkClosed(at: time, interval: blinkInterval))
            if !smiling { p.gazeY = 0.7; p.tiltDeg += 3 }
            return p
        }
    }

    /// Rig idle time: the evaluator loops the family's own idle clip and
    /// applies its own tempo where the clip is tempo-scaled. Anything
    /// but breath is time zero, exactly today's still.
    static func rigIdleTime(_ idle: MolibooResidentIdle) -> Double {
        if case .breath(let time) = idle, time.isFinite { return time }
        return 0
    }

    /// Rig blink input, binary like the sprite drawing: the evaluator
    /// scales only the rig's named eye bones, and only if it has any.
    static func rigBlink(_ idle: MolibooResidentIdle, interval: Double) -> Double {
        switch idle {
        case .still: return 0
        case .blinkOnly(let closed): return closed ? 1 : 0
        case .breath(let time): return blinkClosed(at: time, interval: interval) ? 1 : 0
        }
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
    /// Opt-in idle motion; still unless a surface asks by name, and
    /// ignored beside a named expression or pose (see `effectiveIdle`).
    var idle: MolibooResidentIdle = .still
    private var effectiveIdle: MolibooResidentIdle {
        expressionClip == nil && poseClips == nil ? idle : .still
    }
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
        // Resolved once per body, not once per branch: an idle tick must
        // not pay a second DNA resolve for the same being.
        let resolved = AliveMolibooResidentFigure.resolve(dna: dna)
        if let figure = resolved,
           let identity = figure.style.identity, expressionClip == nil, poseClips == nil,
           let items = MolibooSpriteOutfit.resolve(outfit, family: identity.family) {
            // DNA v2 still figure is the same sprite as the stage, dressed
            // through the same no-drop gate; anything unresolvable falls
            // through to the rig below, outfit intact.
            let look = MolibooSpriteAdapter.look(identity)
            MolibooSpriteDressedView(
                look: look,
                pose: MolibooResidentIdlePolicy.spritePose(
                    effectiveIdle, family: look.family,
                    tempo: figure.personality.tempo,
                    blinkInterval: figure.personality.blinkInterval,
                    smiling: smiling),
                itemIDs: items, drawsShadow: false)
                .frame(width: size * 1.25, height: size * 1.25)
                .accessibilityHidden(true)
        } else if let figure = resolved {
            Canvas { context, canvasSize in
                let frame = MolibooRigEvaluator.evaluate(figure.rig, input: MolibooRigInput(
                    playing: poseClips.map { pose in
                        pose.map { MolibooRigPlaying(clip: figure.clipNames[$0.clip] ?? $0.clip,
                                                     time: $0.time, weight: $0.weight) }
                    } ?? [MolibooRigPlaying(
                            clip: "idle",
                            time: MolibooResidentIdlePolicy.rigIdleTime(effectiveIdle))]
                        + (expressionClip.map { [MolibooRigPlaying(clip: $0, time: 0.6)] }
                           ?? (smiling ? [] : [MolibooRigPlaying(clip: "shy", time: 0.6)])),
                    personality: figure.personality.patch, gaze: poseGaze,
                    blink: MolibooResidentIdlePolicy.rigBlink(
                        effectiveIdle, interval: figure.personality.blinkInterval)))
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
