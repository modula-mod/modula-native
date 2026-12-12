import SwiftUI

// MARK: - Round 8: confetti and particle bursts
//
// A burst is a single Canvas driven by a capped TimelineView that runs only for its ~1.6 s lifetime,
// then removes itself. Particles are generated once per burst (deterministic, seeded), so a frame is
// just arithmetic + a few fills. Reduce Motion / Off / Low Power skip or shrink bursts via the budget;
// the paired haptic still plays (it isn't motion).

enum ModulaBurstStyle: String, CaseIterable, Sendable {
    /// Paper confetti falling from above (milestones, celebrations).
    case confetti
    /// Small twinkles that pop out and fade (sends, saves, refresh).
    case sparkles
    /// Hearts floating up (love, Moliboo pets).
    case hearts
    /// Stars bursting outwards (achievements).
    case stars

    var baseCount: Int {
        switch self {
        case .confetti: 70
        case .sparkles: 18
        case .hearts: 14
        case .stars: 26
        }
    }

    var lifetime: Double {
        switch self {
        case .confetti: 2.2
        case .sparkles: 0.9
        case .hearts: 1.6
        case .stars: 1.2
        }
    }

    var haptic: HapticSemantic {
        switch self {
        case .confetti, .stars: .success
        case .sparkles: .lightImpact
        case .hearts: .reactionSelect
        }
    }
}

struct ModulaParticle: Equatable, Sendable {
    /// Start position in unit space (relative to the burst's origin box).
    var x: Double
    var y: Double
    /// Velocity in points per second.
    var vx: Double
    var vy: Double
    var spin: Double
    var size: Double
    var colorIndex: Int
    var delay: Double
}

enum ModulaParticleField {
    /// Deterministic particles for a burst (same seed → same burst; tests rely on this).
    nonisolated static func make(style: ModulaBurstStyle, scale: Double, seed: UInt64) -> [ModulaParticle] {
        let count = max(0, Int((Double(style.baseCount) * min(max(scale, 0), 1)).rounded()))
        var rng = SplitMix(seed: seed)
        return (0..<count).map { _ -> ModulaParticle in
            switch style {
            case .confetti:
                return ModulaParticle(x: rng.unit(), y: -0.05 - rng.unit() * 0.1, vx: (rng.unit() - 0.5) * 80, vy: 160 + rng.unit() * 160,
                                      spin: (rng.unit() - 0.5) * 12, size: 6 + rng.unit() * 6, colorIndex: rng.int(6), delay: rng.unit() * 0.35)
            case .sparkles:
                let angle = rng.unit() * 2 * .pi, speed = 60 + rng.unit() * 90
                return ModulaParticle(x: 0.5, y: 0.5, vx: cos(angle) * speed, vy: sin(angle) * speed,
                                      spin: 0, size: 3 + rng.unit() * 4, colorIndex: rng.int(6), delay: rng.unit() * 0.1)
            case .hearts:
                return ModulaParticle(x: 0.5 + (rng.unit() - 0.5) * 0.3, y: 0.6, vx: (rng.unit() - 0.5) * 50, vy: -(70 + rng.unit() * 70),
                                      spin: (rng.unit() - 0.5) * 1.5, size: 10 + rng.unit() * 8, colorIndex: rng.int(6), delay: rng.unit() * 0.4)
            case .stars:
                let angle = rng.unit() * 2 * .pi, speed = 110 + rng.unit() * 150
                return ModulaParticle(x: 0.5, y: 0.5, vx: cos(angle) * speed, vy: sin(angle) * speed,
                                      spin: (rng.unit() - 0.5) * 8, size: 5 + rng.unit() * 6, colorIndex: rng.int(6), delay: 0)
            }
        }
    }

