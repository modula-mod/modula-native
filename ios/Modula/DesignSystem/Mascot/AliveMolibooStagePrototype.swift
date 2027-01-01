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
/// Deterministic, DNA-derived anatomical & visual traits so every born Moliboo
/// has a distinct, collectible silhouette, articulated hands, crest, eyes,
/// cheeks, and coat markings — shared by both the live rig renderer and the
/// DNA Trait Inspector so the character on stage and its traits always agree.
struct MolibooCharacterTraits: Equatable, Sendable {
    var bodySilhouette: String = "plushPear"
    var handStyle: String = "pawBeans"
    var crestStyle: String = "luminousBud"
    var eyeStyle: String = "sparkleDeep"
    var cheekStyle: String = "warmRose"
    var markingStyle: String = "bellyCrescent"
    var hasFeet: Bool = true

    var bodySilhouetteLabel: String {
        switch bodySilhouette {
        case "plushPear": return "Plush Pear"
        case "mochiCloud": return "Mochi Cloud"
        case "acornDrop": return "Acorn Drop"
        case "roundPebble": return "Round Pebble"
        case "spiritBell": return "Spirit Bell"
        case "sproutOrb": return "Sprout Orb"
        default: return "Plush Pear"
        }
    }

    var handStyleLabel: String {
        switch handStyle {
        case "pawBeans": return "Paw Beans"
        case "cozyMittens": return "Cozy Mittens"
        case "leafyCuffs": return "Leafy Cuffs"
        case "starBracelets": return "Star Bracelets"
        case "spiritHands": return "Spirit Hands"
        case "plushSleeves": return "Plush Sleeves"
        default: return "Paw Beans"
        }
    }

    var crestStyleLabel: String {
        switch crestStyle {
        case "luminousBud": return "Luminous Bud"
        case "twinSprout": return "Twin Sprout"
        case "starAntenna": return "Star Antenna"
        case "petalCrown": return "Petal Crown"
        case "tuftPlume": return "Tuft Plume"
        default: return "Luminous Bud"
        }
    }

    var eyeStyleLabel: String {
        switch eyeStyle {
        case "sparkleDeep": return "Sparkle Deep"
        case "starryWide": return "Starry Wide"
        case "gentleAlmond": return "Gentle Almond"
        case "catCurious": return "Cat Curious"
        case "buttonBright": return "Button Bright"
        default: return "Sparkle Deep"
        }
    }

    var cheekStyleLabel: String {
        switch cheekStyle {
        case "warmRose": return "Warm Rose"
        case "peachFreckles": return "Peach Freckles"
        case "starDust": return "Star Dust"
        case "softWhiskers": return "Soft Whiskers"
        default: return "Warm Rose"
        }
    }

    var markingStyleLabel: String {
        switch markingStyle {
        case "bellyCrescent": return "Belly Crescent"
        case "foreheadStar": return "Forehead Star"
        case "ombreCrown": return "Ombré Crown"
        case "constellation": return "Constellation"
        case "creamBelly": return "Cream Belly"
        default: return "Belly Crescent"
        }
    }

    static func derive(from dna: MolibooGenesisDNA) -> MolibooCharacterTraits {
        let body = (dna.body ?? "orb").lowercased()
        let key = [
            body,
            dna.silhouette ?? "",
            dna.eyes ?? "",
            dna.humour ?? dna.patience ?? "",
            dna.palettePrimary ?? "",
            dna.paletteSecondary ?? "",
            dna.paletteAccent ?? "",
            dna.curiosity.map(String.init) ?? "",
            dna.energy.map(String.init) ?? "",
            dna.sociability.map(String.init) ?? "",
        ].joined(separator: "|")

        // FNV-1a 64-bit deterministic hash (pure, cross-run stable)
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }

        let silhouettes: [String] = switch body {
        case "wisp": ["spiritBell", "acornDrop"]
        case "puff": ["mochiCloud", "plushPear", "sproutOrb"]
        case "orb": ["plushPear", "sproutOrb", "roundPebble", "mochiCloud"]
        case "sprite": ["acornDrop", "plushPear", "sproutOrb"]
        default: ["plushPear", "acornDrop", "roundPebble", "mochiCloud"]
        }
        let hands: [String] = switch body {
        case "wisp": ["spiritHands", "starBracelets", "leafyCuffs"]
        case "orb": ["pawBeans", "starBracelets", "cozyMittens", "leafyCuffs"]
        case "sprite": ["leafyCuffs", "starBracelets", "spiritHands", "cozyMittens"]
        default: ["pawBeans", "cozyMittens", "plushSleeves", "starBracelets"]
        }
        let crests = ["luminousBud", "twinSprout", "starAntenna", "petalCrown", "tuftPlume"]
        let eyes: [String] = switch (dna.eyes ?? "round").lowercased() {
        case "bright", "sparkle": ["sparkleDeep", "starryWide", "buttonBright"]
        case "sleepy": ["gentleAlmond", "catCurious"]
        default: ["sparkleDeep", "starryWide", "gentleAlmond", "catCurious", "buttonBright"]
        }
        let cheeks = ["warmRose", "peachFreckles", "starDust", "softWhiskers"]
        let markings = ["bellyCrescent", "foreheadStar", "ombreCrown", "constellation", "creamBelly"]

