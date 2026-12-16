import SwiftUI

// Alive Moliboo A2 — one grounded blob, alive on an isolated stage.
//
// This is a proof component, not a resident. It is wired to nothing: no
// Genesis, no catalogue, no care, no memory, no account and no saved
// state, because A0 (Genesis-only resident authority) has not landed and
// a prototype must never pretend to be somebody's Personal Moliboo. The
// figure is the A1 grounded-blob family skeleton with original vector
// parts drawn here; it claims no character, and its form label is not a
// name. A Moliboo is born unnamed — the caller may inject the name the
// person chose, and without one this reads "Your Moliboo".
//
// Art said plainly: the A1 audit found eyes only in normal/happy/spiral,
// no brows, static ellipse feet and nub arms. The narrow eye, brows,
// open grin, paws and toed feet below are new original vector parts, not
// final character art; wink, proud, curious, surprised, thinking and
// focused faces still do not exist, so work is a still figure and a
// label rather than mimed typing. A human judges charm before any scale.
//
// Sleep, work and celebration have no buttons here on purpose: they
// exist only when a caller hands in a real `AliveMolibooSignal`.
//
// A3 (2026-12-12, Andrei: "DNA resident for everyone"): the same stage
// now carries the real Genesis resident, through
// `AliveMolibooResidentFigure` below. That is a family decision, never a
// costume change — no DNA body maps to the grounded prototype (puff/orb
// float, wisp glides, cub is eared and grounded, sprite is winged, per
// the A1 audit and `familyForDNA`), so each DNA family has its own rig
// and an unknown body keeps the honest static DNA figure rather than a
// substitute being. Palette, silhouette, eyes and bounded personality
// come from the server DNA; certificate and DNA are never written, care
// and memory are never read here, and a catalogue preview can never
// reach this view (it takes a Genesis companion, not a kind).

/// A bounded, derived palette (2026-12-13 art overhaul). DNA gives three
/// hex colours; shading needs more, and raw DNA can be pale, same-hue or
/// yellow-accented, so every role is derived with bounds: light is always
/// lighter than mid, dark always darker (a pale secondary cannot invert
/// the shading), the belly is a warm tint of the being itself and blush is
/// a bounded warm pink that reads on green, blue and violet alike. Values
/// stay in `MolibooRGB` so the bounds are unit-testable.
struct AliveMolibooPalette: Equatable, Sendable {
    var light: MolibooRGB
    var mid: MolibooRGB
    var dark: MolibooRGB
    var outline: MolibooRGB
    var accent: MolibooRGB
    var accentLight: MolibooRGB
    var accentDark: MolibooRGB
    var belly: MolibooRGB
    var blush: MolibooRGB
    var iris: MolibooRGB

    init(primary: MolibooRGB, secondary: MolibooRGB, accent: MolibooRGB) {
        let white = MolibooRGB(red: 1, green: 1, blue: 1)
        let ink = MolibooRGB(red: 0.07, green: 0.10, blue: 0.13)
        mid = primary
        light = primary.blended(toward: white, amount: 0.55)
        // Ink is not black: for very dark DNA (#23233F / #101020) it is
        // LIGHTER than the shade, so blending toward it inverted the
        // outline. Shade toward ink only while ink is actually darker.
        func shadow(_ colour: MolibooRGB, amount: Double) -> MolibooRGB {
            colour.blended(toward: ink.luminance < colour.luminance ? ink : MolibooRGB(red: 0, green: 0, blue: 0),
                           amount: amount)
        }
        dark = secondary.luminance < primary.luminance - 0.07
            ? secondary : shadow(primary, amount: 0.42)
        outline = shadow(dark, amount: 0.45)
        self.accent = accent
        accentLight = accent.blended(toward: white, amount: 0.5)
        accentDark = accent.blended(toward: MolibooRGB(red: 0.24, green: 0.14, blue: 0.04), amount: 0.35)
        belly = primary.blended(toward: MolibooRGB(red: 1, green: 0.98, blue: 0.92), amount: 0.78)
        blush = MolibooRGB(red: 1, green: 0.54, blue: 0.57)
        iris = dark.blended(toward: MolibooRGB(red: 0.08, green: 0.35, blue: 0.43), amount: 0.35)
    }
}

/// How one figure is coloured and proportioned. The prototype keeps its
/// teal; a resident wears exactly its DNA palette, derived with bounds.
struct AliveMolibooFigureStyle: Equatable {
    var palette = AliveMolibooPalette(
        primary: MolibooRGB(red: 0.30, green: 0.80, blue: 0.72),
        secondary: MolibooRGB(red: 0.08, green: 0.45, blue: 0.44),
        accent: MolibooRGB(red: 0.98, green: 0.55, blue: 0.45))
    var scaleX: Double = 1
    var scaleY: Double = 1
    var eyeSet = "round"
    /// Nil is the exact legacy v1 path.
    var identity: MolibooDNAV2Identity? = nil
}

/// One journey across the stage, as a value. Keeping it out of the view
/// means settling can be pinned by a test: when roaming stops being
/// permitted the figure stays exactly where it had got to, and no later
/// clock tick can slide it on toward the old target.
struct AliveMolibooTravel: Equatable, Sendable {
    private(set) var fromFraction = 0.5
    private(set) var targetFraction = 0.5
    private(set) var startedAt = Date(timeIntervalSinceReferenceDate: 0)
    private(set) var duration: Double = 0

    func isTravelling(at date: Date) -> Bool {
        duration > 0 && date.timeIntervalSince(startedAt) < duration
    }

    func fraction(at date: Date) -> Double {
        guard duration > 0 else { return targetFraction }
        let progress = min(1, max(0, date.timeIntervalSince(startedAt) / duration))
        // Ease the arrival so feet settle instead of stopping dead.
        let eased = progress < 0.85 ? progress : 0.85 + (1 - pow(1 - (progress - 0.85) / 0.15, 2)) * 0.15
        return fromFraction + (targetFraction - fromFraction) * eased
    }

    mutating func begin(toFraction target: Double, at date: Date, duration: Double) {
        fromFraction = fraction(at: date)
        targetFraction = target
        startedAt = date
        self.duration = duration
    }

    /// Stop here, not at the target and not back at the start.
    mutating func settle(at date: Date) {
        let here = fraction(at: date)
        fromFraction = here
        targetFraction = here
        startedAt = date
        duration = 0
    }
}