    /// Where a particle is `t` seconds into the burst: position (points), rotation (radians) and opacity.
    nonisolated static func state(_ p: ModulaParticle, style: ModulaBurstStyle, t: Double, in size: CGSize) -> (point: CGPoint, angle: Double, opacity: Double)? {
        let local = t - p.delay
        guard local >= 0 else { return nil }
        let life = style.lifetime - p.delay
        guard life > 0, local <= life else { return nil }
        let gravity: Double
        let drag: Double
        switch style {
        case .confetti: gravity = 40; drag = 0.9
        case .sparkles: gravity = 0; drag = 2.6
        case .hearts: gravity = -10; drag = 0.6
        case .stars: gravity = 120; drag = 1.6
        }
        // Exponential drag on velocity, integrated in closed form (no per-frame state).
        let decay = drag > 0 ? (1 - exp(-drag * local)) / drag : local
        var x = p.x * size.width + p.vx * decay
        let y = p.y * size.height + p.vy * decay + 0.5 * gravity * local * local
        if style == .confetti || style == .hearts { x += sin(local * 3 + p.spin) * 10 }
        let progress = local / life
        let opacity = progress < 0.75 ? 1 : max(0, 1 - (progress - 0.75) / 0.25)
        return (CGPoint(x: x, y: y), p.spin * local, opacity)
    }

    /// Tiny seeded generator (SplitMix64).
    struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
        mutating func int(_ upper: Int) -> Int { Int(next() % UInt64(max(upper, 1))) }
    }
}

/// Draws one burst for its lifetime, then reports completion.
struct ModulaParticleBurstView: View {
    let style: ModulaBurstStyle
    let particles: [ModulaParticle]
    let colors: [Color]
    let fps: Double
    let started: Date

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / max(fps, 15))) { context in
            let t = context.date.timeIntervalSince(started)
            Canvas { ctx, size in
                for p in particles {
                    guard let s = ModulaParticleField.state(p, style: style, t: t, in: size) else { continue }
                    let color = colors.isEmpty ? Color.white : colors[p.colorIndex % colors.count]
                    var layer = ctx
                    layer.opacity = s.opacity
                    layer.translateBy(x: s.point.x, y: s.point.y)
                    layer.rotate(by: .radians(s.angle))
                    let r = p.size
                    switch style {
                    case .confetti:
                        layer.fill(Path(roundedRect: CGRect(x: -r / 2, y: -r / 4, width: r, height: r / 2), cornerRadius: 1.5), with: .color(color))
                    case .sparkles:
                        layer.fill(Self.sparkle(r), with: .color(color))
                    case .hearts:
                        if let heart = ctx.resolveSymbol(id: 0) {
                            layer.scaleBy(x: r / 18, y: r / 18)
                            layer.draw(heart, at: .zero)
                        } else {
                            layer.fill(Path(ellipseIn: CGRect(x: -r / 2, y: -r / 2, width: r, height: r)), with: .color(color))
                        }
                    case .stars:
                        layer.fill(Self.sparkle(r * 1.3), with: .color(color))
                    }
                }
            } symbols: {
                Image(systemName: "heart.fill").font(.system(size: 18)).foregroundStyle(colors.first ?? .pink).tag(0)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Four-point twinkle.
    nonisolated static func sparkle(_ r: Double) -> Path {
        var path = Path()
        let a = r, b = r * 0.28
        path.move(to: CGPoint(x: 0, y: -a))
        path.addQuadCurve(to: CGPoint(x: a, y: 0), control: CGPoint(x: b, y: -b))
        path.addQuadCurve(to: CGPoint(x: 0, y: a), control: CGPoint(x: b, y: b))
        path.addQuadCurve(to: CGPoint(x: -a, y: 0), control: CGPoint(x: -b, y: b))
        path.addQuadCurve(to: CGPoint(x: 0, y: -a), control: CGPoint(x: -b, y: -b))
        return path
    }
}

/// Fires a burst over the view each time `trigger` changes (not on first appearance), with its haptic.
struct ModulaBurstModifier<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    var style: ModulaBurstStyle = .confetti
    var colors: [Color] = ModulaBurstPalette.festive
    var haptic = true
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var active: (id: Int, started: Date, particles: [ModulaParticle])?
    @State private var serial = 0

    func body(content: Content) -> some View {
        content
            .overlay {
                if let active {
                    ModulaParticleBurstView(style: style, particles: active.particles, colors: colors,
                                            fps: budget.fps > 0 ? budget.fps : 30, started: active.started)
                        .id(active.id)
                        .task(id: active.id) {
                            try? await Task.sleep(for: .seconds(style.lifetime + 0.1))
                            if self.active?.id == active.id { self.active = nil }
                        }
                }
            }
            .onChange(of: trigger) { _, _ in fire() }
    }

    private var budget: ModulaEffectsBudget {
        ModulaEffectsBudget.resolve(intensity: .stored(intensityRaw), reduceMotion: ModulaEffectGate.reduceMotion(reduceMotion),
                                    lowPower: ModulaPowerMonitor.shared.lowPower)
    }

    private func fire() {
        if haptic { HapticEngine.shared.play(style.haptic) }
        let scale = budget.particles
        guard scale > 0 else { return }
        serial += 1
        let particles = ModulaParticleField.make(style: style, scale: scale, seed: UInt64(serial) &* 7919 &+ UInt64(Date().timeIntervalSince1970))
        active = (serial, Date(), particles)
    }
}

