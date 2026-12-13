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

/// How one figure is coloured and proportioned. The prototype keeps its
/// teal; a resident wears exactly its DNA palette.
struct AliveMolibooFigureStyle: Equatable {
    var primary = Color(red: 0.62, green: 0.90, blue: 0.82)
    var secondary = Color(red: 0.08, green: 0.45, blue: 0.44)
    var mid = Color(red: 0.22, green: 0.72, blue: 0.66)
    var accent = Color(red: 0.98, green: 0.55, blue: 0.45)
    var scaleX: Double = 1
    var scaleY: Double = 1
    var eyeSet = "round"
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
    var focusOrDND: Bool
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

    init(rig: MolibooRig, providedName: String? = nil, signal: AliveMolibooSignal = .none,
         focusOrDND: Bool = false, style: AliveMolibooFigureStyle = AliveMolibooFigureStyle(),
         personality: MolibooRigPersonality = .neutral, clipNames: [String: String] = [:],
         words: AliveMolibooLocomotionWords = .grounded,
         formLabel: String = "Grounded blob · Alive prototype",
         compact: Bool = false, forceReduceMotion: Bool = false,
         restingExpression: AliveMolibooExpression = .smile,
         externalGaze: Double? = nil, dozing: Bool = false,
         transientExpression: AliveMolibooExpression? = nil, bounceToken: Int = 0) {
        self.rig = rig
        self.providedName = providedName
        self.signal = signal
        self.focusOrDND = focusOrDND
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
    }