struct AliveMolibooStagePrototypeView: View {
    let rig: MolibooRig
    var providedName: String?
    var signal: AliveMolibooSignal
    /// Motion's fence only: what the plan, teasing and roaming read.
    var focusOrDND: Bool
    /// The full sound fence the owning surface's session resolved,
    /// unconfirmed included, kept apart from motion so an absent
    /// server answer quiets the voice without ever telling the
    /// figure a Focus state nobody confirmed. Unsupplied is
    /// unconfirmed, and unconfirmed is quiet.
    var soundFences: MolibooSoundFences
    var style = AliveMolibooFigureStyle()
    var personality = MolibooRigPersonality.neutral
    /// Plan clip id -> this family's clip id (walk -> glide, and so on).
    var clipNames: [String: String] = [:]
    var words = AliveMolibooLocomotionWords.grounded
    var formLabel = "Grounded blob · Alive prototype"
    /// Compact is the World stage figure alone: no card, no controls and
    /// no ground of its own (the World sky is the ground). It is alive
    /// there (2026-12-13): an ambient cycle, a smile to rest in, and
    /// taps that poke, tickle or send it across the stage, alongside
    /// the World's own ripple, speech and chat gestures. The full
    /// stage keeps the explicit controls.
    var compact = false
    var forceReduceMotion = false
    /// The expression to rest in when no beat or reaction is playing.
    /// The World maps its real emotion here; the default is the smile
    /// the stage figure had before the rig, never a neutral stare.
    var restingExpression: AliveMolibooExpression = .smile
    /// The World's gaze (-1...1: finger, composer, then idle drift),
    /// when a caller has one. Nil keeps this stage's own touch gaze.
    var externalGaze: Double?
    /// The World's idle machine says the companion is dozing: sleepy,
    /// no ambient life, no roaming.
    var dozing = false
    /// The World's transient reaction (care, a game, a feeling, a
    /// surprise), already mapped to a rig expression, or nil.
    var transientExpression: AliveMolibooExpression?
    /// The World's bounce counter. A change is a real reaction (care
    /// play/feed/dance, a game, a surprise) and plays the jump clip.
    var bounceToken = 0
    /// The last care action that really completed, typed. The sprite
    /// dances, munches, nuzzles or shakes dry for exactly that action;
    /// the rig keeps its expression and bounce.
    var careReaction: AliveMolibooCareReaction?
    /// Cosmetic wearables, an explicit value — the renderer never reads a store.
    var outfit: ResidentOutfit = .bare
    /// Wardrobe fitting turns ambient life off: it still idles and blinks,
    /// but never walks away or teases while someone is fitting a scarf.
    var ambientLife = true
    /// Reaction actually drawn, for a parent that owns the VoiceOver element.
    var onReaction: ((String, Double) -> Void)?
    /// This being's own derived voice, or nil for the prototype, which
    /// is nobody's Moliboo and stays silent.
    var voice: MolibooVoice?

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || forceReduceMotion }
    @Environment(\.scenePhase) private var scenePhase

    /// The person's option, kept on the device and purged with the
    /// account (AccountScopedDefaultsPurge). Never a DNA verdict.
    @AppStorage("moliboo.alive.teasing") private var teasingRaw = AliveMolibooTeasing.gentle.rawValue
    private var teasing: AliveMolibooTeasing { AliveMolibooTeasing(rawValue: teasingRaw) ?? .gentle }
    @State private var movement: AliveMolibooMovement = .rest
    /// Only ever drawn while `expressionUntil` is still ahead; nil (as
    /// on appear) means the resting face, or sleepy when dozing.
    @State private var expression: AliveMolibooExpression = .neutral
    @State private var movementStartedAt = Date()
    @State private var expressionStartedAt = Date()
    @State private var expressionUntil: Date?
    @State private var journey = AliveMolibooTravel()
    @State private var facing: Double = 1
    @State private var gazeFrom = MolibooRigPoint(x: 0, y: 0)
    @State private var gazeTo = MolibooRigPoint(x: 0, y: 0)
    @State private var gazeChangedAt = Date()
    @State private var impulseAt: Date?
    @State private var impulses: [String: Double] = [:]
    @State private var tickleBurst = 0
    @State private var lastTickleAt: Date?
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// Unanswered ambient teases this visit. Any real interaction
    /// resets it; the policy only ever stops, never escalates.
    @State private var ignoredTeases = 0
    /// Ambient life yields to the person: no beat starts within a few
    /// seconds of a tap, a care reaction or a bounce.
    @State private var lastInteractionAt: Date?
    /// Where the ambient cycle has got to this visit. State, not a
    /// loop local, so a fence change restarting the task continues
    /// the cycle instead of replaying the greeting jump every time.
    @State private var ambientIndex = 0
    /// Sprite touch reaction (2026-12-13): rig springs never reached the
    /// sprite, so a poke was invisible. Real signals and dozing outrank it.
    @State private var spriteReaction: MolibooSpriteState?
    @State private var spriteReactionStartedAt = Date()
    @State private var spriteReactionUntil: Date?

    init(rig: MolibooRig, providedName: String? = nil, signal: AliveMolibooSignal = .none,
         focusOrDND: Bool = false, soundFences: MolibooSoundFences = MolibooSoundFences(),
         style: AliveMolibooFigureStyle = AliveMolibooFigureStyle(),
         personality: MolibooRigPersonality = .neutral, clipNames: [String: String] = [:],
         words: AliveMolibooLocomotionWords = .grounded,
         formLabel: String = "Grounded blob · Alive prototype",
         compact: Bool = false, forceReduceMotion: Bool = false,
         restingExpression: AliveMolibooExpression = .smile,
         externalGaze: Double? = nil, dozing: Bool = false,
         transientExpression: AliveMolibooExpression? = nil, bounceToken: Int = 0,
         careReaction: AliveMolibooCareReaction? = nil, outfit: ResidentOutfit = .bare, ambientLife: Bool = true,
         onReaction: ((String, Double) -> Void)? = nil, voice: MolibooVoice? = nil) {
        self.rig = rig
        self.providedName = providedName
        self.signal = signal
        self.focusOrDND = focusOrDND
        self.soundFences = soundFences
        self.style = style
        self.personality = personality
        self.clipNames = clipNames
        self.words = words
        self.formLabel = formLabel
        self.compact = compact
        self.forceReduceMotion = forceReduceMotion
        self.restingExpression = restingExpression
        self.externalGaze = externalGaze
        self.dozing = dozing
        self.transientExpression = transientExpression
        self.bounceToken = bounceToken
        self.careReaction = careReaction
        self.outfit = outfit
        self.ambientLife = ambientLife
        self.onReaction = onReaction
        self.voice = voice
    }

    private var name: String { AliveMolibooNaming.displayName(provided: providedName) }

    /// The fences every sound from this stage is judged by: the
    /// surface session's full fence -- server Focus, Quiet Hours
    /// and unconfirmed -- with this stage's own conditions merged
    /// in, never a fence rebuilt from the motion values, which
    /// know nothing the server has not confirmed.
    private var stageSoundFences: MolibooSoundFences {
        soundFences.mergingStage(quietHoursSignal: signal == .quietHours,
                                 dozing: dozing, reduceMotion: reduceMotion,
                                 lowPower: lowPower, sceneActive: scenePhase == .active)
    }
    private func sound(_ cue: MolibooVoiceCue, _ origin: MolibooSoundOrigin,
                       travelSeconds: Double = 0) {
        MolibooSounds.play(cue, voice: voice, origin: origin,
                           fences: stageSoundFences, travelSeconds: travelSeconds)
    }

    /// Whether the behaviour plan would let this figure roam right now.
    /// Asked of the plan itself (as a walk, a travelling
    /// movement), so a real signal, Reduce Motion, Low Power, or any
    /// fence the plan gains later all answer here in one place.
    private var roamingPermitted: Bool {
        !dozing && AliveMolibooBehaviour.plan(
            behaviourContext(movement: .walk, expression: restingExpression)).allowsRoaming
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

    /// The ambient task's identity: every plain input it decides from,
    /// current as of this body. Keying the task on it is what keeps a
    /// struct view honest — the loop can never run on the fences some
    /// earlier body happened to capture.
    private var ambientFences: AliveMolibooAmbientFences {
        AliveMolibooAmbientFences(
            compact: compact, signal: signal, focusOrDND: focusOrDND,
            dozing: dozing, reduceMotion: reduceMotion, lowPower: lowPower,
            teasing: teasing, restingExpression: restingExpression,
            sceneActive: scenePhase == .active, words: words, ambientLife: ambientLife)
    }

    var body: some View {
        Group {
            if compact {
                stage
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.headline)
                        // A form label, never a personal name.
                        Text(formLabel)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    stage
                    controls
                }
                .padding()
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name.NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onChange(of: signal) { _, _ in
            movementStartedAt = Date()
            expressionStartedAt = Date()
            spriteReaction = nil; spriteReactionUntil = nil
        }
        .onChange(of: roamingPermitted) { _, permitted in
            // Disabling the controls never stopped a journey already
            // started. The moment the plan forbids roaming — quiet
            // hours, work, blocked, a milestone, Reduce Motion or Low
            // Power — settle at the fraction reached, so the figure
            // cannot keep sliding to a target it is no longer allowed
            // to travel to.
            if !permitted { settle() }
        }
                .onChange(of: dozing) { was, isDozing in
            if isDozing { settle(); spriteReaction = nil; spriteReactionUntil = nil; sound(.sleep, .ambient) }
            else if was, compact, !signal.isReal, !focusOrDND { react(.wakeStretch) }
        }
        .onChange(of: focusOrDND) { _, fenced in
            // The plan fences only teasing for Focus/DND, so roaming
            // still reads permitted and the handler above never fires:
            // switching to Focus on the mode rail must stop a journey
            // already started here, not only in the ambient task.
            if fenced { settle(); expressionUntil = nil }
        }
        .onChange(of: transientExpression) { _, reaction in
            // The World's real reaction, worn by the rig instead of
            // discarded. The plan still fences it (quiet, work and a
            // milestone outrank it; Reduce Motion holds it as a pose).
            guard compact, let reaction else { return }
            lastInteractionAt = Date()
            show(reaction, for: 2.5)
        }
        .onChange(of: careReaction) { _, care in
            guard compact, !dozing, !signal.isReal, let care else { return }
            lastInteractionAt = Date(); ignoredTeases = 0; settle()
            switch care.kind {
            case .dance: react(.dance, cycles: 2, origin: .care)
            case .feed: react(.munch, origin: .care)
            case .cuddle: react(.nuzzle, origin: .care)
            case .bath: react(.bathBubbles, origin: .care)
            }
        }
        .onChange(of: bounceToken) { _, _ in
            guard compact, !dozing, !signal.isReal else { return }
            lastInteractionAt = Date()
            ignoredTeases = 0
            startJump(origin: .direct)
        }
        .task(id: ambientFences) { await runAmbient(fences: ambientFences) }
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
    private func runAmbient(fences: AliveMolibooAmbientFences) async {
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
            guard !Task.isCancelled, let beat = AliveMolibooAmbientScheduler.beat(
                index: ambientIndex,
                context: fences.context(ignoredTeases: ignoredTeases),
                dozing: fences.dozing) else { return }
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
            // care reaction resets the count.
            if beat.expression == .tease,
               lastInteractionAt.map({ $0 <= beatStartedAt }) ?? true {
                ignoredTeases += 1
            }
        }
    }

    private var spriteCapable: Bool {
        guard let identity = style.identity else { return false }
        return MolibooSpriteOutfit.resolve(outfit, family: identity.family) != nil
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

    // MARK: - Stage

    private var stage: some View {
        // 60 fps at most, 15 in Low Power, a held pose in Reduce Motion,
        // and paused entirely when the scene is not active.
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : (lowPower ? 1.0 / 15 : (compact ? 1.0 / 30 : 1.0 / 60)),
                                paused: scenePhase != .active)) { timeline in
            GeometryReader { geometry in
                let scene = makeScene(at: timeline.date)
                ZStack(alignment: .bottomLeading) {
                    if !compact {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(LinearGradient(
                                colors: [Color(red: 0.86, green: 0.93, blue: 0.97),
                                         Color(red: 0.96, green: 0.94, blue: 0.86)],
                                startPoint: .top, endPoint: .bottom))
                    }
                    Canvas { context, size in
                        if let sprite = scene.sprite {
                            drawSprite(sprite, in: context, size: size,
                                       centreFraction: scene.centreFraction)
                        } else {
                        AliveMolibooRigRenderer.draw(rig: rig, frame: scene.frame,
                                                     in: context, size: size,
                                                     centreFraction: scene.centreFraction,
                                                     facing: facing, style: style,
                                                     drawsGround: !compact, largeFigure: compact,
                                                     outfit: outfit,
                                                     motion: WearableMotion(
                                                        time: timeline.date.timeIntervalSinceReferenceDate,
                                                        animated: !reduceMotion, lowPower: lowPower))
                        }
                        var effects = context
                        MolibooStageEffects.draw(
                            state: scene.effectState,
                            startedAt: scene.effectStartedAt, until: scene.effectUntil,
                            at: timeline.date, centreFraction: scene.centreFraction,
                            size: size, largeFigure: compact,
                            still: reduceMotion || lowPower, in: &effects)
                    }
                    .accessibilityLabel("\(name). \(scene.statusLabel).")
                    if !compact { Text(scene.statusLabel)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.thinMaterial, in: Capsule())
                        .padding(12) }
                }
                .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                // Compact taps run alongside the World's own gestures
                // and the scroll view; the full stage keeps its drag.
                .gesture(compact ? nil : touchGesture(scene: scene, size: geometry.size))
                .simultaneousGesture(compact ? compactTap(scene: scene, size: geometry.size) : nil)
            }
        }
        .frame(height: compact ? nil : 330)
    }

    private struct Scene {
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

    /// Clean sprite for a DNA v2 being, dressed or bare (2026-12-13).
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
        var pose = MolibooSpriteClips.pose(
            state: state, family: look.family,
            at: max(0, date.timeIntervalSince(state == .idle ? movementStartedAt : started)),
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

    private func drawSprite(_ sprite: (look: MolibooSpriteLook, pose: MolibooSpritePose, items: [String]),
                            in context: GraphicsContext, size: CGSize,
                            centreFraction: Double) {
        let figure = AliveMolibooRigRenderer.figureSize(in: size, largeFigure: compact)
        let centre = AliveMolibooRigRenderer.centre(in: size, fraction: centreFraction,
                                                    largeFigure: compact)
        if !compact {
            context.fill(Path(ellipseIn: CGRect(x: size.width * 0.06, y: centre.y + CGFloat(figure * 0.46),
                                                 width: size.width * 0.88, height: CGFloat(figure * 0.20))),
                         with: .color(Color(red: 0.72, green: 0.84, blue: 0.68).opacity(0.65)))
        }
        var c = context
        c.translateBy(x: centre.x, y: centre.y + CGFloat(figure * 0.52))
        let u = figure * 0.85
        let k = max(0.35, 1 - sprite.pose.lift * 1.4)
        c.fill(Path(ellipseIn: CGRect(x: -0.30 * u * k, y: -0.025 * u,
                                      width: 0.60 * u * k, height: 0.07 * u)),
               with: .color(Color(red: 0.20, green: 0.16, blue: 0.35).opacity(0.16 * k)))
        MolibooSpriteWearablePainter.drawDressed(sprite.look, pose: sprite.pose,
                                                 itemIDs: sprite.items, u: u, in: c)
    }

    private func makeScene(at date: Date) -> Scene {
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
                mapped(MolibooRigPlaying(clip: clip, time: date.timeIntervalSince(
                    index == 0 ? movementStartedAt : expressionStartedAt)))
            }
        }
        // The World's gaze wins where it exists (a finger near the
        // figure, the composer, the idle drift); undo the facing flip
        // so it looks the way the person is, not its mirror. A gaze of
        // 1 is the composer, so the eyes also look down at the work.
        let gaze = externalGaze.map {
            MolibooRigPoint(x: min(1, max(-1, $0)) * facing, y: $0 >= 1 ? 0.45 : 0)
        } ?? smoothedGaze(at: date)
        let frame = MolibooRigEvaluator.evaluate(rig, input: MolibooRigInput(
            playing: playing,
            personality: personality.patch,
            gaze: reduceMotion ? nil : gaze,
            blink: AliveMolibooBehaviour.blink(
                at: date.timeIntervalSinceReferenceDate,
                interval: personality.blinkInterval,
                enabled: !reduceMotion && signal != .quietHours),
            springOffsets: reduceMotion ? [:] : springOffsets(at: date)))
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
        return Scene(plan: plan, frame: frame, centreFraction: centre, gaze: gaze,
                     sprite: sprite, statusLabel: drawn?.label ?? plan.statusLabel,
                     effectState: milestone ?? (signal.isReal || dozing ? nil
                         : MolibooLife.drawnReaction(drawn ?? spriteReaction,
                                                     spriteCapable: sprite != nil)),
                     effectStartedAt: milestone != nil ? expressionStartedAt : spriteReactionStartedAt,
                     effectUntil: milestone != nil
                         ? expressionStartedAt.addingTimeInterval(1.7) : spriteReactionUntil)
    }

    private func smoothedGaze(at date: Date) -> MolibooRigPoint {
        let lag = personality.gazeLag
        let progress = min(1, max(0, date.timeIntervalSince(gazeChangedAt) / max(lag, 0.01)))
        let eased = 1 - pow(1 - progress, 2)
        return MolibooRigPoint(x: gazeFrom.x + (gazeTo.x - gazeFrom.x) * eased,
                               y: gazeFrom.y + (gazeTo.y - gazeFrom.y) * eased)
    }

    /// Springs from the latest poke, stepped deterministically from the
    /// impulse so rendering never mutates state. Bounded to 2.5 seconds.
    private func springOffsets(at date: Date) -> [String: Double] {
        guard let impulseAt, !impulses.isEmpty else { return [:] }
        let elapsed = date.timeIntervalSince(impulseAt)
        guard elapsed >= 0, elapsed < 2.5 else { return [:] }
        var state: [String: MolibooRigEvaluator.SpringState] = [:]
        var offsets: [String: Double] = [:]
        var remaining = elapsed
        var first = true
        while remaining > 0 || first {
            let step = min(1.0 / 60, max(remaining, 0))
            let result = MolibooRigEvaluator.stepSprings(
                rig, state: state, dt: step, impulses: first ? impulses : [:])
            state = result.state
            offsets = result.offsets
            remaining -= step
            first = false
            if step == 0 { break }
        }
        return offsets
    }

    // MARK: - Touch

    private func touchGesture(scene: Scene, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                look(toward: value.location, in: size, from: scene)
                let travelled = hypot(value.translation.width, value.translation.height)
                guard travelled > 18,
                      region(at: value.location, scene: scene, size: size) == "belly" else { return }
                let now = Date()
                if let lastTickleAt, now.timeIntervalSince(lastTickleAt) < 0.35 { return }
                if let lastTickleAt, now.timeIntervalSince(lastTickleAt) > 2.5 { tickleBurst = 0 }
                tickleBurst += 1
                lastTickleAt = now
                noteInteraction()
                apply(AliveMolibooBehaviour.tickle(burstCount: tickleBurst), for: 1.2)
                if tickleBurst < 4 { react(.tickle) } else { spriteReaction = nil }
            }
            .onEnded { value in
                guard hypot(value.translation.width, value.translation.height) < 10 else { return }
                handleTap(at: value.location, scene: scene, size: size, bellyTickles: false)
            }
    }

    /// A tap on the compact World stage. Simultaneous, so the World's
    /// ripple, speech, double-tap-to-chat and long-press all keep
    /// working and the page still scrolls.
    private func compactTap(scene: Scene, size: CGSize) -> some Gesture {
        SpatialTapGesture().onEnded { value in
            handleTap(at: value.location, scene: scene, size: size, bellyTickles: true)
        }
    }

    private func noteInteraction() {
        lastInteractionAt = Date()
        ignoredTeases = 0
    }

    /// Tap the figure and it answers from the part touched — on the
    /// World stage a belly tap tickles (and, kindly, enough is enough
    /// by the fourth); tap empty stage and it goes there, when the
    /// plan allows roaming at all.
    private func handleTap(at point: CGPoint, scene: Scene, size: CGSize, bellyTickles: Bool) {
        noteInteraction()
        look(toward: point, in: size, from: scene)
        if let region = region(at: point, scene: scene, size: size) {
            if bellyTickles, region == "belly" {
                let now = Date()
                if let lastTickleAt, now.timeIntervalSince(lastTickleAt) > 2.5 { tickleBurst = 0 }
                tickleBurst += 1
                lastTickleAt = now
                apply(AliveMolibooBehaviour.tickle(burstCount: tickleBurst), for: 1.2)
                if tickleBurst < 4 { react(.tickle) } else { spriteReaction = nil }
            } else if let response = AliveMolibooBehaviour.poke(region: region) {
                apply(response, for: 1.0)
                react(region == "head" ? .pokeHead : region == "belly" ? .pokeBelly : .pokeFeet)
            }
        } else if roamingPermitted {
            travel(toFraction: Double(point.x / max(size.width, 1)), fast: nil)
        }
    }

    private func region(at point: CGPoint, scene: Scene, size: CGSize) -> String? {
        // The figure as drawn: compact draws it larger, and hit
        // testing the smaller size missed the body the person tapped.
        let figure = AliveMolibooRigRenderer.effectiveFigureSize(in: size, largeFigure: compact, outfit: outfit, family: rig.family)
        let centre = AliveMolibooRigRenderer.centre(in: size, fraction: scene.centreFraction,
                                                    largeFigure: compact)
        // Undo the facing flip so the rig is hit in its own coordinates.
        let rigPoint = MolibooRigPoint(
            x: Double(point.x - centre.x) / figure * facing,
            y: Double(point.y - centre.y) / figure)
        return MolibooRigEvaluator.hitTest(rig, world: scene.frame.world, point: rigPoint)
    }

    private func look(toward point: CGPoint, in size: CGSize, from scene: Scene) {
        let centre = AliveMolibooRigRenderer.centre(in: size, fraction: scene.centreFraction,
                                                    largeFigure: compact)
        let figure = AliveMolibooRigRenderer.effectiveFigureSize(in: size, largeFigure: compact, outfit: outfit, family: rig.family)
        gazeFrom = scene.gaze
        gazeTo = MolibooRigPoint(
            x: min(1, max(-1, Double(point.x - centre.x) / (figure * 1.4) * facing)),
            y: min(1, max(-1, Double(point.y - centre.y) / (figure * 1.4))))
        gazeChangedAt = Date()
    }

    private func react(_ state: MolibooSpriteState, cycles: Double = 1,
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
        if spriteCapable { onReaction?(state.label, span) }
        if audible, let cue = MolibooLife.cue(for: state) { sound(cue, origin) }
    }

    private func apply(_ response: AliveMolibooBehaviour.TouchResponse, for seconds: Double) {
        expression = response.expression
        expressionStartedAt = Date()
        expressionUntil = Date().addingTimeInterval(seconds)
        impulses = response.impulses
        impulseAt = Date()
    }

    private func travel(toFraction destination: Double, fast: Bool?, duration: Double? = nil,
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
        sound(running ? .run : .walk, origin, travelSeconds: span)
    }

    // MARK: - Prototype controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button("Rest") { settle() }
                Button(words.slowVerb) { travel(toFraction: journey.targetFraction < 0.5 ? 0.78 : 0.22, fast: false) }
                Button(words.fastVerb) { travel(toFraction: journey.targetFraction < 0.5 ? 0.82 : 0.18, fast: true) }
                Button(words.hopVerb) { startJump(origin: .direct) }
            }
            .disabled(!roamingPermitted)
            HStack(spacing: 8) {
                Button("Smile") { show(.smile, for: 1.6) }
                Button("Laugh") { show(.laugh, for: 1.6) }
                Button("Tease") { show(.tease, for: 1.0) }
                    .disabled(teasing == .off || focusOrDND || signal.isReal)
            }
            // Only a sprite figure can do these; a v1 or rig-held
            // being is never offered buttons its body cannot answer.
            if spriteCapable {
                HStack(spacing: 8) {
                    Button("Wave") { react(.wave) }
                    Button("Spin") { react(.spin) }
                    Button("Sniff") { react(.sniff) }
                    Button("Yawn") { react(.yawn) }
                }
                .disabled(signal.isReal || dozing || focusOrDND)
            }
            #if canImport(UIKit)
            ModulaSegmentedControl("Teasing", selection: Binding(
                                       get: { teasing }, set: { teasingRaw = $0.rawValue }),
                                   options: AliveMolibooTeasing.allCases) { $0.label }
            #endif
            Text("Tap the stage to go there, tap the figure to poke it, rub its belly to tickle it. Resting, working and celebrations only come from real signals — nothing here is mimed, and teasing is yours to turn off.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .buttonStyle(.bordered)
    }

    private func startJump(origin: MolibooSoundOrigin, laughing: Bool = false) {
        settle()
        movement = .jump
        movementStartedAt = Date()
        sound(laughing ? .laugh : .jump, origin)
    }

    private func settle() {
        journey.settle(at: Date())
        movement = .rest
        movementStartedAt = Date()
    }

    private func show(_ newExpression: AliveMolibooExpression, for seconds: Double) {
        expression = newExpression
        expressionStartedAt = Date()
        expressionUntil = Date().addingTimeInterval(seconds)
    }
}

