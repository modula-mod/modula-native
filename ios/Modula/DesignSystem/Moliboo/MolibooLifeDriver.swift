import Foundation
import Observation

// Moliboo Overhaul Slice 2 — one life driver for the full-size figure.
//
// Before this slice, the stage view owned ~20 pieces of life state and
// computed the scene inline; nothing else could share the being's
// state, and the World's own idle machine ran a second, disconnected
// life on top. The driver is now the single owner: it holds the
// movement, expression, journey, gaze, springs, touch bookkeeping and
// ambient cycle position, computes the scene for BOTH renderers (the
// rig evaluator and the sprite figure) from that one state, and
// publishes the same state in the mascot vocabulary (`figureDrive`)
// for `MolibooAnimatedFigure` surfaces. One life, every renderer.
//
// The honesty fences are unchanged and still decided in exactly one
// place each: `AliveMolibooBehaviour.plan` for what may play,
// `AliveMolibooAmbientScheduler` for the ambient cycle, and the
// World's `MolibooEmotion` derivation for the resting face. The
// driver invents no feelings: its additions are mechanics — gaze
// saccades, weight shifts, a breath retime, glance targets, poke
// escalation — all deterministic functions of time and real events,
// stepped from stored impulses so rendering never mutates state.
//
// Posture is the mode (Slice 2 §f): `MolibooModeEffects` already
// leans the resting expression; the driver leans the body — tempo,
// spring amplitude, how far and how often the eyes wander, and
// whether ambient mischief may run at all.

/// Where the figure looks for a moment, in the stage's own
/// vocabulary. Points are rig-space gaze targets; the rig's gaze
/// channel clamps and lags them exactly as it does a finger.
enum MolibooLifeGlance: Equatable, Sendable {
    /// The need bubble, up by the figure's head.
    case needBubble
    /// The Full ring on the facts sheet below the stage.
    case fullRing
    /// The care control the person just tapped.
    case careControl
    /// Back at the person.
    case user

    var point: MolibooRigPoint {
        switch self {
        case .needBubble: return MolibooRigPoint(x: 0.62, y: -0.5)
        case .fullRing: return MolibooRigPoint(x: 0.1, y: 0.62)
        case .careControl: return MolibooRigPoint(x: 0, y: 0.55)
        case .user: return MolibooRigPoint(x: 0, y: 0)
        }
    }
}

/// The driver's state in the mascot vocabulary, for surfaces that
/// draw the registry figure (`MolibooAnimatedFigure`): the same
/// life, a second renderer, never a second opinion about the mood.
/// `token` changes whenever the drawn state changes discretely.
struct MolibooFigureDrive: Equatable, Sendable {
    var mood: MascotMood
    var token: Int
}

/// One computed stage frame: the plan, the evaluated rig frame and
/// the sprite pose, all from the driver's single state.
struct MolibooLifeScene {
    var plan: AliveMolibooPlan
    var frame: MolibooRigFrame
    var centreFraction: Double
    var gaze: MolibooRigPoint
    var sprite: (look: MolibooSpriteLook, pose: MolibooSpritePose, items: [String])?
    /// What is actually drawn, in words. A standing sprite reaction
    /// names itself, so VoiceOver hears Dancing or Waking up rather
    /// than the resting plan underneath it.
    var statusLabel: String
    /// Effects actually drawn: a standing reaction, or the real
    /// milestone's own celebration sparkles.
    var effectState: MolibooSpriteState?
    var effectStartedAt: Date
    var effectUntil: Date?
}

@MainActor
@Observable
final class MolibooLifeDriver {
    // MARK: - Configuration (fixed for the life of the stage)

    let rig: MolibooRig
    var style: AliveMolibooFigureStyle
    let basePersonality: MolibooRigPersonality
    let clipNames: [String: String]
    let words: AliveMolibooLocomotionWords
    let compact: Bool

    // MARK: - Inputs (pushed by the owning view whenever they change)

    var signal: AliveMolibooSignal = .none
    var focusOrDND = false
    var dozing = false
    var restingExpression: AliveMolibooExpression = .smile
    var externalGaze: Double?
    var teasing: AliveMolibooTeasing = .gentle
    var reduceMotion = false
    var lowPower = false
    var sceneActive = true
    var ambientLife = true
    var outfit: ResidentOutfit = .bare
    var mode: MolibooMode = .companion

    // MARK: - Side-effect handlers (installed by the owning view)
    //
    // Sound stays the view's business: it owns the voice and resolves
    // the session's sound fences. The driver only ever asks.

    @ObservationIgnored var soundHandler: (MolibooVoiceCue, MolibooSoundOrigin, Double) -> Void = { _, _, _ in }
    @ObservationIgnored var reactionHandler: ((String, Double) -> Void)?
    @ObservationIgnored var hapticHandler: () -> Void = {}

    // MARK: - Life state