enum ModulaBurstPalette {
    static let festive: [Color] = [Color(hex: "#FF6B6B"), Color(hex: "#FFD166"), Color(hex: "#06D6A0"),
                                   Color(hex: "#4CC9F0"), Color(hex: "#B388FF"), .white]
    static let hearts: [Color] = [Color(hex: "#FF5C8A"), Color(hex: "#FF8FAB"), Color(hex: "#FFB3C6")]
    static let glow: [Color] = [.white, Color.white.opacity(0.8), Color(hex: "#FFE9A8")]
}

extension View {
    /// Confetti / sparkles / hearts / stars over this view whenever `trigger` changes, plus a paired haptic.
    func modulaBurst<T: Equatable>(trigger: T, style: ModulaBurstStyle = .confetti,
                                   colors: [Color] = ModulaBurstPalette.festive, haptic: Bool = true) -> some View {
        modifier(ModulaBurstModifier(trigger: trigger, style: style, colors: colors, haptic: haptic))
    }
}

// MARK: - Milestones

/// Celebrates a count crossing a milestone once (per key), e.g. a 7-day streak.
enum ModulaMilestones {
    static let streakDays: [Int] = [3, 7, 14, 30, 50, 100, 200, 365]

    /// The milestone `value` just reached that hasn't been celebrated yet (`celebrated` is the last one shown).
    nonisolated static func newlyReached(_ value: Int, among milestones: [Int], celebrated: Int) -> Int? {
        guard let hit = milestones.last(where: { $0 <= value }), hit > celebrated else { return nil }
        return hit
    }
}

// MARK: - Celebration words (message effects)

/// Words and emoji that trigger a full-screen effect when a message arrives or is sent, iMessage style.
enum ModulaCelebrationWords {
    nonisolated static func style(for text: String) -> ModulaBurstStyle? {
        let lower = text.lowercased()
        let confetti = ["congrat", "happy birthday", "happy bday", "happy new year", "🎉", "🥳", "🎂", "🎊"]
        let hearts = ["love you", "luv you", "❤️", "😍", "🥰", "💕", "💖"]
        let stars = ["well done", "nailed it", "proud of you", "🌟", "⭐️", "🏆"]
        if confetti.contains(where: { lower.contains($0) }) { return .confetti }
        if hearts.contains(where: { lower.contains($0) }) { return .hearts }
        if stars.contains(where: { lower.contains($0) }) { return .stars }
        return nil
    }
}

