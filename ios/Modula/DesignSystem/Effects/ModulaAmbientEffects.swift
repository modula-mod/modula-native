import SwiftUI
import CoreMotion
import Observation

// MARK: - Round 8: ambient effects
//
// One budget decides how much any ambient effect may do. Everything here is GPU-cheap by construction:
// - clocks are capped (Subtle 20 fps, Full 30 fps) and pause off-screen / when the scene is inactive
//   (ModulaEffectClock);
// - Low Power Mode pauses every looping effect (bursts shrink, tilt stops);
// - Reduce Motion (system or Modula's extra reduction) draws one still frame and skips bursts;
// - Settings › Effects (Off / Subtle / Full) scales everything, and Off removes it.

/// Settings › Effects intensity.
enum ModulaEffectsIntensity: String, CaseIterable, Identifiable, Sendable {
    case off, subtle, full

    /// Under "display." so Settings › Device backup carries it (allow-listed prefix).
    static let storageKey = "display.effectsIntensity.v1"
    static let fallback: ModulaEffectsIntensity = .subtle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .subtle: "Subtle"
        case .full: "Full"
        }
    }

    var detail: String {
        switch self {
        case .off: "No ambient motion, bursts or tilt. Wallpapers stay still."
        case .subtle: "Gentle motion at a low frame rate, small bursts."
        case .full: "Smoother motion, full bursts and glass that tilts with your iPhone."
        }
    }

    nonisolated static func stored(_ raw: String?) -> ModulaEffectsIntensity {
        raw.flatMap(ModulaEffectsIntensity.init(rawValue:)) ?? fallback
    }

    nonisolated static var current: ModulaEffectsIntensity {
        stored(UserDefaults.standard.string(forKey: storageKey))
    }
}

/// What ambient effects may do right now.
struct ModulaEffectsBudget: Equatable, Sendable {
    /// A looping clock may run.
    let animated: Bool
    /// Frame cap for looping effects.
    let fps: Double
    /// 0…1 multiplier on particle counts (0 = no bursts).
    let particles: Double
    /// Glass may tilt with device motion.
    let tilt: Bool
    /// Glass edges get a light sweep (drawn still when not animated).
    let shimmer: Bool
    /// Small per-message send/receive flourishes.
    let messageFlourish: Bool

    static let none = ModulaEffectsBudget(animated: false, fps: 0, particles: 0, tilt: false, shimmer: false, messageFlourish: false)

    nonisolated static func resolve(intensity: ModulaEffectsIntensity, reduceMotion: Bool, lowPower: Bool) -> ModulaEffectsBudget {
        if intensity == .off { return .none }
        if reduceMotion {
            // Static: a still highlight is fine, nothing moves.
            return ModulaEffectsBudget(animated: false, fps: 0, particles: 0, tilt: false, shimmer: true, messageFlourish: false)
        }
        if lowPower {
            return ModulaEffectsBudget(animated: false, fps: 0, particles: intensity == .full ? 0.35 : 0.25,
                                       tilt: false, shimmer: true, messageFlourish: false)
        }
        switch intensity {
        case .subtle:
            return ModulaEffectsBudget(animated: true, fps: 20, particles: 0.5, tilt: false, shimmer: true, messageFlourish: false)
        default:
            return ModulaEffectsBudget(animated: true, fps: 30, particles: 1, tilt: true, shimmer: true, messageFlourish: true)
        }
    }
}

/// Low Power Mode, observed once for the whole app (views used to each poll ProcessInfo).
@MainActor @Observable
final class ModulaPowerMonitor {
    static let shared = ModulaPowerMonitor()
    private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @ObservationIgnored private var token: NSObjectProtocol?

    private init() {
        token = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                ModulaPowerMonitor.shared.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
    }
}

/// Reads the live budget (intensity setting + Reduce Motion + Low Power) for a view.
struct ModulaEffectsBudgetReader<Content: View>: View {
    @ViewBuilder var content: (ModulaEffectsBudget) -> Content
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content(ModulaEffectsBudget.resolve(intensity: .stored(intensityRaw),
                                            reduceMotion: ModulaEffectGate.reduceMotion(reduceMotion),
                                            lowPower: ModulaPowerMonitor.shared.lowPower))
    }
}

