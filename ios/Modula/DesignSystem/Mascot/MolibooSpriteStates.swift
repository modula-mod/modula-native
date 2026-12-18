import Foundation

// Moliboo sprite animation states (2026-12-13): discrete held drawings,
// 4-8 per state, no in-betweens, with a family dialect per being. The
// continuous sine timing from the isolated redesign is retired; this is
// the one sprite timing.
//
// Laws kept from the shipped behaviour policy (AliveMolibooBehaviour):
// real signals only, no mimed work, no sad-face punishment or guilt
// theatre (failed droops briefly and RECOVERS inside the same clip),
// teasing fenced by the person's option, Reduce Motion is a readable held
// pose, Low Power does not roam, motion is never the only meaning (every
// state carries a text label). No RNG, no Date(): pose is a pure function
// of (state, family, seconds), so sheets, tests and the stage agree.

enum MolibooSpriteState: String, CaseIterable, Equatable, Sendable {
    case idle, run, wave, jump, failed, waiting, review, sleep, tease, happy, proud
    case pokeHead, pokeBelly, pokeFeet, tickle, wakeStretch, dance, celebrate, munch, nuzzle, shakeDry
    case spin, yawn, sniff, bathBubbles
    // Look is not a clip: it is a direction, see `MolibooSpriteClips.look`.
    // Run left is run with facing -1, never a second table.

    /// Plain words, so motion is never the only meaning.
    var label: String {
        switch self {
        case .idle: "Here with you"
        case .run: "Running"
        case .wave: "Waving"
        case .jump: "Jumping"
        case .failed: "That didn't work"
        case .waiting: "Waiting with you"
        case .review: "Looking it over"
        case .sleep: "Resting"
        case .tease: "Teasing you, gently"
        case .happy: "Happy"
        case .proud: "Proud"
        case .pokeHead, .pokeBelly: "Poked"
        case .pokeFeet: "A little shy"
        case .tickle: "Tickled"
        case .wakeStretch: "Waking up"
        case .dance: "Dancing"
        case .celebrate: "Celebrating"
        case .munch: "Eating"
        case .nuzzle: "Cuddled"
        case .shakeDry: "Shaking dry"
        case .spin: "Spinning"
        case .yawn: "Yawning"
        case .sniff: "Sniffing the air"
        case .bathBubbles: "In the bubbles"
        }
    }
}

struct MolibooSpriteFrame: Equatable, Sendable {
    var hold: Double               // seconds this drawing is held, whole
    var pose: MolibooSpritePose
}

struct MolibooSpriteClip: Equatable, Sendable {
    var frames: [MolibooSpriteFrame]
    var loops: Bool
    /// The one drawing that says the state with no motion at all
    /// (Reduce Motion, stills, notifications, 32pt audit).
    var stillIndex: Int
    var duration: Double { frames.reduce(0) { $0 + $1.hold } }
}

enum MolibooSpriteClips {

    // MARK: - Authoring helper (rest unless named)

    private static func f(_ hold: Double, lift: Double = 0,
                          sx: Double = 1, sy: Double = 1, tilt: Double = 0,
                          armL: Double = 0, armR: Double = 0, leg: Double = 0,
                          wing: Double = 0, tail: Double = 0, crest: Double = 0,
                          eyes: String = "open", mouth: String = "smile",
                          gx: Double = 0, gy: Double = 0) -> MolibooSpriteFrame {
        var p = MolibooSpritePose.rest
        p.lift = lift; p.squashX = sx; p.squashY = sy; p.tiltDeg = tilt
        p.armL = armL; p.armR = armR; p.legPhase = leg
        p.wingDeg = wing; p.tailDeg = tail; p.crestDeg = crest
        p.eyes = eyes; p.mouth = mouth; p.gazeX = gx; p.gazeY = gy
        return MolibooSpriteFrame(hold: hold, pose: p)
    }