// MARK: - Find 381: a value dissolves and reassembles where it landed
//
// One motion in the language, for one meaning: a value the person
// applied, completed or transferred has moved, and the dust shows
// where it went. The rules are the point, not the particles:
//
// - Real state first. The caller sets the trigger only after the
//   authoritative change has landed (a server response, a saved
//   record) and the destination already shows the new fact. The dust
//   never announces a success that has not happened, and never hides
//   or delays the result -- it lands on a label that is already true.
// - Rare by construction. Apply, complete and transfer only; ordinary
//   saves, toggles and navigation keep their quieter motion, so this
//   cannot become confetti on every tap.
// - Bounded cost. At most 36 particles in one Canvas for under a
//   second, scaled by the same effects budget as every burst: Off and
//   Reduce Motion (system or Modula's own) draw nothing at all, Low
//   Power draws a third. No Metal, no per-frame state -- a frame is
//   arithmetic over particles generated once, deterministically.

struct ModulaValueDustParticle: Equatable, Sendable {
    /// Where in the source box this grain starts, in unit space.
    var sourceX: Double
    var sourceY: Double
    /// Where in the destination box it reassembles, in unit space.
    var destinationX: Double
    var destinationY: Double
    /// Sideways bow of the path, in points, so grains travel as a
    /// loose stream rather than a ruled line.
    var bow: Double
    var size: Double
    var colourIndex: Int
    var delay: Double
}

enum ModulaValueDust {
    static let lifetime: Double = 0.9
    static let maximumParticles = 36

    /// Deterministic grains for one transfer (same seed, same dust;
    /// tests rely on this). `scale` is the effects budget's particle
    /// multiplier, so 0 -- Off, or reduced motion -- is no dust.
    nonisolated static func make(scale: Double, seed: UInt64) -> [ModulaValueDustParticle] {
        let count = max(0, Int((Double(maximumParticles) * min(max(scale, 0), 1)).rounded()))
        var rng = ModulaParticleField.SplitMix(seed: seed)
        return (0..<count).map { _ in
            ModulaValueDustParticle(
                sourceX: rng.unit(), sourceY: rng.unit(),
                destinationX: rng.unit(), destinationY: rng.unit(),
                bow: (rng.unit() - 0.5) * 56,
                size: 2 + rng.unit() * 3,
                colourIndex: rng.int(3),
                delay: rng.unit() * 0.18)
        }
    }

    /// One grain `t` seconds in: it leaves its point in the source,
    /// bows sideways mid-flight, and arrives at its point in the
    /// destination, fading as it reassembles into the fact already
    /// shown there. Nil before its delay and after the lifetime.
    nonisolated static func state(_ particle: ModulaValueDustParticle, t: Double,
                                  from source: CGRect, to destination: CGRect)
        -> (point: CGPoint, opacity: Double)? {
        guard t >= particle.delay, t <= lifetime else { return nil }
        let span = lifetime - particle.delay
        guard span > 0 else { return nil }
        let progress = min(max((t - particle.delay) / span, 0), 1)
        // Smoothstep: gentle leaving, gentle landing, no snap at either end.
        let eased = progress * progress * (3 - 2 * progress)
        let start = CGPoint(x: source.minX + particle.sourceX * source.width,
                            y: source.minY + particle.sourceY * source.height)
        let end = CGPoint(x: destination.minX + particle.destinationX * destination.width,
                          y: destination.minY + particle.destinationY * destination.height)
        var x = start.x + (end.x - start.x) * eased
        var y = start.y + (end.y - start.y) * eased
        // The bow rides the perpendicular of the journey and is zero at
        // both ends, so a grain starts and lands exactly where it should.
        let dx = end.x - start.x, dy = end.y - start.y
        let length = (dx * dx + dy * dy).squareRoot()
        if length > 0 {
            let bow = particle.bow * sin(.pi * progress)
            x += -dy / length * bow
            y += dx / length * bow
        }
        let opacity: Double
        switch progress {
        case ..<0.12: opacity = progress / 0.12
        case 0.82...: opacity = max(0, 1 - (progress - 0.82) / 0.18)
        default: opacity = 1
        }
        return (CGPoint(x: x, y: y), opacity)
    }
}