    private(set) var movement: AliveMolibooMovement = .rest
    /// Only ever drawn while `expressionUntil` is still ahead; nil (as
    /// on appear) means the resting face, or sleepy when dozing.
    private(set) var expression: AliveMolibooExpression = .neutral
    private(set) var movementStartedAt = Date()
    private(set) var expressionStartedAt = Date()
    private(set) var expressionUntil: Date?
    private(set) var journey = AliveMolibooTravel()
    private(set) var facing: Double = 1
    private var gazeFrom = MolibooRigPoint(x: 0, y: 0)
    private var gazeTo = MolibooRigPoint(x: 0, y: 0)
    private var gazeChangedAt = Date()
    /// Touch springs as an event list, not a single slot: a second
    /// poke inside the first's settle adds its impulse instead of
    /// erasing it. Stepped deterministically, bounded to 2.5 seconds.
    private var impulseEvents: [(at: Date, impulses: [String: Double])] = []
    private var tickleBurst = 0
    private(set) var lastTickleAt: Date?
    /// Unanswered ambient teases this visit. Any real interaction
    /// resets it; the policy only ever stops, never escalates.
    private(set) var ignoredTeases = 0
    /// Ambient life yields to the person: no beat starts within a few
    /// seconds of a tap, a care reaction or a bounce.
    private(set) var lastInteractionAt: Date?
    /// Where the ambient cycle has got to this visit. State, not a
    /// loop local, so a fence change restarting the task continues
    /// the cycle instead of replaying the greeting jump every time.
    private(set) var ambientIndex = 0
    /// Sprite touch reaction: rig springs never reached the sprite,
    /// so a poke was invisible there. Real signals and dozing outrank it.
    private(set) var spriteReaction: MolibooSpriteState?
    private(set) var spriteReactionStartedAt = Date()
    private(set) var spriteReactionUntil: Date?

    // Slice 2 mechanics: poke escalation, glances, need bookkeeping.
    private var pokeStreak = 0
    private var lastPokeAt: Date?
    private var pokeCooldownUntil = Date.distantPast
    private var glanceSteps: [(target: MolibooLifeGlance, start: Date, hold: Double)] = []
    private var lastNotedNeed: MolibooNeed?
    private var lastNeedGlanceAt: Date?
    private(set) var driveToken = 0

    init(rig: MolibooRig, style: AliveMolibooFigureStyle,
         personality: MolibooRigPersonality, clipNames: [String: String],
         words: AliveMolibooLocomotionWords, compact: Bool) {
        self.rig = rig
        self.style = style
        self.basePersonality = personality
        self.clipNames = clipNames
        self.words = words
        self.compact = compact
    }

    // MARK: - Posture and personality

    /// How the current mode holds the body. Companion is the neutral
    /// posture; Planner is upright and contained, Coach alert, Focus
    /// still — the same leans `MolibooModeEffects` describes in words,
    /// applied to tempo, amplitude, gaze and mischief here.
    struct Posture {
        var tempo: Double
        var amplitude: Double
        var saccadePace: Double
        var saccadeRange: Double
        var mischief: Double
    }

    var posture: Posture {
        switch mode {
        case .companion: return Posture(tempo: 1, amplitude: 1, saccadePace: 1, saccadeRange: 1, mischief: 1)
        case .planner: return Posture(tempo: 0.92, amplitude: 0.85, saccadePace: 0.8, saccadeRange: 0.8, mischief: 0.4)
        case .coach: return Posture(tempo: 1.08, amplitude: 1.05, saccadePace: 1.25, saccadeRange: 1.15, mischief: 0.7)
        case .focus: return Posture(tempo: 0.85, amplitude: 0.6, saccadePace: 0.45, saccadeRange: 0.35, mischief: 0)
        }
    }

    /// The DNA personality as the current posture wears it, re-clamped
    /// to the A1 bounds so a posture can lean, never break, the rig.
    var personality: MolibooRigPersonality {
        var patch = basePersonality.patch
        patch.tempo = (patch.tempo ?? 1) * posture.tempo
        patch.amplitude = (patch.amplitude ?? 1) * posture.amplitude
        patch.mischief = (patch.mischief ?? 0.3) * posture.mischief
        return patch.clamped
    }

    /// The same life in the mascot vocabulary, for the sprite-figure
    /// surfaces. Dozing outranks expression, a jump reads excited;
    /// everything else is the expression the rig is wearing.
    var figureDrive: MolibooFigureDrive {
        let mood: MascotMood
        if dozing { mood = .sleepy }
        else if movement == .jump { mood = .excited }
        else {
            switch expression {
            case .neutral: mood = .idle
            case .smile: mood = .happy
            case .laugh: mood = .laughing
            case .tease: mood = .tease
            case .shy: mood = .shy
            case .sleepy: mood = .sleepy
            case .proud: mood = .proud
            }
        }
        return MolibooFigureDrive(mood: mood, token: driveToken)
    }

    var journeyTarget: Double { journey.targetFraction }

    // MARK: - Policy plumbing

