import SwiftUI
import UIKit

// MARK: - Modula Effect Kit
//
// Reusable motion + shader effects layered on the design system. Rules every
// effect follows:
// - Reduce Motion (system, or Settings → Battery & Data → Extra motion reduction)
//   freezes shaders on a static frame and removes positional/scale motion.
// - Reduce Transparency removes blur glows and translucent layers.
// - Animated shaders pause when scrolled off-screen or when the app is inactive.
// - Shaders are single-pass (see ModulaEffectKit.metal) to hold 60/120 fps.

/// The one motion decision (M02/M03): iOS Reduce Motion OR Modula's own
/// Extra motion reduction (Settings, Battery and Data). Timing alone was
/// never enough -- a shortened slide is still a slide -- so the policy also
/// chooses the effect: reduced means no decorative slide, scale, bounce,
/// pulse, orbit or symbol replacement, only an opacity transition (or no
/// animation at all where the caller animates a state change itself).
/// Pure and value-typed, so the whole matrix is unit-tested without a device.
/// Functional motion the person drives directly (scrolling, a drag under
/// their finger) is not decorative and is not governed here.
struct ModulaMotionPolicy: Equatable, Sendable {
    let systemReduceMotion: Bool
    /// The Extra motion reduction switch itself, not the effective
    /// preference, so copy can name the setting that actually won.
    let extraMotionReduction: Bool
    /// Find 516: manual Passenger Calm, kept distinct for the same reason.
    var passengerCalm = false
    /// Find 546: serious or critical heat stills decorative motion
    /// through this one policy. A distinct field, never folded into a
    /// user switch, so copy cannot report a hot phone as a setting the
    /// person chose. Read when the policy is built; surfaces that never
    /// ask this policy, and motion the person drives directly, are not
    /// claimed here.
    var thermalMotionShed = false

    var isReduced: Bool {
        systemReduceMotion || extraMotionReduction || passengerCalm || thermalMotionShed
    }
    var allowsDecorativeMotion: Bool { !isReduced }

    /// The live policy: the view's system environment value plus the in-app
    /// setting, read at the moment the code path runs (the same on-demand
    /// read every ModulaPreferences consumer makes).
    static func current(systemReduceMotion: Bool,
                        thermal: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState)
        -> ModulaMotionPolicy {
        ModulaMotionPolicy(systemReduceMotion: systemReduceMotion,
                           extraMotionReduction: ModulaPreferences.extraMotionReductionSetting,
                           // Find 516: Passenger Calm calms policy motion
                           // exactly as Extra motion reduction does, and
                           // the effective preference in ModulaPreferences
                           // does the same for the direct readers.
                           passengerCalm: ModulaPreferences.passengerCalm,
                           thermalMotionShed: ModulaPreferences.thermalShedsUnaskedWork(thermal))
    }

    /// A decorative state-change animation: none at all when reduced, so an
    /// entrance, an automatic dismissal and a layout change all land still.
    func animation(_ full: Animation) -> Animation? { isReduced ? nil : full }

    /// An insertion or removal: opacity only when reduced, never a move or
    /// a scale. With no animation in the transaction the fade is instant.
    func transition(_ full: AnyTransition) -> AnyTransition { isReduced ? .opacity : full }

    /// Symbol replacement: an identity swap when reduced.
    var symbolContentTransition: ContentTransition {
        isReduced ? .identity : .symbolEffect(.replace)
    }

    /// A symbol-effect trigger, frozen at a still value when reduced so a
    /// bounce can never fire, whatever the underlying state does.
    func trigger<Value>(_ value: Value, still: Value) -> Value { isReduced ? still : value }

    /// A repeating or continuous effect (pulse, orbit) runs only when its
    /// own condition holds and motion is permitted.
    func isActive(_ condition: Bool) -> Bool { condition && allowsDecorativeMotion }

