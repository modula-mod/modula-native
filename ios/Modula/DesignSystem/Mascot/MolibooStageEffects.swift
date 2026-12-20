import SwiftUI

// More life, and the marks it leaves in the air (2026-12-13).
//
// The ambient scheduler and its fences are untouched: a flourish only
// ever replaces the smiling rest beat the scheduler already allowed, in
// a fixed rotation, so Focus, Do Not Disturb, dozing, a real signal, a
// subdued resting face, Reduce Motion and Low Power all keep exactly
// the stage they had. Effects are drawn in the stage's own Canvas --
// no second clock, no layout, nothing to jump -- and they are honest:
// hearts only for a real cuddle, bubbles only for a completed bath,
// sparkles for a spin, a dance or a real celebration.

enum MolibooLife {
    /// Clips only the sprite figure can draw. A v1 being, or one the
    /// outfit no-drop gate keeps on the rig, has no spin, sniff, yawn
    /// or wave in its body, so it must never sound or sparkle one
    /// either. Care and touch reactions are not in this set: the rig
    /// really wears their expression, springs and bounce.
    static func requiresSpriteFigure(_ state: MolibooSpriteState) -> Bool {
        [.wave, .spin, .sniff, .yawn].contains(state)
    }

    static func mayReact(_ state: MolibooSpriteState, spriteCapable: Bool) -> Bool {
        spriteCapable || !requiresSpriteFigure(state)
    }

    /// The reaction effects may be drawn for, given the figure that
    /// is actually on stage. A sprite-only reaction left over from a
    /// figure change draws nothing.
    static func drawnReaction(_ state: MolibooSpriteState?,
                              spriteCapable: Bool) -> MolibooSpriteState? {
        guard let state, mayReact(state, spriteCapable: spriteCapable) else { return nil }
        return state
    }

    /// Spin, sniff, yawn, in that order, once a cycle. Nil for every
    /// other beat, including every subdued one, and nil without a
    /// sprite figure to draw it -- that beat stays the smiling rest
    /// the scheduler allowed.
    static func flourish(index: Int, beat: AliveMolibooAmbientBeat,
                         spriteCapable: Bool) -> MolibooSpriteState? {
        guard spriteCapable, beat.movement == .rest, beat.expression == .smile else { return nil }
        let cycle = AliveMolibooAmbientScheduler.cycleLength
        let step = ((index % cycle) + cycle) % cycle
        guard step == 6 else { return nil }
        let round = max(0, index / cycle)
        return [.spin, .sniff, .yawn][round % 3]
    }

    /// A completed bath ends by shaking dry. Both clips already
    /// existed, but shakeDry was unreachable: the care reaction
    /// played the bubbles and stopped. Pure, so the stage, its
    /// reaction window and the tests agree on when the shake starts.
    static func chained(_ state: MolibooSpriteState, elapsed: Double,
                        tempo: Double, lowPower: Bool)
        -> (state: MolibooSpriteState, elapsed: Double) {
        guard state == .bathBubbles else { return (state, elapsed) }
        let bubbles = MolibooSpriteClips.wallDuration(.bathBubbles, tempo: tempo, lowPower: lowPower)
        return elapsed < bubbles ? (state, elapsed) : (.shakeDry, elapsed - bubbles)
    }

    /// Reaction window including any chained clip, so the shake is
    /// never cut off by the bubbles' own span.
    static func reactionSpan(_ state: MolibooSpriteState, cycles: Double,
                             tempo: Double, lowPower: Bool) -> Double {
        let base = MolibooSpriteClips.wallDuration(state, tempo: tempo, lowPower: lowPower, cycles: cycles)
        guard state == .bathBubbles else { return base }
        return base + MolibooSpriteClips.wallDuration(.shakeDry, tempo: tempo, lowPower: lowPower)
    }

    /// Sparkles for a real milestone. The celebration is a real
    /// signal, and the stage suppressed every effect while a signal
    /// stood, so the celebrate sparkles could never be seen. Only
    /// the milestone's own celebration window draws them; quiet,
    /// work, blocked, failed and dozing stay effect-free.
    static func milestoneEffect(signal: AliveMolibooSignal, dozing: Bool,
                                elapsed: Double) -> MolibooSpriteState? {
        guard !dozing, signal.isReal, case .milestone = signal,
              elapsed >= 0, elapsed < 1.7 else { return nil }
        return .celebrate
    }

    /// The sound a drawn reaction really makes, or nil. Sleep, waiting
    /// and reviewing are silent states; a failed thing gets no sad noise.
    static func cue(for state: MolibooSpriteState) -> MolibooVoiceCue? {
        switch state {
        case .wave: .wave
        case .jump: .jump
        case .tickle: .laugh
        case .pokeHead, .pokeBelly: .boop
        case .pokeFeet: .quiet
        case .tease: .tease
        case .wakeStretch: .wake
        case .dance: .dance
        case .celebrate, .happy: .play
        case .munch: .eat
        case .nuzzle: .cuddle
        case .shakeDry, .bathBubbles: .bathBubbles
        case .spin: .spin
        case .yawn: .yawn
        case .sniff: .sniff
        case .idle, .run, .failed, .waiting, .review, .sleep, .proud: nil
        }
    }
}

enum MolibooStageEffects {
    /// At most fourteen marks, alive only while their reaction is.
    static let count = 14