    private func sound(_ cue: MolibooVoiceCue, _ origin: MolibooSoundOrigin,
                       travelSeconds: Double = 0) {
        soundHandler(cue, origin, travelSeconds)
    }

    /// The one context every plan and scheduler decision here reads,
    /// so a fence can never be honoured in one place and missed in
    /// another. Teasing and the ignored count included.
    private func behaviourContext(movement: AliveMolibooMovement,
                                  expression: AliveMolibooExpression) -> AliveMolibooContext {
        AliveMolibooContext(
            movement: movement, expression: expression, signal: signal,
            teasing: teasing, ignoredTeases: ignoredTeases, focusOrDND: focusOrDND,
            reduceMotion: reduceMotion, lowPower: lowPower, words: words)
    }

    /// Whether the behaviour plan would let this figure roam right now.
    /// Asked of the plan itself (as a walk, a travelling
    /// movement), so a real signal, Reduce Motion, Low Power, or any
    /// fence the plan gains later all answer here in one place.
    var roamingPermitted: Bool {
        !dozing && AliveMolibooBehaviour.plan(
            behaviourContext(movement: .walk, expression: restingExpression)).allowsRoaming
    }

    var spriteCapable: Bool {
        guard let identity = style.identity else { return false }
        return MolibooSpriteOutfit.resolve(outfit, family: identity.family) != nil
    }

    // MARK: - Input events (called by the owning view's onChange)

    func signalChanged(from old: AliveMolibooSignal, to new: AliveMolibooSignal) {
        movementStartedAt = Date()
        expressionStartedAt = Date()
        spriteReaction = nil; spriteReactionUntil = nil
        // A real milestone celebrates once while its signal stands;
        // when it clears, the celebration settles into pride — the
        // drawn proud face, worn briefly, never looped.
        if case .milestone = old, old.isReal, !new.isReal {
            show(.proud, for: 1.8)
        }
    }

    func roamingPermissionChanged(to permitted: Bool) {
        // Disabling the controls never stopped a journey already
        // started. The moment the plan forbids roaming — quiet
        // hours, work, blocked, a milestone, Reduce Motion or Low
        // Power — settle at the fraction reached, so the figure
        // cannot keep sliding to a target it is no longer allowed
        // to travel to.
        if !permitted { settle() }
    }

    func dozingChanged(was: Bool) {
        if dozing { settle(); spriteReaction = nil; spriteReactionUntil = nil; sound(.sleep, .ambient) }
        else if was, compact, !signal.isReal, !focusOrDND { react(.wakeStretch) }
    }

    func focusChanged(to fenced: Bool) {
        // The plan fences only teasing for Focus/DND, so roaming
        // still reads permitted and the handler above never fires:
        // switching to Focus on the mode rail must stop a journey
        // already started here, not only in the ambient task.
        if fenced { settle(); expressionUntil = nil }
    }

    func transientChanged(to reaction: AliveMolibooExpression?) {
        // The World's real reaction, worn by the rig instead of
        // discarded. The plan still fences it (quiet, work and a
        // milestone outrank it; Reduce Motion holds it as a pose).
        guard compact, let reaction else { return }
        lastInteractionAt = Date()
        show(reaction, for: 2.5)
    }

    func careChanged(to care: AliveMolibooCareReaction?) {
        guard compact, !dozing, !signal.isReal, let care else { return }
        lastInteractionAt = Date(); ignoredTeases = 0; settle()
        switch care.kind {
        case .dance: react(.dance, cycles: 2, origin: .care)
        case .feed: react(.munch, origin: .care)
        case .cuddle: react(.nuzzle, origin: .care)
        case .bath: react(.bathBubbles, origin: .care)
        case .wave: react(.wave, origin: .care)
        case .celebrate: react(.celebrate, origin: .care)
        }
    }

    func bounceChanged() {
        guard compact, !dozing, !signal.isReal else { return }
        lastInteractionAt = Date()
        ignoredTeases = 0
        startJump(origin: .direct)
    }

    // MARK: - Glances and needs

    /// Look at a named place for a moment: the care control just
    /// tapped, the person, the bubble. One step, starting now; any
    /// pending need sequence is replaced.
    func glance(_ target: MolibooLifeGlance) {
        glanceSteps = [(target, Date(), 1.3)]
    }

    /// The World's top need changed. A need appearing draws the
    /// eyes: at the bubble that names it — and for hunger, first at
    /// the Full ring on the sheet below, then back at the person.
    /// Never a guilt face: the face stays whatever the emotion
    /// contract derived; only the gaze moves. Repeated notes of the
    /// same standing need (the World's speech bubble hides and
    /// re-shows the need bubble as it talks) do not re-fire.
    func noteNeed(_ need: MolibooNeed?) {
        guard let need else { lastNotedNeed = nil; return }
        let changed = need != lastNotedNeed
        lastNotedNeed = need
        let now = Date()
        if let lastNeedGlanceAt {
            let since = now.timeIntervalSince(lastNeedGlanceAt)
            if since < 3 || (!changed && since < 8) { return }
        }
        guard !dozing, !focusOrDND, !reduceMotion, sceneActive else { return }
        lastNeedGlanceAt = now
        if need == .hungry {
            glanceSteps = [(.fullRing, now, 1.15),
                           (.user, now.addingTimeInterval(1.35), 0.9)]
        } else {
            glanceSteps = [(.needBubble, now, 1.25)]
        }
    }