    // Finds 109/110 — the state-symbol and multi-step vocabulary, on this
    // one policy rather than per screen:
    // - A repeating symbol effect (pulse, wiggle, variable colour) means a
    //   real state is ongoing right now (charging, reconnecting, listening,
    //   offline) and always sits beside text saying so. Nothing ongoing,
    //   no loop: empty states and "coming soon" faces are still.
    // - A one-shot bounce marks a state the person just changed or the
    //   server just confirmed, triggered through `trigger(_:still:)`.
    // - Variable value shows a measured quantity (call bars), never a guess.
    // - PhaseAnimator is for a few discrete poses, KeyframeAnimator for a
    //   rare celebration; neither honours Reduce Motion by itself, and
    //   neither knows about Modula's Extra motion reduction at all, so both
    //   go through here. Ordinary changes keep a simpler animation.

    /// Phases for a PhaseAnimator: the caller's poses, or one still pose
    /// when reduced, so the view keeps its meaning (the border, the dots)
    /// without moving.
    func phases<Value>(_ full: [Value], still: Value) -> [Value] {
        isReduced ? [still] : full
    }

    /// A keyframe celebration runs only when decorative motion is allowed.
    /// The caller still owns the authoritative success that triggers it;
    /// this only decides whether it may move.
    var allowsCelebration: Bool { allowsDecorativeMotion }
}

enum ModulaEffectGate {
    /// System Reduce Motion or Modula's extra motion reduction.
    /// Kept for the effect kit's existing callers; the decision itself lives
    /// in ModulaMotionPolicy so there is exactly one source for it.
    static func reduceMotion(_ system: Bool) -> Bool {
        ModulaMotionPolicy.current(systemReduceMotion: system).isReduced
    }
}

// MARK: Clock

/// Drives an animated effect. Pauses off-screen (scroll visibility), while the
/// scene is inactive, or when `isActive` is false; `staticTime` freezes it.
struct ModulaEffectClock<Content: View>: View {
    var isActive: Bool
    var fps: Double = 60
    var staticTime: Float? = nil
    @ViewBuilder var content: (Float) -> Content
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = true

    var body: some View {
        let running = isActive && visible && scenePhase == .active && staticTime == nil
        TimelineView(.animation(minimumInterval: 1.0 / fps, paused: !running)) { context in
            content(staticTime ?? ModulaSurfaceClock.seconds(context.date))
        }
        .onScrollVisibilityChange(threshold: 0.02) { visible = $0 }
    }
}

// MARK: Colour helpers

extension Color {
    /// Shift hue / saturation / brightness (used to derive a second aurora tint).
    func modulaAdjusted(hue: Double = 0, saturation: Double = 1, brightness: Double = 1) -> Color {
        let ui = UIColor(self)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return self }
        var nh = h + CGFloat(hue)
        nh -= floor(nh)
        return Color(
            hue: Double(nh),
            saturation: Double(min(max(s * CGFloat(saturation), 0), 1)),
            brightness: Double(min(max(b * CGFloat(brightness), 0), 1)),
            opacity: Double(a)
        )
    }
}

/// Dominant colour of an image (real avatar pixels), boosted so it reads as a tint.
enum ModulaImageTint {
    @MainActor private static var cache: [String: Color] = [:]

    @MainActor static func cached(_ key: String) -> Color? { cache[key] }

    /// Loads (through the shared image pipeline) and averages the image at `url`.
    /// Perf: several avatars/headers ask for the same tint at once; share one fetch + decode.
    @MainActor private static var inFlight: [String: Task<Color?, Never>] = [:]

    @MainActor static func tint(for url: URL, cacheKey: String, client: GreenfieldClient) async -> Color? {
        if let hit = cache[cacheKey] { return hit }
        if let pending = inFlight[cacheKey] { return await pending.value }
        let task = Task { @MainActor in await computeTint(for: url, cacheKey: cacheKey, client: client) }
        inFlight[cacheKey] = task
        let colour = await task.value
        inFlight[cacheKey] = nil
        return colour
    }

