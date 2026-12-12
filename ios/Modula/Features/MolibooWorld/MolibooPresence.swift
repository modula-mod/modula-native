import Foundation
import SwiftUI

// MARK: - Moliboo Presence S1 (DESIGN ~/workspace/moliboo-presence/DESIGN.md §1, §5.3)
//
// IDENTITY LINE: the Moliboo's name, face, body, colours and Certificate of
// Origin never change with mode, mood, version or venue. Everything in this
// file is stage, light and idle choreography AROUND that fixed point: it
// reads the companion's DNA (the server-derived `MolibooGenesisDNA` — the
// Genesis deriveDna outputs, reused as-is; no second derivation lives here)
// and never writes back to appearance, identity or the certificate.
//
// Cost rules (§1.4) are requirements, enforced by `MolibooPresenceMotionPolicy`:
// free at rest, a static particle field unless transitioning, Reduce Motion
// parity, Low Power = breathing + blink only, backgrounded = paused.

// MARK: - RGB value (so the sky mapping is testable without SwiftUI colours)

/// An sRGB colour as plain components. The stage sky is computed in these
/// terms so its determinism can be unit-tested exactly.
struct MolibooRGB: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = min(1, max(0, red))
        self.green = min(1, max(0, green))
        self.blue = min(1, max(0, blue))
    }

    /// Parses a server DNA palette value ("#FFD45C"). Nil for anything
    /// malformed — a missing palette is "no DNA sky", never a guessed colour.
    init?(hex: String?) {
        guard let hex else { return nil }
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        var value: UInt64 = 0
        guard cleaned.count == 6, Scanner(string: cleaned).scanHexInt64(&value) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    var color: Color { Color(red: red, green: green, blue: blue) }

    /// Relative luminance (0…1), for time-of-day darkness checks.
    var luminance: Double { 0.2126 * red + 0.7152 * green + 0.0722 * blue }

    func blended(toward other: MolibooRGB, amount: Double) -> MolibooRGB {
        let a = min(1, max(0, amount))
        return MolibooRGB(red: red + (other.red - red) * a,
                          green: green + (other.green - green) * a,
                          blue: blue + (other.blue - blue) * a)
    }

    func scaled(_ factor: Double) -> MolibooRGB {
        MolibooRGB(red: red * factor, green: green * factor, blue: blue * factor)
    }
}

// MARK: - Particle character (by DNA lineage family)

/// The character of the stage's particle field, derived from the DNA lineage
/// family (§1.2: sparkles, motes, petals, embers — by family/lineage).
enum MolibooStageParticleCharacter: String, CaseIterable, Equatable, Sendable {
    case sparkles, motes, petals, embers, stars

    /// Maps a lineage family label (a deriveDna output, e.g. "Dreamers",
    /// "Tech / Neon") to a particle character. Unknown families resolve
    /// deterministically from the label itself (stable FNV-1a hash — never
    /// Swift's per-process `hashValue`, which would make two launches of the
    /// same companion disagree).
    static func from(lineageFamily: String?) -> MolibooStageParticleCharacter {
        let label = (lineageFamily ?? "").lowercased()
        if label.contains("dream") { return .stars }        // Dreamers: duskier sky, star field
        if label.contains("stardust") || label.contains("cosmic") { return .stars }
        if label.contains("celestial") || label.contains("angel") { return .sparkles }
        if label.contains("nature") || label.contains("underground") { return .petals }
        if label.contains("tech") || label.contains("neon") { return .embers }
        if label.contains("original") { return .motes }
        guard !label.isEmpty else { return .motes }
        let all = allCases
        return all[Int(MolibooStableHash.fnv1a(label) % UInt64(all.count))]
    }
}