    /// The active glance step's gaze at a date, easing in over the
    /// gaze lag and back out to the fallback channel at its end.
    private func glanceGaze(at date: Date, fallback: MolibooRigPoint) -> MolibooRigPoint? {
        // Latest step wins where a sequence's steps overlap (the
        // hungry sequence's look back at the person starts while the
        // Full-ring glance is still easing out).
        for step in glanceSteps.reversed() {
            let end = step.start.addingTimeInterval(step.hold)
            if date >= step.start, date <= end {
                let progress = min(1, max(0, date.timeIntervalSince(step.start)
                    / max(personality.gazeLag * 1.5, 0.05)))
                let eased = 1 - pow(1 - progress, 2)
                let to = step.target.point
                return MolibooRigPoint(x: fallback.x + (to.x - fallback.x) * eased,
                                       y: fallback.y + (to.y - fallback.y) * eased)
            }
            if date > end, date <= end.addingTimeInterval(0.4) {
                let progress = min(1, max(0, date.timeIntervalSince(end) / 0.4))
                let eased = progress * progress
                let to = step.target.point
                return MolibooRigPoint(x: to.x + (fallback.x - to.x) * eased,
                                       y: to.y + (fallback.y - to.y) * eased)
            }
        }
        return nil
    }

    // MARK: - Scene computation

    func scene(at date: Date) -> MolibooLifeScene {
        let centre = journey.fraction(at: date)
        var effectiveMovement = movement
        if (movement == .walk || movement == .run), !journey.isTravelling(at: date) {
            effectiveMovement = .rest
        }
        if movement == .jump, date.timeIntervalSince(movementStartedAt) > 0.85 {
            effectiveMovement = .rest
        }
        let effectiveExpression = AliveMolibooBehaviour.effectiveExpression(
            shown: expression, until: expressionUntil, at: date,
            dozing: dozing, resting: restingExpression)
        let plan = AliveMolibooBehaviour.plan(
            behaviourContext(movement: dozing ? .rest : effectiveMovement,
                             expression: effectiveExpression))

        // The plan speaks one vocabulary; this family answers in its own
        // clips. A clip the rig does not carry is dropped by the
        // evaluator, never faked with another body's motion.
        func mapped(_ item: MolibooRigPlaying) -> MolibooRigPlaying {
            MolibooRigPlaying(clip: clipNames[item.clip] ?? item.clip,
                              time: item.time, weight: item.weight)
        }
        let playing: [MolibooRigPlaying]
        if plan.isStill {
            playing = plan.playing(at: 0).map(mapped)
        } else {
            playing = plan.clipIDs.enumerated().map { index, clip in
                var time = date.timeIntervalSince(
                    index == 0 ? movementStartedAt : expressionStartedAt)
                if index == 0, effectiveMovement == .rest, clip == "idle" {
                    // Breath (Slice 2): the family's own idle loop,
                    // retimed to a ~4 second breath at neutral tempo
                    // and personality-paced around it — the period is
                    // 4s / tempo, so a lively being breathes faster
                    // than a calm one, in its own body's drawings.
                    let duration = rig.clips?.first {
                        $0.id == (clipNames["idle"] ?? "idle") }?.duration ?? 0
                    if duration > 0 { time *= duration / 4 * personality.tempo }
                }
                return mapped(MolibooRigPlaying(clip: clip, time: time))
            }
        }
        // Gaze precedence: the composer (the World's gaze at 1) wins
        // outright — looking down at the work is deliberate. Below
        // that, an active glance (the need bubble, the care control
        // just tapped) outranks the World's drift and a stale finger;
        // then the World's gaze where it exists; then this stage's
        // own touch gaze while it is fresh; then the idle saccades.
        // Every channel is clamped and lagged by the rig's gaze.
        let external = externalGaze.map {
            MolibooRigPoint(x: min(1, max(-1, $0)) * facing, y: $0 >= 1 ? 0.45 : 0)
        }
        let touchFresh = date.timeIntervalSince(gazeChangedAt) < 3.5
        let lower = external ?? (touchFresh || !saccadesAllowed(at: date)
            ? touchGaze(at: date) : saccadeGaze(at: date))
        let gaze = (externalGaze ?? 0) >= 1 ? lower
            : (glanceGaze(at: date, fallback: lower) ?? lower)
        let frame = MolibooRigEvaluator.evaluate(rig, input: MolibooRigInput(
            playing: playing,
            personality: personality.patch,
            gaze: reduceMotion ? nil : gaze,
            blink: AliveMolibooBehaviour.blink(
                at: date.timeIntervalSinceReferenceDate,
                interval: personality.blinkInterval,
                enabled: !reduceMotion && signal != .quietHours),
            springOffsets: reduceMotion ? [:] : springOffsets(
                at: date,
                idleSprings: effectiveMovement == .rest && !dozing && !signal.isReal)))
        let sprite = spriteScene(plan: plan, gaze: gaze, at: date)
        let reactionStanding = sprite != nil && !signal.isReal && !dozing
            && (spriteReactionUntil.map { $0 > date } ?? false)
        let drawn = reactionStanding ? spriteReaction.map {
            MolibooLife.chained($0, elapsed: max(0, date.timeIntervalSince(spriteReactionStartedAt)),
                                tempo: personality.tempo, lowPower: lowPower).state
        } : nil
        let milestone = MolibooLife.milestoneEffect(
            signal: signal, dozing: dozing,
            elapsed: date.timeIntervalSince(expressionStartedAt))
        return MolibooLifeScene(plan: plan, frame: frame, centreFraction: centre, gaze: gaze,
                     sprite: sprite, statusLabel: drawn?.label ?? plan.statusLabel,
                     effectState: milestone ?? (signal.isReal || dozing ? nil
                         : MolibooLife.drawnReaction(drawn ?? spriteReaction,
                                                     spriteCapable: sprite != nil)),
                     effectStartedAt: milestone != nil ? expressionStartedAt : spriteReactionStartedAt,
                     effectUntil: milestone != nil
                         ? expressionStartedAt.addingTimeInterval(1.7) : spriteReactionUntil)
    }