    static func draw(state: MolibooSpriteState?, startedAt: Date, until: Date?,
                     at date: Date, centreFraction: Double, size: CGSize,
                     largeFigure: Bool, still: Bool,
                     in ctx: inout GraphicsContext) {
        guard !still, let state, let until, until > date, date >= startedAt else { return }
        let elapsed = date.timeIntervalSince(startedAt)
        let span = max(0.1, until.timeIntervalSince(startedAt))
        let u = min(1, elapsed / span)
        let figure = CGFloat(AliveMolibooRigRenderer.figureSize(in: size, largeFigure: largeFigure))
        let centre = AliveMolibooRigRenderer.centre(in: size, fraction: centreFraction,
                                                    largeFigure: largeFigure)
        let fade = sin(min(1, u) * .pi)   // in, then out; never a pop
        switch state {
        case .bathBubbles, .shakeDry:
            for i in 0..<count {
                let fi = Double(i)
                let phase = (elapsed * 0.55 + fi * 0.173).truncatingRemainder(dividingBy: 1)
                let x = centre.x + CGFloat(sin(fi * 2.39)) * figure * 0.34
                    + CGFloat(sin(elapsed * 2 + fi)) * 5
                let y = centre.y + figure * 0.42 - CGFloat(phase) * figure * 0.78
                let r = 4 + CGFloat(i % 4) * 2.6
                let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: rect),
                         with: .color(Color(red: 0.72, green: 0.90, blue: 1).opacity(0.28 * fade)))
                ctx.stroke(Path(ellipseIn: rect),
                           with: .color(.white.opacity(0.75 * fade)), lineWidth: 1.2)
                ctx.fill(Path(ellipseIn: CGRect(x: x - r * 0.45, y: y - r * 0.55,
                                                width: r * 0.35, height: r * 0.35)),
                         with: .color(.white.opacity(0.9 * fade)))
            }
        case .nuzzle:
            // Hearts only here: a cuddle the person really gave.
            for i in 0..<7 {
                let fi = Double(i)
                let phase = (elapsed * 0.45 + fi * 0.21).truncatingRemainder(dividingBy: 1)
                let p = CGPoint(
                    x: centre.x + CGFloat(sin(fi * 2.7)) * figure * 0.30
                        + CGFloat(sin(elapsed * 1.6 + fi)) * 6,
                    y: centre.y - figure * 0.05 - CGFloat(phase) * figure * 0.42)
                heart(&ctx, at: p, r: 5 + Double(i % 3) * 2,
                      color: Color(red: 0.96, green: 0.45, blue: 0.58)
                          .opacity(0.85 * fade * (1 - phase * 0.5)))
            }
        case .spin, .dance, .celebrate, .tickle, .happy:
            for i in 0..<count {
                let fi = Double(i)
                let a = fi / Double(count) * .pi * 2 + elapsed * (state == .spin ? 5.5 : 1.4)
                let radius = figure * CGFloat(0.30 + 0.16 * sin(fi * 1.9 + elapsed * 2))
                let p = CGPoint(x: centre.x + CGFloat(cos(a)) * radius,
                                y: centre.y + CGFloat(sin(a)) * radius * 0.82)
                let tw = abs(sin(elapsed * 4 + fi * 1.7))
                MolibooSceneAmbience.sparkle(
                    &ctx, at: p, r: 3 + 5 * tw,
                    color: (i % 3 == 0 ? Color(red: 1, green: 0.82, blue: 0.42)
                            : Color(red: 0.65, green: 0.92, blue: 0.95)).opacity(0.85 * fade * tw))
            }
        case .sniff:
            for i in 0..<6 {
                let fi = Double(i)
                let phase = (elapsed * 0.7 + fi * 0.19).truncatingRemainder(dividingBy: 1)
                let p = CGPoint(x: centre.x + figure * 0.22 + CGFloat(phase) * figure * 0.16,
                                y: centre.y - figure * 0.28 - CGFloat(phase) * figure * 0.14
                                    + CGFloat(sin(fi * 2.2)) * 8)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: 3, height: 3)),
                         with: .color(Color(red: 0.55, green: 0.78, blue: 0.48).opacity(0.7 * fade)))
            }
        default:
            break
        }
    }

    private static func heart(_ ctx: inout GraphicsContext, at p: CGPoint,
                              r: Double, color: Color) {
        var path = Path()
        path.move(to: CGPoint(x: p.x, y: p.y + r * 0.9))
        path.addCurve(to: CGPoint(x: p.x - r, y: p.y - r * 0.25),
                      control1: CGPoint(x: p.x - r * 0.9, y: p.y + r * 0.25),
                      control2: CGPoint(x: p.x - r, y: p.y + r * 0.1))
        path.addCurve(to: CGPoint(x: p.x, y: p.y - r * 0.35),
                      control1: CGPoint(x: p.x - r, y: p.y - r * 0.85),
                      control2: CGPoint(x: p.x - r * 0.35, y: p.y - r * 0.95))
        path.addCurve(to: CGPoint(x: p.x + r, y: p.y - r * 0.25),
                      control1: CGPoint(x: p.x + r * 0.35, y: p.y - r * 0.95),
                      control2: CGPoint(x: p.x + r, y: p.y - r * 0.85))
        path.addCurve(to: CGPoint(x: p.x, y: p.y + r * 0.9),
                      control1: CGPoint(x: p.x + r, y: p.y + r * 0.1),
                      control2: CGPoint(x: p.x + r * 0.9, y: p.y + r * 0.25))
        ctx.fill(path, with: .color(color))
    }
}