/// Stable string hashing for deterministic derivation (FNV-1a, 64-bit).
enum MolibooStableHash {
    static func fnv1a(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for scalar in string.unicodeScalars {
            hash ^= UInt64(scalar.value)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    /// A deterministic fraction in 0..<1 for the i-th particle of a field
    /// keyed by `seed` — same seed, same field, on every launch and device.
    static func fraction(seed: String, index: Int, salt: UInt64) -> Double {
        let h = fnv1a(seed) ^ (UInt64(index + 1) &* 0x9E3779B97F4A7C15) ^ (salt &* 0xBF58476D1CE4E5B9)
        return Double(h % 10_000) / 10_000.0
    }
}

// MARK: - The stage sky (§1.2)

/// The Moliboo's own sky: a gradient pair + particle colour/character derived
/// deterministically from its DNA, then tinted by the time of day.
///
/// Derivation inputs are ONLY the deriveDna outputs already in the codebase
/// (`MolibooGenesisDNA.palettePrimary/Secondary/Accent` + `lineageFamily`).
/// A companion with no DNA palette has no DNA sky: `init` returns nil and the
/// caller keeps today's stage — S1 never invents a palette.
struct MolibooStageSky: Equatable, Sendable {
    var top: MolibooRGB
    var bottom: MolibooRGB
    var particle: MolibooRGB
    var particleCharacter: MolibooStageParticleCharacter
    /// The lineage family the sky was derived from (provenance for tests/debug).
    var lineageFamily: String?

    init?(dna: MolibooGenesisDNA?, period: MolibooTimeOfDay) {
        guard let dna, let primary = MolibooRGB(hex: dna.palettePrimary) else { return nil }
        let secondary = MolibooRGB(hex: dna.paletteSecondary)
        let accent = MolibooRGB(hex: dna.paletteAccent)
        // Gradient pair: primary → secondary when the DNA carries both,
        // otherwise primary → accent, otherwise primary darkened toward the
        // period tint (still the DNA's own colour, never a theme colour).
        var top = primary
        var bottom = secondary ?? accent ?? primary.scaled(0.72)
        // Time-of-day light (§1.2): the period tints and dims the DNA pair.
        // The existing period vocabulary is morning / afternoon (= day) /
        // evening (= dusk) / night.
        let tint: MolibooRGB
        let tintAmount: Double
        let brightness: Double
        switch period {
        case .morning: tint = MolibooRGB(red: 1.0, green: 0.86, blue: 0.72); tintAmount = 0.18; brightness = 1.0
        case .afternoon: tint = MolibooRGB(red: 0.92, green: 0.96, blue: 1.0); tintAmount = 0.06; brightness = 1.0
        case .evening: tint = MolibooRGB(red: 0.52, green: 0.34, blue: 0.62); tintAmount = 0.30; brightness = 0.92
        case .night: tint = MolibooRGB(red: 0.05, green: 0.07, blue: 0.24); tintAmount = 0.45; brightness = 0.74
        }
        top = top.blended(toward: tint, amount: tintAmount).scaled(brightness)
        bottom = bottom.blended(toward: tint, amount: tintAmount * 1.2).scaled(brightness)
        // Dreamers-lineage companions get a duskier sky (§1.2), whatever the hour.
        let family = dna.lineageFamily
        if (family ?? "").lowercased().contains("dream") {
            let dusk = MolibooRGB(red: 0.30, green: 0.24, blue: 0.52)
            top = top.blended(toward: dusk, amount: 0.22)
            bottom = bottom.blended(toward: dusk, amount: 0.22)
        }
        self.top = top
        self.bottom = bottom
        self.particle = accent ?? primary
        self.particleCharacter = MolibooStageParticleCharacter.from(lineageFamily: family)
        self.lineageFamily = family
    }

    var gradientColors: [Color] { [top.color, bottom.color] }
    var particleColor: Color { particle.color }
}

/// The static particle field for a stage sky. Drawn by ONE Canvas with NO
/// TimelineView: it renders once and only re-renders when its inputs change
/// (a sky/period transition) — the §1.4 "static unless transitioning" rule.
/// Positions are deterministic fractions of the lineage seed.
struct MolibooStageParticleField: View {
    let sky: MolibooStageSky
    var count: Int = 22

    var body: some View {
        Canvas { ctx, size in
            let seed = sky.lineageFamily ?? "moliboo"
            for i in 0..<count {
                let x = MolibooStableHash.fraction(seed: seed, index: i, salt: 1) * size.width
                let y = MolibooStableHash.fraction(seed: seed, index: i, salt: 2) * size.height
                let r = 1.5 + MolibooStableHash.fraction(seed: seed, index: i, salt: 3) * 2.5
                let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                let colour = sky.particleColor.opacity(0.35 + 0.4 * MolibooStableHash.fraction(seed: seed, index: i, salt: 4))
                switch sky.particleCharacter {
                case .petals:
                    ctx.fill(Path(ellipseIn: rect), with: .color(colour))
                case .sparkles, .stars:
                    // A small four-point diamond.
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: y - r * 1.6))
                    p.addLine(to: CGPoint(x: x + r * 0.55, y: y))
                    p.addLine(to: CGPoint(x: x, y: y + r * 1.6))
                    p.addLine(to: CGPoint(x: x - r * 0.55, y: y))
                    p.closeSubpath()
                    ctx.fill(p, with: .color(colour))
                case .motes, .embers:
                    ctx.fill(Path(ellipseIn: rect), with: .color(colour))
                    if sky.particleCharacter == .embers {
                        ctx.fill(Path(ellipseIn: rect.insetBy(dx: -r, dy: -r)), with: .color(colour.opacity(0.18)))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Presence versioning (§5.3) — a clean seam, not a framework

/// A versioned Presence style package. v1 is the only version that exists;
/// future versions are added as new cases + provider entries, and behaviour
/// code keeps resolving its style through the provider, untouched.
enum MolibooPresenceVersion: String, CaseIterable, Equatable, Sendable {
    case v1

    var title: String { "Presence v1" }
}

/// The motion/celebration style values a Presence version carries. S1 uses
/// the motion half; celebrations (S6) will read the same package.
struct MolibooPresenceStyle: Equatable, Sendable {
    var version: MolibooPresenceVersion
    /// Multiplier on the figure's breathing period (from the Faces/emotion set).
    var breathPeriodScale: Double
    /// Irregular blink interval range, in seconds.
    var blinkInterval: ClosedRange<Double>
    /// Stage inactivity before the companion may doze (with the night rule
    /// in `MolibooIdleStateMachine`), in seconds.
    var sleepAfterSeconds: TimeInterval
    /// Whether ambient initiation (the occasional happy/curious beat) exists
    /// in this style at all.
    var ambientInitiationAllowed: Bool
}

/// Resolves a version to its style. Behaviour code depends on this protocol,
/// never on a concrete version.
protocol MolibooPresenceStyleProviding: Sendable {
    func style(for version: MolibooPresenceVersion) -> MolibooPresenceStyle
}

/// The v1 provider — the only version shipped in S1.
struct MolibooPresenceV1StyleProvider: MolibooPresenceStyleProviding {
    func style(for version: MolibooPresenceVersion) -> MolibooPresenceStyle {
        switch version {
        case .v1:
            MolibooPresenceStyle(version: .v1,
                                 breathPeriodScale: 1.0,
                                 blinkInterval: 2.5...6.0,
                                 sleepAfterSeconds: 180,
                                 ambientInitiationAllowed: true)
        }
    }
}

/// The per-user Presence style selection, stored on device. Defaults to v1;
/// an unknown stored value (e.g. written by a future build) falls back to v1
/// rather than failing — the user's stage always resolves to a real style.
struct MolibooPresenceStyleStore: Sendable {
    static let selectionKey = "moliboo.presence.styleVersion"
    nonisolated(unsafe) private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var selectedVersion: MolibooPresenceVersion {
        get {
            guard let raw = defaults.string(forKey: Self.selectionKey),
                  let version = MolibooPresenceVersion(rawValue: raw) else { return .v1 }
            return version
        }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Self.selectionKey)
        }
    }

    func currentStyle(provider: MolibooPresenceStyleProviding = MolibooPresenceV1StyleProvider()) -> MolibooPresenceStyle {
        provider.style(for: selectedVersion)
    }
}

// MARK: - Motion policy (§1.4 cost rules)

/// How much motion a surface may show right now. Every animated Moliboo
/// surface in S1 resolves through this policy.
enum MolibooPresenceMotionMode: Equatable, Sendable {
    /// Full idle set: breathing, blink, gaze drift/follow, transitions.
    case full
    /// Low Power Mode: breathing + blink only — no drift, no ambient beats.
    case breathingAndBlinkOnly
    /// Reduce Motion: the figure is still; expressions cross-fade or cut.
    case still
    /// Backgrounded / off-screen: nothing renders.
    case paused
}

/// The one Moliboo motion and feel decision. The Settings hub's "Playful
/// animations" and "Haptics" toggles used to be read only by that hub (the
/// haptics toggle by one sensory-feedback call), so the composer Moliboo,
/// Home companion, cards, wardrobe and celebrations all kept moving and
/// tapping whatever the person chose. Every Moliboo surface in this slice
/// now resolves through here instead of re-deriving its own answer.
///
/// Precedence, in order: reduced motion wins over everything (iOS Reduce
/// Motion, or Modula's own Extra motion reduction via `ModulaMotionPolicy`,
/// so this never re-allows motion the app-wide policy refused); then
/// "Playful animations" off is still; only then is motion full. The reason
/// is kept, not just a Bool, so copy can say why a Moliboo is calm and the
/// precedence itself is testable. Haptics are their own choice: stillness
/// does not silence taps, and the Moliboo haptics toggle does not touch the
/// app-wide haptics intensity, which `HapticEngine` still gates downstream.
/// Functional motion the person drives directly (scrolling, a drag under
/// their finger) is not playful motion and is not governed here.
struct MolibooMotionFeelPolicy: Equatable, Sendable {
    enum Motion: Equatable, Sendable {
        /// Hops, bobbing, celebrations and springs may run.
        case full
        /// iOS Reduce Motion or Extra motion reduction: still, whatever
        /// the playful toggle says.
        case stillReduceMotion
        /// "Playful animations" is off: still by the person's choice.
        case stillPlayfulOff
    }

    let systemReduceMotion: Bool
    let extraMotionReduction: Bool
    let playfulAnimations: Bool
    let hapticsEnabled: Bool

    var motion: Motion {
        if systemReduceMotion || extraMotionReduction { return .stillReduceMotion }
        return playfulAnimations ? .full : .stillPlayfulOff
    }

    var isStill: Bool { motion != .full }
    var allowsPlayfulMotion: Bool { motion == .full }

    /// The pure haptics decision: off means no Moliboo tap is played at
    /// all, in every motion state. Tested without a Taptic Engine.
    var shouldPlayHaptics: Bool { hapticsEnabled }

    /// The Moliboo-off celebration symbol may bounce only in full motion.
    /// When still, the same symbol, title and subtitle are shown with no
    /// symbol effect at all: no bounce, travel, scale, spin or loop.
    var allowsCelebrationSymbolBounce: Bool { allowsPlayfulMotion }

    /// How a card opens from the binder. Still is not a slower or smaller
    /// zoom: neither a matched transition source nor a zoom destination
    /// is installed, and the presentation change disables animations.
    enum InspectPresentation: Equatable, Sendable {
        case zoom
        case still
    }

    var cardInspectPresentation: InspectPresentation {
        allowsPlayfulMotion ? .zoom : .still
    }

    /// Why Moliboos are calm, naming the setting that actually won.
    /// Extra motion reduction alone is never reported as iOS Reduce
    /// Motion, and reduced motion outranks Playful animations off.
    var calmFooter: String? {
        switch (systemReduceMotion, extraMotionReduction) {
        case (true, true):
            return "Reduce Motion and Extra motion reduction are on, so Moliboos stay calm."
        case (true, false):
            return "Reduce Motion is on, so Moliboos stay calm."
        case (false, true):
            return "Extra motion reduction is on, so Moliboos stay calm."
        case (false, false):
            return playfulAnimations ? nil : "Playful animations are off, so Moliboos stay calm."
        }
    }

    /// Runs a presentation or dismissal change in an animations-disabled
    /// transaction when still, requesting that removing a zoom does not
    /// replace it with system cover travel. Whether SwiftUI honours that
    /// for a full-screen cover is a phone check, not assumed here. The
    /// destination, its controls and its accessibility tree are unchanged.
    func withPresentationMotion(_ change: () -> Void) {
        guard isStill else { change(); return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    /// A playful state-change animation: none at all when still, so the
    /// change lands in its final place rather than springing there.
    func animation(_ full: Animation) -> Animation? { allowsPlayfulMotion ? full : nil }

    /// An insertion or removal: opacity only when still, never a move or
    /// a scale.
    func transition(_ full: AnyTransition) -> AnyTransition { allowsPlayfulMotion ? full : .opacity }

    /// The live policy for a view: its system environment value and its
    /// observed playful toggle, plus Extra motion reduction from the
    /// app-wide policy. Haptics come from the caller when it observes the
    /// toggle itself, otherwise from the stored choice.
    static func current(systemReduceMotion: Bool, playfulAnimations: Bool,
                        hapticsEnabled: Bool? = nil) -> MolibooMotionFeelPolicy {
        MolibooMotionFeelPolicy(
            systemReduceMotion: systemReduceMotion,
            extraMotionReduction: ModulaMotionPolicy.current(systemReduceMotion: systemReduceMotion).extraMotionReduction,
            playfulAnimations: playfulAnimations,
            hapticsEnabled: hapticsEnabled ?? storedHapticsEnabled)
    }

    /// The stored haptics choice. Absent means the toggle's own default,
    /// on: `UserDefaults.bool(forKey:)` alone would read a person who
    /// never opened the hub as having turned haptics off.
    static var storedHapticsEnabled: Bool {
        UserDefaults.standard.object(forKey: MolibooSettings.hapticsKey) as? Bool ?? true
    }

    /// Every direct Moliboo tap in this slice goes through here, read at
    /// the moment it would
    /// play, so turning Haptics off silences surfaces already on screen.
    /// The app-wide haptics intensity (off included) still gates inside
    /// `HapticEngine`, so either switch can silence a tap.
    @MainActor static func playHaptic(_ semantic: HapticSemantic) {
        guard storedHapticsEnabled else { return }
        HapticEngine.shared.play(semantic)
    }

    /// The same gate for a composed texture (the pack tear).
    @MainActor static func playHapticTexture(_ texture: ModulaHapticTexture) {
        guard storedHapticsEnabled else { return }
        ModulaHapticTexture.play(texture)
    }
}

enum MolibooPresenceMotionPolicy {
    static func mode(reduceMotion: Bool, lowPowerMode: Bool, sceneActive: Bool) -> MolibooPresenceMotionMode {
        guard sceneActive else { return .paused }
        if reduceMotion { return .still }
        if lowPowerMode { return .breathingAndBlinkOnly }
        return .full
    }

    /// The Board widget's ceiling (§1.1/§1.4): a static render with at most
    /// the blink, whatever the system state — the Board never pays stage prices.
    static func boardMode(sceneActive: Bool) -> MolibooPresenceMotionMode {
        sceneActive ? .still : .paused
    }

    /// Floating, drift and morphs exist only in `.full` (the tab-bar S3
    /// Reduce Motion standard, applied unchanged).
    static func allowsDriftOrMorph(_ mode: MolibooPresenceMotionMode) -> Bool { mode == .full }

    /// Breathing and blink survive in `.full` and `.breathingAndBlinkOnly`.
    static func allowsBreathingAndBlink(_ mode: MolibooPresenceMotionMode) -> Bool {
        mode == .full || mode == .breathingAndBlinkOnly
    }

    /// The particle field never animates ambiently in v1 — it is static
    /// unless a transition is playing, in every mode.
    static func particleFieldIsStatic(_ mode: MolibooPresenceMotionMode) -> Bool { true }
}

// MARK: - Idle state machine (§1.3: breathing / blink / gaze / sleep / Focus)

/// The stage's idle-life state machine. Pure and clock-injected so the
/// sleep/wake and Focus rules are unit-testable without a view.
///
/// - Sleep: after `sleepAfterSeconds` of inactivity ON THE STAGE the
///   companion dozes during night hours; in the daytime it takes twice as
///   long. Any interaction wakes it instantly (the very next state is awake).
/// - Focus Do Not Disturb (quiet active) ⇒ `.calmQuiet`: present and calm,
///   no ambient initiation, gaze drift damped.
/// - Gaze drift is a deterministic function of time — same instant, same gaze.
struct MolibooIdleStateMachine: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case awake
        case calmQuiet
        case dozing
    }

    private(set) var phase: Phase = .awake
    private(set) var lastInteractionAt: Date
    let sleepAfterSeconds: TimeInterval

    init(sleepAfterSeconds: TimeInterval, start: Date) {
        self.sleepAfterSeconds = sleepAfterSeconds
        self.lastInteractionAt = start
    }

    init(style: MolibooPresenceStyle, start: Date) {
        self.init(sleepAfterSeconds: style.sleepAfterSeconds, start: start)
    }

    /// Any tap or message on the stage: wake instantly, restart the idle clock.
    mutating func interact(at now: Date) {
        lastInteractionAt = now
        phase = .awake
    }

    /// Advances the machine. Called on a low-frequency, coalescable tick
    /// (the World view ticks every few seconds) — never on a frame loop.
    /// The S1 signature: Do Not Disturb (quiet active) is the only Focus
    /// input. Kept so S1's callers and tests keep their meaning.
    mutating func tick(now: Date, period: MolibooTimeOfDay, quietActive: Bool) {
        tick(now: now, period: period, focus: quietActive ? .doNotDisturb : .online, quietActive: quietActive)
    }

    /// S2: the full Focus reflection (§1.3 — sleep and calm follow the
    /// user's Focus states, plural). Do Not Disturb (the kind, or the
    /// independent quiet check) ⇒ calm and quiet, as in S1. Idle Focus ⇒
    /// the companion settles with the user: calm at once, and it may doze
    /// at the single inactivity threshold whatever the hour — the user
    /// has said their attention is elsewhere. Invisible ⇒ quiet presence:
    /// calm, no initiation. Online Focus ⇒ S1 behaviour unchanged.
    mutating func tick(now: Date, period: MolibooTimeOfDay, focus: ModulaFocusKind, quietActive: Bool) {
        let idle = now.timeIntervalSince(lastInteractionAt)
        let dozeThreshold = (period == .night || focus == .idle) ? sleepAfterSeconds : sleepAfterSeconds * 2
        if idle >= dozeThreshold {
            phase = .dozing
        } else if quietActive || focus != .online {
            phase = .calmQuiet
        } else {
            phase = .awake
        }
    }

    /// Ambient initiation (the occasional self-started beat) is allowed only
    /// while plainly awake — never while dozing, never under Do Not Disturb.
    var mayInitiateAmbient: Bool { phase == .awake }

    /// Deterministic gaze drift for an instant: a slow ±0.6 sweep, damped
    /// under Do Not Disturb, zero while dozing or under Reduce Motion
    /// (the caller passes `reduceMotion` — drift is a morph-class motion).
    static func gazeDrift(at now: Date, phase: Phase, reduceMotion: Bool) -> Double {
        guard !reduceMotion, phase != .dozing else { return 0 }
        let amplitude = phase == .calmQuiet ? 0.18 : 0.6
        return sin(now.timeIntervalSinceReferenceDate / 7.0) * amplitude
    }
}