// MARK: - Original vector parts

/// Draws evaluated slots in draw order. Parts are the rig's named native
/// shapes; an unknown ref draws nothing rather than a placeholder being.
enum AliveMolibooRigRenderer {
    // Headroom is part of the sizing, not luck: the crest, the idle bob
    // (-0.05) and the contact shadow all stay inside the frame. The old
    // sizing clipped Andrei's bud clean off (2026-12-13 screenshot);
    // `figureBounds` below is the arithmetic a test pins.
    static func figureSize(in size: CGSize, largeFigure: Bool = false) -> Double {
        // Large leaves headroom for the jump arc (the body rises about
        // a quarter of the figure) and room to travel: at the old size
        // a jump clipped the head at the canvas edge and a run had
        // nowhere to go, which is part of why the stage read as still.
        largeFigure ? Double(min(size.width * 0.72, size.height * 0.64))
                    : Double(min(size.width * 0.42, size.height * 0.58))
    }

    static func centre(in size: CGSize, fraction: Double, largeFigure: Bool = false) -> CGPoint {
        CGPoint(x: size.width * CGFloat(fraction), y: size.height * (largeFigure ? 0.57 : 0.58))
    }

    /// Extreme drawn bounds in figure units around the centre: crest top
    /// with the full idle bob, shadow bottom, paw/wing sides.
    static func figureBounds(in size: CGSize, largeFigure: Bool = false) -> CGRect {
        let f = figureSize(in: size, largeFigure: largeFigure)
        let c = centre(in: size, fraction: 0.5, largeFigure: largeFigure)
        return CGRect(x: c.x - CGFloat(0.72 * f), y: c.y - CGFloat(0.84 * f),
                      width: CGFloat(1.44 * f), height: CGFloat(1.46 * f))
    }