    @MainActor private static func computeTint(for url: URL, cacheKey: String, client: GreenfieldClient) async -> Color? {
        guard let data = try? await client.mediaData(from: url, maximumBytes: 8_000_000) else { return nil }
        let rgb = await Task.detached(priority: .utility) { () -> (Double, Double, Double)? in
            guard let image = ModulaRemoteImageDecoder.downsample(data: data, maximumPixelSize: 48),
                  let cg = image.cgImage else { return nil }
            return averageRGB(cg)
        }.value
        guard let rgb else { return nil }
        let colour = Color(red: rgb.0, green: rgb.1, blue: rgb.2).modulaAdjusted(saturation: 1.35, brightness: 1.1)
        cache[cacheKey] = colour
        return colour
    }

    nonisolated static func averageRGB(_ image: CGImage) -> (Double, Double, Double)? {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let alpha = max(Double(pixel[3]) / 255, 0.001)
        return (Double(pixel[0]) / 255 / alpha, Double(pixel[1]) / 255 / alpha, Double(pixel[2]) / 255 / alpha)
    }
}

// MARK: Aurora background (Metal)

/// Animated aurora / mesh gradient tinted from one or two colours.
struct ModulaAuroraBackground: View {
    var tint: Color
    var secondary: Color? = nil
    var intensity: Double = 0.85
    var isActive = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        let reduce = ModulaEffectGate.reduceMotion(systemReduceMotion)
        let tintA = tint
        let tintB = secondary ?? tint.modulaAdjusted(hue: 0.11, saturation: 1.1, brightness: 0.95)
        let base: Color = scheme == .dark ? Color(red: 0.03, green: 0.03, blue: 0.045) : Color(red: 0.96, green: 0.96, blue: 0.975)
        let amount = Float(scheme == .dark ? intensity : intensity * 0.6)
        ModulaEffectClock(isActive: isActive && !reduce, fps: 30, staticTime: reduce ? 6.5 : nil) { time in
            Rectangle()
                .fill(Color.white)
                .visualEffect { view, proxy in
                    view.colorEffect(
                        ShaderLibrary.modulaAurora(
                            .float2(proxy.size),
                            .float(time),
                            .color(tintA),
                            .color(tintB),
                            .color(base),
                            .float(amount)
                        )
                    )
                }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

// MARK: Shimmer (skeletons)

struct ModulaShimmerModifier: ViewModifier {
    var isActive: Bool
    var strength: Double
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let reduce = ModulaEffectGate.reduceMotion(systemReduceMotion)
        let amount = Float(strength * (scheme == .dark ? 0.10 : 0.22))
        if !isActive {
            content
        } else if reduce {
            // Static skeleton: no sweep, a single gentle opacity breath is still motion,
            // so stay fully static.
            content
        } else {
            ModulaEffectClock(isActive: true, fps: 60) { time in
                content.visualEffect { view, proxy in
                    view.colorEffect(
                        ShaderLibrary.modulaShimmer(.float2(proxy.size), .float(time), .float(amount))
                    )
                }
            }
        }
    }
}

// MARK: Press style (spring + haptic)

/// Spring press for tappable cards/buttons: scale, slight dim, haptic on touch-down.
struct ModulaPressStyle: ButtonStyle {
    var scale: CGFloat = 0.965
    var haptic: HapticSemantic? = .selection
    var tilt: Bool = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let reduce = ModulaEffectGate.reduceMotion(systemReduceMotion)
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(pressed && !reduce ? scale : 1)
            .rotation3DEffect(
                .degrees(pressed && tilt && !reduce ? 4 : 0),
                axis: (x: 1, y: 0, z: 0),
                anchor: .center,
                perspective: 0.6
            )
            .brightness(pressed ? -0.035 : 0)
            .animation(reduce ? nil : .spring(response: 0.2, dampingFraction: 0.66), value: pressed)
            .onChange(of: pressed) { _, isPressed in
                if isPressed, let haptic { HapticEngine.shared.play(haptic) }
            }
    }
}