/// The one Effects control (Off / Subtle / Full), used wherever effects are offered.
struct ModulaEffectsIntensityPicker: View {
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue

    var body: some View {
        let current = ModulaEffectsIntensity.stored(intensityRaw)
        VStack(alignment: .leading, spacing: 8) {
            ModulaSegmentedControl(
                segments: ModulaEffectsIntensity.allCases.map { .init(id: $0, title: $0.title) },
                selection: Binding(get: { current }, set: { value in
                    intensityRaw = value.rawValue
                    HapticEngine.shared.play(.selection)
                }),
                accessibilityLabel: "Effects",
                identifier: { "effects.intensity.\($0.rawValue)" }
            )
            Text(current.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if ModulaPowerMonitor.shared.lowPower, current != .off {
                Label("Paused while Low Power Mode is on", systemImage: "battery.25")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Animated mesh backgrounds

/// Palettes for the animated mesh wallpapers (chat, Board, profile, story backgrounds).
enum ModulaMeshPalette: String, CaseIterable, Identifiable, Sendable {
    case lagoon, nebula, lava, sorbet, midnight, citrus

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lagoon: "Lagoon"
        case .nebula: "Nebula"
        case .lava: "Lava Lamp"
        case .sorbet: "Sorbet"
        case .midnight: "Midnight"
        case .citrus: "Citrus"
        }
    }

    /// Nine colours (3×3), muted so text on top stays legible; separate light/dark sets.
    func colors(dark: Bool) -> [Color] {
        let hexes: [String]
        switch (self, dark) {
        case (.lagoon, false): hexes = ["#E3F6F5", "#CDEFF0", "#E9F7F2", "#BFE6EC", "#A9DDE6", "#D4F0EA", "#EDF8F6", "#C6E9EE", "#E1F4F1"]
        case (.lagoon, true): hexes = ["#06161A", "#0A2328", "#071A1C", "#0C2F36", "#0F3C45", "#0A2629", "#051113", "#0A2024", "#06171A"]
        case (.nebula, false): hexes = ["#EFE8FB", "#E3D9F7", "#F4EEFB", "#DCCDF5", "#D2BFF2", "#ECE1F8", "#F6F1FC", "#E4D7F6", "#F0E8FA"]
        case (.nebula, true): hexes = ["#0E0A1C", "#1A1033", "#120C24", "#24154A", "#2E1A5C", "#1C1236", "#0A0814", "#170F2C", "#0F0B1E"]
        case (.lava, false): hexes = ["#FCEDE6", "#F9DCCF", "#FDF2EC", "#F6CDBC", "#F2BDA8", "#FAE3D8", "#FEF5F0", "#F8D6C7", "#FCEEE7"]
        case (.lava, true): hexes = ["#1A0B08", "#2C110B", "#1F0D09", "#3B160D", "#4A1B10", "#2A100B", "#130806", "#24100A", "#1B0B08"]
        case (.sorbet, false): hexes = ["#FDEFF4", "#F1EEFC", "#FFF4EA", "#F7E4F0", "#EADFF9", "#FFEADB", "#FEF3F6", "#ECE8FB", "#FFF1E4"]
        case (.sorbet, true): hexes = ["#1C0E15", "#14112A", "#1E140C", "#2A1322", "#1D1838", "#2A1A0E", "#150A10", "#100E22", "#19110A"]
        case (.midnight, false): hexes = ["#E8ECF4", "#DDE3EF", "#EDF0F6", "#D3DAEA", "#C8D1E5", "#E2E7F1", "#F0F2F7", "#D9DFEC", "#E7EBF3"]
        case (.midnight, true): hexes = ["#05070D", "#0A0F1E", "#060912", "#0E1630", "#131D3E", "#0B1124", "#04060B", "#090D1A", "#05080F"]
        case (.citrus, false): hexes = ["#FBF8E3", "#F1F7DA", "#FDF6E6", "#EEF3C9", "#E5EEB6", "#F7F3D6", "#FEFBEE", "#EFF5D2", "#FBF7E4"]
        case (.citrus, true): hexes = ["#13140A", "#1B1F0C", "#16140A", "#252A0F", "#2F3512", "#1E1E0D", "#0E0F07", "#191C0B", "#14150A"]
        }
        return hexes.map { Color(hex: $0) }
    }
}

/// A slowly drifting 3×3 mesh gradient. One shape, no shader; still under Reduce Motion / Low Power / Off.
struct ModulaAnimatedMeshBackground: View {
    let palette: ModulaMeshPalette
    /// False draws one still frame (picker tiles, previews in a grid).
    var animated = true
    var speed: Double = 1
    /// Nine colours (3x3) in place of the palette's own. The Board passes
    /// its luminous resolver colours; chat and calls keep the quiet
    /// defaults above. Anything but nine is ignored rather than drawn wrong.
    var colorsOverride: [Color]? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = colorsOverride.flatMap { $0.count == 9 ? $0 : nil } ?? palette.colors(dark: scheme == .dark)
        ModulaEffectsBudgetReader { budget in
            let running = animated && budget.animated
            ModulaEffectClock(isActive: running, fps: max(budget.fps, 1), staticTime: running ? nil : 7) { t in
                MeshGradient(width: 3, height: 3, points: Self.points(t: Double(t) * speed), colors: colors)
            }
        }
        .accessibilityHidden(true)
    }

    /// Corners stay pinned; edge midpoints slide along their edge and the centre wanders, all inside 0…1.
    nonisolated static func points(t: Double) -> [SIMD2<Float>] {
        func wave(_ period: Double, _ phase: Double, _ amp: Double) -> Float { Float(amp * sin(t * 2 * .pi / period + phase)) }
        let top: Float = 0.5 + wave(17, 0, 0.18)
        let left: Float = 0.5 + wave(19, 1, 0.16)
        let centerX: Float = 0.5 + wave(13, 2, 0.14)
        let centerY: Float = 0.5 + wave(11, 0.5, 0.14)
        let right: Float = 0.5 + wave(23, 3, 0.16)
        let bottom: Float = 0.5 + wave(21, 4, 0.18)
        var points: [SIMD2<Float>] = []
        points.reserveCapacity(9)
        points.append(SIMD2(0, 0)); points.append(SIMD2(top, 0)); points.append(SIMD2(1, 0))
        points.append(SIMD2(0, left)); points.append(SIMD2(centerX, centerY)); points.append(SIMD2(1, right))
        points.append(SIMD2(0, 1)); points.append(SIMD2(bottom, 1)); points.append(SIMD2(1, 1))
        return points
    }
}

// MARK: - Glass edge shimmer

/// A thin light sweep travelling around a glass shape's edge (still highlight under Reduce Motion / Low Power).
struct ModulaGlassEdgeShimmer<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color = .white
    var lineWidth: CGFloat = 1
    /// Many copies on screen (Board tiles): only move at Full, otherwise draw the still highlight.
    var movesOnlyAtFull = false

    func body(content: Content) -> some View {
        content.overlay {
            ModulaEffectsBudgetReader { budget in
                if budget.shimmer {
                    let moving = budget.animated && (!movesOnlyAtFull || budget.tilt)
                    ModulaEffectClock(isActive: moving, fps: min(max(budget.fps, 1), 20), staticTime: moving ? nil : 1.5) { t in
                        shape.stroke(
                            AngularGradient(gradient: Self.gradient(tint), center: .center, angle: .degrees(Self.angle(t: Double(t)))),
                            lineWidth: lineWidth)
                        .padding(lineWidth / 2)
                    }
                    .blendMode(.plusLighter)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    nonisolated static func angle(t: Double) -> Double { (t * 36).truncatingRemainder(dividingBy: 360) }

    private static func gradient(_ tint: Color) -> Gradient {
        Gradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: tint.opacity(0.0), location: 0.30),
            .init(color: tint.opacity(0.55), location: 0.38),
            .init(color: tint.opacity(0.0), location: 0.46),
            .init(color: .clear, location: 1)
        ])
    }
}

extension View {
    /// Light shimmer on a glass edge, budgeted by Settings › Effects.
    func modulaGlassShimmer<S: Shape>(_ shape: S, tint: Color = .white, lineWidth: CGFloat = 1, movesOnlyAtFull: Bool = false) -> some View {
        modifier(ModulaGlassEdgeShimmer(shape: shape, tint: tint, lineWidth: lineWidth, movesOnlyAtFull: movesOnlyAtFull))
    }

    /// Subtle tilt (and optional parallax drift) that follows the iPhone's attitude. Full intensity only.
    func modulaMotionTilt(maxDegrees: Double = 3, parallax: CGFloat = 0) -> some View {
        modifier(ModulaMotionTilt(maxDegrees: maxDegrees, parallax: parallax))
    }
}

// MARK: - Motion tilt

/// One shared device-motion stream (30 Hz), started only while something tilting is on screen.
@MainActor @Observable
final class ModulaMotionTiltSource {
    static let shared = ModulaMotionTiltSource()
    /// −1…1, smoothed, relative to how the phone was held when tilting started.
    private(set) var pitch: Double = 0
    private(set) var roll: Double = 0
    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var baseline: (pitch: Double, roll: Double)?

    private init() {}

    func retain() {
        users += 1
        guard users == 1, manager.isDeviceMotionAvailable else { return }
        baseline = nil
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main, withHandler: Self.handler { pitch, roll in
            ModulaMotionTiltSource.shared.apply(pitch: pitch, roll: roll)
        })
    }

    func release() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        manager.stopDeviceMotionUpdates()
        pitch = 0
        roll = 0
    }