    /// Outfit-aware bounds: bare envelope ∪ the sanitised items' extents.
    static func figureBounds(in size: CGSize, largeFigure: Bool = false,
                             outfit: ResidentOutfit, family: String) -> CGRect {
        let f = effectiveFigureSize(in: size, largeFigure: largeFigure, outfit: outfit, family: family)
        let c = centre(in: size, fraction: 0.5, largeFigure: largeFigure)
        let e = ResidentWearablesCatalogue.outfitExtent(outfit, family: family)
        return CGRect(x: c.x + e.minX * CGFloat(f), y: c.y + e.minY * CGFloat(f),
                      width: e.width * CGFloat(f), height: e.height * CGFloat(f))
    }

    /// Static per-outfit fit: the largest scale ≤ 1 (floor 0.85) whose
    /// outfit bounds fit the canvas with a small margin. Never per frame,
    /// so a jump cannot pump the figure's size; hit-testing uses the same
    /// effective size the canvas draws.
    static func fitScale(in size: CGSize, largeFigure: Bool = false,
                         outfit: ResidentOutfit, family: String) -> Double {
        let clean = outfit.sanitised(family: family)
        guard !clean.isBare else { return 1 }
        let f = figureSize(in: size, largeFigure: largeFigure)
        let c = centre(in: size, fraction: 0.5, largeFigure: largeFigure)
        let e = ResidentWearablesCatalogue.outfitExtent(clean, family: family)
        let margin = 4.0
        var s = 1.0
        if e.minX < 0 { s = min(s, (Double(c.x) - margin) / (-Double(e.minX) * f)) }
        if e.maxX > 0 { s = min(s, (Double(size.width - c.x) - margin) / (Double(e.maxX) * f)) }
        if e.minY < 0 { s = min(s, (Double(c.y) - margin) / (-Double(e.minY) * f)) }
        if e.maxY > 0 { s = min(s, (Double(size.height - c.y) - margin) / (Double(e.maxY) * f)) }
        return min(1, max(0.85, s))
    }