    /// Clean sprite for a DNA v2 being, dressed or bare.
    /// MolibooSpriteOutfit is the no-drop gate: if any equipped piece is
    /// unknown, wrong-slot, art-pruned or family-impossible on the sprite
    /// body (an orb's lantern — fins, no paw), the whole being keeps the
    /// old rig rather than showing a partial outfit. v1 keeps the rig:
    /// changing a born being's look is Andrei's call.
    private func spriteScene(plan: AliveMolibooPlan, gaze: MolibooRigPoint,
                             at date: Date)
        -> (look: MolibooSpriteLook, pose: MolibooSpritePose, items: [String])? {
        guard let identity = style.identity,
              let items = MolibooSpriteOutfit.resolve(outfit, family: identity.family)
        else { return nil }
        let look = MolibooSpriteAdapter.look(identity)
        if let spriteReaction, let spriteReactionUntil, spriteReactionUntil > date,
           !signal.isReal, !dozing {
            let chained = MolibooLife.chained(
                spriteReaction,
                elapsed: max(0, date.timeIntervalSince(spriteReactionStartedAt)),
                tempo: personality.tempo, lowPower: lowPower)
            let still = plan.isStill || reduceMotion
                || (lowPower && [.dance, .celebrate, .shakeDry, .wakeStretch].contains(chained.state))
            return (look, MolibooSpriteClips.pose(
                state: chained.state, family: look.family,
                at: chained.elapsed,
                facing: facing, tempo: personality.tempo,
                reduceMotion: still, lowPower: lowPower), items)
        }
        // Milestone timing lives in the adapter, behind the same
        // real-signal and dozing fences as every other state.
        let state = MolibooSpriteAdapter.stageState(
            plan: plan, signal: signal, dozing: dozing,
            milestoneElapsed: date.timeIntervalSince(expressionStartedAt))
        if state == .idle, !reduceMotion, hypot(gaze.x, gaze.y) > 0.45,
           let degrees = MolibooSpriteClips.lookDegrees(dx: gaze.x, dy: gaze.y) {
            var pose = MolibooSpriteClips.look(degrees: degrees, family: look.family)
            pose.facing = facing; pose.tiltDeg *= facing
            return (look, pose, items)
        }
        let started = [.run, .jump].contains(state) ? movementStartedAt : expressionStartedAt
        // The sprite's breath retimes with the rig's (Slice 2): its
        // idle loop stretched to the same ~4s / tempo period, so the
        // two renderers breathe together.
        let breathScale = MolibooSpriteClips.clip(.idle).duration / 4
        var pose = MolibooSpriteClips.pose(
            state: state, family: look.family,
            at: max(0, date.timeIntervalSince(state == .idle ? movementStartedAt : started))
                * (state == .idle ? breathScale : 1),
            facing: facing,
            tempo: personality.tempo * (plan.clipIDs.first == "walk" ? 0.72 : 1),
            blink: AliveMolibooBehaviour.blink(
                at: date.timeIntervalSinceReferenceDate,
                interval: personality.blinkInterval,
                enabled: !reduceMotion && signal != .quietHours) > 0.5,
            reduceMotion: plan.isStill, lowPower: lowPower)
        if plan.clipIDs.contains("shy") { pose.gazeY = 0.7; pose.tiltDeg += 3 * facing }
        return (look, pose, items)
    }