    /// Base tables are authored once, armed and grounded (cub/puff read);
    /// `dialect` below translates them per family. Squash keeps volume
    /// (sy down, sx up), extremes are at least 0.08 design units or a
    /// whole eye/mouth swap, because at 32pt 0.03 units is about 1pt and
    /// anything smaller is not a cue, it is a rumour. Blink is NOT baked
    /// into idle: blink interval is personality, applied as an overlay.
    static func clip(_ state: MolibooSpriteState) -> MolibooSpriteClip {
        switch state {
        case .idle:
            // 6 drawings, slow breath. Crest lags the bob, never with it.
            return .init(frames: [
                f(0.32, tail: -4, crest: -3),
                f(0.28, lift: 0.008, sx: 0.992, sy: 1.015, armL: 4, armR: 4, wing: 4, tail: 0, crest: -5),
                f(0.34, lift: 0.014, sx: 0.988, sy: 1.024, armL: 7, armR: 7, wing: 7, tail: 5, crest: 2),
                f(0.28, lift: 0.008, sx: 0.992, sy: 1.015, armL: 4, armR: 4, wing: 4, tail: 7, crest: 5),
                f(0.32, tail: 3, crest: 3),
                f(0.26, sx: 1.008, sy: 0.990, armL: -3, armR: -3, wing: -3, tail: -2, crest: -2),
            ], loops: true, stillIndex: 2)

        case .run:
            // 8 drawings on 0.075s: contact, push, air, reach, twice.
            // Lean is constant (travel), bob and limbs do the work, tail
            // and crest stream back. Feet leave the ground in frames 2/6
            // — a run with no airborne drawing is a fast walk.
            return .init(frames: [
                f(0.075, sx: 1.05, sy: 0.955, tilt: 11, armL: -38, armR: 42, leg: 1, wing: -18, tail: -16, crest: -12, mouth: "open", gx: 0.95),
                f(0.075, lift: 0.050, sx: 0.97, sy: 1.05, tilt: 13, armL: -12, armR: 14, leg: 0.4, wing: 10, tail: -20, crest: -16, mouth: "open", gx: 0.95),
                f(0.075, lift: 0.095, sx: 0.965, sy: 1.065, tilt: 14, armL: 18, armR: -16, leg: -0.3, wing: 28, tail: -14, crest: -10, mouth: "open", gx: 0.95),
                f(0.075, lift: 0.045, tilt: 13, armL: 40, armR: -36, leg: -1, wing: 6, tail: -18, crest: -14, mouth: "open", gx: 0.95),
                f(0.075, sx: 1.05, sy: 0.955, tilt: 11, armL: 42, armR: -38, leg: -1, wing: -18, tail: -16, crest: -12, mouth: "open", gx: 0.95),
                f(0.075, lift: 0.050, sx: 0.97, sy: 1.05, tilt: 13, armL: 14, armR: -12, leg: -0.4, wing: 10, tail: -20, crest: -16, mouth: "open", gx: 0.95),
                f(0.075, lift: 0.095, sx: 0.965, sy: 1.065, tilt: 14, armL: -16, armR: 18, leg: 0.3, wing: 28, tail: -14, crest: -10, mouth: "open", gx: 0.95),
                f(0.075, lift: 0.045, tilt: 13, armL: -36, armR: 40, leg: 1, wing: 6, tail: -18, crest: -14, mouth: "open", gx: 0.95),
            ], loops: true, stillIndex: 2)

        case .wave:
            // Raise, four wags from the shoulder, lower, rest. Ends at
            // rest so a greeting never strands a paw in the air.
            return .init(frames: [
                f(0.12, sx: 1.03, sy: 0.97, tilt: -2, armR: 70, crest: 5, mouth: "open"),
                f(0.13, lift: 0.025, sx: 0.98, sy: 1.035, tilt: -4, armL: 10, armR: 158, wing: 12, tail: 12, crest: -7, mouth: "open"),
                f(0.13, lift: 0.010, tilt: -2, armL: 8, armR: 124, wing: 6, tail: 6, crest: 4, eyes: "happy", mouth: "open"),
                f(0.13, lift: 0.028, sx: 0.98, sy: 1.035, tilt: -5, armL: 10, armR: 162, wing: 14, tail: 14, crest: -8, eyes: "happy", mouth: "open"),
                f(0.13, lift: 0.010, tilt: -2, armL: 8, armR: 126, wing: 6, tail: 6, crest: 4, mouth: "open"),
                f(0.16, armR: 64, tail: 4, crest: 6),
                f(0.20),
            ], loops: false, stillIndex: 1)

        case .jump:
            // 0.85s exactly: the shipped stage already ends a jump at
            // 0.85s. Crouch is half the joke; apex is held longest.
            return .init(frames: [
                f(0.12, sx: 1.08, sy: 0.90, armL: -18, armR: -18, wing: -12, tail: -8, crest: 8, mouth: "small", gy: 0.4),
                f(0.10, sx: 1.12, sy: 0.855, armL: -26, armR: -26, wing: -18, tail: -12, crest: 12, eyes: "blink", mouth: "small"),
                f(0.08, lift: 0.10, sx: 0.93, sy: 1.12, armL: 55, armR: 55, leg: 0.5, wing: 30, tail: 18, crest: -16, mouth: "open", gy: -0.5),
                f(0.10, lift: 0.24, sx: 0.96, sy: 1.07, armL: 82, armR: 82, leg: 0.7, wing: 22, tail: 14, crest: -10, mouth: "open"),
                f(0.14, lift: 0.32, sx: 0.99, sy: 1.02, armL: 96, armR: 96, leg: 0.4, wing: 34, tail: 8, crest: 4, eyes: "happy", mouth: "open"),
                f(0.09, lift: 0.16, sx: 0.97, sy: 1.06, armL: 60, armR: 60, leg: -0.3, wing: 10, tail: -6, crest: 14, mouth: "open", gy: 0.5),
                f(0.12, sx: 1.13, sy: 0.85, armL: -22, armR: -22, wing: -16, tail: -14, crest: 18, eyes: "blink", mouth: "small"),
                f(0.10, lift: 0.012, sx: 0.99, sy: 1.02, armL: 12, armR: 12, wing: 6, tail: 6, crest: -5),
            ], loops: false, stillIndex: 4)

        case .failed:
            // Startle, droop, hold, look up, recover — inside 1.35s, and
            // the last drawing is neutral and present. This is "that
            // didn't work, I am still here", never a pet punished by a
            // server error, and it never loops. Blocked is waiting, not
            // this: see the adapter.
            return .init(frames: [
                f(0.10, lift: 0.035, sx: 0.96, sy: 1.07, armL: 38, armR: 38, wing: 18, crest: -12, mouth: "small"),
                f(0.14, sx: 1.05, sy: 0.93, tilt: 2, armL: -8, armR: -8, wing: -8, tail: -8, crest: 10, eyes: "sad", mouth: "frown", gy: 0.6),
                f(0.30, sx: 1.08, sy: 0.885, tilt: 3, armL: -20, armR: -20, wing: -18, tail: -14, crest: 20, eyes: "sad", mouth: "frown", gy: 0.9),
                f(0.26, sx: 1.07, sy: 0.90, tilt: 2, armL: -18, armR: -18, wing: -15, tail: -12, crest: 17, eyes: "sleepy", mouth: "frown", gy: 0.9),
                f(0.18, sx: 1.03, sy: 0.96, armL: -8, armR: -8, wing: -6, tail: -6, crest: 8, mouth: "small", gy: 0.3),
                f(0.17, lift: 0.010, armL: 6, armR: 6, tail: 4, crest: -3, mouth: "small"),
                f(0.20),
            ], loops: false, stillIndex: 2)

        case .waiting:
            // Attentive, not idle: looks to the person, looks away, foot
            // or tail keeps time. No sighing, no watch-tapping guilt.
            return .init(frames: [
                f(0.30, tilt: -3, armL: 12, armR: 12, tail: 8, crest: -5, mouth: "small", gx: -0.8),
                f(0.22, lift: 0.012, sy: 1.02, tilt: -2, armL: 16, armR: 10, leg: 0.35, wing: 8, tail: 16, crest: -8, mouth: "small", gx: -0.8),
                f(0.30, armL: 10, armR: 12, tail: 4, crest: 2, mouth: "small"),
                f(0.30, tilt: 3, armL: 12, armR: 12, tail: -6, crest: 6, mouth: "small", gx: 0.8),
                f(0.22, lift: 0.012, sy: 1.02, tilt: 2, armL: 10, armR: 16, leg: -0.35, wing: 8, tail: -14, crest: 9, mouth: "small", gx: 0.8),
                f(0.30, armL: 12, armR: 10, tail: 0, crest: -2, mouth: "small"),
                f(0.18, lift: 0.018, sy: 1.03, armL: 20, armR: 20, wing: 12, tail: 10, crest: -6, gy: -0.6),
                f(0.28, tail: 4),
            ], loops: true, stillIndex: 0)

        case .review:
            // Reading, then thinking: gaze scans low left to low right,
            // paw to chin, look up, small nod. Paw to chin is armR -135
            // in the sprite painter's maths (raise rotates outward, so a
            // large negative brings the paw in and up to the mouth);
            // +96 puts it in the air. Real working signal only.
            return .init(frames: [
                f(0.30, tilt: -4, armL: 14, armR: -128, tail: 4, crest: 6, mouth: "small", gx: -0.85, gy: 0.75),
                f(0.30, tilt: -2, armL: 14, armR: -132, tail: 6, crest: 4, mouth: "small", gx: 0, gy: 0.85),
                f(0.30, tilt: 2, armL: 14, armR: -135, tail: 4, crest: 2, mouth: "small", gx: 0.85, gy: 0.75),
                f(0.16, armL: 12, armR: -130, eyes: "blink", mouth: "small", gy: 0.5),
                f(0.38, lift: 0.010, sy: 1.018, tilt: -6, armL: 10, armR: -138, wing: 6, tail: 8, crest: 10, mouth: "small", gx: 0.55, gy: -0.85),
                f(0.20, sx: 1.02, sy: 0.98, tilt: -3, armL: 12, armR: -130, crest: 13, mouth: "small", gy: 0.4),
                f(0.20, lift: 0.008, sy: 1.015, tilt: -5, armL: 10, armR: -136, tail: 6, crest: 8, mouth: "small", gx: -0.4, gy: -0.6),
                f(0.28, tilt: -3, armL: 14, armR: -120, tail: 4, crest: 5, mouth: "small", gy: 0.6),
            ], loops: true, stillIndex: 4)

        case .sleep:
            return .init(frames: [
                f(0.70, sx: 1.065, sy: 0.915, tilt: 3, armL: -17, armR: -17, wing: -15, tail: -11, crest: 17, eyes: "sleepy", mouth: "small", gy: 0.7),
                f(0.55, sx: 1.035, sy: 0.95, tilt: 4, armL: -13, armR: -13, wing: -11, tail: -8, crest: 18, eyes: "sleepy", mouth: "small", gy: 0.7),
                f(0.65, sx: 1.01, sy: 0.978, tilt: 4, armL: -10, armR: -10, wing: -8, tail: -5, crest: 12, eyes: "sleepy", mouth: "small", gy: 0.7),
                f(0.55, sx: 1.045, sy: 0.938, tilt: 3, armL: -14, armR: -14, wing: -12, tail: -9, crest: 10, eyes: "sleepy", mouth: "small", gy: 0.7),
                f(0.60, sx: 0.995, sy: 0.995, tilt: 5, armL: -8, armR: -8, wing: -6, tail: -3, crest: 6, eyes: "sleepy", mouth: "open", gy: 0.7),
                f(0.55, sx: 1.06, sy: 0.922, tilt: 3, armL: -16, armR: -16, wing: -14, tail: -10, crest: 15, eyes: "sleepy", mouth: "small", gy: 0.7),
            ], loops: true, stillIndex: 0)

        case .tease:
            // Lean in, paw waggle, lean back pleased with itself. The
            // wink is real now (Slice 2, D1): the painter carries a
            // "wink" eye — the facing-side eye closed in a narrow lid
            // with an upward flick, the other a bead — and a "smirk"
            // mouth, drawn for exactly this clip.
            return .init(frames: [
                f(0.14, sx: 1.04, sy: 0.96, tilt: 5, armL: -10, armR: 40, tail: 10, crest: 8, mouth: "small", gx: 0.4),
                f(0.13, lift: 0.030, sx: 0.97, sy: 1.05, tilt: 13, armL: 14, armR: 112, wing: 16, tail: 18, crest: -10, eyes: "wink", mouth: "smirk", gx: 0.5),
                f(0.13, lift: 0.012, tilt: 6, armL: 10, armR: 88, wing: 8, tail: 12, crest: 5, eyes: "wink", mouth: "smirk", gx: 0.5),
                f(0.13, lift: 0.032, sx: 0.97, sy: 1.05, tilt: 9, armL: 14, armR: 116, wing: 18, tail: 20, crest: -11, eyes: "wink", mouth: "smirk", gx: 0.5),
                f(0.18, tilt: -4, armL: 22, armR: 26, tail: 14, crest: -7, eyes: "happy"),
                f(0.22, tail: 6),
            ], loops: false, stillIndex: 1)

        case .proud:
            // Chest out, chin up, brows raised (Slice 2, D1): the
            // painter's "proud" eyes and mouth, drawn for this clip.
            // Worn briefly after a real milestone's celebration — the
            // adapter only reaches it from the plan's proud clip, which
            // only the life driver's post-milestone settle shows.
            return .init(frames: [
                f(0.22, sx: 1.03, sy: 0.97, armL: -8, armR: -8, tail: 4, crest: 2, eyes: "proud", mouth: "proud"),
                f(0.30, lift: 0.020, sx: 0.98, sy: 1.04, armL: -16, armR: -16, tail: 8, crest: 5, eyes: "proud", mouth: "proud"),
                f(0.30, lift: 0.026, sx: 0.975, sy: 1.05, armL: -18, armR: -18, tail: 10, crest: 6, eyes: "proud", mouth: "proud"),
                f(0.24, lift: 0.010, sx: 0.99, sy: 1.02, armL: -12, armR: -12, tail: 6, crest: 3, eyes: "proud", mouth: "proud"),
                f(0.26, tail: 2),
            ], loops: false, stillIndex: 2)

        case .happy:
            // Small hops, arms up on the way up, down on the landing.
            return .init(frames: [
                f(0.11, sx: 1.07, sy: 0.92, armL: -14, armR: -14, wing: -12, tail: -8, crest: 10, mouth: "small"),
                f(0.12, lift: 0.11, sx: 0.96, sy: 1.07, tilt: -3, armL: 92, armR: 92, leg: 0.4, wing: 30, tail: 14, crest: -12, eyes: "happy", mouth: "open"),
                f(0.13, lift: 0.15, tilt: 3, armL: 108, armR: 84, leg: -0.2, wing: 20, tail: 10, crest: 6, eyes: "happy", mouth: "open"),
                f(0.11, sx: 1.08, sy: 0.91, armL: -10, armR: -10, wing: -14, tail: -10, crest: 14, eyes: "blink", mouth: "small"),
                f(0.12, lift: 0.10, sx: 0.97, sy: 1.06, tilt: 3, armL: 84, armR: 108, leg: -0.4, wing: 30, tail: 14, crest: -12, eyes: "happy", mouth: "open"),
                f(0.13, lift: 0.02, armL: 30, armR: 30, wing: 10, tail: 8, crest: -4, eyes: "happy", mouth: "open"),
            ], loops: true, stillIndex: 1)
        case .pokeHead:
            // Dip under the finger, crest flops late, pleased recovery. 0.62s.
            return .init(frames: [
                f(0.09, sx: 1.07, sy: 0.91, tilt: 3, armL: -12, armR: -12, wing: -10, tail: -8, crest: 20, eyes: "blink", mouth: "small"),
                f(0.11, lift: 0.020, sx: 0.97, sy: 1.05, tilt: -3, armL: 26, armR: 26, wing: 14, tail: 10, crest: -14, eyes: "happy", mouth: "open"),
                f(0.12, tilt: 2, armL: 14, armR: 14, wing: 6, tail: 6, crest: 10, eyes: "happy"),
                f(0.14, lift: 0.008, sy: 1.015, tail: 4, crest: -5),
                f(0.16),
            ], loops: false, stillIndex: 1)

        case .pokeBelly:
            // The squash is the joke: belly in, arms fly out, wobble out. 0.70s.
            return .init(frames: [
                f(0.09, sx: 1.12, sy: 0.86, armL: 58, armR: 58, wing: 20, tail: -14, crest: 16, eyes: "blink", mouth: "open"),
                f(0.11, lift: 0.045, sx: 0.94, sy: 1.09, tilt: -4, armL: 84, armR: 84, leg: 0.4, wing: 28, tail: 16, crest: -16, eyes: "happy", mouth: "open"),
                f(0.12, sx: 1.06, sy: 0.93, tilt: 3, armL: 30, armR: 30, wing: 8, tail: -6, crest: 10, eyes: "happy", mouth: "open"),
                f(0.13, lift: 0.012, sx: 0.985, sy: 1.025, armL: 16, armR: 16, tail: 8, crest: -6),
                f(0.25, tail: 4),
            ], loops: false, stillIndex: 1)

        case .pokeFeet:
            // Small startled hop, gaze down, shy settle. Cub feet are real;
            // floaters get the same startle through dialect. 0.66s.
            return .init(frames: [
                f(0.09, sx: 1.05, sy: 0.94, armL: 20, armR: 20, crest: 10, mouth: "small", gy: 0.8),
                f(0.12, lift: 0.09, sx: 0.96, sy: 1.07, armL: 66, armR: 66, leg: -0.7, wing: 24, tail: 14, crest: -14, mouth: "open", gy: 0.6),
                f(0.12, sx: 1.07, sy: 0.92, armL: -10, armR: -10, wing: -10, tail: -8, crest: 14, eyes: "blink", mouth: "small", gy: 0.7),
                f(0.15, tilt: 3, armL: 8, armR: 8, tail: 5, crest: 5, mouth: "small", gy: 0.7),
                f(0.18, gy: 0.3),
            ], loops: false, stillIndex: 3)

        case .tickle:
            // Faster and lower than happy: no big hops, arms flail, head shakes
            // by tilt. One burst tap = one play; the fourth tap never gets here.
            return .init(frames: [
                f(0.09, sx: 1.08, sy: 0.91, tilt: -6, armL: 70, armR: 24, wing: 18, tail: -16, crest: 14, eyes: "happy", mouth: "open"),
                f(0.09, lift: 0.035, sx: 0.96, sy: 1.06, tilt: 6, armL: 24, armR: 74, leg: 0.5, wing: 26, tail: 18, crest: -14, eyes: "happy", mouth: "open"),
                f(0.09, sx: 1.08, sy: 0.91, tilt: -6, armL: 74, armR: 24, leg: -0.5, wing: 18, tail: -16, crest: 14, eyes: "happy", mouth: "open"),
                f(0.10, lift: 0.040, sx: 0.96, sy: 1.06, tilt: 5, armL: 28, armR: 78, wing: 26, tail: 18, crest: -13, eyes: "happy", mouth: "open"),
                f(0.13, sx: 1.04, sy: 0.95, armL: 34, armR: 34, tail: 8, crest: 8, eyes: "happy", mouth: "open"),
                f(0.20, lift: 0.008, sy: 1.015, tail: 5, crest: -4),
            ], loops: false, stillIndex: 1)

        case .wakeStretch:
            // Sleep shape, yawn (sleepy eyes + open mouth is the whole cue),
            // stretch tall, shake it off, present. 1.55s, wake transition only.
            return .init(frames: [
                f(0.28, sx: 1.06, sy: 0.925, tilt: 3, armL: -16, armR: -16, wing: -14, tail: -10, crest: 16, eyes: "sleepy", mouth: "small", gy: 0.7),
                f(0.34, sx: 1.03, sy: 0.96, tilt: -2, armL: -6, armR: 40, wing: -8, tail: -6, crest: 10, eyes: "sleepy", mouth: "open", gy: 0.4),
                f(0.30, lift: 0.030, sx: 0.92, sy: 1.13, armL: 128, armR: 128, wing: 30, tail: 16, crest: -18, eyes: "blink", mouth: "open", gy: -0.6),
                f(0.16, lift: 0.012, sx: 0.97, sy: 1.05, tilt: -5, armL: 90, armR: 60, wing: 18, tail: 12, crest: -8, eyes: "happy", mouth: "open"),
                f(0.13, sx: 1.07, sy: 0.92, tilt: 4, armL: -8, armR: -8, wing: -10, tail: -8, crest: 14, eyes: "blink", mouth: "small"),
                f(0.14, lift: 0.014, sy: 1.02, armL: 18, armR: 18, tail: 8, crest: -6),
                f(0.20),
            ], loops: false, stillIndex: 2)

        case .dance:
            // Eight counts, side to side, arms alternating, one narrow twirl
            // frame (squash, not a faked back turn), finish pleased. Loops only
            // while the reaction window stands; the stage ends it. 1.60s/cycle.
            return .init(frames: [
                f(0.20, sx: 1.05, sy: 0.95, tilt: -7, armL: 116, armR: 18, leg: 0.8, wing: 22, tail: -18, crest: 12, eyes: "happy", mouth: "open", gx: -0.5),
                f(0.20, lift: 0.06, sx: 0.96, sy: 1.07, tilt: 0, armL: 60, armR: 60, leg: 0, wing: 30, tail: 8, crest: -14, eyes: "happy", mouth: "open"),
                f(0.20, sx: 1.05, sy: 0.95, tilt: 7, armL: 18, armR: 116, leg: -0.8, wing: 22, tail: 18, crest: -12, eyes: "happy", mouth: "open", gx: 0.5),
                f(0.20, lift: 0.06, sx: 0.96, sy: 1.07, armL: 60, armR: 60, wing: 30, tail: -8, crest: -14, eyes: "happy", mouth: "open"),
                f(0.18, sx: 1.09, sy: 0.90, tilt: -6, armL: -14, armR: -14, wing: -14, tail: -12, crest: 16, eyes: "blink", mouth: "small"),
                f(0.16, lift: 0.13, sx: 0.78, sy: 1.10, armL: 40, armR: 40, wing: 12, tail: 20, crest: -10, eyes: "happy", mouth: "open"),
                f(0.20, lift: 0.10, sx: 0.97, sy: 1.06, tilt: 6, armL: 124, armR: 124, leg: 0.4, wing: 32, tail: 16, crest: -16, eyes: "happy", mouth: "open"),
                f(0.26, sx: 1.04, sy: 0.96, armL: 30, armR: 30, tail: 10, crest: 6, eyes: "happy"),
            ], loops: true, stillIndex: 6)

        case .celebrate:
            // Bigger than happy, and it ends: crouch, full jump, held apex,
            // second smaller hop, present. 1.70s, milestone only.
            return .init(frames: [
                f(0.14, sx: 1.10, sy: 0.88, armL: -20, armR: -20, wing: -16, tail: -12, crest: 14, eyes: "blink", mouth: "small"),
                f(0.10, lift: 0.14, sx: 0.93, sy: 1.12, armL: 70, armR: 70, leg: 0.5, wing: 32, tail: 18, crest: -18, mouth: "open", gy: -0.6),
                f(0.24, lift: 0.34, sx: 0.98, sy: 1.04, tilt: -4, armL: 132, armR: 132, leg: 0.3, wing: 36, tail: 12, crest: 2, eyes: "happy", mouth: "open"),
                f(0.12, lift: 0.18, sx: 0.97, sy: 1.06, tilt: 4, armL: 90, armR: 90, wing: 20, tail: -6, crest: 14, eyes: "happy", mouth: "open", gy: 0.5),
                f(0.13, sx: 1.12, sy: 0.86, armL: -16, armR: -16, wing: -14, tail: -12, crest: 18, eyes: "blink", mouth: "small"),
                f(0.16, lift: 0.12, sx: 0.97, sy: 1.06, armL: 108, armR: 84, leg: -0.4, wing: 30, tail: 14, crest: -12, eyes: "happy", mouth: "open"),
                f(0.15, sx: 1.05, sy: 0.94, armL: 36, armR: 36, tail: 8, crest: 8, eyes: "happy"),
                f(0.66, lift: 0.010, sy: 1.018, armL: 14, armR: 14, tail: 6, crest: -4, eyes: "happy"),
            ], loops: false, stillIndex: 2)

        case .munch:
            // Chews are mouth swaps with cheek squash; no food is drawn. 1.20s.
            return .init(frames: [
                f(0.16, sx: 1.05, sy: 0.95, tilt: -3, armL: 22, armR: 22, tail: 8, crest: 8, eyes: "happy", mouth: "open", gy: 0.4),
                f(0.16, sx: 1.08, sy: 0.93, tilt: 3, armL: 18, armR: 18, tail: 12, crest: 4, eyes: "happy", mouth: "small", gy: 0.4),
                f(0.16, sx: 1.05, sy: 0.95, tilt: -3, armL: 22, armR: 22, tail: 8, crest: 8, eyes: "happy", mouth: "open", gy: 0.4),
                f(0.16, sx: 1.08, sy: 0.93, tilt: 3, armL: 18, armR: 18, tail: 12, crest: 4, eyes: "blink", mouth: "small", gy: 0.4),
                f(0.20, lift: 0.025, sx: 0.98, sy: 1.04, armL: 40, armR: 40, wing: 14, tail: 14, crest: -8, eyes: "happy", mouth: "open"),
                f(0.36, tail: 6, crest: -3, eyes: "happy"),
            ], loops: false, stillIndex: 0)

        case .nuzzle:
            // Lean in, eyes closed, slow sway. The quiet clip. 1.50s.
            return .init(frames: [
                f(0.30, sx: 1.03, sy: 0.97, tilt: 6, armL: -6, armR: 14, wing: -6, tail: 10, crest: 10, eyes: "happy", gy: 0.3),
                f(0.36, sx: 1.05, sy: 0.955, tilt: 8, armL: -8, armR: 10, wing: -8, tail: 14, crest: 13, eyes: "sleepy", mouth: "small", gy: 0.4),
                f(0.36, sx: 1.03, sy: 0.97, tilt: 5, armL: -6, armR: 14, wing: -6, tail: 10, crest: 9, eyes: "sleepy", gy: 0.3),
                f(0.24, tilt: 2, armL: 8, armR: 8, tail: 7, crest: 4, eyes: "happy"),
                f(0.24, tail: 5),
            ], loops: false, stillIndex: 1)

        case .shakeDry:
            // Bath done: crouch, fast tilt shake, fluff back out. 0.95s.
            return .init(frames: [
                f(0.14, sx: 1.07, sy: 0.92, armL: -14, armR: -14, wing: -12, tail: -10, crest: 14, eyes: "blink", mouth: "small"),
                f(0.08, sx: 1.04, sy: 0.95, tilt: -9, armL: 44, armR: 10, wing: 20, tail: -22, crest: 20, eyes: "blink", mouth: "small"),
                f(0.08, sx: 1.04, sy: 0.95, tilt: 9, armL: 10, armR: 44, wing: 20, tail: 22, crest: -20, eyes: "blink", mouth: "small"),
                f(0.08, sx: 1.04, sy: 0.95, tilt: -9, armL: 44, armR: 10, wing: 20, tail: -22, crest: 20, eyes: "blink", mouth: "small"),
                f(0.08, sx: 1.04, sy: 0.95, tilt: 8, armL: 10, armR: 44, wing: 18, tail: 20, crest: -18, eyes: "blink", mouth: "small"),
                f(0.16, lift: 0.035, sx: 1.10, sy: 1.04, armL: 56, armR: 56, wing: 28, tail: 14, crest: -12, eyes: "happy", mouth: "open"),
                f(0.33, lift: 0.008, sy: 1.015, tail: 6, crest: -4, eyes: "happy"),
            ], loops: false, stillIndex: 5)

        case .spin:
            // A front-facing turn told honestly in squash: gather, narrow
            // through the turn with arms out, open back up, land pleased.
            // No back of the being is invented. 0.92s.
            return .init(frames: [
                f(0.12, sx: 1.08, sy: 0.91, tilt: -4, armL: -16, armR: 30, wing: -12, tail: -12, crest: 12, mouth: "small"),
                f(0.10, lift: 0.07, sx: 0.78, sy: 1.06, tilt: 6, armL: 70, armR: 70, leg: 0.5, wing: 28, tail: 20, crest: -14, eyes: "happy", mouth: "open"),
                f(0.09, lift: 0.14, sx: 0.46, sy: 1.09, armL: 92, armR: 92, leg: -0.4, wing: 34, tail: -20, crest: -8, eyes: "happy", mouth: "open"),
                f(0.10, lift: 0.16, sx: 0.74, sy: 1.06, tilt: -6, armL: 76, armR: 76, leg: 0.4, wing: 28, tail: 18, crest: 6, eyes: "happy", mouth: "open"),
                f(0.11, lift: 0.08, sx: 1.0, sy: 1.03, tilt: 4, armL: 104, armR: 104, wing: 24, tail: 12, crest: -10, eyes: "happy", mouth: "open"),
                f(0.12, sx: 1.12, sy: 0.87, armL: -14, armR: -14, wing: -14, tail: -12, crest: 16, eyes: "blink", mouth: "small"),
                f(0.28, lift: 0.012, sy: 1.02, armL: 24, armR: 24, tail: 8, crest: -5, eyes: "happy"),
            ], loops: false, stillIndex: 4)

        case .yawn:
            // Mouth opens slowly, eyes close, a small shiver, settle. A
            // yawn is ambient life, never a claim the being is asleep. 1.45s.
            return .init(frames: [
                f(0.24, sx: 1.02, sy: 0.98, tilt: 2, armL: 6, armR: 6, tail: 4, crest: 6, mouth: "small", gy: 0.3),
                f(0.34, sx: 1.05, sy: 0.95, tilt: 3, armL: 34, armR: 10, wing: -8, tail: 6, crest: 12, eyes: "sleepy", mouth: "open", gy: 0.4),
                f(0.30, sx: 1.07, sy: 0.93, tilt: 4, armL: 48, armR: 8, wing: -12, tail: 8, crest: 16, eyes: "blink", mouth: "open", gy: 0.4),
                f(0.16, sx: 1.03, sy: 0.97, tilt: -2, armL: 18, armR: 18, tail: -6, crest: 8, eyes: "sleepy", mouth: "small"),
                f(0.41, tail: 5, crest: 2),
            ], loops: false, stillIndex: 2)

        case .sniff:
            // Nose up, two little sniffs toward something only it can
            // smell, pleased. Curiosity, not a weather report. 1.05s.
            return .init(frames: [
                f(0.18, lift: 0.020, sy: 1.03, tilt: -6, armL: 14, armR: 14, tail: 10, crest: -8, mouth: "small", gx: 0.6, gy: -0.7),
                f(0.12, lift: 0.035, sx: 0.98, sy: 1.05, tilt: -8, armL: 20, armR: 20, wing: 10, tail: 14, crest: -12, mouth: "small", gx: 0.7, gy: -0.85),
                f(0.12, lift: 0.018, sy: 1.02, tilt: -5, armL: 14, armR: 14, tail: 10, crest: -6, mouth: "small", gx: 0.6, gy: -0.7),
                f(0.12, lift: 0.038, sx: 0.98, sy: 1.05, tilt: -9, armL: 22, armR: 22, wing: 12, tail: 16, crest: -13, mouth: "small", gx: 0.7, gy: -0.85),
                f(0.18, lift: 0.045, sx: 0.97, sy: 1.06, armL: 54, armR: 54, wing: 20, tail: 14, crest: -10, eyes: "happy", mouth: "open"),
                f(0.33, tail: 7, crest: -3, eyes: "happy"),
            ], loops: false, stillIndex: 1)

        case .bathBubbles:
            // Down into the bubbles (the stage draws them), splashes with
            // both sides, then the shake dry inside the same clip. Only a
            // completed bath care action may play it. 1.70s.
            return .init(frames: [
                f(0.18, sx: 1.08, sy: 0.89, armL: 30, armR: 30, wing: -10, tail: -8, crest: 12, eyes: "happy", mouth: "open", gy: 0.4),
                f(0.14, sx: 1.10, sy: 0.87, tilt: -6, armL: 84, armR: 18, wing: 18, tail: -16, crest: 16, eyes: "happy", mouth: "open"),
                f(0.14, sx: 1.10, sy: 0.87, tilt: 6, armL: 18, armR: 84, wing: 18, tail: 16, crest: -16, eyes: "happy", mouth: "open"),
                f(0.14, sx: 1.08, sy: 0.89, tilt: -5, armL: 78, armR: 24, wing: 16, tail: -14, crest: 14, eyes: "blink", mouth: "open"),
                f(0.09, sx: 1.04, sy: 0.95, tilt: -9, armL: 44, armR: 10, wing: 20, tail: -22, crest: 20, eyes: "blink", mouth: "small"),
                f(0.09, sx: 1.04, sy: 0.95, tilt: 9, armL: 10, armR: 44, wing: 20, tail: 22, crest: -20, eyes: "blink", mouth: "small"),
                f(0.18, lift: 0.040, sx: 1.10, sy: 1.04, armL: 60, armR: 60, wing: 28, tail: 14, crest: -12, eyes: "happy", mouth: "open"),
                f(0.54, lift: 0.008, sy: 1.015, tail: 6, crest: -4, eyes: "happy"),
            ], loops: false, stillIndex: 1)
        }
    }