    static func effectiveFigureSize(in size: CGSize, largeFigure: Bool = false,
                                    outfit: ResidentOutfit, family: String) -> Double {
        figureSize(in: size, largeFigure: largeFigure)
            * fitScale(in: size, largeFigure: largeFigure, outfit: outfit, family: family)
    }

    /// Brows are an expression, never furniture: they draw only for the
    /// tease (one narrow eye, one bead). Rest, smile, laugh and sleepy
    /// have no brows and no lashes, whatever an older rig defaults to.
    static func showsBrows(slots: [String: String?]) -> Bool {
        let eyes = [slots["eyeL"] ?? nil, slots["eyeR"] ?? nil]
        return eyes.contains("eyeNarrow") && eyes.contains("eyeBead")
    }

    private static let ink = Color(red: 0.07, green: 0.11, blue: 0.15)

    static func draw(rig: MolibooRig, frame: MolibooRigFrame, in context: GraphicsContext,
                     size: CGSize, centreFraction: Double, facing: Double,
                     style: AliveMolibooFigureStyle = AliveMolibooFigureStyle(),
                     drawsGround: Bool = true, largeFigure: Bool = false,
                     outfit: ResidentOutfit = .bare,
                     motion: WearableMotion = .still) {
        // The renderer itself refuses an unfit item, whoever the caller was.
        let outfit = outfit.sanitised(family: rig.family)
        let figure = effectiveFigureSize(in: size, largeFigure: largeFigure,
                                         outfit: outfit, family: rig.family)
        let centre = centre(in: size, fraction: centreFraction, largeFigure: largeFigure)

        if drawsGround {
            context.fill(Path(ellipseIn: CGRect(x: size.width * 0.06, y: centre.y + CGFloat(figure * 0.46),
                                                 width: size.width * 0.88, height: CGFloat(figure * 0.20))),
                         with: .color(Color(red: 0.72, green: 0.84, blue: 0.68).opacity(0.65)))
        }
        // Contact shadow ALWAYS, compact included, answering the body's
        // real height: a hovering being's shadow shrinks and softens, a
        // landed cub's is close and dark. Radial gradient, no blur.
        let lift = min(0.4, max(0, 0.06 - (frame.world["body"]?.y ?? 0)))
        let shadowW = figure * (0.76 - lift * 0.55)
        // Tucked under the body, not floating below it: the old
        // 0.50 offset left a visible gap of painted ground between
        // feet and shadow, so the being read as hovering over its
        // own shadow. A real lift still shrinks and softens it.
        let shadowRect = CGRect(x: centre.x - CGFloat(shadowW / 2),
                                y: centre.y + CGFloat(figure * (0.455 + lift * 0.10)),
                                width: CGFloat(shadowW), height: CGFloat(figure * 0.105))
        context.fill(Path(ellipseIn: shadowRect), with: .radialGradient(
            Gradient(stops: [.init(color: Color(red: 0.14, green: 0.10, blue: 0.18)
                                        .opacity(0.34 - lift * 0.35), location: 0),
                             .init(color: .clear, location: 1)]),
            center: CGPoint(x: shadowRect.midX, y: shadowRect.midY),
            startRadius: 0, endRadius: CGFloat(shadowW / 2)))

        let parts = Dictionary((rig.parts ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let brows = showsBrows(slots: frame.slots)
        // One display list: rig slots and wearable layers together, sorted
        // by (drawOrder, stable index). Cape behind the tail, scarf front
        // under the face, boots between feet and body — one table, no passes
        // painted around the rig.
        enum Entry {
            case slot(MolibooRig.Slot)
            case wearable(ResidentWearableItem, ResidentWearableItem.Layer)
        }
        var list: [(order: Double, index: Int, entry: Entry)] = []
        for (i, slot) in (rig.slots ?? []).enumerated() {
            list.append((slot.drawOrder, i, .slot(slot)))
        }
        var next = list.count
        for item in ResidentWearablesCatalogue.items where outfit.items[item.slot] == item.id {
            for layer in item.layers {
                list.append((layer.drawOrder, next, .wearable(item, layer))); next += 1
            }
        }
        list.sort { $0.order == $1.order ? $0.index < $1.index : $0.order < $1.order }
        var context = context
        if let posture = style.identity?.posture {
            context.translateBy(x: centre.x, y: centre.y + CGFloat(posture.dy * figure))
            context.rotate(by: .degrees(posture.tilt * facing))
            context.scaleBy(x: CGFloat(posture.scaleX), y: CGFloat(posture.scaleY))
            context.translateBy(x: -centre.x, y: -centre.y)
        }
        for entry in list {
            switch entry.entry {
            case .slot(let slot):
                if (slot.id == "browL" || slot.id == "browR"), !brows { continue }
                guard let partID = frame.slots[slot.id] ?? nil, let part = parts[partID],
                      part.size.count == 2, let world = frame.world[slot.bone] else { continue }
                var ctx = context
                // Silhouette shapes the body and where appendages sit — never
                // the face, whose proportions are the being's own.
                var x = world.x, y = world.y
                var w = part.size[0] * figure, h = part.size[1] * figure
                if slot.id == "body" { w *= style.scaleX; h *= style.scaleY }
                if ["armL", "armR", "wingL", "wingR", "earL", "earR", "tail"].contains(slot.id) { x *= style.scaleX }
                if slot.id == "crest" { y *= style.scaleY }
                if let identity = style.identity,
                   ["eyeL", "eyeR", "browL", "browR", "mouth"].contains(slot.id) { y += identity.faceDY }
                ctx.translateBy(x: centre.x + CGFloat(x * figure * facing),
                                y: centre.y + CGFloat(y * figure))
                ctx.rotate(by: .degrees(world.rotationDeg * facing))
                ctx.scaleBy(x: CGFloat(world.scaleX * facing), y: CGFloat(world.scaleY))
                ctx.opacity = world.opacity
                draw(part: part, slot: slot.id, in: ctx, style: style, width: w, height: h, unit: figure)
            case .wearable(_, let layer):
                guard let anchor = ResidentWearableAnchors.world(
                        layer.anchor, rig: rig, frame: frame, style: style) else { continue }
                let offset = layer.familyOffsets[rig.family] ?? layer.offset
                let world = ResidentWearableAnchors.applying(offset, to: anchor)
                var ctx = context
                var w = (layer.familyWidths[rig.family] ?? layer.width) * figure
                if layer.widthFollowsSilhouette { w *= style.scaleX }
                let h = layer.height * figure
                ctx.translateBy(x: centre.x + CGFloat(world.x * figure * facing),
                                y: centre.y + CGFloat(world.y * figure))
                ctx.rotate(by: .degrees(world.rotationDeg * layer.rotation * facing))
                // Squash damping: cloth rides the bounce, a lantern stays a lantern.
                ctx.scaleBy(x: CGFloat((1 + (world.scaleX - 1) * layer.squash) * facing),
                            y: CGFloat(1 + (world.scaleY - 1) * layer.squash))
                ctx.opacity = world.opacity
                ResidentWearablePainter.draw(ref: layer.ref, in: ctx, w: w, h: h, f: figure,
                                             style: style, family: rig.family, motion: motion)
            }
        }
    }

    private static func rect(_ w: Double, _ h: Double, dx: Double = 0, dy: Double = 0) -> CGRect {
        CGRect(x: -w / 2 + dx, y: -h / 2 + dy, width: w, height: h)
    }

    private static func radial(_ stops: [(Color, Double)], centre: CGPoint, radius: Double) -> GraphicsContext.Shading {
        .radialGradient(Gradient(stops: stops.map { .init(color: $0.0, location: $0.1) }),
                        center: centre, startRadius: 0, endRadius: CGFloat(radius))
    }

    /// A mochi body, not an egg: gentle top, fuller low cheeks, settled base.
    private static func mochiPath(w: Double, h: Double) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: -h / 2))
        p.addCurve(to: CGPoint(x: w / 2, y: h * 0.04),
                   control1: CGPoint(x: w * 0.30, y: -h * 0.50), control2: CGPoint(x: w * 0.50, y: -h * 0.30))
        p.addCurve(to: CGPoint(x: w * 0.33, y: h * 0.45),
                   control1: CGPoint(x: w * 0.50, y: h * 0.30), control2: CGPoint(x: w * 0.45, y: h * 0.42))
        p.addCurve(to: CGPoint(x: -w * 0.33, y: h * 0.45),
                   control1: CGPoint(x: w * 0.15, y: h * 0.52), control2: CGPoint(x: -w * 0.15, y: h * 0.52))
        p.addCurve(to: CGPoint(x: -w / 2, y: h * 0.04),
                   control1: CGPoint(x: -w * 0.45, y: h * 0.42), control2: CGPoint(x: -w * 0.50, y: h * 0.30))
        p.addCurve(to: CGPoint(x: 0, y: -h / 2),
                   control1: CGPoint(x: -w * 0.50, y: -h * 0.30), control2: CGPoint(x: -w * 0.30, y: -h * 0.50))
        return p
    }

    private static func dropPath(w: Double, h: Double) -> Path {
        // Round head curling to a soft tail — never legs, never a sharp heart.
        var p = Path()
        p.move(to: CGPoint(x: 0, y: -h / 2))
        p.addCurve(to: CGPoint(x: w / 2, y: h * 0.02),
                   control1: CGPoint(x: w * 0.30, y: -h * 0.50), control2: CGPoint(x: w * 0.50, y: -h * 0.30))
        p.addCurve(to: CGPoint(x: w * 0.10, y: h * 0.62),
                   control1: CGPoint(x: w * 0.48, y: h * 0.30), control2: CGPoint(x: w * 0.30, y: h * 0.50))
        p.addCurve(to: CGPoint(x: -w / 2, y: h * 0.02),
                   control1: CGPoint(x: -w * 0.12, y: h * 0.52), control2: CGPoint(x: -w * 0.48, y: h * 0.30))
        p.addCurve(to: CGPoint(x: 0, y: -h / 2),
                   control1: CGPoint(x: -w * 0.50, y: -h * 0.30), control2: CGPoint(x: -w * 0.30, y: -h * 0.50))
        return p
    }

    /// The catalogue volumetric recipe (ModulaMascotFigure), in Canvas and
    /// without per-frame blur: radial shading, AO, subsurface, rim and top
    /// glow as clipped gradient strokes, outline, specular, soft belly/blush.
    private static func shadedBody(_ path: Path, w: Double, h: Double,
                                   pal: AliveMolibooPalette, belly: Bool, in ctx: GraphicsContext) {
        ctx.fill(path, with: radial([(pal.light.color, 0),
                                     (pal.light.blended(toward: pal.mid, amount: 0.65).color, 0.38),
                                     (pal.mid.color, 0.72), (pal.dark.color, 1)],
                                    centre: CGPoint(x: -w * 0.15, y: -h * 0.28), radius: w * 0.92))
        var clipped = ctx
        clipped.clip(to: path)
        clipped.fill(Path(rect(w, h)), with: .linearGradient(
            Gradient(stops: [.init(color: .clear, location: 0.62),
                             .init(color: pal.dark.color.opacity(0.42), location: 1)]),
            startPoint: CGPoint(x: 0, y: -h / 2), endPoint: CGPoint(x: 0, y: h / 2)))
        clipped.fill(Path(rect(w, h)), with: radial(
            [(pal.accent.color.opacity(0.16), 0), (.clear, 1)],
            centre: CGPoint(x: 0, y: h * 0.48), radius: w * 0.42))
        if belly {
            // Small, low and soft-edged — never a white circle in the face.
            clipped.fill(Path(ellipseIn: rect(w * 0.46, h * 0.34, dy: h * 0.36)), with: radial(
                [(pal.belly.color.opacity(0.78), 0), (pal.belly.color.opacity(0.55), 0.7), (.clear, 1)],
                centre: CGPoint(x: 0, y: h * 0.32), radius: w * 0.25))
        }
        // Rim light lower-right + inner top glow (gradient strokes, no blur).
        clipped.stroke(path, with: .linearGradient(
            Gradient(stops: [.init(color: .clear, location: 0.45),
                             .init(color: pal.light.color.opacity(0.8), location: 1)]),
            startPoint: CGPoint(x: -w / 2, y: -h / 2), endPoint: CGPoint(x: w / 2, y: h / 2)),
            lineWidth: max(2, w * 0.045))
        clipped.stroke(path, with: .linearGradient(
            Gradient(colors: [Color(red: 1, green: 0.94, blue: 0.82).opacity(0.34), .clear]),
            startPoint: CGPoint(x: 0, y: -h / 2), endPoint: CGPoint(x: 0, y: 0)),
            lineWidth: max(1.5, w * 0.028))
        // Matte pigment, not vinyl (2026-12-13): a few fixed soft blotches
        // and edge darkening, no hard specular dot, sheen kept faint and
        // warm. This is still Canvas vector, plainer than watercolour.
        for (x, y, r, dark) in [(-0.30, 0.26, 0.20, true), (0.34, -0.18, 0.16, false),
                                (0.12, 0.38, 0.18, true), (-0.38, -0.08, 0.13, false),
                                (0.40, 0.30, 0.12, true)] {
            clipped.fill(Path(ellipseIn: rect(w * r * 2, h * r * 1.4, dx: w * x, dy: h * y)),
                         with: radial([((dark ? pal.dark : pal.light).color.opacity(0.13), 0), (.clear, 1)],
                                      centre: CGPoint(x: w * x, y: h * y), radius: w * r))
        }
        // Blush: two warm lobes, low on the cheeks.
        for side in [-1.0, 1.0] {
            for (dx, dy, r, a) in [(0.30, 0.15, 0.105, 0.58), (0.24, 0.08, 0.065, 0.38)] {
                clipped.fill(Path(ellipseIn: rect(w * r * 2, h * r * 1.25, dx: side * w * dx, dy: h * dy)),
                             with: radial([(pal.blush.color.opacity(a), 0),
                                           (pal.blush.color.opacity(a * 0.5), 0.65), (.clear, 1)],
                                          centre: CGPoint(x: side * w * dx, y: h * dy), radius: w * r))
            }
        }
        clipped.fill(Path(ellipseIn: rect(w * 0.34, h * 0.18, dx: -w * 0.18, dy: -h * 0.32)),
                     with: radial([(Color(red: 1, green: 0.96, blue: 0.88).opacity(0.17), 0), (.clear, 1)],
                                  centre: CGPoint(x: -w * 0.18, y: -h * 0.32), radius: w * 0.18))
        // Variable warm line: a soft full outline, stronger on the shade side.
        ctx.stroke(path, with: .color(pal.outline.color.opacity(0.42)),
                   lineWidth: max(1.2, w * 0.013))
        ctx.stroke(path, with: .linearGradient(
            Gradient(stops: [.init(color: .clear, location: 0.30),
                             .init(color: pal.outline.color.opacity(0.72), location: 1)]),
            startPoint: CGPoint(x: -w / 2, y: -h / 2), endPoint: CGPoint(x: w / 2, y: h / 2)),
            lineWidth: max(1.6, w * 0.018))
    }

    private static func shadedEllipse(w: Double, h: Double, pal: AliveMolibooPalette,
                                      in ctx: GraphicsContext) {
        let path = Path(ellipseIn: rect(w, h))
        ctx.fill(path, with: radial([(pal.light.blended(toward: pal.mid, amount: 0.4).color, 0),
                                     (pal.mid.color, 0.6), (pal.dark.color, 1)],
                                    centre: CGPoint(x: -w * 0.15, y: -h * 0.30), radius: max(w, h) * 0.9))
        ctx.stroke(path, with: .color(pal.outline.color.opacity(0.7)), lineWidth: max(1, w * 0.05))
    }

    private static func draw(part: MolibooRig.Part, slot: String, in ctx: GraphicsContext,
                             style: AliveMolibooFigureStyle,
                             width w: Double, height h: Double, unit: Double = 0) {
        let pal = style.palette
        if let identity = style.identity {
            switch (slot, part.ref) {
            case ("body", _):
                MolibooDNAV2Painter.drawBody(identity, pal: pal, w: w, h: h, u: unit, in: ctx); return
            case ("armL", _), ("armR", _):
                if identity.family == "orb" {
                    MolibooDNAV2Painter.drawFin(pal: pal, w: w, h: h, in: ctx); return
                }
            case (_, "native:eye/bead"):
                MolibooDNAV2Painter.drawEye(identity, pal: pal, outward: slot == "eyeR" ? 1 : -1, u: unit, in: ctx); return
            case (_, "native:brow"):
                MolibooDNAV2Painter.drawBrow(identity, pal: pal, outward: slot == "browR" ? 1 : -1, u: unit, in: ctx); return
            case (_, "native:mouth/open-smile"):
                MolibooDNAV2Painter.drawMouth(identity, pal: pal, expression: "laugh", u: unit, in: ctx); return
            case (_, "native:mouth/smile"):
                MolibooDNAV2Painter.drawMouth(identity, pal: pal, expression: "rest", u: unit, in: ctx); return
            case (_, "native:mouth/small"):
                MolibooDNAV2Painter.drawMouth(identity, pal: pal, expression: "sleepy", u: unit, in: ctx); return
            default: break
            }
        }
        switch (slot, part.ref) {
        case ("body", "native:drop"):
            shadedBody(dropPath(w: w, h: h), w: w, h: h, pal: pal, belly: false, in: ctx)
        case ("body", _):
            shadedBody(mochiPath(w: w, h: h), w: w, h: h, pal: pal, belly: true, in: ctx)
        case ("armL", _), ("armR", _):
            shadedEllipse(w: w, h: h, pal: pal, in: ctx)   // stubby paw/fin
        case ("footL", _), ("footR", _):
            shadedEllipse(w: w, h: h, pal: pal, in: ctx)
            for offset in [-0.20, 0.0, 0.20] {
                var toe = Path()
                toe.move(to: CGPoint(x: w * offset, y: -h * 0.30))
                toe.addLine(to: CGPoint(x: w * offset, y: h * 0.02))
                ctx.stroke(toe, with: .color(pal.outline.color.opacity(0.45)),
                           style: StrokeStyle(lineWidth: max(1.2, w * 0.04), lineCap: .round))
            }
        case (_, "native:eye/bead"):
            // Glossy bead: radial ink, iris glow from below, pupil, two
            // catchlights. Sleepy DNA lowers the lid (a shorter eye) —
            // never an arc struck through it, never lashes.
            let w = w * 1.14, h = h * 1.10
            let eh = style.eyeSet == "sleepy" ? h * 0.76 : h
            let eye = Path(ellipseIn: rect(w, eh, dy: (h - eh) * 0.25))
            ctx.fill(eye, with: radial([(Color(red: 0.14, green: 0.19, blue: 0.26), 0),
                                        (ink, 0.6), (Color(red: 0.03, green: 0.05, blue: 0.09), 1)],
                                       centre: CGPoint(x: -w * 0.1, y: -eh * 0.2), radius: eh * 0.8))
            var clipped = ctx
            clipped.clip(to: eye)
            clipped.fill(Path(rect(w, eh)), with: radial(
                [(pal.iris.blended(toward: MolibooRGB(red: 0.35, green: 0.78, blue: 0.82), amount: 0.55).color.opacity(0.95), 0),
                 (.clear, 1)], centre: CGPoint(x: 0, y: eh * 0.42), radius: w * 0.55))
            clipped.fill(Path(ellipseIn: rect(w * 0.46, eh * 0.58)),
                         with: .color(Color(red: 0.03, green: 0.05, blue: 0.08)))
            ctx.fill(Path(ellipseIn: rect(w * 0.34, eh * 0.30, dx: -w * 0.13, dy: -eh * 0.22)),
                     with: .color(.white))
            ctx.fill(Path(ellipseIn: rect(w * 0.15, eh * 0.13, dx: w * 0.18, dy: eh * 0.20)),
                     with: .color(.white.opacity(0.9)))
            if style.eyeSet == "sparkle" || style.eyeSet == "bright" {
                ctx.fill(Path(ellipseIn: rect(w * 0.12, eh * 0.10, dx: w * 0.22, dy: -eh * 0.34)),
                         with: .color(.white))
            }
        case (_, "native:eye/happy"):
            var p = Path()
            p.move(to: CGPoint(x: -w * 0.46, y: h * 0.30))
            p.addQuadCurve(to: CGPoint(x: w * 0.46, y: h * 0.30), control: CGPoint(x: 0, y: -h * 0.95))
            ctx.stroke(p, with: .color(ink),
                       style: StrokeStyle(lineWidth: max(2.5, w * 0.13), lineCap: .round))
        case (_, "native:eye/narrow"):
            // A gently closed lid: the tease wink and sleepy rest.
            var p = Path()
            p.move(to: CGPoint(x: -w * 0.44, y: -h * 0.10))
            p.addQuadCurve(to: CGPoint(x: w * 0.44, y: -h * 0.10), control: CGPoint(x: 0, y: h * 1.15))
            ctx.stroke(p, with: .color(ink),
                       style: StrokeStyle(lineWidth: max(2.5, w * 0.12), lineCap: .round))
        case (_, "native:brow"):
            // Tease only (see showsBrows): one small, soft, raised brow.
            var p = Path()
            p.move(to: CGPoint(x: -w * 0.42, y: h * 0.4))
            p.addQuadCurve(to: CGPoint(x: w * 0.42, y: h * 0.4), control: CGPoint(x: 0, y: -h * 1.2))
            ctx.stroke(p, with: .color(pal.outline.color.opacity(0.75)),
                       style: StrokeStyle(lineWidth: max(2, h * 0.42), lineCap: .round))
        case (_, "native:mouth/open-smile"), (_, "native:mouth/smile"):
            // Small open smile with a tongue — the resting face is glad
            // to see you, not a thin line. Grin/laugh parts are larger.
            var mouth = Path()
            mouth.move(to: CGPoint(x: -w / 2, y: -h * 0.38))
            mouth.addQuadCurve(to: CGPoint(x: w / 2, y: -h * 0.38), control: CGPoint(x: 0, y: -h * 0.18))
            mouth.addQuadCurve(to: CGPoint(x: -w / 2, y: -h * 0.38), control: CGPoint(x: 0, y: h * 1.25))
            ctx.fill(mouth, with: .color(Color(red: 0.29, green: 0.13, blue: 0.16)))
            var clipped = ctx
            clipped.clip(to: mouth)
            clipped.fill(Path(ellipseIn: rect(w * 0.58, h * 0.62, dy: h * 0.34)),
                         with: .color(Color(red: 1, green: 0.50, blue: 0.57)))
        case (_, "native:mouth/small"):
            ctx.fill(Path(ellipseIn: rect(w * 0.55, h * 1.5, dy: h * 0.2)),
                     with: .color(Color(red: 0.29, green: 0.13, blue: 0.16)))
        case (_, "native:wing"):
            for (dy, scale, alpha) in [(-0.10, 1.0, 0.82), (0.42, 0.78, 0.62)] {
                let wing = Path(ellipseIn: rect(w * scale, h * scale, dy: h * dy))
                ctx.fill(wing, with: radial(
                    [(pal.accent.blended(toward: MolibooRGB(red: 1, green: 1, blue: 1), amount: 0.75).color.opacity(alpha), 0),
                     (pal.accent.color.opacity(alpha * 0.75), 0.7), (pal.accent.color.opacity(0.18), 1)],
                    centre: CGPoint(x: 0, y: h * dy), radius: w * 0.55))
            }
        case (_, "native:ear"):
            shadedEllipse(w: w, h: h, pal: pal, in: ctx)
            ctx.fill(Path(ellipseIn: rect(w * 0.54, h * 0.54, dy: h * 0.05)), with: radial(
                [(pal.blush.blended(toward: MolibooRGB(red: 1, green: 1, blue: 1), amount: 0.45).color, 0),
                 (pal.blush.color, 1)], centre: .zero, radius: w * 0.3))
        case (_, "native:tail"):
            shadedEllipse(w: w, h: h, pal: pal, in: ctx)
            ctx.fill(Path(ellipseIn: rect(w * 0.34, h * 0.92, dx: w * 0.36)), with: radial(
                [(pal.accentLight.color, 0), (pal.accent.color, 1)],
                centre: CGPoint(x: w * 0.36, y: 0), radius: w * 0.2))
        case (_, "native:crest"):
            // A glossy bud on a curved stem with two small leaves, in the
            // being's own accent — not a flat circle on a stick.
            var stem = Path()
            stem.move(to: CGPoint(x: 0, y: h * 1.55))
            stem.addQuadCurve(to: CGPoint(x: 0, y: h * 0.42), control: CGPoint(x: w * 0.22, y: h * 1.0))
            ctx.stroke(stem, with: .color(pal.outline.color.opacity(0.9)),
                       style: StrokeStyle(lineWidth: max(2, w * 0.09), lineCap: .round))
            for side in [-1.0, 1.0] {
                var leaf = ctx
                leaf.translateBy(x: CGFloat(side * w * 0.52), y: CGFloat(h * 0.78))
                leaf.rotate(by: .degrees(side * -28))
                leaf.fill(Path(ellipseIn: rect(w * 0.95, h * 0.36)), with: radial(
                    [(pal.dark.blended(toward: MolibooRGB(red: 1, green: 1, blue: 1), amount: 0.25).color, 0),
                     (pal.dark.color, 1)], centre: .zero, radius: w * 0.55))
            }
            var bud = Path()
            bud.move(to: CGPoint(x: 0, y: -h / 2))
            bud.addCurve(to: CGPoint(x: w * 0.30, y: h * 0.42),
                         control1: CGPoint(x: w * 0.42, y: -h * 0.28), control2: CGPoint(x: w * 0.50, y: h * 0.12))
            bud.addQuadCurve(to: CGPoint(x: -w * 0.30, y: h * 0.42), control: CGPoint(x: 0, y: h * 0.56))
            bud.addCurve(to: CGPoint(x: 0, y: -h / 2),
                         control1: CGPoint(x: -w * 0.50, y: h * 0.12), control2: CGPoint(x: -w * 0.42, y: -h * 0.28))
            ctx.fill(bud, with: radial([(pal.accentLight.color, 0), (pal.accent.color, 0.55),
                                        (pal.accentDark.color, 1)],
                                       centre: CGPoint(x: -w * 0.15, y: -h * 0.25), radius: h * 0.85))
            ctx.stroke(bud, with: .color(pal.accentDark.color.opacity(0.65)), lineWidth: max(1, w * 0.05))
            var petal = Path()
            petal.move(to: CGPoint(x: w * 0.05, y: -h * 0.42))
            petal.addQuadCurve(to: CGPoint(x: w * 0.10, y: h * 0.40), control: CGPoint(x: w * 0.34, y: 0))
            ctx.stroke(petal, with: .color(pal.accentDark.color.opacity(0.45)),
                       style: StrokeStyle(lineWidth: max(1, w * 0.045), lineCap: .round))
            ctx.fill(Path(ellipseIn: rect(w * 0.20, h * 0.26, dx: -w * 0.16, dy: -h * 0.18)),
                     with: .color(.white.opacity(0.75)))
        default:
            break
        }
    }
}