    private var name: String { AliveMolibooNaming.displayName(provided: providedName) }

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
            sceneActive: scenePhase == .active, words: words)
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
        .onChange(of: dozing) { _, isDozing in if isDozing { settle() } }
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
        .onChange(of: bounceToken) { _, _ in
            guard compact, !dozing, !signal.isReal else { return }
            lastInteractionAt = Date()
            ignoredTeases = 0
            settle()
            movement = .jump
            movementStartedAt = Date()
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
            applyAmbient(beat)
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

    private func applyAmbient(_ beat: AliveMolibooAmbientBeat) {
        switch beat.movement {
        case .walk, .run:
            if let target = beat.targetFraction {
                travel(toFraction: target, fast: beat.movement == .run,
                       duration: beat.travelSeconds)
            }
        case .jump:
            settle()
            movement = .jump
            movementStartedAt = Date()
        case .rest:
            settle()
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
                        AliveMolibooRigRenderer.draw(rig: rig, frame: scene.frame,
                                                     in: context, size: size,
                                                     centreFraction: scene.centreFraction,
                                                     facing: facing, style: style,
                                                     drawsGround: !compact, largeFigure: compact)
                    }
                    .accessibilityLabel("\(name). \(scene.plan.statusLabel).")
                    if !compact { Text(scene.plan.statusLabel)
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
        // so it looks the way the person is, not its mirror.
        let gaze = externalGaze.map {
            MolibooRigPoint(x: min(1, max(-1, $0)) * facing, y: 0)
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
        return Scene(plan: plan, frame: frame, centreFraction: centre, gaze: gaze)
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
            } else if let response = AliveMolibooBehaviour.poke(region: region) {
                apply(response, for: 1.0)
            }
        } else if roamingPermitted {
            travel(toFraction: Double(point.x / max(size.width, 1)), fast: nil)
        }
    }

    private func region(at point: CGPoint, scene: Scene, size: CGSize) -> String? {
        // The figure as drawn: compact draws it larger, and hit
        // testing the smaller size missed the body the person tapped.
        let figure = AliveMolibooRigRenderer.figureSize(in: size, largeFigure: compact)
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
        let figure = AliveMolibooRigRenderer.figureSize(in: size, largeFigure: compact)
        gazeFrom = scene.gaze
        gazeTo = MolibooRigPoint(
            x: min(1, max(-1, Double(point.x - centre.x) / (figure * 1.4) * facing)),
            y: min(1, max(-1, Double(point.y - centre.y) / (figure * 1.4))))
        gazeChangedAt = Date()
    }

    private func apply(_ response: AliveMolibooBehaviour.TouchResponse, for seconds: Double) {
        expression = response.expression
        expressionStartedAt = Date()
        expressionUntil = Date().addingTimeInterval(seconds)
        impulses = response.impulses
        impulseAt = Date()
    }

    private func travel(toFraction destination: Double, fast: Bool?, duration: Double? = nil) {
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
        journey.begin(toFraction: target, at: now,
                      duration: duration ?? distance / (running ? 0.42 : 0.18))
        movementStartedAt = now
        movement = running ? .run : .walk
    }

    // MARK: - Prototype controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button("Rest") { settle() }
                Button(words.slowVerb) { travel(toFraction: journey.targetFraction < 0.5 ? 0.78 : 0.22, fast: false) }
                Button(words.fastVerb) { travel(toFraction: journey.targetFraction < 0.5 ? 0.82 : 0.18, fast: true) }
                Button(words.hopVerb) {
                    settle()
                    movement = .jump
                    movementStartedAt = Date()
                }
            }
            .disabled(!roamingPermitted)
            HStack(spacing: 8) {
                Button("Smile") { show(.smile, for: 1.6) }
                Button("Laugh") { show(.laugh, for: 1.6) }
                Button("Tease") { show(.tease, for: 1.0) }
                    .disabled(teasing == .off || focusOrDND || signal.isReal)
            }
            ModulaSegmentedControl("Teasing", selection: Binding(
                                       get: { teasing }, set: { teasingRaw = $0.rawValue }),
                                   options: AliveMolibooTeasing.allCases) { $0.label }
            Text("Tap the stage to go there, tap the figure to poke it, rub its belly to tickle it. Resting, working and celebrations only come from real signals — nothing here is mimed, and teasing is yours to turn off.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .buttonStyle(.bordered)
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
    static func figureSize(in size: CGSize, largeFigure: Bool = false) -> Double {
        // Large leaves headroom for the jump arc (the body rises about
        // a quarter of the figure) and room to travel: at the old size
        // a jump clipped the head at the canvas edge and a run had
        // nowhere to go, which is part of why the stage read as still.
        largeFigure ? Double(min(size.width * 0.58, size.height * 0.68))
                    : Double(min(size.width * 0.46, size.height * 0.62))
    }

    static func centre(in size: CGSize, fraction: Double, largeFigure: Bool = false) -> CGPoint {
        let figure = figureSize(in: size, largeFigure: largeFigure)
        return CGPoint(x: size.width * CGFloat(fraction),
                       y: size.height * 0.86 - CGFloat(0.52 * figure))
    }

    private static let ink = Color(red: 0.07, green: 0.13, blue: 0.16)

    static func draw(rig: MolibooRig, frame: MolibooRigFrame, in context: GraphicsContext,
                     size: CGSize, centreFraction: Double, facing: Double,
                     style: AliveMolibooFigureStyle = AliveMolibooFigureStyle(),
                     drawsGround: Bool = true, largeFigure: Bool = false) {
        let figure = figureSize(in: size, largeFigure: largeFigure)
        let centre = centre(in: size, fraction: centreFraction, largeFigure: largeFigure)

        // Ground and a shadow that answers the body's real height.
        var ground = context
        if drawsGround {
            ground.fill(Path(ellipseIn: CGRect(x: size.width * 0.06, y: size.height * 0.80,
                                               width: size.width * 0.88, height: size.height * 0.13)),
                        with: .color(Color(red: 0.72, green: 0.84, blue: 0.68).opacity(0.75)))
        }
        let lift = max(0, 0.06 - (frame.world["body"]?.y ?? 0.06))
        let shadowWidth = figure * (0.78 - min(lift, 0.4) * 0.7)
        ground.fill(Path(ellipseIn: CGRect(
                        x: centre.x - CGFloat(shadowWidth / 2), y: size.height * 0.845,
                        width: CGFloat(shadowWidth), height: CGFloat(figure * 0.09))),
                    // The shadow travels with the figure on every
                    // stage; only the ground itself is the full
                    // stage's own.
                    with: .color(.black.opacity(0.18 - min(lift, 0.4) * 0.2)))

        let parts = Dictionary((rig.parts ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let slots = (rig.slots ?? []).enumerated().sorted {
            $0.element.drawOrder == $1.element.drawOrder
                ? $0.offset < $1.offset : $0.element.drawOrder < $1.element.drawOrder
        }
        for entry in slots {
            let slot = entry.element
            guard let partID = frame.slots[slot.id] ?? nil, let part = parts[partID],
                  part.size.count == 2, let world = frame.world[slot.bone] else { continue }
            var ctx = context
            // DNA silhouette proportions (A1), around the figure's centre.
            ctx.translateBy(x: centre.x, y: centre.y)
            ctx.scaleBy(x: CGFloat(style.scaleX), y: CGFloat(style.scaleY))
            ctx.translateBy(x: -centre.x, y: -centre.y)
            ctx.translateBy(x: centre.x + CGFloat(world.x * figure * facing),
                            y: centre.y + CGFloat(world.y * figure))
            ctx.rotate(by: .degrees(world.rotationDeg * facing))
            ctx.scaleBy(x: CGFloat(world.scaleX * facing), y: CGFloat(world.scaleY))
            ctx.opacity = world.opacity
            draw(part: part, slot: slot.id, in: ctx, style: style,
                 width: part.size[0] * figure, height: part.size[1] * figure)
        }
    }

    private static func rect(_ w: Double, _ h: Double, dx: Double = 0, dy: Double = 0) -> CGRect {
        CGRect(x: -w / 2 + dx, y: -h / 2 + dy, width: w, height: h)
    }

    private static func arc(_ w: Double, _ h: Double, down: Bool) -> Path {
        Path { path in
            path.move(to: CGPoint(x: -w / 2, y: down ? -h / 2 : h / 2))
            path.addQuadCurve(to: CGPoint(x: w / 2, y: down ? -h / 2 : h / 2),
                              control: CGPoint(x: 0, y: down ? h : -h))
        }
    }

    private static func draw(part: MolibooRig.Part, slot: String, in ctx: GraphicsContext,
                             style: AliveMolibooFigureStyle,
                             width w: Double, height h: Double) {
        var ctx = ctx
        let light = style.primary, mid = style.mid, dark = style.secondary, coral = style.accent
        let line = max(2, w * 0.11)
        switch (slot, part.ref) {
        case ("body", "native:drop"):
            // A wisp: round head tapering to a tail, never legs.
            var drop = Path()
            drop.move(to: CGPoint(x: 0, y: h * 0.72))
            drop.addQuadCurve(to: CGPoint(x: -w / 2, y: -h * 0.05),
                              control: CGPoint(x: -w * 0.34, y: h * 0.42))
            drop.addQuadCurve(to: CGPoint(x: 0, y: -h / 2), control: CGPoint(x: -w * 0.42, y: -h * 0.52))
            drop.addQuadCurve(to: CGPoint(x: w / 2, y: -h * 0.05), control: CGPoint(x: w * 0.42, y: -h * 0.52))
            drop.addQuadCurve(to: CGPoint(x: 0, y: h * 0.72), control: CGPoint(x: w * 0.34, y: h * 0.42))
            ctx.fill(drop, with: .linearGradient(
                Gradient(colors: [light, mid, dark]),
                startPoint: CGPoint(x: -w * 0.25, y: -h / 2), endPoint: CGPoint(x: w * 0.2, y: h / 2)))
            ctx.fill(Path(ellipseIn: rect(w * 0.52, h * 0.44, dy: h * 0.10)),
                     with: .color(.white.opacity(0.32)))
            ctx.fill(Path(ellipseIn: rect(w * 0.32, h * 0.15, dx: -w * 0.14, dy: -h * 0.34)),
                     with: .color(.white.opacity(0.35)))
            for side in [-1.0, 1.0] {
                ctx.fill(Path(ellipseIn: rect(w * 0.15, h * 0.08, dx: side * w * 0.29, dy: h * 0.03)),
                         with: .color(coral.opacity(0.45)))
            }
        case ("body", _):
            ctx.fill(Path(ellipseIn: rect(w, h)), with: .linearGradient(
                Gradient(colors: [light, mid, dark]),
                startPoint: CGPoint(x: -w * 0.25, y: -h / 2), endPoint: CGPoint(x: w * 0.2, y: h / 2)))
            // Belly and a soft crown highlight: one body, not a flat disc.
            ctx.fill(Path(ellipseIn: rect(w * 0.62, h * 0.52, dy: h * 0.18)),
                     with: .color(Color(red: 0.90, green: 0.98, blue: 0.93).opacity(0.9)))
            ctx.fill(Path(ellipseIn: rect(w * 0.34, h * 0.16, dx: -w * 0.14, dy: -h * 0.34)),
                     with: .color(.white.opacity(0.35)))
            for side in [-1.0, 1.0] {
                ctx.fill(Path(ellipseIn: rect(w * 0.16, h * 0.08, dx: side * w * 0.30, dy: h * 0.05)),
                         with: .color(coral.opacity(0.45)))
            }
        case ("armL", _), ("armR", _):
            ctx.fill(Path(ellipseIn: rect(w, h)), with: .color(dark))
            ctx.fill(Path(ellipseIn: rect(w * 0.82, h * 0.42, dy: h * 0.30)), with: .color(mid))
        case ("footL", _), ("footR", _):
            ctx.fill(Path(ellipseIn: rect(w, h)), with: .color(dark))
            // Toes, so a step reads as a foot landing, not an ellipse sliding.
            for offset in [-0.22, 0.0, 0.22] {
                var toe = Path()
                toe.move(to: CGPoint(x: w * offset, y: -h * 0.32))
                toe.addLine(to: CGPoint(x: w * offset, y: h * 0.05))
                ctx.stroke(toe, with: .color(ink.opacity(0.45)),
                           style: StrokeStyle(lineWidth: max(1.5, w * 0.05), lineCap: .round))
            }
        case (_, "native:eye/bead"):
            ctx.fill(Path(ellipseIn: rect(w, h)), with: .color(ink))
            ctx.fill(Path(ellipseIn: rect(w * 0.58, h * 0.58, dy: h * 0.08)),
                     with: .color(Color(red: 0.10, green: 0.35, blue: 0.42)))
            ctx.fill(Path(ellipseIn: rect(w * 0.34, h * 0.34, dx: -w * 0.12, dy: -h * 0.16)),
                     with: .color(.white))
            ctx.fill(Path(ellipseIn: rect(w * 0.14, h * 0.14, dx: w * 0.16, dy: h * 0.14)),
                     with: .color(.white.opacity(0.85)))
        case (_, "native:eye/happy"):
            ctx.stroke(arc(w, h, down: false), with: .color(ink),
                       style: StrokeStyle(lineWidth: line, lineCap: .round))
        case (_, "native:eye/narrow"):
            // New in A2: a lidded, knowing eye — the tease the art could
            // not draw before. Heavy lid, small pupil under it.
            ctx.fill(Path(ellipseIn: rect(w * 0.42, h * 0.9, dy: h * 0.18)), with: .color(ink))
            ctx.stroke(arc(w, h * 0.8, down: true), with: .color(ink),
                       style: StrokeStyle(lineWidth: line * 1.15, lineCap: .round))
        case (_, "native:brow"):
            // New in A2. Brows mirror, so an expression can be lopsided.
            let rise = slot == "browL" ? -h * 0.7 : h * 0.7
            var brow = Path()
            brow.move(to: CGPoint(x: -w / 2, y: rise))
            brow.addQuadCurve(to: CGPoint(x: w / 2, y: -rise), control: CGPoint(x: 0, y: -h * 1.4))
            ctx.stroke(brow, with: .color(ink.opacity(0.8)),
                       style: StrokeStyle(lineWidth: max(2, h * 0.55), lineCap: .round))
        case (_, "native:mouth/open-smile"):
            var mouth = Path()
            mouth.move(to: CGPoint(x: -w / 2, y: -h * 0.35))
            mouth.addQuadCurve(to: CGPoint(x: w / 2, y: -h * 0.35), control: CGPoint(x: 0, y: -h * 0.05))
            mouth.addQuadCurve(to: CGPoint(x: -w / 2, y: -h * 0.35), control: CGPoint(x: 0, y: h * 1.15))
            ctx.fill(mouth, with: .color(Color(red: 0.25, green: 0.08, blue: 0.12)))
            ctx.fill(Path(ellipseIn: rect(w * 0.52, h * 0.42, dy: h * 0.28)), with: .color(coral))
        case (_, "native:mouth/small"):
            ctx.stroke(arc(w, h, down: true), with: .color(ink),
                       style: StrokeStyle(lineWidth: max(2, w * 0.14), lineCap: .round))
        case (_, "native:mouth/smile"):
            ctx.stroke(arc(w, h * 1.4, down: true), with: .color(ink),
                       style: StrokeStyle(lineWidth: line, lineCap: .round))
        case (_, "native:wing"):
            ctx.fill(Path(ellipseIn: rect(w, h)), with: .color(coral.opacity(0.55)))
            ctx.fill(Path(ellipseIn: rect(w * 0.68, h * 0.55, dy: h * 0.28)),
                     with: .color(coral.opacity(0.35)))
        case (_, "native:ear"):
            ctx.fill(Path(ellipseIn: rect(w, h)), with: .color(dark))
            ctx.fill(Path(ellipseIn: rect(w * 0.55, h * 0.55, dy: h * 0.08)),
                     with: .color(coral.opacity(0.7)))
        case (_, "native:tail"):
            ctx.fill(Path(ellipseIn: rect(w, h)), with: .color(dark))
            ctx.fill(Path(ellipseIn: rect(w * 0.34, h * 0.9, dx: w * 0.36)),
                     with: .color(coral))
        case (_, "native:crest"):
            var stem = Path()
            stem.move(to: CGPoint(x: 0, y: h * 0.9))
            stem.addQuadCurve(to: CGPoint(x: 0, y: h * 0.2), control: CGPoint(x: w * 0.3, y: h * 0.55))
            ctx.stroke(stem, with: .color(dark),
                       style: StrokeStyle(lineWidth: max(2, w * 0.14), lineCap: .round))
            ctx.fill(Path(ellipseIn: rect(w, h)), with: .color(coral))
            ctx.fill(Path(ellipseIn: rect(w * 0.36, h * 0.36, dx: -w * 0.14, dy: -h * 0.16)),
                     with: .color(.white.opacity(0.65)))
        default:
            break
        }
        // DNA eyes, worn over the bead: sleepy is lidded, sparkle and
        // bright catch more light. Expression slot swaps still win,
        // because only the bead is touched.
        if part.ref == "native:eye/bead" {
            switch style.eyeSet {
            case "sleepy":
                ctx.stroke(arc(w * 1.15, h * 0.5, down: true), with: .color(ink),
                           style: StrokeStyle(lineWidth: max(2, w * 0.16), lineCap: .round))
            case "sparkle", "bright":
                ctx.fill(Path(ellipseIn: rect(w * 0.2, h * 0.2, dx: w * 0.2, dy: -h * 0.3)),
                         with: .color(.white))
            default:
                break
            }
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
        case "tall": (0.88, 1.12)
        case "wide": (1.14, 0.9)
        case "small": (0.86, 0.86)
        default: (1, 1)
        }
        // The same fallbacks the static DNA figure already uses, so the
        // alive figure is the same being, moving — not a recoloured one.
        let primary = Color(genesisHex: dna.palettePrimary ?? "#8A6BE8")
        let secondary = Color(genesisHex: dna.paletteSecondary ?? "#3A3FA8")
        return AliveMolibooResidentFigure(
            rig: rig,
            style: AliveMolibooFigureStyle(
                primary: primary, secondary: secondary, mid: primary,
                accent: Color(genesisHex: dna.paletteAccent ?? "#FF8AC2"),
                scaleX: proportions.0, scaleY: proportions.1,
                eyeSet: ["round", "sparkle", "sleepy", "bright"].contains(dna.eyes ?? "")
                    ? (dna.eyes ?? "round") : "round"),
            personality: MolibooRigEvaluator.personalityFromDNA(
                curiosity: dna.curiosity.map(Double.init), energy: dna.energy.map(Double.init),
                sociability: dna.sociability.map(Double.init),
                humour: dna.humour, patience: dna.patience),
            clipNames: clips, words: words,
            formLabel: "\(body.capitalized) · born to you · first alive art")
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
    var compact = false
    var forceReduceMotion = false
    var restingExpression: AliveMolibooExpression = .smile
    var externalGaze: Double?
    var dozing = false
    var transientExpression: AliveMolibooExpression?
    var bounceToken = 0

    var body: some View {
        if let figure = AliveMolibooResidentFigure.resolve(dna: companion.dna) {
            AliveMolibooStagePrototypeView(
                rig: figure.rig, providedName: companion.personalName,
                signal: signal, focusOrDND: focusOrDND, style: figure.style,
                personality: figure.personality, clipNames: figure.clipNames,
                words: figure.words, formLabel: figure.formLabel,
                compact: compact, forceReduceMotion: forceReduceMotion,
                restingExpression: restingExpression, externalGaze: externalGaze,
                dozing: dozing, transientExpression: transientExpression,
                bounceToken: bounceToken)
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