    /// The touch channel: a finger's gaze target, eased over the
    /// personality's gaze lag. (The stage's original smoothed gaze.)
    private func touchGaze(at date: Date) -> MolibooRigPoint {
        let lag = personality.gazeLag
        let progress = min(1, max(0, date.timeIntervalSince(gazeChangedAt) / max(lag, 0.01)))
        let eased = 1 - pow(1 - progress, 2)
        return MolibooRigPoint(x: gazeFrom.x + (gazeTo.x - gazeFrom.x) * eased,
                               y: gazeFrom.y + (gazeTo.y - gazeFrom.y) * eased)
    }

    private var saccadesAllowedNow: Bool {
        compact && sceneActive && !dozing && !reduceMotion
    }

    private func saccadesAllowed(at date: Date) -> Bool {
        saccadesAllowedNow && movement == .rest && !journey.isTravelling(at: date)
    }

    /// Idle gaze saccades (Slice 2): a new resting gaze every 3–7
    /// seconds — the interval is the personality's blink pace
    /// stretched, divided by the posture's pace — eased over the
    /// gaze lag like every other gaze move. A pure function of time,
    /// seeded per slot, so rendering never mutates state and every
    /// surface sampling the same instant agrees.
    private func saccadeGaze(at date: Date) -> MolibooRigPoint {
        let interval = min(7, max(3, personality.blinkInterval * 1.35)) / posture.saccadePace
        let t = date.timeIntervalSinceReferenceDate
        let slot = (t / interval).rounded(.down)
        let into = t - slot * interval
        let from = saccadeTarget(slot: slot - 1)
        let to = saccadeTarget(slot: slot)
        let progress = min(1, max(0, into / max(personality.gazeLag * 2.2, 0.05)))
        let eased = 1 - pow(1 - progress, 2)
        return MolibooRigPoint(x: from.x + (to.x - from.x) * eased,
                               y: from.y + (to.y - from.y) * eased)
    }

    private func saccadeTarget(slot: Double) -> MolibooRigPoint {
        func hash(_ n: Double) -> Double {
            let x = sin(n * 127.1 + 311.7) * 43758.5453
            return x - x.rounded(.down)
        }
        let range = 0.55 * posture.saccadeRange
        return MolibooRigPoint(x: (hash(slot) * 2 - 1) * range,
                               y: (hash(slot + 4096) * 2 - 1) * range * 0.6)
    }

    /// Springs from the touch impulse events plus, at rest, the
    /// weight shift: a small alternating squash impulse on a slow
    /// personality-paced schedule, so a standing being is never a
    /// statue between beats. Stepped deterministically from the
    /// events so rendering never mutates state. Bounded to 2.5s.
    private func springOffsets(at date: Date, idleSprings: Bool) -> [String: Double] {
        var events = impulseEvents.filter {
            $0.at <= date && date.timeIntervalSince($0.at) < 2.5
        }
        if idleSprings {
            let interval = 8.0 / personality.tempo
            let t = date.timeIntervalSinceReferenceDate
            let first = Int(((t - 2.5) / interval).rounded(.down))
            let last = Int((t / interval).rounded(.down))
            if last >= first {
                for k in first...last {
                    let sign = k % 2 == 0 ? 1.0 : -1.0
                    events.append((at: Date(timeIntervalSinceReferenceDate: Double(k) * interval),
                                   impulses: ["bodySquash": 0.55 * sign * posture.amplitude,
                                              "faceLag": -2.5 * sign]))
                }
            }
        }
        guard !events.isEmpty else { return [:] }
        events.sort { $0.at < $1.at }
        var state: [String: MolibooRigEvaluator.SpringState] = [:]
        var offsets: [String: Double] = [:]
        var pending = events
        var cursor = events[0].at
        while cursor < date {
            let step = min(1.0 / 60, date.timeIntervalSince(cursor))
            if step <= 0 { break }
            var impulses: [String: Double] = [:]
            while let head = pending.first, head.at <= cursor.addingTimeInterval(step) {
                for (channel, value) in head.impulses {
                    impulses[channel, default: 0] += value
                }
                pending.removeFirst()
            }
            let result = MolibooRigEvaluator.stepSprings(
                rig, state: state, dt: step, impulses: impulses)
            state = result.state
            offsets = result.offsets
            cursor = cursor.addingTimeInterval(step)
        }
        return offsets
    }

    // MARK: - Ambient life (compact World stage)