    // MARK: - Family dialect

    /// One table, five bodies, no borrowed anatomy. The painter already
    /// refuses arms for orb/wisp and feet for everyone but cub; the
    /// dialect's job is the opposite — put the MEANING somewhere the
    /// family can actually show it, instead of silently dropping it.
    static func dialect(_ base: MolibooSpritePose, state: MolibooSpriteState,
                        family: String, frameIndex: Int) -> MolibooSpritePose {
        var p = base
        switch family {
        case "cub":
            p.wingDeg = 0                       // ears are static in the
                                                // sprite painter
        case "puff":
            p.legPhase = 0; p.tailDeg = 0; p.wingDeg = 0
            p.lift *= 1.35                      // hovers, so it bounces
            p.crestDeg *= 1.5                   // the sprout is the lag
            if state == .sleep { p.lift = -0.03 }   // settles low
        case "sprite":
            p.legPhase = 0
            p.lift *= 1.5
            // Wings beat on the frame, not with the bob: two drawings.
            let beat: Double = switch state {
            case .run, .jump, .happy, .dance, .celebrate, .tickle, .spin, .bathBubbles: 30
            case .wave, .tease, .pokeHead, .pokeBelly, .pokeFeet, .shakeDry, .wakeStretch: 18
            case .sleep, .failed: 0
            default: 9
            }
            if beat > 0 { p.wingDeg = frameIndex % 2 == 0 ? beat : -beat * 0.55 }
            if state == .sleep { p.lift = -0.02; p.wingDeg = -16 }
        case "orb":
            // Fins, symmetric in the painter (one wingDeg), so a one-paw
            // gesture becomes tilt + fin flick. Honest, and it reads.
            let gesture = max(p.armR, p.armL)
            p.armL = 0; p.armR = 0; p.legPhase = 0; p.tailDeg = 0
            p.lift *= 1.25
            switch state {
            case .wave, .tease, .celebrate, .tickle, .pokeBelly, .wakeStretch:
                p.wingDeg = gesture > 100 ? 30 : 8
                p.tiltDeg += gesture > 100 ? -6 : 3
            case .review:
                p.wingDeg = -10; p.tiltDeg *= 1.6   // fins tucked, thinking
            case .run, .dance:
                p.wingDeg = frameIndex % 2 == 0 ? 26 : -14  // sculling / fin dance
            case .nuzzle, .munch:
                p.wingDeg = -8
            case .sleep:
                p.lift = -0.025; p.wingDeg = -14
            default:
                p.wingDeg = base.wingDeg
            }
        case "wisp":
            // Armless and legless: squash, tilt and tendril sway are the
            // whole vocabulary. tailDeg/90 is the painter's sway, so
            // 18 here is a large, visible trail.
            let gesture = max(p.armR, p.armL)
            p.armL = 0; p.armR = 0; p.legPhase = 0; p.wingDeg = 0
            p.lift *= 1.3
            p.squashY = 1 + (p.squashY - 1) * 1.35
            p.squashX = 1 + (p.squashX - 1) * 1.2
            switch state {
            case .wave, .tease, .celebrate, .pokeBelly, .wakeStretch:
                p.tailDeg = gesture > 100 ? 22 : -14
                p.tiltDeg += gesture > 100 ? -7 : 5
            case .review:
                p.tailDeg = 10; p.tiltDeg *= 1.7
            case .run:
                p.tailDeg = -24; p.tiltDeg += 4     // trail streams behind
            case .dance:
                p.tailDeg = frameIndex % 2 == 0 ? 22 : -22
            case .tickle, .shakeDry:
                p.tailDeg = p.tiltDeg > 0 ? -22 : 22
            case .nuzzle:
                p.tailDeg = 8
            case .sleep:
                p.lift = -0.035; p.tailDeg = -6
            default:
                p.tailDeg = base.tailDeg * 1.4
            }
        default:
            break   // unknown family: base pose, painter still refuses
        }
        return p
    }