    private func apply(pitch rawPitch: Double, roll rawRoll: Double) {
        let base = baseline ?? (rawPitch, rawRoll)
        baseline = base
        let next = Self.smoothed(previous: (pitch, roll), raw: (rawPitch - base.pitch, rawRoll - base.roll))
        // Skip sub-pixel changes so a phone lying still doesn't redraw at 30 Hz.
        guard abs(next.pitch - pitch) > 0.004 || abs(next.roll - roll) > 0.004 else { return }
        pitch = next.pitch
        roll = next.roll
    }

    /// Low-pass + clamp: ±0.5 rad maps to ±1.
    nonisolated static func smoothed(previous: (pitch: Double, roll: Double), raw: (pitch: Double, roll: Double)) -> (pitch: Double, roll: Double) {
        func norm(_ v: Double) -> Double { min(max(v / 0.5, -1), 1) }
        let k = 0.18
        return (previous.pitch + (norm(raw.pitch) - previous.pitch) * k,
                previous.roll + (norm(raw.roll) - previous.roll) * k)
    }

    /// Built outside the main actor: CoreMotion calls it on the queue we pass (main), never elsewhere.
    nonisolated private static func handler(_ sink: @escaping @Sendable @MainActor (Double, Double) -> Void) -> CMDeviceMotionHandler {
        { motion, _ in
            guard let attitude = motion?.attitude else { return }
            let pitch = attitude.pitch, roll = attitude.roll
            MainActor.assumeIsolated { sink(pitch, roll) }
        }
    }
}