    /// Plays the pure scheduler's cycle while the World stage is on
    /// screen, under exactly the fences this task was keyed on. Any
    /// fence change — a saved Focus arriving after load, the mode
    /// rail, DND, dozing, a real signal, Reduce Motion, Low Power,
    /// teasing, the resting emotion, the scene — cancels this loop
    /// and starts one holding the current value, so no beat is ever
    /// decided from a captured earlier body. Fenced, the task settles
    /// the figure where it stands, drops any beat face still showing,
    /// and ends: clearing the fence changes the identity, and that is
    /// what starts life again. A beat never interrupts the person:
    /// taps and care reactions hold the cycle for a few seconds.
    func runAmbient(fences: AliveMolibooAmbientFences) async {
        guard fences.compact else { return }
        #if DEBUG
        // The same hook that silences the World's launch wake, so UI
        // snapshots never race the greeting jump.
        if ProcessInfo.processInfo.arguments.contains("-MOLWorldNoLaunchWake") { return }
        #endif
        guard fences.allowsAmbient else {
            settle()
            expressionUntil = nil
            return
        }
        while !Task.isCancelled {
            if let lastInteractionAt, Date().timeIntervalSince(lastInteractionAt) < 4 {
                try? await Task.sleep(for: .seconds(0.5))
                continue
            }
            // A reaction face still showing is not ours to paint over,
            // even when its arrival is what restarted this task.
            if let expressionUntil, expressionUntil > Date() {
                try? await Task.sleep(for: .seconds(0.25))
                continue
            }
            guard !Task.isCancelled, let rawBeat = AliveMolibooAmbientScheduler.beat(
                index: ambientIndex,
                context: fences.context(ignoredTeases: ignoredTeases),
                dozing: fences.dozing) else { return }
            // Focus posture is still (Slice 2): the mode's mischief
            // budget is zero, so a tease beat becomes a smiling pause —
            // the scheduler's own fences are untouched.
            var beat = rawBeat
            if posture.mischief == 0, beat.expression == .tease {
                beat.expression = .smile
            }
            let beatStartedAt = Date()
            // Q13: one wave, on the first beat of the visit only.
            // ambientIndex is visit state, so a fence restart or a
            // later cycle can never replay it, and allowsAmbient has
            // already fenced Focus/DND, dozing, real signals, Reduce
            // Motion and Low Power. A sleepy or shy resting face keeps
            // its subdued greeting rather than performing cheer.
            if ambientIndex == 0, spriteCapable {
                settle()
                if [.sleepy, .shy, .neutral].contains(fences.restingExpression) {
                    // Subdued means subdued: the old code skipped the
                    // smile but still waved, so a tired or lonely
                    // being performed cheer on open. Play the
                    // scheduler's own quiet beat instead.
                    applyAmbient(beat)
                } else {
                    show(.smile, for: beat.expressionSeconds)
                    react(.wave, sound: false)   // never a sound on load
                }
            } else if let flourish = MolibooLife.flourish(index: ambientIndex, beat: beat,
                                                          spriteCapable: spriteCapable) {
                settle()
                show(beat.expression, for: beat.expressionSeconds)
                react(flourish, origin: .ambient)
            } else {
                applyAmbient(beat)
            }
            ambientIndex += 1
            do { try await Task.sleep(for: .seconds(beat.holdSeconds)) }
            catch { return } // Cancelled: the next fences own the stage.
            // A tease nobody answered counts once, after it has been
            // seen. Gentle then stops teasing this visit; any tap or
            // care reaction resets the count. The SHOWN beat counts:
            // a tease the Focus posture substituted away was never
            // shown, so it can never be "ignored".
            if beat.expression == .tease,
               lastInteractionAt.map({ $0 <= beatStartedAt }) ?? true {
                ignoredTeases += 1
            }
        }
    }

    private func applyAmbient(_ beat: AliveMolibooAmbientBeat) {
        switch beat.movement {
        case .walk, .run:
            if let target = beat.targetFraction {
                travel(toFraction: target, fast: beat.movement == .run,
                       duration: beat.travelSeconds, origin: .ambient)
            }
        case .jump:
            startJump(origin: .ambient, laughing: beat.expression == .laugh)
        case .rest:
            settle()
            if beat.expression == .tease { sound(.tease, .ambient) }
        }
        show(beat.expression, for: beat.expressionSeconds)
    }

    // MARK: - Touch

    func noteInteraction() {
        lastInteractionAt = Date()
        ignoredTeases = 0
    }

    /// Point the touch gaze at a rig-space target (the view converts
    /// the finger's stage point). The current eased gaze becomes the
    /// origin, so a new target never snaps.
    func look(to target: MolibooRigPoint) {
        gazeFrom = touchGaze(at: Date())
        gazeTo = target
        gazeChangedAt = Date()
    }