    // MARK: - Sampler

    /// Stepped, always: a drawing is held whole, then the next. Travel
    /// across the stage stays continuous outside the pose (the stage
    /// moves the figure); the being itself is on frames, which is the
    /// entire charm of the reference and half the battery cost.
    ///
    /// - tempo: personality, clamped to the rig bounds 0.7...1.4.
    /// - blink: personality blink overlay; only ever closes open eyes,
    ///   so it can never fight happy, sad or sleepy.
    /// - lowPower: holds stretch 1.7x (the shipped plan has already
    ///   taken roaming away); reduceMotion: the still drawing.
    static func pose(state: MolibooSpriteState, family: String,
                     at seconds: Double, facing: Double = 1,
                     tempo: Double = 1, blink: Bool = false,
                     reduceMotion: Bool = false,
                     lowPower: Bool = false) -> MolibooSpritePose {
        let clip = clip(state)
        let index: Int
        if reduceMotion {
            index = clip.stillIndex
        } else {
            let rate = min(1.4, max(0.7, tempo.isFinite ? tempo : 1))
                / (lowPower ? 1.7 : 1)
            var t = (seconds.isFinite ? max(0, seconds) : 0) * rate
            if clip.loops, clip.duration > 0 {
                t = t.truncatingRemainder(dividingBy: clip.duration)
            }
            var i = clip.frames.count - 1
            var acc = 0.0
            for (n, frame) in clip.frames.enumerated() {
                acc += frame.hold
                if t < acc { i = n; break }
            }
            index = i
        }
        var p = dialect(clip.frames[index].pose, state: state,
                        family: family, frameIndex: index)
        p.facing = facing < 0 ? -1 : 1
        // The painter rotates tilt BEFORE the facing flip, so tilt is
        // the one channel the mirror does not fix. Everything else
        // (gaze, crest, tail, limbs) is inside the flip and mirrors.
        p.tiltDeg *= p.facing
        if blink, !reduceMotion, p.eyes == "open" { p.eyes = "blink" }
        return p
    }