extension ButtonStyle where Self == ModulaPressStyle {
    static var modulaPress: ModulaPressStyle { ModulaPressStyle() }
    static var modulaPressTilt: ModulaPressStyle { ModulaPressStyle(scale: 0.975, tilt: true) }
}

// MARK: Scroll transitions

struct ModulaScrollRevealModifier: ViewModifier {
    var depth: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    func body(content: Content) -> some View {
        if ModulaEffectGate.reduceMotion(systemReduceMotion) {
            content
        } else {
            content.scrollTransition(.interactive, axis: .vertical) { view, phase in
                view
                    .opacity(phase.isIdentity ? 1 : 0.55)
                    .scaleEffect(phase.isIdentity ? 1 : 0.94, anchor: phase.value < 0 ? .bottom : .top)
                    .rotation3DEffect(
                        .degrees(depth ? phase.value * -7 : 0),
                        axis: (x: 1, y: 0, z: 0),
                        perspective: 0.5
                    )
            }
        }
    }
}

struct ModulaCarouselRevealModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    func body(content: Content) -> some View {
        if ModulaEffectGate.reduceMotion(systemReduceMotion) {
            content
        } else {
            content.scrollTransition(.interactive, axis: .horizontal) { view, phase in
                view
                    .scaleEffect(phase.isIdentity ? 1 : 0.86)
                    .opacity(phase.isIdentity ? 1 : 0.7)
            }
        }
    }
}

// MARK: Specular highlight that follows the scroll position (shader)

struct ModulaScrollSpecularModifier: ViewModifier {
    var strength: Double
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if ModulaEffectGate.reduceMotion(systemReduceMotion) || reduceTransparency {
            content
        } else {
            let amount = Float(strength)
            content.visualEffect { view, proxy in
                let frame = proxy.frame(in: .scrollView)
                let bounds = proxy.bounds(of: .scrollView) ?? CGRect(x: 0, y: 0, width: 1, height: 900)
                let progress = Float(min(max((frame.midY - bounds.minY) / max(bounds.height, 1), 0), 1))
                return view.colorEffect(
                    ShaderLibrary.modulaSpecular(
                        .float2(proxy.size),
                        .float2(0.2 + 0.6 * (1 - progress), 0.05 + 0.5 * progress),
                        .float(amount)
                    )
                )
            }
        }
    }
}

// MARK: Glow ring (avatar)