// MARK: - The real Genesis resident (A3)

/// DNA -> family rig, exactly the A1 `familyForDNA` table. Nil for an
/// unknown or missing body, a missing bundle rig, or a rig whose family
/// is not the one the DNA asked for: the caller keeps the static DNA
/// figure and says so, never a substitute being.
struct AliveMolibooResidentFigure {
    var rig: MolibooRig
    var style: AliveMolibooFigureStyle
    var personality: MolibooRigPersonality
    var clipNames: [String: String]
    var words: AliveMolibooLocomotionWords
    var formLabel: String
    var voice: MolibooVoice?

    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: [String: MolibooRig] = [:]

    private static func bundled(_ resource: String) -> MolibooRig? {
        lock.lock(); defer { lock.unlock() }
        if let held = cache[resource] { return held }
        guard let rig = MolibooRig.bundled(resource) else { return nil }
        cache[resource] = rig
        return rig
    }

    static func resolve(dna: MolibooGenesisDNA?) -> AliveMolibooResidentFigure? {
        guard let dna, let body = dna.body?.lowercased() else { return nil }
        let family: String, resource: String, clips: [String: String]
        let words: AliveMolibooLocomotionWords
        switch body {
        case "puff", "orb":
            family = "floatingBlob"; resource = "floating-blob.rig"
            clips = ["walk": "drift", "run": "driftFast", "jump": "bounce"]
            words = .init(slowVerb: "Drift", fastVerb: "Drift fast", hopVerb: "Bounce",
                          slow: "Drifting", fast: "Drifting fast", hop: "Bouncing")
        case "wisp":
            family = "wispDrop"; resource = "wisp-drop.rig"
            clips = ["walk": "glide", "run": "glideFast", "jump": "bounce"]
            words = .init(slowVerb: "Glide", fastVerb: "Glide fast", hopVerb: "Bounce",
                          slow: "Gliding", fast: "Gliding fast", hop: "Bouncing")
        case "sprite":
            family = "spriteWinged"; resource = "sprite-winged.rig"
            clips = ["walk": "flutter", "run": "flutterFast", "jump": "bounce"]
            words = .init(slowVerb: "Flutter", fastVerb: "Flutter fast", hopVerb: "Bounce",
                          slow: "Fluttering", fast: "Fluttering fast", hop: "Bouncing")
        case "cub":
            family = "cub"; resource = "cub.rig"; clips = [:]; words = .grounded
        default:
            return nil
        }
        guard let rig = bundled(resource), rig.family == family else { return nil }
        let proportions: (Double, Double) = switch dna.silhouette {
        // Silhouette shapes the BODY only (renderer), bounded so a
        // tall being is tall, never a stretched egg with a stretched face.
        case "tall": (0.94, 1.06)
        case "wide": (1.08, 0.94)
        case "small": (0.88, 0.88)
        default: (1, 1)
        }
        // The same fallbacks the static DNA figure already uses, so the
        // alive figure is the same being, moving — not a recoloured one.
        let identity = dna.version == 2
            ? MolibooDNAV2Identity.resolve(family: body, traits: dna.v2Traits) : nil
        let primary = MolibooRGB(hex: dna.palettePrimary) ?? MolibooRGB(hex: "#8A6BE8")!
        let secondary = MolibooRGB(hex: dna.paletteSecondary) ?? MolibooRGB(hex: "#3A3FA8")!
        let accent = MolibooRGB(hex: dna.paletteAccent) ?? MolibooRGB(hex: "#FF8AC2")!
        return AliveMolibooResidentFigure(
            rig: rig,
            style: {
                var palette = AliveMolibooPalette(primary: primary, secondary: secondary, accent: accent)
                var scaleX = proportions.0, scaleY = proportions.1
                if let identity {
                    let r = identity.ramp
                    palette.light = MolibooRGB(hex: r.light) ?? palette.light
                    palette.mid = MolibooRGB(hex: r.mid) ?? palette.mid
                    palette.dark = MolibooRGB(hex: r.shade) ?? palette.dark
                    palette.outline = MolibooRGB(hex: r.outline) ?? palette.outline
                    palette.belly = MolibooRGB(hex: r.belly) ?? palette.belly
                    palette.accent = MolibooRGB(hex: r.accent) ?? palette.accent
                    palette.accentLight = palette.accent.blended(toward: MolibooRGB(red: 1, green: 1, blue: 1), amount: 0.45)
                    palette.accentDark = palette.accent.blended(toward: palette.outline, amount: 0.35)
                    palette.blush = MolibooRGB(red: 0.85, green: 0.38, blue: 0.42)
                    palette.iris = palette.outline
                    scaleX = (identity.shape.w + Double(identity.widthStep) * 0.025) / 1.04
                    scaleY = (identity.shape.h + Double(identity.heightStep) * 0.025) / 0.86
                }
                return AliveMolibooFigureStyle(
                    palette: palette, scaleX: scaleX, scaleY: scaleY,
                    eyeSet: ["round", "sparkle", "sleepy", "bright"].contains(dna.eyes ?? "")
                        ? (dna.eyes ?? "round") : "round", identity: identity)
            }(),
            personality: MolibooRigEvaluator.personalityFromDNA(
                curiosity: dna.curiosity.map(Double.init), energy: dna.energy.map(Double.init),
                sociability: dna.sociability.map(Double.init),
                humour: dna.humour, patience: dna.patience),
            clipNames: clips, words: words,
            formLabel: "\(body.capitalized) · born to you · first alive art",
            voice: MolibooVoice.derive(dna: dna))
    }
}