/// The two ends of a transfer. A surface marks the value that moved
/// and the place it landed; the dust needs both, and draws nothing
/// when either is absent.
enum ModulaValueDustAnchor: Hashable, Sendable {
    case source
    case destination
}

private struct ModulaValueDustAnchorsKey: PreferenceKey {
    static let defaultValue: [ModulaValueDustAnchor: Anchor<CGRect>] = [:]
    static func reduce(value: inout [ModulaValueDustAnchor: Anchor<CGRect>],
                       nextValue: () -> [ModulaValueDustAnchor: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Draws one transfer for its lifetime over the surface that owns both
/// anchors. The trigger is an identity, not a flag: each completed
/// transfer brings a new one, and nil means nothing has landed.
struct ModulaValueDustModifier: ViewModifier {
    let trigger: String?
    var colours: [Color] = ModulaBurstPalette.glow
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var active: Active?

    private struct Active: Equatable {
        let id: String
        let started: Date
        let particles: [ModulaValueDustParticle]
    }

    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(ModulaValueDustAnchorsKey.self) { anchors in
                GeometryReader { proxy in
                    if let active,
                       let source = anchors[.source],
                       let destination = anchors[.destination] {
                        dust(active, from: proxy[source], to: proxy[destination])
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onChange(of: trigger) { _, new in
                guard let new else { return }
                let particles = ModulaValueDust.make(scale: budget.particles,
                                                     seed: UInt64(bitPattern: Int64(new.hashValue)))
                // Off or reduced motion: the landed fact simply stands.
                guard !particles.isEmpty else { return }
                active = Active(id: new, started: Date(), particles: particles)
            }
            .task(id: active?.id) {
                guard let id = active?.id else { return }
                try? await Task.sleep(for: .seconds(ModulaValueDust.lifetime + 0.1))
                if active?.id == id { active = nil }
            }
    }

    private var budget: ModulaEffectsBudget {
        ModulaEffectsBudget.resolve(intensity: .stored(intensityRaw),
                                    reduceMotion: ModulaEffectGate.reduceMotion(reduceMotion),
                                    lowPower: ModulaPowerMonitor.shared.lowPower)
    }

    private func dust(_ active: Active, from source: CGRect, to destination: CGRect) -> some View {
        TimelineView(.animation(minimumInterval: 1 / max(budget.fps > 0 ? budget.fps : 30, 15))) { context in
            let t = context.date.timeIntervalSince(active.started)
            Canvas { ctx, _ in
                for particle in active.particles {
                    guard let s = ModulaValueDust.state(particle, t: t, from: source, to: destination)
                    else { continue }
                    var layer = ctx
                    layer.opacity = s.opacity
                    let colour = colours.isEmpty ? Color.white : colours[particle.colourIndex % colours.count]
                    let r = particle.size
                    layer.fill(Path(ellipseIn: CGRect(x: s.point.x - r / 2, y: s.point.y - r / 2,
                                                      width: r, height: r)),
                               with: .color(colour))
                }
            }
        }
    }
}

extension View {
    /// Marks one end of a value transfer (find 381). The source is the
    /// value that moved; the destination is where its new fact stands.
    func modulaValueDustAnchor(_ anchor: ModulaValueDustAnchor) -> some View {
        anchorPreference(key: ModulaValueDustAnchorsKey.self, value: .bounds) { [anchor: $0] }
    }

    /// Dust from the marked source to the marked destination, once per
    /// new trigger identity. Set the trigger only after the real
    /// change has landed and the destination shows it.
    func modulaValueDust(trigger: String?, colours: [Color] = ModulaBurstPalette.glow) -> some View {
        modifier(ModulaValueDustModifier(trigger: trigger, colours: colours))
    }
}