/// Rotating angular-gradient ring with a soft bloom, tinted. Static under Reduce
/// Motion; no blur bloom under Reduce Transparency.
struct ModulaGlowRing: View {
    var tint: Color
    var lineWidth: CGFloat = 3
    var glow: Bool = true
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let reduce = ModulaEffectGate.reduceMotion(systemReduceMotion)
        let colours = [
            tint,
            tint.modulaAdjusted(hue: 0.08, brightness: 1.2),
            Color.white.opacity(0.85),
            tint.modulaAdjusted(hue: -0.07),
            tint
        ]
        ModulaEffectClock(isActive: !reduce, fps: 60, staticTime: reduce ? 0 : nil) { time in
            let angle = Angle.degrees(Double(time).truncatingRemainder(dividingBy: 6) * 60)
            ZStack {
                if glow && !reduceTransparency {
                    Circle()
                        .strokeBorder(AngularGradient(colors: colours, center: .center, angle: angle), lineWidth: lineWidth * 2.2)
                        .blur(radius: 10)
                        .opacity(0.75)
                }
                Circle()
                    .strokeBorder(AngularGradient(colors: colours, center: .center, angle: angle), lineWidth: lineWidth)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

// MARK: Animated counter

/// A count, exactly. This used to count up from 0 on every
/// appearance, so a screen filmed 2026-12-14 showed 1 / 1 / 1 on its
/// way to 18 posts, 1 follower and 13 following -- wrong numbers,
/// presented as facts, on every tab transition. No count-up, no
/// rolling digits, no placeholder: the real value, or nothing.
struct ModulaCountUpText: View {
    var value: Int
    var format: (Int) -> String

    var body: some View {
        Text(format(value))
            .monospacedDigit()
    }
}

// MARK: Empty state with a living symbol

struct ModulaEffectSymbol: View {
    var symbol: String
    var tint: Color
    var size: CGFloat = 46
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let reduce = ModulaEffectGate.reduceMotion(systemReduceMotion)
        ZStack {
            if !reduceTransparency {
                Circle()
                    .fill(RadialGradient(colors: [tint.opacity(0.32), tint.opacity(0)], center: .center, startRadius: 2, endRadius: size * 1.1))
                    .frame(width: size * 2.2, height: size * 2.2)
            }
            Image(systemName: symbol)
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(tint.gradient)
                .symbolRenderingMode(.hierarchical)
                .symbolEffect(.breathe.pulse, options: .repeating, isActive: !reduce)
        }
        .accessibilityHidden(true)
    }
}

// MARK: Page entrance

struct ModulaPageEntranceModifier: ViewModifier {
    var delay: Double
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let reduce = ModulaEffectGate.reduceMotion(systemReduceMotion)
        content
            .opacity(shown || reduce ? 1 : 0)
            .offset(y: shown || reduce ? 0 : 14)
            .onAppear {
                guard !shown else { return }
                withAnimation(reduce ? nil : .spring(response: 0.5, dampingFraction: 0.86).delay(delay)) { shown = true }
            }
    }
}

// MARK: Public modifiers

extension View {
    /// Shader shimmer for loading skeletons. Static under Reduce Motion.
    func modulaShimmer(_ isActive: Bool = true, strength: Double = 1) -> some View {
        modifier(ModulaShimmerModifier(isActive: isActive, strength: strength))
    }

    /// Cards ease in/out as they cross the scroll edges (.scrollTransition).
    func modulaScrollReveal(depth: Bool = false) -> some View {
        modifier(ModulaScrollRevealModifier(depth: depth))
    }

    /// Horizontal rails: items shrink slightly away from the centre.
    func modulaCarouselReveal() -> some View {
        modifier(ModulaCarouselRevealModifier())
    }

    /// Light spot that slides across the card as it scrolls (Metal).
    func modulaScrollSpecular(strength: Double = 1) -> some View {
        modifier(ModulaScrollSpecularModifier(strength: strength))
    }

    /// One-time fade + rise when a page or section first appears.
    func modulaPageEntrance(delay: Double = 0) -> some View {
        modifier(ModulaPageEntranceModifier(delay: delay))
    }
}

// MARK: Media placeholder

/// Shared stand-in for media without a thumbnail yet (reels, mosaic tiles): a muted, glassy
/// tint of the media's colour with a soft highlight and a faint symbol, instead of a flat slab.
/// Static (no per-tile animation) so long rails stay cheap.
struct ModulaMediaPlaceholder: View {
    var hex: String?
    var symbol: String = "play.rectangle.fill"
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let base = Color(hex: hex ?? "#2A2F36")
        ZStack {
            Color(white: scheme == .dark ? 0.09 : 0.9)
            LinearGradient(
                colors: [base.opacity(scheme == .dark ? 0.55 : 0.45), base.opacity(scheme == .dark ? 0.18 : 0.2)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(colors: [Color.white.opacity(scheme == .dark ? 0.14 : 0.35), .clear],
                           center: .topLeading, startRadius: 2, endRadius: 220)
            LinearGradient(colors: [Color.white.opacity(0.16), .clear, Color.black.opacity(0.12)],
                           startPoint: .top, endPoint: .bottom)
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white.opacity(scheme == .dark ? 0.22 : 0.5))
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