/// The resident, alive where its family rig exists. Takes a Genesis
/// companion only, so a catalogue preview, a kind key or an old pick can
/// never be animated as somebody's Personal Moliboo. Born unnamed: the
/// name is the companion's own chosen name or "Your Moliboo".
struct AliveMolibooResidentView: View {
    let companion: MolibooGenesisCompanion
    var signal: AliveMolibooSignal = .none
    var focusOrDND = false
    /// The owning surface's full sound fence, separate from the
    /// motion fence above; unsupplied stays unconfirmed and quiet.
    var soundFences = MolibooSoundFences()
    var compact = false
    var forceReduceMotion = false
    var restingExpression: AliveMolibooExpression = .smile
    var externalGaze: Double?
    var dozing = false
    var transientExpression: AliveMolibooExpression?
    var bounceToken = 0
    var careReaction: AliveMolibooCareReaction?
    var outfit: ResidentOutfit = .bare
    var ambientLife = true
    var onReaction: ((String, Double) -> Void)?

    var body: some View {
        if let figure = AliveMolibooResidentFigure.resolve(dna: companion.dna) {
            AliveMolibooStagePrototypeView(
                rig: figure.rig, providedName: companion.personalName,
                signal: signal, focusOrDND: focusOrDND, soundFences: soundFences,
                style: figure.style,
                personality: figure.personality, clipNames: figure.clipNames,
                words: figure.words, formLabel: figure.formLabel,
                compact: compact, forceReduceMotion: forceReduceMotion,
                restingExpression: restingExpression, externalGaze: externalGaze,
                dozing: dozing, transientExpression: transientExpression,
                bounceToken: bounceToken, careReaction: careReaction, outfit: outfit, ambientLife: ambientLife, onReaction: onReaction, voice: figure.voice)
        } else if let dna = companion.dna {
            VStack(spacing: 8) {
                MolibooGenesisDNAFigure(dna: dna, size: compact ? 190 : 180)
                if !compact {
                    Text("This body does not have an alive rig yet, so the figure stays still rather than borrowing another Moliboo's body.")
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }
}

#if DEBUG
/// Isolated debug entry: no account, no resident, no navigation wiring.
/// Whoever integrates this after A0 replaces the prototype rig with the
/// Genesis resident's real family and the name the person chose.
struct AliveMolibooStageDebugView: View {
    var body: some View {
        if let rig = MolibooRig.groundedBlobPrototype() {
            AliveMolibooStagePrototypeView(rig: rig)
        } else {
            Text("The grounded-blob prototype rig is missing from this build.")
                .font(.callout).foregroundStyle(.secondary).padding()
        }
    }
}

#Preview {
    AliveMolibooStageDebugView()
}
#endif