    /// How long a clip really stands on the wall clock at this tempo.
    /// Reaction windows must use this, never a fixed guess: sampling
    /// divides by tempo and stretches in Low Power, so a fixed window
    /// cut a slow Moliboo's wake-stretch before its last drawing.
    static func wallDuration(_ state: MolibooSpriteState, tempo: Double = 1,
                             lowPower: Bool = false, cycles: Double = 1) -> Double {
        let rate = min(1.4, max(0.7, tempo.isFinite ? tempo : 1)) / (lowPower ? 1.7 : 1)
        return clip(state).duration * max(0, cycles) / rate
    }

    /// Frame index at a time, for sheets and tests that must show every
    /// drawing exactly once rather than sample a clock and hope.
    static func framePose(state: MolibooSpriteState, family: String,
                          index: Int, facing: Double = 1) -> MolibooSpritePose {
        let clip = clip(state)
        let i = min(max(0, index), clip.frames.count - 1)
        var p = dialect(clip.frames[i].pose, state: state, family: family, frameIndex: i)
        p.facing = facing < 0 ? -1 : 1
        p.tiltDeg *= p.facing
        return p
    }

    // MARK: - Look directions

    /// 16 directions, 0 degrees up, clockwise, quantised to 22.5 so the
    /// eyes step like everything else. Front-facing sprite art cannot
    /// turn its back, and this does not pretend to: gaze, tilt, crest
    /// and a small lift carry the compass. A true three-quarter turn
    /// needs a face-shift field in the painter; with it,
    /// this same function gains the shift and nothing else changes.
    static func look(degrees: Double, family: String) -> MolibooSpritePose {
        let step = 22.5
        let d = (degrees.isFinite ? degrees : 0)
        let q = (d / step).rounded() * step
        let a = q * .pi / 180
        var p = MolibooSpritePose.rest
        p.gazeX = sin(a); p.gazeY = -cos(a)
        p.tiltDeg = 7 * sin(a)
        p.crestDeg = 12 * sin(a) - 4 * cos(a)
        p.tailDeg = -8 * sin(a)
        p.lift = 0.018 * max(0, cos(a))          // up on tiptoe / hover
        p.squashY = 1 + 0.02 * cos(a)            // stretch up, settle down
        p.squashX = 1 - 0.014 * cos(a)
        p.armL = 10 + 14 * max(0, -sin(a))
        p.armR = 10 + 14 * max(0, sin(a))
        p.wingDeg = 8 * cos(a)
        p.mouth = cos(a) > 0.7 ? "small" : "smile"
        return dialect(p, state: .idle, family: family, frameIndex: 0)
    }

    /// Direction toward a point in design units from the face, for a
    /// finger, the composer or another being. Nil inside the dead zone,
    /// so a being is not cross-eyed about something on its own nose.
    static func lookDegrees(dx: Double, dy: Double) -> Double? {
        guard dx.isFinite, dy.isFinite, hypot(dx, dy) > 0.12 else { return nil }
        var d = atan2(dx, -dy) * 180 / .pi
        if d < 0 { d += 360 }
        return d
    }
}