struct ModulaMotionTilt: ViewModifier {
    var maxDegrees: Double = 3
    var parallax: CGFloat = 0
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let budget = ModulaEffectsBudget.resolve(intensity: .stored(intensityRaw),
                                                 reduceMotion: ModulaEffectGate.reduceMotion(reduceMotion),
                                                 lowPower: ModulaPowerMonitor.shared.lowPower)
        let on = budget.tilt && scenePhase == .active
        content
            .modifier(ModulaTiltTransform(on: on, maxDegrees: maxDegrees, parallax: parallax))
            .task(id: on) {
                guard on else { return }
                let source = ModulaMotionTiltSource.shared
                source.retain()
                while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
                source.release()
            }
    }
}

/// Split out so only this small transform re-renders when the attitude changes.
private struct ModulaTiltTransform: ViewModifier {
    let on: Bool
    let maxDegrees: Double
    let parallax: CGFloat

    func body(content: Content) -> some View {
        let source = ModulaMotionTiltSource.shared
        let roll = on ? source.roll : 0
        let pitch = on ? source.pitch : 0
        if parallax > 0 {
            content
                .scaleEffect(on ? 1 + parallax / 160 : 1)
                .offset(x: CGFloat(roll) * parallax, y: CGFloat(pitch) * parallax)
        } else {
            content
                .rotation3DEffect(.degrees(roll * maxDegrees), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                .rotation3DEffect(.degrees(-pitch * maxDegrees), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
        }
    }
}
