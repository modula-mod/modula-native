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
// final character art. Slice 2 (D1) added the proud eye/mouth pair here
// and the wink/smirking pair in the sprite painter; curious, surprised,
// thinking and focused faces still do not exist, so work is a still
// figure and a label rather than mimed typing. A human judges charm
// before any scale.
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
    /// The World's current mode (Slice 2): posture for the life
    /// driver — tempo, amplitude, gaze and mischief leans.
    var mode: MolibooMode = .companion
    /// The World's most pressing need, when the need bubble is
    /// showing: the driver glances at it (and, for hunger, at the
    /// Full ring first). Nil when no bubble stands.
    var topNeed: MolibooNeed?
    /// A one-shot glance request from the owner (the care control
    /// just tapped): `glanceToken` changing fires `glanceTarget`.
    var glanceTarget: MolibooLifeGlance = .user
    var glanceToken = 0

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || forceReduceMotion }
    @Environment(\.scenePhase) private var scenePhase

    /// The person's option, kept on the device and purged with the
    /// account (AccountScopedDefaultsPurge). Never a DNA verdict.
    @AppStorage("moliboo.alive.teasing") private var teasingRaw = AliveMolibooTeasing.gentle.rawValue
    private var teasing: AliveMolibooTeasing { AliveMolibooTeasing(rawValue: teasingRaw) ?? .gentle }
    /// The one owner of this figure's life (Slice 2): movement,
    /// expression, journey, gaze, springs, touch and the ambient
    /// cycle all live in the driver; this view is its stage, its
    /// gesture surface and its sound desk.
    @State private var driver: MolibooLifeDriver
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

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
         onReaction: ((String, Double) -> Void)? = nil, voice: MolibooVoice? = nil,
         mode: MolibooMode = .companion, topNeed: MolibooNeed? = nil,
         glanceTarget: MolibooLifeGlance = .user, glanceToken: Int = 0) {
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
        self.mode = mode
        self.topNeed = topNeed
        self.glanceTarget = glanceTarget
        self.glanceToken = glanceToken
        let driver = MolibooLifeDriver(rig: rig, style: style, personality: personality,
                                       clipNames: clipNames, words: words, compact: compact)
        driver.signal = signal
        driver.focusOrDND = focusOrDND
        driver.dozing = dozing
        driver.restingExpression = restingExpression
        driver.externalGaze = externalGaze
        driver.ambientLife = ambientLife
        driver.outfit = outfit
        driver.mode = mode
        self._driver = State(initialValue: driver)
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
    /// Whether the behaviour plan would let this figure roam right
    /// now, from the driver's one context.
    private var roamingPermitted: Bool { driver.roamingPermitted }

    /// Push every current input into the driver and re-install its
    /// side-effect handlers against this body's fences. Called on
    /// appear and from every input's change handler, before the
    /// driver's own event method runs, so the driver never decides
    /// from a value this view has already moved past.
    private func syncDriver() {
        driver.signal = signal
        driver.focusOrDND = focusOrDND
        driver.dozing = dozing
        driver.restingExpression = restingExpression
        driver.externalGaze = externalGaze
        driver.teasing = teasing
        driver.reduceMotion = reduceMotion
        driver.lowPower = lowPower
        driver.sceneActive = scenePhase == .active
        driver.ambientLife = ambientLife
        driver.outfit = outfit
        driver.mode = mode
        driver.style = style
        driver.reactionHandler = onReaction
        let fences = stageSoundFences
        let voice = voice
        driver.soundHandler = { cue, origin, travelSeconds in
            MolibooSounds.play(cue, voice: voice, origin: origin,
                               fences: fences, travelSeconds: travelSeconds)
        }
        driver.hapticHandler = { HapticEngine.shared.play(.selection) }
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
        .onAppear { syncDriver() }
        .onChange(of: lowPower) { _, _ in syncDriver() }
        .onChange(of: teasing) { _, _ in syncDriver() }
        .onChange(of: externalGaze) { _, _ in syncDriver() }
        .onChange(of: restingExpression) { _, _ in syncDriver() }
        .onChange(of: mode) { _, _ in syncDriver() }
        .onChange(of: outfit) { _, _ in syncDriver() }
        .onChange(of: scenePhase) { _, _ in syncDriver() }
        .onChange(of: signal) { old, new in
            syncDriver()
            driver.signalChanged(from: old, to: new)
        }
        .onChange(of: roamingPermitted) { _, permitted in
            driver.roamingPermissionChanged(to: permitted)
        }
        .onChange(of: dozing) { was, _ in
            syncDriver()
            driver.dozingChanged(was: was)
        }
        .onChange(of: focusOrDND) { _, fenced in
            syncDriver()
            driver.focusChanged(to: fenced)
        }
        .onChange(of: transientExpression) { _, reaction in
            syncDriver()
            driver.transientChanged(to: reaction)
        }
        .onChange(of: careReaction) { _, care in
            syncDriver()
            driver.careChanged(to: care)
        }
        .onChange(of: bounceToken) { _, _ in
            syncDriver()
            driver.bounceChanged()
        }
        .onChange(of: topNeed) { _, need in
            syncDriver()
            driver.noteNeed(need)
        }
        .onChange(of: glanceToken) { _, _ in
            syncDriver()
            driver.glance(glanceTarget)
        }
        .task(id: ambientFences) {
            syncDriver()
            await driver.runAmbient(fences: ambientFences)
        }
    }

    // MARK: - Stage

    private var stage: some View {
        // 60 fps at most, 15 in Low Power, a held pose in Reduce Motion,
        // and paused entirely when the scene is not active.
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : (lowPower ? 1.0 / 15 : (compact ? 1.0 / 30 : 1.0 / 60)),
                                paused: scenePhase != .active)) { timeline in
            GeometryReader { geometry in
                let scene = driver.scene(at: timeline.date)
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
                                                     facing: driver.facing, style: style,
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

    // MARK: - Touch
    //
    // Geometry lives here (hit regions, the finger's stage point);
    // every answer lives in the driver (poke, tickle, travel).

    private func touchGesture(scene: MolibooLifeScene, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                look(toward: value.location, in: size, from: scene)
                let travelled = hypot(value.translation.width, value.translation.height)
                guard travelled > 18,
                      region(at: value.location, scene: scene, size: size) == "belly" else { return }
                if let lastTickleAt = driver.lastTickleAt,
                   Date().timeIntervalSince(lastTickleAt) < 0.35 { return }
                driver.tickle()
            }
            .onEnded { value in
                guard hypot(value.translation.width, value.translation.height) < 10 else { return }
                handleTap(at: value.location, scene: scene, size: size, bellyTickles: false)
            }
    }

    /// A tap on the compact World stage. Simultaneous, so the World's
    /// ripple, speech, double-tap-to-chat and long-press all keep
    /// working and the page still scrolls.
    private func compactTap(scene: MolibooLifeScene, size: CGSize) -> some Gesture {
        SpatialTapGesture().onEnded { value in
            handleTap(at: value.location, scene: scene, size: size, bellyTickles: true)
        }
    }

    /// Tap the figure and it answers from the part touched — on the
    /// World stage a belly tap tickles (and, kindly, enough is enough
    /// by the fourth); tap empty stage and it goes there, when the
    /// plan allows roaming at all.
    private func handleTap(at point: CGPoint, scene: MolibooLifeScene, size: CGSize, bellyTickles: Bool) {
        driver.noteInteraction()
        look(toward: point, in: size, from: scene)
        if let region = region(at: point, scene: scene, size: size) {
            if bellyTickles, region == "belly" {
                driver.tickle()
            } else {
                driver.poke(region: region)
            }
        } else if driver.roamingPermitted {
            driver.travel(toFraction: Double(point.x / max(size.width, 1)), fast: nil)
        }
    }

    private func region(at point: CGPoint, scene: MolibooLifeScene, size: CGSize) -> String? {
        // The figure as drawn: compact draws it larger, and hit
        // testing the smaller size missed the body the person tapped.
        let figure = AliveMolibooRigRenderer.effectiveFigureSize(in: size, largeFigure: compact, outfit: outfit, family: rig.family)
        let centre = AliveMolibooRigRenderer.centre(in: size, fraction: scene.centreFraction,
                                                    largeFigure: compact)
        // Undo the facing flip so the rig is hit in its own coordinates.
        let rigPoint = MolibooRigPoint(
            x: Double(point.x - centre.x) / figure * driver.facing,
            y: Double(point.y - centre.y) / figure)
        return MolibooRigEvaluator.hitTest(rig, world: scene.frame.world, point: rigPoint)
    }

    private func look(toward point: CGPoint, in size: CGSize, from scene: MolibooLifeScene) {
        let centre = AliveMolibooRigRenderer.centre(in: size, fraction: scene.centreFraction,
                                                    largeFigure: compact)
        let figure = AliveMolibooRigRenderer.effectiveFigureSize(in: size, largeFigure: compact, outfit: outfit, family: rig.family)
        driver.look(to: MolibooRigPoint(
            x: min(1, max(-1, Double(point.x - centre.x) / (figure * 1.4) * driver.facing)),
            y: min(1, max(-1, Double(point.y - centre.y) / (figure * 1.4)))))
    }

    // MARK: - Prototype controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button("Rest") { driver.settle() }
                Button(words.slowVerb) { driver.travel(toFraction: driver.journeyTarget < 0.5 ? 0.78 : 0.22, fast: false) }
                Button(words.fastVerb) { driver.travel(toFraction: driver.journeyTarget < 0.5 ? 0.82 : 0.18, fast: true) }
                Button(words.hopVerb) { driver.startJump(origin: .direct) }
            }
            .disabled(!roamingPermitted)
            HStack(spacing: 8) {
                Button("Smile") { driver.show(.smile, for: 1.6) }
                Button("Laugh") { driver.show(.laugh, for: 1.6) }
                Button("Tease") { driver.show(.tease, for: 1.0) }
                    .disabled(teasing == .off || focusOrDND || signal.isReal)
            }
            // Only a sprite figure can do these; a v1 or rig-held
            // being is never offered buttons its body cannot answer.
            if driver.spriteCapable {
                HStack(spacing: 8) {
                    Button("Wave") { driver.react(.wave) }
                    Button("Spin") { driver.react(.spin) }
                    Button("Sniff") { driver.react(.sniff) }
                    Button("Yawn") { driver.react(.yawn) }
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
    /// tease (one narrow eye, one bead) and for proud (Slice 2, D1 —
    /// the raised brows are half the read, and the proud clip moves
    /// the brow bones). Rest, smile, laugh and sleepy have no brows
    /// and no lashes, whatever an older rig defaults to.
    static func showsBrows(slots: [String: String?]) -> Bool {
        let eyes = [slots["eyeL"] ?? nil, slots["eyeR"] ?? nil]
        return (eyes.contains("eyeNarrow") && eyes.contains("eyeBead"))
            || eyes.contains("eyeProud")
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
        case (_, "native:eye/proud"):
            // The proud eye (Slice 2, D1): a happy arc raised higher,
            // worn with the brow slots the proud clip lifts — pride
            // reads in the brows, the eyes just shine.
            var p = Path()
            p.move(to: CGPoint(x: -w * 0.46, y: h * 0.30))
            p.addQuadCurve(to: CGPoint(x: w * 0.46, y: h * 0.30), control: CGPoint(x: 0, y: -h * 1.05))
            ctx.stroke(p, with: .color(ink),
                       style: StrokeStyle(lineWidth: max(2.5, w * 0.13), lineCap: .round))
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
        case (_, "native:mouth/proud"):
            // The proud mouth (Slice 2, D1): a settled, satisfied
            // smile — one level stroked arc, corners even, no grin.
            var p = Path()
            p.move(to: CGPoint(x: -w * 0.48, y: -h * 0.05))
            p.addQuadCurve(to: CGPoint(x: w * 0.48, y: -h * 0.05), control: CGPoint(x: 0, y: h * 0.95))
            ctx.stroke(p, with: .color(ink),
                       style: StrokeStyle(lineWidth: max(2.5, w * 0.14), lineCap: .round))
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
    var mode: MolibooMode = .companion
    var topNeed: MolibooNeed?
    var glanceTarget: MolibooLifeGlance = .user
    var glanceToken = 0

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
                bounceToken: bounceToken, careReaction: careReaction, outfit: outfit, ambientLife: ambientLife, onReaction: onReaction, voice: figure.voice,
                mode: mode, topNeed: topNeed, glanceTarget: glanceTarget, glanceToken: glanceToken)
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