        return MolibooCharacterTraits(
            bodySilhouette: silhouettes[Int(hash % UInt64(silhouettes.count))],
            handStyle: hands[Int((hash >> 6) % UInt64(hands.count))],
            crestStyle: crests[Int((hash >> 12) % UInt64(crests.count))],
            eyeStyle: eyes[Int((hash >> 18) % UInt64(eyes.count))],
            cheekStyle: cheeks[Int((hash >> 24) % UInt64(cheeks.count))],
            markingStyle: markings[Int((hash >> 30) % UInt64(markings.count))],
            hasFeet: body != "wisp"
        )
    }
}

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
    var characterTraits = MolibooCharacterTraits()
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
        // Two-layer grounded ambient-occlusion floor shadow: soft wide penumbra + tight dark foot contact core
        let wideRect = shadowRect.insetBy(dx: -shadowRect.width * 0.18, dy: -shadowRect.height * 0.24)
        context.fill(Path(ellipseIn: wideRect), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color(red: 0.10, green: 0.08, blue: 0.14).opacity(max(0.06, 0.26 - lift * 0.28)), location: 0),
                .init(color: .clear, location: 1)
            ]),
            center: CGPoint(x: shadowRect.midX, y: shadowRect.midY),
            startRadius: 0, endRadius: CGFloat(wideRect.width / 2)))
        let coreRect = shadowRect.insetBy(dx: shadowRect.width * 0.18, dy: shadowRect.height * 0.18)
        context.fill(Path(ellipseIn: coreRect), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color(red: 0.08, green: 0.06, blue: 0.12).opacity(max(0.08, 0.42 - lift * 0.40)), location: 0),
                .init(color: .clear, location: 1)
            ]),
            center: CGPoint(x: shadowRect.midX, y: shadowRect.midY),
            startRadius: 0, endRadius: CGFloat(coreRect.width / 2)))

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

    /// Sculpted, organic plush character silhouettes per DNA variant —
    /// never a flat-bottomed dome blob: each contour has a rounded crown,
    /// gentle cheek/belly taper, and a soft curved base.
    private static func sculptedBodyPath(variant: String, w: Double, h: Double) -> Path {
        var p = Path()
        switch variant {
        case "mochiCloud":
            // Pillowy cloud-plush with soft upper cheek lobes and rounded base
            p.move(to: CGPoint(x: 0, y: -h * 0.50))
            p.addCurve(to: CGPoint(x: w * 0.44, y: -h * 0.14),
                       control1: CGPoint(x: w * 0.24, y: -h * 0.51),
                       control2: CGPoint(x: w * 0.43, y: -h * 0.36))
            p.addCurve(to: CGPoint(x: w * 0.50, y: h * 0.18),
                       control1: CGPoint(x: w * 0.52, y: -h * 0.02),
                       control2: CGPoint(x: w * 0.54, y: h * 0.08))
            p.addCurve(to: CGPoint(x: w * 0.24, y: h * 0.48),
                       control1: CGPoint(x: w * 0.46, y: h * 0.36),
                       control2: CGPoint(x: w * 0.36, y: h * 0.46))
            p.addCurve(to: CGPoint(x: -w * 0.24, y: h * 0.48),
                       control1: CGPoint(x: w * 0.10, y: h * 0.53),
                       control2: CGPoint(x: -w * 0.10, y: h * 0.53))
            p.addCurve(to: CGPoint(x: -w * 0.50, y: h * 0.18),
                       control1: CGPoint(x: -w * 0.36, y: h * 0.46),
                       control2: CGPoint(x: -w * 0.46, y: h * 0.36))
            p.addCurve(to: CGPoint(x: -w * 0.44, y: -h * 0.14),
                       control1: CGPoint(x: -w * 0.54, y: h * 0.08),
                       control2: CGPoint(x: -w * 0.52, y: -h * 0.02))
            p.addCurve(to: CGPoint(x: 0, y: -h * 0.50),
                       control1: CGPoint(x: -w * 0.43, y: -h * 0.36),
                       control2: CGPoint(x: -w * 0.24, y: -h * 0.51))
        case "acornDrop":
            // Cozy sculpted pear-acorn with rounded crown and cuddly rounded bottom
            p.move(to: CGPoint(x: 0, y: -h * 0.52))
            p.addCurve(to: CGPoint(x: w * 0.45, y: -h * 0.08),
                       control1: CGPoint(x: w * 0.28, y: -h * 0.52),
                       control2: CGPoint(x: w * 0.46, y: -h * 0.32))
            p.addCurve(to: CGPoint(x: w * 0.36, y: h * 0.38),
                       control1: CGPoint(x: w * 0.48, y: h * 0.14),
                       control2: CGPoint(x: w * 0.46, y: h * 0.28))
            p.addCurve(to: CGPoint(x: 0, y: h * 0.52),
                       control1: CGPoint(x: w * 0.26, y: h * 0.49),
                       control2: CGPoint(x: w * 0.12, y: h * 0.52))
            p.addCurve(to: CGPoint(x: -w * 0.36, y: h * 0.38),
                       control1: CGPoint(x: -w * 0.12, y: h * 0.52),
                       control2: CGPoint(x: -w * 0.26, y: h * 0.49))
            p.addCurve(to: CGPoint(x: -w * 0.45, y: -h * 0.08),
                       control1: CGPoint(x: -w * 0.46, y: h * 0.28),
                       control2: CGPoint(x: -w * 0.48, y: h * 0.14))
            p.addCurve(to: CGPoint(x: 0, y: -h * 0.52),
                       control1: CGPoint(x: -w * 0.46, y: -h * 0.32),
                       control2: CGPoint(x: -w * 0.28, y: -h * 0.52))
        case "roundPebble", "sproutOrb":
            // Collectible vinyl-plush rounded silhouette with subtle cheek fullness
            p.move(to: CGPoint(x: 0, y: -h * 0.51))
            p.addCurve(to: CGPoint(x: w * 0.49, y: h * 0.04),
                       control1: CGPoint(x: w * 0.30, y: -h * 0.51),
                       control2: CGPoint(x: w * 0.49, y: -h * 0.28))
            p.addCurve(to: CGPoint(x: w * 0.28, y: h * 0.46),
                       control1: CGPoint(x: w * 0.49, y: h * 0.28),
                       control2: CGPoint(x: w * 0.41, y: h * 0.41))
            p.addCurve(to: CGPoint(x: -w * 0.28, y: h * 0.46),
                       control1: CGPoint(x: w * 0.12, y: h * 0.53),
                       control2: CGPoint(x: -w * 0.12, y: h * 0.53))
            p.addCurve(to: CGPoint(x: -w * 0.49, y: h * 0.04),
                       control1: CGPoint(x: -w * 0.41, y: h * 0.41),
                       control2: CGPoint(x: -w * 0.49, y: h * 0.28))
            p.addCurve(to: CGPoint(x: 0, y: -h * 0.51),
                       control1: CGPoint(x: -w * 0.49, y: -h * 0.28),
                       control2: CGPoint(x: -w * 0.30, y: -h * 0.51))
        case "spiritBell":
            return dropPath(w: w, h: h)
        default:
            // "plushPear": iconic sculpted plush silhouette — gently tapered
            // head curving into fuller cozy cheeks & a soft rounded belly base
            p.move(to: CGPoint(x: 0, y: -h * 0.52))
            p.addCurve(to: CGPoint(x: w * 0.43, y: -h * 0.12),
                       control1: CGPoint(x: w * 0.24, y: -h * 0.52),
                       control2: CGPoint(x: w * 0.40, y: -h * 0.36))
            p.addCurve(to: CGPoint(x: w * 0.49, y: h * 0.18),
                       control1: CGPoint(x: w * 0.47, y: h * 0.01),
                       control2: CGPoint(x: w * 0.51, y: h * 0.09))
            p.addCurve(to: CGPoint(x: w * 0.25, y: h * 0.48),
                       control1: CGPoint(x: w * 0.47, y: h * 0.35),
                       control2: CGPoint(x: w * 0.37, y: h * 0.45))
            p.addCurve(to: CGPoint(x: -w * 0.25, y: h * 0.48),
                       control1: CGPoint(x: w * 0.11, y: h * 0.53),
                       control2: CGPoint(x: -w * 0.11, y: h * 0.53))
            p.addCurve(to: CGPoint(x: -w * 0.49, y: h * 0.18),
                       control1: CGPoint(x: -w * 0.37, y: h * 0.45),
                       control2: CGPoint(x: -w * 0.47, y: h * 0.35))
            p.addCurve(to: CGPoint(x: -w * 0.43, y: -h * 0.12),
                       control1: CGPoint(x: -w * 0.51, y: h * 0.09),
                       control2: CGPoint(x: -w * 0.47, y: h * 0.01))
            p.addCurve(to: CGPoint(x: 0, y: -h * 0.52),
                       control1: CGPoint(x: -w * 0.40, y: -h * 0.36),
                       control2: CGPoint(x: -w * 0.24, y: -h * 0.52))
        }
        p.closeSubpath()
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

    /// Plush grounded feet peeking out below non-wisp bodies so floating-blob
    /// beings have real collectible anatomy instead of a flat bottom shelf.
    private static func drawPlushFeet(w: Double, h: Double, pal: AliveMolibooPalette,
                                      in ctx: GraphicsContext) {
        let footW = w * 0.21
        let footH = h * 0.14
        let footY = h * 0.46
        for side in [-1.0, 1.0] {
            var fctx = ctx
            fctx.translateBy(x: CGFloat(side * w * 0.20), y: CGFloat(footY))
            fctx.rotate(by: .degrees(side * 10))
            let foot = Path(ellipseIn: rect(footW, footH))
            fctx.fill(foot, with: radial(
                [(pal.light.blended(toward: pal.mid, amount: 0.35).color, 0),
                 (pal.mid.color, 0.58),
                 (pal.dark.color, 1)],
                centre: CGPoint(x: -footW * 0.12, y: -footH * 0.22),
                radius: footW * 0.85))
            // Soft pink/warm paw pad peek
            fctx.fill(Path(ellipseIn: rect(footW * 0.42, footH * 0.38, dy: footH * 0.12)),
                      with: .color(pal.blush.blended(toward: pal.belly, amount: 0.35).color.opacity(0.65)))
            fctx.stroke(foot, with: .color(pal.outline.color.opacity(0.62)),
                        lineWidth: max(1.2, w * 0.014))
        }
    }

    /// Rich volumetric plush body shader with subsurface bounce, rim light,
    /// deterministic DNA coat markings, and layered DNA blush cheeks.
    private static func shadedBody(_ path: Path, w: Double, h: Double,
                                   pal: AliveMolibooPalette, belly: Bool,
                                   traits: MolibooCharacterTraits, in ctx: GraphicsContext) {
        if traits.hasFeet {
            drawPlushFeet(w: w, h: h, pal: pal, in: ctx)
        }
        // Main volumetric radial fill
        ctx.fill(path, with: radial(
            [(pal.light.blended(toward: MolibooRGB(red: 1, green: 0.99, blue: 0.96), amount: 0.22).color, 0),
             (pal.light.color, 0.28),
             (pal.mid.color, 0.68),
             (pal.dark.color, 1)],
            centre: CGPoint(x: -w * 0.16, y: -h * 0.30), radius: w * 0.96))

        var clipped = ctx
        clipped.clip(to: path)

        // Subtle lower-body ambient occlusion + warm subsurface bounce
        clipped.fill(Path(rect(w, h * 1.1)), with: .linearGradient(
            Gradient(stops: [.init(color: .clear, location: 0.58),
                             .init(color: pal.dark.color.opacity(0.40), location: 1)]),
            startPoint: CGPoint(x: 0, y: -h / 2), endPoint: CGPoint(x: 0, y: h * 0.54)))
        clipped.fill(Path(rect(w, h * 1.1)), with: radial(
            [(pal.accent.color.opacity(0.18), 0), (.clear, 1)],
            centre: CGPoint(x: 0, y: h * 0.44), radius: w * 0.44))

        // DNA coat markings (soft, iconic, never wallpaper)
        switch traits.markingStyle {
        case "ombreCrown":
            clipped.fill(Path(rect(w, h * 0.48, dy: -h * 0.30)), with: .linearGradient(
                Gradient(colors: [pal.accent.color.opacity(0.22), .clear]),
                startPoint: CGPoint(x: 0, y: -h * 0.52), endPoint: CGPoint(x: 0, y: -h * 0.04)))
        case "foreheadStar":
            let sy = -h * 0.30
            var star = Path()
            let rOut = w * 0.048, rIn = w * 0.020
            for i in 0..<8 {
                let angle = Double(i) * .pi / 4.0 - .pi / 2.0
                let r = i % 2 == 0 ? rOut : rIn
                let pt = CGPoint(x: cos(angle) * r, y: sy + sin(angle) * r)
                if i == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
            }
            star.closeSubpath()
            clipped.fill(star, with: .color(pal.belly.color.opacity(0.85)))
            clipped.stroke(star, with: .color(pal.accent.color.opacity(0.35)), lineWidth: 1)
        case "constellation":
            for (dx, dy, r) in [(-0.18, -0.34, 0.016), (-0.06, -0.39, 0.022), (0.08, -0.35, 0.015), (0.19, -0.30, 0.018)] {
                clipped.fill(Path(ellipseIn: rect(w * r * 2, w * r * 2, dx: w * dx, dy: h * dy)),
                             with: .color(pal.belly.color.opacity(0.75)))
            }
        default:
            break
        }

        if belly {
            // Soft sculpted cream belly patch
            clipped.fill(Path(ellipseIn: rect(w * 0.50, h * 0.36, dy: h * 0.35)), with: radial(
                [(pal.belly.color.opacity(0.86), 0),
                 (pal.belly.color.opacity(0.62), 0.68),
                 (.clear, 1)],
                centre: CGPoint(x: 0, y: h * 0.32), radius: w * 0.28))
            if traits.markingStyle == "bellyCrescent" {
                var arc = Path()
                arc.addArc(center: CGPoint(x: 0, y: h * 0.25), radius: CGFloat(w * 0.10),
                           startAngle: .degrees(20), endAngle: .degrees(160), clockwise: false)
                clipped.stroke(arc, with: .color(pal.accent.color.opacity(0.28)),
                               style: StrokeStyle(lineWidth: max(1.5, w * 0.016), lineCap: .round))
            }
        }

        // Crisp inner rim light (lower-right + soft crown glow)
        clipped.stroke(path, with: .linearGradient(
            Gradient(stops: [.init(color: .clear, location: 0.42),
                             .init(color: pal.light.color.opacity(0.85), location: 1)]),
            startPoint: CGPoint(x: -w / 2, y: -h / 2), endPoint: CGPoint(x: w / 2, y: h / 2)),
            lineWidth: max(2.2, w * 0.048))
        clipped.stroke(path, with: .linearGradient(
            Gradient(colors: [Color(red: 1, green: 0.96, blue: 0.88).opacity(0.45), .clear]),
            startPoint: CGPoint(x: 0, y: -h / 2), endPoint: CGPoint(x: 0, y: 0)),
            lineWidth: max(1.8, w * 0.032))

        // Plush forehead specular sheen
        clipped.fill(Path(ellipseIn: rect(w * 0.36, h * 0.16, dx: -w * 0.16, dy: -h * 0.34)),
                     with: radial([(Color.white.opacity(0.26), 0), (.clear, 1)],
                                  centre: CGPoint(x: -w * 0.16, y: -h * 0.34), radius: w * 0.19))

        // Layered DNA blush cheeks
        for side in [-1.0, 1.0] {
            for (dx, dy, r, a) in [(0.29, 0.14, 0.11, 0.62), (0.23, 0.09, 0.068, 0.40)] {
                clipped.fill(Path(ellipseIn: rect(w * r * 2, h * r * 1.25, dx: side * w * dx, dy: h * dy)),
                             with: radial([(pal.blush.color.opacity(a), 0),
                                           (pal.blush.color.opacity(a * 0.45), 0.65), (.clear, 1)],
                                          centre: CGPoint(x: side * w * dx, y: h * dy), radius: w * r))
            }
            switch traits.cheekStyle {
            case "peachFreckles":
                for (fx, fy) in [(0.25, 0.13), (0.29, 0.16), (0.33, 0.12)] {
                    clipped.fill(Path(ellipseIn: rect(w * 0.018, w * 0.018, dx: side * w * fx, dy: h * fy)),
                                 with: .color(pal.dark.color.opacity(0.45)))
                }
            case "starDust":
                for (fx, fy, r) in [(0.26, 0.12, 0.015), (0.31, 0.16, 0.012)] {
                    clipped.fill(Path(ellipseIn: rect(w * r * 2, w * r * 2, dx: side * w * fx, dy: h * fy)),
                                 with: .color(Color.white.opacity(0.75)))
                }
            case "softWhiskers":
                for dy in [0.11, 0.16] {
                    var whisker = Path()
                    whisker.move(to: CGPoint(x: side * w * 0.25, y: h * dy))
                    whisker.addLine(to: CGPoint(x: side * w * 0.34, y: h * (dy - 0.01)))
                    clipped.stroke(whisker, with: .color(pal.outline.color.opacity(0.32)),
                                   style: StrokeStyle(lineWidth: max(1, w * 0.010), lineCap: .round))
                }
            default:
                break
            }
        }

        // Clean warm variable outline
        ctx.stroke(path, with: .color(pal.outline.color.opacity(0.48)),
                   lineWidth: max(1.4, w * 0.015))
        ctx.stroke(path, with: .linearGradient(
            Gradient(stops: [.init(color: .clear, location: 0.28),
                             .init(color: pal.outline.color.opacity(0.76), location: 1)]),
            startPoint: CGPoint(x: -w / 2, y: -h / 2), endPoint: CGPoint(x: w / 2, y: h / 2)),
            lineWidth: max(1.8, w * 0.020))
    }

    private static func shadedEllipse(w: Double, h: Double, pal: AliveMolibooPalette,
                                      in ctx: GraphicsContext) {
        let path = Path(ellipseIn: rect(w, h))
        ctx.fill(path, with: radial([(pal.light.blended(toward: pal.mid, amount: 0.4).color, 0),
                                     (pal.mid.color, 0.6), (pal.dark.color, 1)],
                                    centre: CGPoint(x: -w * 0.15, y: -h * 0.30), radius: max(w, h) * 0.9))
        ctx.stroke(path, with: .color(pal.outline.color.opacity(0.7)), lineWidth: max(1, w * 0.05))
    }

    /// Sculpted articulated arms & hands per DNA handStyle — angling
    /// naturally outward and expressing wave, dance, celebrate, and pet.
    private static func drawArticulatedHand(side: Double, w: Double, h: Double,
                                            pal: AliveMolibooPalette,
                                            handStyle: String, in ctx: GraphicsContext) {
        let aw = w * 1.32
        let ah = h * 1.24
        var hctx = ctx
        hctx.rotate(by: .degrees(side * -18))

        // Sculpted tapered arm-to-paw silhouette
        var arm = Path()
        arm.move(to: CGPoint(x: 0, y: -ah * 0.48))
        arm.addCurve(to: CGPoint(x: aw * 0.46, y: ah * 0.08),
                     control1: CGPoint(x: aw * 0.34, y: -ah * 0.46),
                     control2: CGPoint(x: aw * 0.48, y: -ah * 0.18))
        arm.addCurve(to: CGPoint(x: 0, y: ah * 0.50),
                     control1: CGPoint(x: aw * 0.45, y: ah * 0.36),
                     control2: CGPoint(x: aw * 0.24, y: ah * 0.50))
        arm.addCurve(to: CGPoint(x: -aw * 0.46, y: ah * 0.08),
                     control1: CGPoint(x: -aw * 0.24, y: ah * 0.50),
                     control2: CGPoint(x: -aw * 0.45, y: ah * 0.36))
        arm.addCurve(to: CGPoint(x: 0, y: -ah * 0.48),
                     control1: CGPoint(x: -aw * 0.48, y: -ah * 0.18),
                     control2: CGPoint(x: -aw * 0.34, y: -ah * 0.46))
        arm.closeSubpath()

        if handStyle == "spiritHands" {
            hctx.fill(arm, with: radial(
                [(Color.white.opacity(0.92), 0),
                 (pal.accentLight.color.opacity(0.88), 0.45),
                 (pal.accent.color.opacity(0.65), 1)],
                centre: CGPoint(x: -aw * 0.1, y: -ah * 0.15), radius: max(aw, ah) * 0.72))
            hctx.stroke(arm, with: .color(pal.accent.color.opacity(0.75)), lineWidth: max(1.2, aw * 0.045))
            return
        }

        hctx.fill(arm, with: radial(
            [(pal.light.color, 0),
             (pal.mid.color, 0.62),
             (pal.dark.color, 1)],
            centre: CGPoint(x: -aw * 0.16, y: -ah * 0.26), radius: max(aw, ah) * 0.90))

        // Style-specific hand character details
        switch handStyle {
        case "pawBeans":
            // Cute warm pink paw pad + 3 tiny toe beans
            let padColor = pal.blush.blended(toward: pal.belly, amount: 0.25).color.opacity(0.78)
            hctx.fill(Path(ellipseIn: rect(aw * 0.34, ah * 0.24, dy: ah * 0.14)), with: .color(padColor))
            for (tx, ty) in [(-0.18, -0.04), (0.0, -0.09), (0.18, -0.04)] {
                hctx.fill(Path(ellipseIn: rect(aw * 0.13, ah * 0.11, dx: aw * tx, dy: ah * ty)), with: .color(padColor))
            }
        case "cozyMittens":
            // Little thumb bump + cream stitched cuff
            let thumb = Path(ellipseIn: rect(aw * 0.32, ah * 0.24, dx: -side * aw * 0.34, dy: -ah * 0.02))
            hctx.fill(thumb, with: .color(pal.mid.color))
            hctx.stroke(thumb, with: .color(pal.outline.color.opacity(0.55)), lineWidth: max(1, aw * 0.04))
            var cuff = Path()
            cuff.move(to: CGPoint(x: -aw * 0.34, y: -ah * 0.26))
            cuff.addQuadCurve(to: CGPoint(x: aw * 0.34, y: -ah * 0.26), control: CGPoint(x: 0, y: -ah * 0.16))
            hctx.stroke(cuff, with: .color(pal.belly.color.opacity(0.92)),
                        style: StrokeStyle(lineWidth: max(2.2, aw * 0.11), lineCap: .round))
        case "starBracelets":
            var band = Path()
            band.move(to: CGPoint(x: -aw * 0.34, y: -ah * 0.22))
            band.addQuadCurve(to: CGPoint(x: aw * 0.34, y: -ah * 0.22), control: CGPoint(x: 0, y: -ah * 0.12))
            hctx.stroke(band, with: .color(pal.accent.color.opacity(0.92)),
                        style: StrokeStyle(lineWidth: max(2, aw * 0.08), lineCap: .round))
            hctx.fill(Path(ellipseIn: rect(aw * 0.18, aw * 0.18, dy: -ah * 0.16)),
                      with: .color(Color.white.opacity(0.92)))
        case "leafyCuffs":
            for lside in [-1.0, 1.0] {
                var lf = hctx
                lf.translateBy(x: CGFloat(lside * aw * 0.24), y: CGFloat(-ah * 0.28))
                lf.rotate(by: .degrees(lside * 32))
                lf.fill(Path(ellipseIn: rect(aw * 0.34, ah * 0.16)),
                        with: .color(pal.accent.color.opacity(0.85)))
            }
        case "plushSleeves":
            var cuff = Path()
            cuff.move(to: CGPoint(x: -aw * 0.38, y: -ah * 0.20))
            cuff.addQuadCurve(to: CGPoint(x: aw * 0.38, y: -ah * 0.20), control: CGPoint(x: 0, y: -ah * 0.08))
            hctx.stroke(cuff, with: .color(pal.accentLight.color.opacity(0.90)),
                        style: StrokeStyle(lineWidth: max(2.4, aw * 0.12), lineCap: .round))
        default:
            break
        }

        // Specular & crisp outline
        hctx.fill(Path(ellipseIn: rect(aw * 0.26, ah * 0.16, dx: -aw * 0.12, dy: -ah * 0.20)),
                  with: .color(Color.white.opacity(0.28)))
        hctx.stroke(arm, with: .color(pal.outline.color.opacity(0.68)), lineWidth: max(1.2, aw * 0.045))
    }

    private static func draw(part: MolibooRig.Part, slot: String, in ctx: GraphicsContext,
                             style: AliveMolibooFigureStyle,
                             width w: Double, height h: Double, unit: Double = 0) {
        let pal = style.palette
        let traits = style.characterTraits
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
            var dropTraits = traits
            dropTraits.hasFeet = false
            shadedBody(dropPath(w: w, h: h), w: w, h: h, pal: pal, belly: false, traits: dropTraits, in: ctx)
        case ("body", _):
            shadedBody(sculptedBodyPath(variant: traits.bodySilhouette, w: w, h: h),
                       w: w, h: h, pal: pal, belly: true, traits: traits, in: ctx)
        case ("armL", _), ("armR", _):
            drawArticulatedHand(side: slot == "armR" ? 1.0 : -1.0, w: w, h: h,
                                pal: pal, handStyle: traits.handStyle, in: ctx)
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
            // Expressive next-level eye: rich dark-to-colored vertical iris
            // gradient, luminous lower-iris crescent bounce, crisp multi-catchlights,
            // and subtle upper lid rim arc.
            let ew = w * 1.18
            let baseH = h * 1.14
            let eh = style.eyeSet == "sleepy" ? baseH * 0.78 : (traits.eyeStyle == "gentleAlmond" ? baseH * 0.92 : baseH)
            let eye = Path(ellipseIn: rect(ew, eh, dy: (baseH - eh) * 0.25))
            ctx.fill(eye, with: .linearGradient(
                Gradient(stops: [
                    .init(color: Color(red: 0.04, green: 0.06, blue: 0.11), location: 0),
                    .init(color: Color(red: 0.09, green: 0.14, blue: 0.22), location: 0.55),
                    .init(color: pal.iris.blended(toward: MolibooRGB(red: 0.22, green: 0.64, blue: 0.74), amount: 0.45).color, location: 1)
                ]),
                startPoint: CGPoint(x: 0, y: -eh * 0.5),
                endPoint: CGPoint(x: 0, y: eh * 0.5)))
            var clipped = ctx
            clipped.clip(to: eye)
            // Luminous lower-iris crescent bounce
            clipped.fill(Path(ellipseIn: rect(ew * 0.82, eh * 0.52, dy: eh * 0.34)), with: radial(
                [(pal.iris.blended(toward: MolibooRGB(red: 0.45, green: 0.86, blue: 0.90), amount: 0.60).color.opacity(0.95), 0),
                 (pal.accentLight.color.opacity(0.35), 0.55),
                 (.clear, 1)],
                centre: CGPoint(x: 0, y: eh * 0.36), radius: ew * 0.48))
            // Deep glossy central pupil
            clipped.fill(Path(ellipseIn: rect(ew * 0.48, eh * 0.56, dy: -eh * 0.04)),
                         with: .color(Color(red: 0.03, green: 0.05, blue: 0.09)))
            // Crisp dual/triple catchlights
            ctx.fill(Path(ellipseIn: rect(ew * 0.34, eh * 0.30, dx: -ew * 0.14, dy: -eh * 0.22)),
                     with: .color(.white))
            ctx.fill(Path(ellipseIn: rect(ew * 0.15, eh * 0.13, dx: ew * 0.18, dy: eh * 0.20)),
                     with: .color(.white.opacity(0.92)))
            if style.eyeSet == "sparkle" || style.eyeSet == "bright" || traits.eyeStyle == "starryWide" || traits.eyeStyle == "sparkleDeep" {
                ctx.fill(Path(ellipseIn: rect(ew * 0.13, eh * 0.11, dx: ew * 0.21, dy: -eh * 0.30)),
                         with: .color(.white.opacity(0.95)))
            }
            // Subtle upper lid accent arc
            var lid = Path()
            lid.move(to: CGPoint(x: -ew * 0.46, y: -eh * 0.16))
            lid.addQuadCurve(to: CGPoint(x: ew * 0.46, y: -eh * 0.16), control: CGPoint(x: 0, y: -eh * 0.66))
            ctx.stroke(lid, with: .color(ink.opacity(0.72)),
                       style: StrokeStyle(lineWidth: max(1.6, ew * 0.075), lineCap: .round))
        case (_, "native:eye/happy"):
            var p = Path()
            p.move(to: CGPoint(x: -w * 0.46, y: h * 0.30))
            p.addQuadCurve(to: CGPoint(x: w * 0.46, y: h * 0.30), control: CGPoint(x: 0, y: -h * 0.95))
            ctx.stroke(p, with: .color(ink),
                       style: StrokeStyle(lineWidth: max(2.5, w * 0.13), lineCap: .round))
        case (_, "native:eye/narrow"):
            var p = Path()
            p.move(to: CGPoint(x: -w * 0.44, y: -h * 0.10))
            p.addQuadCurve(to: CGPoint(x: w * 0.44, y: -h * 0.10), control: CGPoint(x: 0, y: h * 1.15))
            ctx.stroke(p, with: .color(ink),
                       style: StrokeStyle(lineWidth: max(2.5, w * 0.12), lineCap: .round))
        case (_, "native:eye/proud"):
            var p = Path()
            p.move(to: CGPoint(x: -w * 0.46, y: h * 0.30))
            p.addQuadCurve(to: CGPoint(x: w * 0.46, y: h * 0.30), control: CGPoint(x: 0, y: -h * 1.05))
            ctx.stroke(p, with: .color(ink),
                       style: StrokeStyle(lineWidth: max(2.5, w * 0.13), lineCap: .round))
        case (_, "native:brow"):
            var p = Path()
            p.move(to: CGPoint(x: -w * 0.42, y: h * 0.4))
            p.addQuadCurve(to: CGPoint(x: w * 0.42, y: h * 0.4), control: CGPoint(x: 0, y: -h * 1.2))
            ctx.stroke(p, with: .color(pal.outline.color.opacity(0.75)),
                       style: StrokeStyle(lineWidth: max(2, h * 0.42), lineCap: .round))
        case (_, "native:mouth/open-smile"), (_, "native:mouth/smile"):
            var mouth = Path()
            mouth.move(to: CGPoint(x: -w * 0.52, y: -h * 0.36))
            mouth.addQuadCurve(to: CGPoint(x: w * 0.52, y: -h * 0.36), control: CGPoint(x: 0, y: -h * 0.14))
            mouth.addQuadCurve(to: CGPoint(x: -w * 0.52, y: -h * 0.36), control: CGPoint(x: 0, y: h * 1.30))
            ctx.fill(mouth, with: .color(Color(red: 0.27, green: 0.11, blue: 0.15)))
            var clipped = ctx
            clipped.clip(to: mouth)
            clipped.fill(Path(ellipseIn: rect(w * 0.62, h * 0.66, dy: h * 0.36)),
                         with: radial([(Color(red: 1, green: 0.58, blue: 0.64), 0),
                                       (Color(red: 0.92, green: 0.38, blue: 0.48), 1)],
                                      centre: CGPoint(x: 0, y: h * 0.28), radius: w * 0.36))
            ctx.stroke(mouth, with: .color(ink.opacity(0.45)), lineWidth: max(1, w * 0.05))
        case (_, "native:mouth/small"):
            ctx.fill(Path(ellipseIn: rect(w * 0.55, h * 1.5, dy: h * 0.2)),
                     with: .color(Color(red: 0.29, green: 0.13, blue: 0.16)))
        case (_, "native:mouth/proud"):
            var p = Path()
            p.move(to: CGPoint(x: -w * 0.48, y: -h * 0.05))
            p.addQuadCurve(to: CGPoint(x: w * 0.48, y: -h * 0.05), control: CGPoint(x: 0, y: h * 0.95))
            ctx.stroke(p, with: .color(ink),
                       style: StrokeStyle(lineWidth: max(2.5, w * 0.14), lineCap: .round))
        case (_, "native:wing"):
            for (dy, scale, alpha) in [(-0.10, 1.0, 0.85), (0.42, 0.78, 0.65)] {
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
            // Soft contact shadow where the stem anchors into the crown
            ctx.fill(Path(ellipseIn: rect(w * 0.65, h * 0.16, dy: h * 1.48)),
                     with: .color(pal.dark.color.opacity(0.28)))
            // Curved organic stem
            var stem = Path()
            stem.move(to: CGPoint(x: 0, y: h * 1.52))
            stem.addQuadCurve(to: CGPoint(x: 0, y: h * 0.40), control: CGPoint(x: w * 0.24, y: h * 0.96))
            ctx.stroke(stem, with: .color(pal.outline.color.opacity(0.88)),
                       style: StrokeStyle(lineWidth: max(2.2, w * 0.095), lineCap: .round))
            // Layered leaves with subtle highlight veins
            for side in [-1.0, 1.0] {
                var leaf = ctx
                leaf.translateBy(x: CGFloat(side * w * 0.54), y: CGFloat(h * 0.78))
                leaf.rotate(by: .degrees(side * -26))
                let lf = Path(ellipseIn: rect(w * 1.02, h * 0.38))
                leaf.fill(lf, with: radial(
                    [(pal.dark.blended(toward: MolibooRGB(red: 1, green: 1, blue: 1), amount: 0.32).color, 0),
                     (pal.dark.color, 1)], centre: CGPoint(x: -w * 0.15, y: -h * 0.08), radius: w * 0.60))
                leaf.stroke(lf, with: .color(pal.outline.color.opacity(0.45)), lineWidth: max(1, w * 0.035))
            }
            // Translucent luminous halo behind bud/star
            ctx.fill(Path(ellipseIn: rect(w * 1.35, h * 1.15, dy: -h * 0.02)),
                     with: radial([(pal.accentLight.color.opacity(0.32), 0), (.clear, 1)],
                                  centre: CGPoint(x: 0, y: -h * 0.02), radius: w * 0.68))
            if traits.crestStyle == "starAntenna" {
                var star = Path()
                let rOut = w * 0.52, rIn = w * 0.22
                for i in 0..<8 {
                    let angle = Double(i) * .pi / 4.0 - .pi / 2.0
                    let r = i % 2 == 0 ? rOut : rIn
                    let pt = CGPoint(x: cos(angle) * r, y: -h * 0.04 + sin(angle) * r)
                    if i == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
                }
                star.closeSubpath()
                ctx.fill(star, with: radial([(Color.white, 0), (pal.accentLight.color, 0.45), (pal.accent.color, 1)],
                                            centre: CGPoint(x: 0, y: -h * 0.04), radius: rOut))
                ctx.stroke(star, with: .color(pal.accentDark.color.opacity(0.65)), lineWidth: max(1, w * 0.04))
            } else {
                // Sculpted glossy bud with inner petal seam & specular highlight
                var bud = Path()
                bud.move(to: CGPoint(x: 0, y: -h * 0.52))
                bud.addCurve(to: CGPoint(x: w * 0.34, y: h * 0.42),
                             control1: CGPoint(x: w * 0.46, y: -h * 0.28), control2: CGPoint(x: w * 0.54, y: h * 0.14))
                bud.addQuadCurve(to: CGPoint(x: -w * 0.34, y: h * 0.42), control: CGPoint(x: 0, y: h * 0.58))
                bud.addCurve(to: CGPoint(x: 0, y: -h * 0.52),
                             control1: CGPoint(x: -w * 0.54, y: h * 0.14), control2: CGPoint(x: -w * 0.46, y: -h * 0.28))
                ctx.fill(bud, with: radial([(pal.accentLight.color, 0), (pal.accent.color, 0.52),
                                            (pal.accentDark.color, 1)],
                                           centre: CGPoint(x: -w * 0.16, y: -h * 0.26), radius: h * 0.88))
                ctx.stroke(bud, with: .color(pal.accentDark.color.opacity(0.70)), lineWidth: max(1.1, w * 0.05))
                var petal = Path()
                petal.move(to: CGPoint(x: w * 0.04, y: -h * 0.42))
                petal.addQuadCurve(to: CGPoint(x: w * 0.10, y: h * 0.40), control: CGPoint(x: w * 0.36, y: 0))
                ctx.stroke(petal, with: .color(pal.accentDark.color.opacity(0.42)),
                           style: StrokeStyle(lineWidth: max(1, w * 0.045), lineCap: .round))
                ctx.fill(Path(ellipseIn: rect(w * 0.22, h * 0.28, dx: -w * 0.16, dy: -h * 0.18)),
                         with: .color(.white.opacity(0.82)))
            }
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
                        ? (dna.eyes ?? "round") : "round", identity: identity,
                    characterTraits: MolibooCharacterTraits.derive(from: dna))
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