    /// A poke answers from the part actually touched, with the
    /// planner's response — plus Slice 2's escalation and cooldown:
    /// a poke after a long quiet startles (a bigger spring, then the
    /// same settle), a quick second poke laughs, and a third inside
    /// the window starts a short cooldown where pokes only draw a
    /// glance and a shy half-answer. Kindness, like the tickle's:
    /// more of the same never gets louder for long.
    func poke(region: String) {
        guard let base = AliveMolibooBehaviour.poke(region: region) else { return }
        let now = Date()
        noteInteraction()
        hapticHandler()
        let startled = lastPokeAt.map { now.timeIntervalSince($0) > 15 } ?? true
        if let lastPokeAt, now.timeIntervalSince(lastPokeAt) < 1.4 {
            pokeStreak += 1
        } else {
            pokeStreak = 1
        }
        lastPokeAt = now
        guard now >= pokeCooldownUntil else {
            apply(AliveMolibooBehaviour.TouchResponse(
                expression: .shy, impulses: ["bodySquash": -0.5]), for: 0.8)
            return
        }
        if pokeStreak >= 3 {
            pokeStreak = 0
            pokeCooldownUntil = now.addingTimeInterval(2.5)
            apply(AliveMolibooBehaviour.TouchResponse(
                expression: .shy, impulses: ["bodySquash": -0.5]), for: 0.8)
            return
        }
        var response = base
        if startled {
            response.impulses = response.impulses.mapValues { $0 * 1.5 }
        }
        if pokeStreak == 2 { response.expression = .laugh }
        apply(response, for: 1.0)
        react(region == "head" ? .pokeHead : region == "belly" ? .pokeBelly : .pokeFeet)
    }

    /// One tickle contact. The burst bookkeeping is the planner's
    /// kindness curve: laughter escalates, the fourth is shy and
    /// still. The drag gesture throttles its own calls.
    func tickle() {
        let now = Date()
        if let lastTickleAt, now.timeIntervalSince(lastTickleAt) > 2.5 { tickleBurst = 0 }
        tickleBurst += 1
        lastTickleAt = now
        noteInteraction()
        hapticHandler()
        apply(AliveMolibooBehaviour.tickle(burstCount: tickleBurst), for: 1.2)
        if tickleBurst < 4 { react(.tickle) } else { spriteReaction = nil; spriteReactionUntil = nil }
    }

    func react(_ state: MolibooSpriteState, cycles: Double = 1,
               origin: MolibooSoundOrigin = .direct, sound audible: Bool = true) {
        // No sprite figure, no sprite-only reaction: never a spin
        // sound or sparkles around a rig that is standing still.
        guard MolibooLife.mayReact(state, spriteCapable: spriteCapable) else { return }
        spriteReaction = state
        spriteReactionStartedAt = Date()
        // The window is the clip's real wall-clock length at this
        // Moliboo's tempo (and Low Power stretch), plus a breath of
        // the final drawing — never a fixed guess that cuts a slow
        // being off mid-gesture. Reduce Motion holds the still pose
        // for the same readable span.
        let span = MolibooLife.reactionSpan(state, cycles: cycles, tempo: personality.tempo,
                                            lowPower: lowPower) + 0.15
        spriteReactionUntil = Date().addingTimeInterval(span)
        driveToken += 1
        if spriteCapable { reactionHandler?(state.label, span) }
        if audible, let cue = MolibooLife.cue(for: state) { sound(cue, origin) }
    }

    func apply(_ response: AliveMolibooBehaviour.TouchResponse, for seconds: Double) {
        expression = response.expression
        expressionStartedAt = Date()
        expressionUntil = Date().addingTimeInterval(seconds)
        let now = Date()
        impulseEvents.append((at: now, impulses: response.impulses))
        impulseEvents.removeAll { now.timeIntervalSince($0.at) > 3 }
        if impulseEvents.count > 8 { impulseEvents.removeFirst(impulseEvents.count - 8) }
        driveToken += 1
    }

    // MARK: - Movement

    func travel(toFraction destination: Double, fast: Bool?, duration: Double? = nil,
                origin: MolibooSoundOrigin = .direct) {
        // The plan decides, not the caller: no control, gesture or
        // ambient beat can start a journey the plan forbids.
        guard roamingPermitted else { return }
        let now = Date()
        let start = journey.fraction(at: now)
        // Compact travel stays inside the scheduler's bounds, clear of
        // the canvas edges and the World's mode rail; the full stage
        // is the figure's own room.
        let bounds = compact ? AliveMolibooAmbientScheduler.stageBounds : 0.18...0.82
        let target = min(bounds.upperBound, max(bounds.lowerBound, destination))
        let distance = abs(target - start)
        guard distance > 0.02 else { return }
        let running = fast ?? (distance > 0.38)
        facing = target >= start ? 1 : -1
        let span = duration ?? distance / (running ? 0.42 : 0.18)
        journey.begin(toFraction: target, at: now, duration: span)
        movementStartedAt = now
        movement = running ? .run : .walk
        driveToken += 1
        sound(running ? .run : .walk, origin, travelSeconds: span)
    }

    func startJump(origin: MolibooSoundOrigin, laughing: Bool = false) {
        settle()
        movement = .jump
        movementStartedAt = Date()
        driveToken += 1
        sound(laughing ? .laugh : .jump, origin)
    }

    func settle() {
        journey.settle(at: Date())
        movement = .rest
        movementStartedAt = Date()
        driveToken += 1
    }

    func show(_ newExpression: AliveMolibooExpression, for seconds: Double) {
        expression = newExpression
        expressionStartedAt = Date()
        expressionUntil = Date().addingTimeInterval(seconds)
        driveToken += 1
    }
}
