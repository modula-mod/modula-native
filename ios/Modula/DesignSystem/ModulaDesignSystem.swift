import SwiftUI
import UIKit
import CoreHaptics
import os

enum ModulaSpacing { static let hairline = GeneratedDesignContract.Spacing.hairline; static let xxs = GeneratedDesignContract.Spacing.xxs; static let xs = GeneratedDesignContract.Spacing.xs; static let sm = GeneratedDesignContract.Spacing.sm; static let md = GeneratedDesignContract.Spacing.md; static let lg = GeneratedDesignContract.Spacing.lg; static let xl = GeneratedDesignContract.Spacing.xl }
enum ModulaRadius {
    static let small = GeneratedDesignContract.Radius.small; static let medium = GeneratedDesignContract.Radius.medium; static let large = GeneratedDesignContract.Radius.large
    /// Card corner for the `.balanced` interface shape.
    static let balanced = GeneratedDesignContract.Radius.balanced
    /// Hero / large media corner.
    static let xl = GeneratedDesignContract.Radius.xl
}
enum ModulaLayout {
    static let minimumTouch = GeneratedDesignContract.Layout.minimumTouchTarget
    /// Find 516: Passenger Calm keeps content further from the edges.
    /// Read on demand like every ModulaPreferences consumer, so it lands
    /// when a surface next renders; off, it is exactly the contract token.
    static var contentInset: Double {
        ModulaPassengerCalm.contentInset(base: GeneratedDesignContract.Layout.contentInset,
                                         enabled: ModulaPreferences.passengerCalm)
    }
    static let fieldHorizontalPadding = GeneratedDesignContract.Layout.fieldHorizontalPadding
    static let listRowSpacing = GeneratedDesignContract.Layout.listRowSpacing
    static let listRowIconWidth = GeneratedDesignContract.Layout.listRowIconWidth
    static let listRowMinHeight = GeneratedDesignContract.Layout.listRowMinHeight
    static let heroHeight = GeneratedDesignContract.Layout.heroHeight
    static let heroPadding = GeneratedDesignContract.Layout.heroPadding
    static let hairlineOpacity = GeneratedDesignContract.Elevation.hairlineOpacity
    /// Near-edge gutter for full-width Home/Profile posts (Edge Picker still carves the trailing edge).
    static let postBleedGutter = 4.0
    /// The shell wordmark -- Home's top bar and the sidebar header, the
    /// two places the brand names the shell itself. One token, the
    /// sidebar's size (Andrei, 2026-12-15: Home the same size as the
    /// sidebar; Home was a fixed 28, the sidebar 26 scaled), scaled
    /// with Dynamic Type in `ModulaShellWordmark` and capped so an
    /// accessibility size cannot crowd the header controls out. Other
    /// wordmarks are other roles and keep their own sizes: the page
    /// title's mark above a large title, the folded story tray beside
    /// its avatars, auth, splash, lock, cards and inline marks.
    static let shellWordmarkHeight = 26.0
    static let shellWordmarkMaximumHeight = 34.0
    /// Extra bottom scroll margin so the floating tab accessory never covers the last rows.
    static let accessoryClearance = 56.0
    static let railRestingWidth = 46.0
    static let railRevealedWidth = 96.0
    /// Height of the shared filled accent CTA.
    static let ctaHeight = GeneratedDesignContract.Layout.ctaHeight
    /// Stage height for a post whose media is missing or has no declared size.
    static let mediaUnavailableHeight = GeneratedDesignContract.Layout.mediaUnavailableHeight
}
/// The one check for a system symbol name Modula cannot guarantee:
/// a server, module, extension or package can name a symbol this
/// iOS does not have (a few local literals are just as unproven),
/// and SwiftUI draws an unknown
/// name as nothing at all -- a blank slot where a control should be.
/// A name is drawable only when UIImage(systemName:) resolves it on
/// this device; anything else takes the caller's local fallback.
/// Results are cached (bounded), because rails and registries ask
/// for the same names on every render.
enum ModulaSystemSymbol {
    /// Longer than any symbol this iOS ships, short enough that a
    /// server or a package cannot hand the cache an essay for a key
    /// (review 6354604566). A name past it is not a symbol name, so
    /// it is refused before it is looked up or remembered.
    static let maximumNameLength = 128
    private static let cache = OSAllocatedUnfairLock(initialState: [String: Bool]())

    /// The trimmed name when this iOS can draw it, nil otherwise.
    /// For a caller whose honest fallback is no icon, or a symbol
    /// chosen from local state.
    static func existing(_ candidate: String?) -> String? {
        guard let name = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name.count <= maximumNameLength,
              isDrawable(name) else { return nil }
        return name
    }

    /// The candidate when drawable, else the local fallback. A
    /// fallback this iOS cannot draw either still never leaves a
    /// blank slot.
    static func validated(_ candidate: String?, fallback: String) -> String {
        existing(candidate) ?? existing(fallback) ?? "square"
    }

    private static func isDrawable(_ name: String) -> Bool {
        if let cached = cache.withLock({ $0[name] }) { return cached }
        let drawable = UIImage(systemName: name) != nil
        cache.withLock { if $0.count < 512 || $0[name] != nil { $0[name] = drawable } }
        return drawable
    }
}
/// Named brand colours from the design contract (soft lavender behind Premium glass).
enum ModulaBrandPalette {
    static let lavenderMist = GeneratedDesignContract.Palette.lavenderMist
    static let lavender = GeneratedDesignContract.Palette.lavender
    static let lavenderDeep = GeneratedDesignContract.Palette.lavenderDeep
}
/// Swipe-action backgrounds (2026-12-15, Saved showed a blank white swipe
/// in dark mode). A list swipe paints its background from the button tint
/// and draws the label in white, and the app root sets .tint(.primary) --
/// white in dark mode, black in light -- so a swipe button with no tint of
/// its own, or tinted .primary, is white under a white label. The
/// destructive role alone did not save it, and .accentColor is no refuge
/// either: the AccentColor asset (#369CAA) is 3.23:1 under white. Every
/// swipe button therefore carries one of these fixed colours, each at
/// least 4.5:1 under a white label in both schemes (pinned by
/// AppearanceExperienceTests); the bright system yellow, green, orange
/// and grey they replace were all under that line.
enum ModulaSwipeTint: UInt, CaseIterable {
    case red = 0xD92D20
    case blue = 0x175CD3
    case indigo = 0x3538CD
    case green = 0x067647
    case orange = 0xB54708
    case amber = 0xA15C07
    case neutral = 0x475467
    case neutralDark = 0x344054

    var color: Color {
        Color(red: Double((rawValue >> 16) & 255) / 255,
              green: Double((rawValue >> 8) & 255) / 255,
              blue: Double(rawValue & 255) / 255)
    }
}
/// Premium screen metrics from the design contract.
typealias ModulaPremiumMetrics = GeneratedDesignContract.Premium
enum ModulaMotion {
    enum Role {
        case instantFeedback, selection, navigation, contentTransition
        case presentation, overlay, morph, interactiveGesture, dismissal
        case reveal, dismiss, railExpand, railCollapse, sheetPresent
    }
    /// Timing only (M02/M03). Reduced -- iOS Reduce Motion or Modula's Extra
    /// motion reduction, via ModulaMotionPolicy -- keeps a short ease-out for
    /// opacity and colour, but it cannot rewrite a slide into a fade: a caller
    /// whose change moves, scales or bounces must also choose its effect
    /// through ModulaMotionPolicy, or the shortened motion still runs.
    /// Motion personality (Calm, Standard, Expressive) applies only when
    /// motion is permitted at all.
    /// Find 438 -- exits faster than entrances. The audit found the rule
    /// held nowhere by design: in Standard and Expressive a dismissal,
    /// a rail collapse and a presentation all took the same spring, and
    /// in Calm only presentation was slower, so a reveal and its hide
    /// matched. Something leaving is already decided, so it should not
    /// keep the eye as long as something arriving that must be read.
    /// One pure table, so every caller of these roles (overlays, the
    /// island banner, the Home rail, sheets) inherits the rule and the
    /// tests can pin exit < entrance for every personality. No blur is
    /// added: the source idea blurred the leaving pill, but a blur pass
    /// on every exit costs more on an older device than the cue is worth,
    /// and Reduce Transparency would need a second look anyway.
    static func isExit(_ role: Role) -> Bool {
        switch role {
        case .dismissal, .dismiss, .railCollapse: true
        default: false
        }
    }

    static func isEntrance(_ role: Role) -> Bool {
        switch role {
        case .presentation, .reveal, .railExpand, .sheetPresent: true
        default: false
        }
    }

    /// Seconds for a role when motion is permitted. Reduced motion never
    /// reaches here (one short ease-out below, effect chosen through
    /// ModulaMotionPolicy). Springs and ease-outs are both interruptible:
    /// a second tap mid-exit retargets from where the surface is, it does
    /// not queue behind the first animation.
    static func duration(_ role: Role, personality: AppearanceStore.MotionPersonality) -> Double {
        switch personality {
        case .calm:
            if role == .instantFeedback { return 0.1 }
            if isExit(role) { return 0.13 }
            if isEntrance(role) || role == .navigation { return 0.2 }
            return 0.14
        case .standard:
            switch role {
            case .instantFeedback: return 0.1
            case .selection, .contentTransition: return 0.22
            case .interactiveGesture: return 0.26
            default: return isExit(role) ? 0.19 : 0.3
            }
        case .expressive:
            if role == .instantFeedback { return 0.16 }
            return isExit(role) ? 0.26 : 0.42
        }
    }

    static func animation(_ role: Role, personality: AppearanceStore.MotionPersonality, reduceMotion: Bool) -> Animation? {
        guard !ModulaMotionPolicy.current(systemReduceMotion: reduceMotion).isReduced else { return .easeOut(duration: 0.12) }
        let seconds = duration(role, personality: personality)
        switch personality {
        case .calm:
            return .easeOut(duration: seconds)
        case .standard:
            switch role {
            case .instantFeedback: return .easeOut(duration: seconds)
            case .selection, .contentTransition: return .snappy(duration: seconds, extraBounce: 0.05)
            case .interactiveGesture: return .interactiveSpring(response: seconds, dampingFraction: 0.86)
            // An exit gets no bounce: overshoot on the way out reads as
            // the surface changing its mind.
            default: return .spring(duration: seconds, bounce: isExit(role) ? 0 : 0.16)
            }
        case .expressive:
            return .spring(duration: seconds, bounce: isExit(role) ? 0.05 : 0.28)
        }
    }
}

enum HapticSemantic: String, CaseIterable, Sendable {
    case selection
    case navigation
    case lightImpact
    case mediumImpact
    case confirmation
    case success
    case warning
    case failure
    case contextOpen
    case reactionSelect
    case dragThreshold
    case drop
    case followComplete
    case saveComplete
    /// Legacy alias used by shell/chrome; maps to medium impact.
    case impact
}

extension HapticSemantic {
    static let selectionChanged: Self = .selection
    static let contextOpened: Self = .contextOpen
    static let actionConfirmed: Self = .confirmation
    static let reactionChanged: Self = .reactionSelect
    static let reactionCommitted: Self = .confirmation
    static let sheetDetentReached: Self = .dragThreshold
}

/// The one haptics decision (M01): Settings -> Haptics Off silences every
/// path -- `HapticEngine.play`, textures and SwiftUI sensory feedback alike.
/// Pure, so the gate is unit-tested without a Taptic Engine.
enum HapticGate {
    static func allows(_ intensity: AppearanceStore.HapticIntensity) -> Bool { intensity != .off }

    /// Sensory-feedback triggers: the caller's own condition AND the setting.
    static func shouldPlay(intensity: AppearanceStore.HapticIntensity, condition: Bool) -> Bool {
        condition && allows(intensity)
    }

    /// A switch tick is for a real user flip only: a setter call that does not
    /// change the value, or Off, stays silent. Programmatic refreshes never
    /// reach this at all -- they do not go through the control's binding.
    static func userToggleShouldTick(old: Bool, new: Bool, intensity: AppearanceStore.HapticIntensity) -> Bool {
        old != new && allows(intensity)
    }
}

@MainActor final class HapticEngine {
    static let shared = HapticEngine()
    var intensityProvider: () -> AppearanceStore.HapticIntensity = { .standard }

    // Reused, pre-warmed generators: allocating one per tap spun the Taptic Engine up cold
    // every time (visible latency on fast selection haptics such as scrubbing or jiggle swaps).
    private let selection = UISelectionFeedbackGenerator()
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let notification = UINotificationFeedbackGenerator()

    func play(_ semantic: HapticSemantic) {
        let intensity = intensityProvider()
        guard HapticGate.allows(intensity) else { return }
        switch semantic {
        case .selection, .reactionSelect:
            selection.selectionChanged()
            selection.prepare()
        case .navigation, .contextOpen, .lightImpact:
            light.impactOccurred()
            light.prepare()
        case .mediumImpact, .impact, .dragThreshold:
            let g = intensity == .strong ? heavy : intensity == .light ? light : medium
            g.impactOccurred()
            g.prepare()
        case .drop:
            soft.impactOccurred()
            soft.prepare()
        case .saveComplete:
            ModulaHapticTexture.play(.save)
        case .confirmation, .success, .followComplete:
            notification.notificationOccurred(.success)
            notification.prepare()
        case .warning:
            notification.notificationOccurred(.warning)
            notification.prepare()
        case .failure:
            ModulaHapticTexture.play(.error)
        }
    }
}

extension View {
    /// SwiftUI sensory feedback behind the Settings haptics gate (M01). The
    /// intensity is read when the trigger fires, not when the view is built,
    /// so turning Haptics Off silences already-mounted views. Use this only
    /// for explicit event ticks and user scroll/transition triggers; a bound
    /// or selection value belongs in its user action via `HapticEngine`, so a
    /// programmatic refresh can never tick. No other file may call SwiftUI's
    /// `sensoryFeedback` directly.
    func modulaSensoryFeedback<T: Equatable>(_ feedback: SensoryFeedback, trigger: T,
                                             condition: @escaping @MainActor (T, T) -> Bool = { _, _ in true }) -> some View {
        sensoryFeedback(feedback, trigger: trigger) { old, new in
            // SwiftUI evaluates view modifiers on the main actor.
            MainActor.assumeIsolated {
                HapticGate.shouldPlay(intensity: HapticEngine.shared.intensityProvider(), condition: condition(old, new))
            }
        }
    }
}

/// Haptic texture: one distinct, recognisable pattern per social action, all in one place.
/// CoreHaptics on supported hardware, UIKit feedback generators otherwise. Respects
/// Settings → Haptics intensity (off / light / standard / strong).
enum ModulaHapticTexture: String, CaseIterable, Sendable {
    /// Heartbeat: soft tap → firm tap.
    case like
    /// Bookmark snap: short soft press, then a crisp click.
    case save
    /// Three rising ticks (round-trip arrows).
    case repost
    /// Whoosh: a quick swell that releases into a light tick.
    case share
    /// Double buzz with a low rumble.
    case error
    /// Find 81: a confirmed install settling into place — soft press, firm
    /// seat, one crisp tick. Only after the install actually succeeded.
    case installComplete
    /// Find 81: the pack tear — a short rising rasp that snaps. Stoppable:
    /// closing the pack mid-tear stops it (see `stop()`).
    case packTear

    @MainActor static func play(_ texture: ModulaHapticTexture) {
        ModulaHapticTexturePlayer.shared.play(texture)
    }

    /// Stop whatever texture is playing (cancel, close, disappear). A pattern
    /// must never outlive the moment it belonged to.
    @MainActor static func stop() { ModulaHapticTexturePlayer.shared.stop() }

    /// One composed event, as data: the player renders it, tests bound it.
    /// `duration` 0 is a transient; anything above is continuous.
    struct EventSpec: Equatable, Sendable {
        var time: TimeInterval
        var duration: TimeInterval = 0
        var intensity: Float
        var sharpness: Float
    }

    var spec: [EventSpec] {
        switch self {
        case .like:
            [EventSpec(time: 0, intensity: 0.5, sharpness: 0.35),
             EventSpec(time: 0.085, intensity: 1, sharpness: 0.6)]
        case .save:
            [EventSpec(time: 0, duration: 0.07, intensity: 0.35, sharpness: 0.1),
             EventSpec(time: 0.08, intensity: 0.95, sharpness: 0.95)]
        case .repost:
            [EventSpec(time: 0, intensity: 0.4, sharpness: 0.45),
             EventSpec(time: 0.06, intensity: 0.65, sharpness: 0.6),
             EventSpec(time: 0.12, intensity: 0.9, sharpness: 0.75)]
        case .share:
            [EventSpec(time: 0, duration: 0.14, intensity: 0.45, sharpness: 0.25),
             EventSpec(time: 0.15, intensity: 0.6, sharpness: 0.9)]
        case .error:
            [EventSpec(time: 0, intensity: 1, sharpness: 0.2),
             EventSpec(time: 0.11, intensity: 1, sharpness: 0.2),
             EventSpec(time: 0.2, duration: 0.12, intensity: 0.55, sharpness: 0.05)]
        case .installComplete:
            [EventSpec(time: 0, duration: 0.09, intensity: 0.3, sharpness: 0.1),
             EventSpec(time: 0.1, intensity: 0.85, sharpness: 0.35),
             EventSpec(time: 0.2, intensity: 0.55, sharpness: 0.95)]
        case .packTear:
            [EventSpec(time: 0, duration: 0.16, intensity: 0.4, sharpness: 0.7),
             EventSpec(time: 0.05, intensity: 0.35, sharpness: 0.9),
             EventSpec(time: 0.1, intensity: 0.5, sharpness: 0.9),
             EventSpec(time: 0.17, intensity: 0.95, sharpness: 0.55)]
        }
    }

    /// End of the last event. Textures are punctuation, not vibration:
    /// unit-tested at or below 0.4 s.
    var totalDuration: TimeInterval { spec.map { $0.time + $0.duration }.max() ?? 0 }
}

@MainActor final class ModulaHapticTexturePlayer {
    static let shared = ModulaHapticTexturePlayer()
    private var engine: CHHapticEngine?
    private var currentPlayer: CHHapticPatternPlayer?
    private var fallbackTask: Task<Void, Never>?
    private let supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    func stop() {
        try? currentPlayer?.stop(atTime: CHHapticTimeImmediate)
        currentPlayer = nil
        fallbackTask?.cancel()
        fallbackTask = nil
    }

    func play(_ texture: ModulaHapticTexture) {
        stop()
        let setting = HapticEngine.shared.intensityProvider()
        guard HapticGate.allows(setting) else { return }
        let scale: Float = setting == .strong ? 1 : (setting == .light ? 0.55 : 0.82)
        guard supportsHaptics, let engine = preparedEngine() else {
            fallback(texture, setting: setting)
            return
        }
        do {
            let pattern = try CHHapticPattern(events: Self.events(texture, scale: scale), parameters: [])
            let player = try engine.makePlayer(with: pattern)
            currentPlayer = player
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            self.engine = nil
            fallback(texture, setting: setting)
        }
    }

    private func preparedEngine() -> CHHapticEngine? {
        if let engine {
            try? engine.start()
            return engine
        }
        guard let created = try? CHHapticEngine() else { return nil }
        created.isAutoShutdownEnabled = true
        created.playsHapticsOnly = true
        do { try created.start() } catch { return nil }
        engine = created
        return created
    }

    private static func tap(_ time: TimeInterval, _ intensity: Float, _ sharpness: Float, _ scale: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: min(1, intensity * scale)),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
        ], relativeTime: time)
    }

    private static func hum(_ time: TimeInterval, _ duration: TimeInterval, _ intensity: Float, _ sharpness: Float, _ scale: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: min(1, intensity * scale)),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
        ], relativeTime: time, duration: duration)
    }

    private static func events(_ texture: ModulaHapticTexture, scale: Float) -> [CHHapticEvent] {
        texture.spec.map { event in
            event.duration > 0
                ? hum(event.time, event.duration, event.intensity, event.sharpness, scale)
                : tap(event.time, event.intensity, event.sharpness, scale)
        }
    }

    /// The second half of a UIKit fallback, cancellable by `stop()` like a
    /// Core Haptics pattern is.
    private func delayed(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) {
        fallbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            body()
        }
    }

    private func fallback(_ texture: ModulaHapticTexture, setting: AppearanceStore.HapticIntensity) {
        switch texture {
        case .like:
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            delayed(0.085) {
                UIImpactFeedbackGenerator(style: setting == .light ? .light : .medium).impactOccurred()
            }
        case .save:
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        case .repost:
            UISelectionFeedbackGenerator().selectionChanged()
            delayed(0.07) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        case .share:
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.8)
        case .error:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .installComplete:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .packTear:
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.7)
        }
    }
}

enum ModulaIconRole: String, CaseIterable { case home, discover, module, activity, profile, search, settings, share, like, comment, back, more }
enum ModulaIconRegistry {
    static func symbol(_ role: ModulaIconRole, style: AppearanceStore.IconStyle, selected: Bool = false) -> String {
        let base: String = switch role {
        case .home: "house"; case .discover: "safari"; case .module: "shippingbox"; case .activity: "bell"
        case .profile: "person.crop.circle"; case .search: "magnifyingglass"; case .settings: "gearshape"
        case .share: "square.and.arrow.up"; case .like: "heart"; case .comment: "bubble.right"; case .back: "chevron.left"; case .more: "ellipsis"
        }
        let canFill = [.home, .discover, .module, .activity, .profile, .like].contains(role)
        return canFill && (selected || style == .filled) ? base + ".fill" : base
    }
}

/// The resolved, opaque colours of one canvas. Every theme in the design
/// contract is a real palette now — Standard dark is charcoal, Dim a
/// lighter blue-grey, OLED true black, Midnight / Forest / Plum tinted,
/// and light has a warm Paper beside the cool Standard. Nothing here is a
/// system background, so a blur, a card and a canvas that all ask the
/// palette can never disagree about what colour the app is.
struct ModulaPalette: Equatable {
    var canvas: Color; var surface: Color; var elevated: Color; var primary: Color; var secondary: Color; var separator: Color; var accent: Color
    var tertiary: Color = GeneratedDesignContract.Theme.light.textTertiary
    var onAccent: Color = GeneratedDesignContract.Theme.light.onAccent
    var success: Color = GeneratedDesignContract.Theme.light.success
    var warning: Color = GeneratedDesignContract.Theme.light.warning
    var danger: Color = GeneratedDesignContract.Theme.light.danger

    /// The generated theme for a scheme and its canvas choice. Pure, so
    /// the Appearance miniatures and the tests resolve exactly what the
    /// live app resolves. Exhaustive on purpose: a new canvas that is not
    /// wired here does not compile.
    static func themeColors(scheme: ColorScheme, light: AppearanceStore.LightStyle,
                            dark: AppearanceStore.DarkStyle) -> GeneratedDesignContract.ThemeColors {
        if scheme == .dark {
            switch dark {
            case .standard: return GeneratedDesignContract.Theme.dark
            case .dim: return GeneratedDesignContract.Theme.dim
            case .oled: return GeneratedDesignContract.Theme.oled
            case .midnight: return GeneratedDesignContract.Theme.midnight
            case .forest: return GeneratedDesignContract.Theme.forest
            case .plum: return GeneratedDesignContract.Theme.plum
            }
        }
        switch light {
        case .standard: return GeneratedDesignContract.Theme.light
        case .paper: return GeneratedDesignContract.Theme.paper
        }
    }

    static func resolve(scheme: ColorScheme, light: AppearanceStore.LightStyle, dark: AppearanceStore.DarkStyle,
                        accent: Color, increasedContrast: Bool = false) -> Self {
        let t = themeColors(scheme: scheme, light: light, dark: dark)
        return Self(canvas: t.canvas, surface: t.surface, elevated: t.elevated, primary: t.textPrimary,
                    secondary: increasedContrast ? t.textSecondaryHighContrast : t.textSecondary,
                    separator: increasedContrast ? t.separatorHighContrast : t.separator, accent: accent,
                    tertiary: t.textTertiary, onAccent: t.onAccent, success: t.success, warning: t.warning, danger: t.danger)
    }

    /// A validated downloadable theme in this leaf's scheme. Only the
    /// semantic tokens come from the package: separators and the
    /// success/warning/danger semantics stay the shell's, so a theme can
    /// never skin away a warning or a destructive action. The edge blur
    /// reads this palette, so it settles into the theme canvas exactly as
    /// it does for a built-in canvas.
    static func resolve(downloaded: DownloadedTheme, scheme: ColorScheme,
                        increasedContrast: Bool = false) -> Self {
        let t = scheme == .dark ? downloaded.dark : downloaded.light
        let shell = themeColors(scheme: scheme, light: .standard, dark: .standard)
        return Self(canvas: Color(hex: t.canvas), surface: Color(hex: t.surface),
                    elevated: Color(hex: t.elevated), primary: Color(hex: t.textPrimary),
                    secondary: Color(hex: increasedContrast ? t.textSecondaryHighContrast : t.textSecondary),
                    separator: increasedContrast ? shell.separatorHighContrast : shell.separator,
                    accent: Color(hex: downloaded.accent), tertiary: Color(hex: t.textTertiary),
                    onAccent: Color(hex: downloaded.onAccent),
                    success: shell.success, warning: shell.warning, danger: shell.danger)
    }

    /// Picks the generated theme for the current scheme / canvas. Accent stays user-selectable.
    @MainActor static func theme(_ store: AppearanceStore, scheme: ColorScheme) -> GeneratedDesignContract.ThemeColors {
        themeColors(scheme: scheme, light: store.lightStyle, dark: store.darkStyle)
    }

    @MainActor static func resolve(_ store: AppearanceStore, scheme: ColorScheme, increasedContrast: Bool = false) -> Self {
        if let downloaded = store.appliedDownloadedTheme {
            return resolve(downloaded: downloaded, scheme: scheme, increasedContrast: increasedContrast)
        }
        return resolve(scheme: scheme, light: store.lightStyle, dark: store.darkStyle,
                accent: store.liveAccent, increasedContrast: increasedContrast)
    }
}

/// Both canvas choices plus the accent, carried in the environment
/// instead of one palette resolved at a root. A root-resolved palette is
/// wrong the moment a subtree forces its own scheme: in Light/Paper the
/// forced-dark Reels, Stories, PDF reader and calls drew near-white
/// opaque glass under dark-scheme content, and a separate hosting root
/// that never got the injection read light Standard in every dark theme.
/// The selection is scheme-free, so the leaf that draws resolves it
/// against its OWN `colorScheme` (see `ModulaLivePalette`).
struct ModulaPaletteSelection: Equatable {
    var light: AppearanceStore.LightStyle
    var dark: AppearanceStore.DarkStyle
    var accent: Color
    /// The applied downloadable theme, when one is applied. It carries
    /// both schemes, so the leaf still resolves by its own scheme alone.
    var downloaded: DownloadedTheme?

    /// Scheme-correct fallback for a root nobody injected (a preview, a
    /// test, a window installed before the live store registered):
    /// Standard in whichever scheme the leaf is actually in, never a
    /// fixed light palette.
    static let standard = ModulaPaletteSelection(
        light: .standard, dark: .standard,
        accent: GeneratedDesignContract.accentDefaultColor)

    @MainActor init(store: AppearanceStore) {
        self.init(light: store.lightStyle, dark: store.darkStyle, accent: store.liveAccent,
                  downloaded: store.appliedDownloadedTheme)
    }

    init(light: AppearanceStore.LightStyle, dark: AppearanceStore.DarkStyle, accent: Color,
         downloaded: DownloadedTheme? = nil) {
        self.light = light; self.dark = dark; self.accent = accent; self.downloaded = downloaded
    }

    /// Pure, so the tests pin exactly what a forced-scheme leaf draws.
    /// Increased contrast from either source (the system setting or
    /// Modula's own Appearance choice) picks the high-contrast tokens.
    func palette(scheme: ColorScheme, systemContrast: ColorSchemeContrast = .standard,
                 inApp: AppearanceStore.ContrastTransparency = .standard) -> ModulaPalette {
        let increased = systemContrast == .increased || inApp == .higherContrast
        if let downloaded {
            return ModulaPalette.resolve(downloaded: downloaded, scheme: scheme, increasedContrast: increased)
        }
        return ModulaPalette.resolve(
            scheme: scheme, light: light, dark: dark, accent: accent,
            increasedContrast: increased)
    }
}

private struct ModulaPaletteSelectionKey: EnvironmentKey {
    static let defaultValue = ModulaPaletteSelection.standard
}

extension EnvironmentValues {
    /// The chosen light and dark canvases, injected above every root
    /// (the app window above the call overlay, the browser hosting
    /// controller, the toast window) beside `modulaContrastTransparency`.
    /// Read it through `@ModulaLivePalette`, which resolves at the leaf;
    /// a surface that names its colour explicitly (the Board wallpaper
    /// tone, an Appearance miniature) still wins outright.
    var modulaPaletteSelection: ModulaPaletteSelection {
        get { self[ModulaPaletteSelectionKey.self] }
        set { self[ModulaPaletteSelectionKey.self] = newValue }
    }
}

/// The palette for THIS view: the injected selection resolved against
/// this view's own scheme and contrast, so a forced-dark subtree inside
/// a light app (Reels, calls, Stories, the PDF reader, the browser
/// reader's Night theme) gets the chosen dark canvas, and a forced-light
/// one inside a dark app gets the chosen light canvas. Declaring the
/// scheme and contrast environments here is what re-renders the leaf
/// when any of them changes.
@propertyWrapper
struct ModulaLivePalette: DynamicProperty {
    @Environment(\.modulaPaletteSelection) private var selection
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency

    var wrappedValue: ModulaPalette {
        selection.palette(scheme: scheme, systemContrast: systemContrast,
                          inApp: inAppContrastTransparency)
    }
}

/// The one live Appearance store, for roots SwiftUI does not parent
/// (the toast window). Registered by ModulaApp on appear; observable,
/// so a window installed before registration picks the store up when it
/// lands instead of keeping the fallback for its whole life.
@MainActor @Observable
final class ModulaLiveAppearance {
    static let shared = ModulaLiveAppearance()
    var store: AppearanceStore?
    private init() {}
}

/// Injects the live appearance choices at a root. Reading the observable
/// store in this body is what re-renders the tree when a choice changes.
/// Separate roots also take the preferred scheme from the store: a fresh
/// window or hosting controller otherwise follows the SYSTEM scheme, so
/// an app forced dark on a light phone got a light toast.
struct ModulaAppearanceEnvironment: ViewModifier {
    var store: AppearanceStore
    var appliesPreferredColorScheme = false

    @ViewBuilder
    func body(content: Content) -> some View {
        let injected = content
            .environment(\.modulaPaletteSelection, ModulaPaletteSelection(store: store))
            .environment(\.modulaContrastTransparency, store.contrastTransparency)
        if appliesPreferredColorScheme {
            injected.preferredColorScheme(store.colorScheme)
        } else {
            injected
        }
    }
}

private struct ModulaSeparateAppearanceRoot: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if let store = ModulaLiveAppearance.shared.store {
            content.modifier(ModulaAppearanceEnvironment(store: store, appliesPreferredColorScheme: true))
        } else {
            // Not registered yet: the selection default is still
            // scheme-correct, and this body re-runs when it registers.
            content
        }
    }
}

extension View {
    func modulaAppearanceEnvironment(_ store: AppearanceStore,
                                     appliesPreferredColorScheme: Bool = false) -> some View {
        modifier(ModulaAppearanceEnvironment(store: store,
                                             appliesPreferredColorScheme: appliesPreferredColorScheme))
    }

    /// For a fresh hosting root with no store of its own (the toast window).
    func modulaSeparateAppearanceRoot() -> some View {
        modifier(ModulaSeparateAppearanceRoot())
    }
}

struct ModulaText: View {
    enum Role { case hero, title, headline, body, callout, caption, metric }
    let text: String; var role: Role = .body; var color: Color? = nil
    @Environment(AppEnvironment.self) private var app
    @ScaledMetric(relativeTo: .body) private var baseSize = GeneratedDesignContract.Typography.baseSize
    var body: some View { Text(text).font(font).fontDesign(design).foregroundStyle(color ?? .primary).dynamicTypeSize(...DynamicTypeSize.accessibility5) }
    private var font: Font { .system(size: baseSize * multiplier * app.appearance.textSize.scale, weight: weight, design: design) }
    private var multiplier: Double { token.scale }
    private var weight: Font.Weight { token.weight }
    private var token: GeneratedDesignContract.TypeRole { switch role { case .hero: GeneratedDesignContract.Typography.hero; case .title: GeneratedDesignContract.Typography.title; case .headline: GeneratedDesignContract.Typography.headline; case .body: GeneratedDesignContract.Typography.body; case .callout: GeneratedDesignContract.Typography.callout; case .caption: GeneratedDesignContract.Typography.caption; case .metric: GeneratedDesignContract.Typography.metric } }
    private var design: Font.Design { switch app.appearance.fontFamily { case .rounded, .geometric: .rounded; case .editorial: .serif; case .mono: .monospaced; default: .default } }
}
struct ModulaIcon: View { var role: ModulaIconRole; var selected = false; @Environment(AppEnvironment.self) private var app; var body: some View { Image(systemName: ModulaIconRegistry.symbol(role, style: app.appearance.iconStyle, selected: selected)).imageScale(.large) } }
/// Primary call to action. Accent capsule with distinct enabled, pressed, disabled and
/// loading states; loading keeps the accent fill so progress never reads as "disabled".
struct ModulaButton: View {
    let title: String; var symbol: String?; var isLoading = false; var loadingTitle: String?; var action: () -> Void
    @Environment(AppEnvironment.self) private var app
    @ScaledMetric(relativeTo: .headline) private var height = 52.0

    init(title: String, symbol: String? = nil, isLoading: Bool = false, loadingTitle: String? = nil, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.isLoading = isLoading; self.loadingTitle = loadingTitle; self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.xs) {
                if isLoading {
                    ProgressView().controlSize(.regular)
                    Text(loadingTitle ?? title)
                } else if let symbol {
                    Label(title, systemImage: symbol)
                } else {
                    Text(title)
                }
            }
            .font(.headline)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .frame(minHeight: max(ModulaLayout.minimumTouch, height))
            .contentShape(Capsule())
        }
        // Black/white primary (Andy's rule: action buttons are never accent/coral).
        .buttonStyle(ModulaPrimaryButtonStyle(fullWidth: true))
        .accessibilityValue(isLoading ? (loadingTitle ?? "In progress") : "")
    }
}

/// Accent-filled primary (legacy). Renamed: `ModulaPrimaryButtonStyle` is the black/white style in ModulaGlass.swift.
struct ModulaAccentPrimaryButtonStyle: ButtonStyle {
    var accent: Color
    var isLoading = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let active = isEnabled || isLoading
        configuration.label
            .padding(.horizontal, ModulaSpacing.lg)
            .foregroundStyle(active ? Color.white : accent.opacity(contrast == .increased ? 0.9 : 0.62))
            .background {
                Capsule()
                    .fill(active ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(accent.opacity(scheme == .dark ? 0.16 : 0.12)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(active ? 0.18 : 0), lineWidth: 0.75))
                    .shadow(color: accent.opacity(active && !configuration.isPressed ? 0.32 : 0), radius: 14, y: 6)
            }
            .brightness(configuration.isPressed ? -0.06 : 0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.965 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.6), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed && active { HapticEngine.shared.play(.selection) }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: active)
    }
}

/// Labelled form field with a leading symbol, accent focus ring, inline validation
/// message and (for secure fields) a show/hide toggle that keeps keyboard focus.
/// Keyboard, content type, submit label and `onSubmit` modifiers applied to the
/// field propagate to the inner text input.
struct ModulaFormField<Focus: Hashable>: View {
    enum Kind { case text, secure }

    let title: String
    let symbol: String
    @Binding var text: String
    var kind: Kind = .text
    var prompt: String?
    var message: String?
    var focus: FocusState<Focus?>.Binding
    var focusValue: Focus
    var identifier: String

    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .body) private var fieldHeight = 56.0
    @ScaledMetric(relativeTo: .body) private var iconWidth = 22.0
    @State private var revealed = false

    private var isFocused: Bool { focus.wrappedValue == focusValue }
    private var hasError: Bool { message != nil }
    private var radius: CGFloat { app.appearance.interfaceShape.radius(for: .control) }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: symbol)
                    .font(.body.weight(.medium))
                    .foregroundStyle(iconColor)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
                input
                    .font(.body)
                    .frame(maxWidth: .infinity, minHeight: max(ModulaLayout.minimumTouch, fieldHeight))
                if kind == .secure {
                    Button {
                        let target = focusValue
                        let wasFocused = isFocused
                        revealed.toggle()
                        if wasFocused {
                            DispatchQueue.main.async { focus.wrappedValue = target }
                        }
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Image(systemName: revealed ? "eye.slash" : "eye")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(revealed ? "Hide password" : "Show password")
                    .accessibilityIdentifier("\(identifier).visibility")
                }
            }
            .padding(.leading, ModulaSpacing.md)
            .padding(.trailing, kind == .secure ? ModulaSpacing.xxs : ModulaSpacing.md)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isFocused || hasError ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .onTapGesture { focus.wrappedValue = focusValue }
            .opacity(isEnabled ? 1 : 0.6)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isFocused)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hasError)

            if let message {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(identifier).message")
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    /// Secure fields keep both inputs mounted and swap visibility in place. Removing a
    /// filled `SecureField` from the hierarchy makes iOS offer "Save Password?" and
    /// drops focus; a disabled input can't hold focus, so the shared focus value
    /// always resolves to the visible one.
    @ViewBuilder
    private var input: some View {
        let promptText = Text(prompt ?? title).foregroundStyle(Color.secondary)
        if kind == .secure {
            ZStack {
                SecureField(title, text: $text, prompt: promptText)
                    .focused(focus, equals: focusValue)
                    .disabled(revealed)
                    .opacity(revealed ? 0 : 1)
                    .accessibilityHidden(revealed)
                    .accessibilityIdentifier(identifier)
                    .accessibilityHint(message ?? "")
                TextField(title, text: $text, prompt: promptText)
                    .focused(focus, equals: focusValue)
                    .disabled(!revealed)
                    .opacity(revealed ? 1 : 0)
                    .accessibilityHidden(!revealed)
                    .accessibilityIdentifier(identifier)
                    .accessibilityHint(message ?? "")
            }
        } else {
            TextField(title, text: $text, prompt: promptText)
                .focused(focus, equals: focusValue)
                .accessibilityIdentifier(identifier)
                .accessibilityHint(message ?? "")
        }
    }

    private var iconColor: Color {
        if hasError { return .red }
        return isFocused ? app.appearance.liveAccent : .secondary
    }

    private var fill: Color {
        if isFocused { return app.appearance.liveAccent.opacity(scheme == .dark ? 0.14 : 0.07) }
        return Color.primary.opacity(scheme == .dark ? 0.08 : 0.045)
    }

    private var borderColor: Color {
        if hasError { return .red.opacity(0.85) }
        if isFocused { return app.appearance.liveAccent }
        return Color.primary.opacity(contrast == .increased ? 0.28 : 0.1)
    }
}
// MARK: - Text field family
//
// One family for every text input that is not the composer (which has its
// own keyboard system) or Auth (which keeps its own floating-label field):
// - `ModulaFormField` (above): the rich labelled field — leading symbol,
//   accent focus ring, inline validation message, secure reveal toggle.
// - `ModulaLabeledField` (below): the everyday labelled field — a caption
//   label over the input, plain on the caller's surface or with the quiet
//   filled chrome.
// - `.modulaTextFieldStyle(.plain)`: pins the borderless style every card
//   and Form-row field already renders with, so it cannot drift per screen.
// - `ModulaSearchField`: the one search field (glass / bare / compact /
//   filled).

/// The shared text-field styles for fields that sit in a card, a Form row
/// or another container that already provides the surface.
enum ModulaTextFieldStyle {
    /// Borderless, exactly as card and Form fields render today; pinning it
    /// keeps a screen from drifting back to a system bezel.
    case plain
}

private struct ModulaTextFieldStyleModifier: ViewModifier {
    var style: ModulaTextFieldStyle

    func body(content: Content) -> some View {
        switch style {
        case .plain:
            content.textFieldStyle(.plain)
        }
    }
}

extension View {
    /// Applies a shared `ModulaTextFieldStyle` to a `TextField` or `SecureField`.
    func modulaTextFieldStyle(_ style: ModulaTextFieldStyle) -> some View {
        modifier(ModulaTextFieldStyleModifier(style: style))
    }
}

/// The everyday labelled field: a caption label (with an optional counter)
/// over the input. `.plain` sits on whatever surface the caller provides (a
/// SettingsGroup card, a Form); `.filled` gives the input the quiet filled
/// chrome — 14/10 padding, 44 pt minimum, `Color.primary` at 6% in the
/// control radius — that In-Mail's compose form uses.
struct ModulaLabeledField<Content: View>: View {
    enum Style {
        case plain
        case filled
    }

    var title: String
    var style: Style = .plain
    var counter: String?
    var counterIsOver = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: style == .filled ? ModulaSpacing.xs : 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let counter {
                    Text(counter)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(counterIsOver ? Color.red : Color.secondary)
                }
            }
            switch style {
            case .plain:
                content
            case .filled:
                content
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44, alignment: .leading)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
            }
        }
    }
}

struct ModulaIconButton: View {
    let title: String
    let symbol: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }
}
struct ModulaAvatar: View {
    var initials: String
    var url: URL? = nil
    var size = 44.0
    /// Person's name for VoiceOver ("Ada Lovelace, profile photo").
    var name: String? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.modulaSuppressOwnFrame) private var suppressOwnFrame
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    /// The signed-in user's own photo carries their "open to" arc frame everywhere.
    /// Reads only the small overlay store (not ProfileStore sessions), so avatars don't
    /// re-render on every profile mutation.
    private var isOwnAvatar: Bool {
        let overlays = ProfileAvatarOverlayStore.shared
        guard !suppressOwnFrame, size >= 24, let url, overlays.badge != nil,
              let own = overlays.ownAvatarURL else { return false }
        return url == own
    }

    var body: some View {
        Group {
            if let url {
                ModulaRemoteImage(
                    url: url,
                    cacheKey: "avatar:\(url.path)",
                    maximumPixelSize: max(160, size * UIScreen.main.scale)
                ) { phase in
                    switch phase {
                    case .success(let image): Image(uiImage: image).resizable().scaledToFill()
                    case .loading: loadingView
                    case .failure: failureView
                    }
                }
            } else {
                initialsView
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            if isOwnAvatar {
                ProfileOwnAvatarArcOverlay(size: size)
            }
        }
        .onAppear { ProfileAvatarOverlayStore.shared.bind(accountID: app.auth.account?.accountId) }
        .accessibilityLabel(name.map { "\($0), profile photo" } ?? "Profile photo")
        .accessibilityAddTraits(.isImage)
    }

    /// No-photo fallback, shared by every avatar (profile hero, header, comments, chats, people
    /// cards, Stories): a Teal-tinted monogram on a designed tile — never grey initials, so a
    /// person without a photo still reads as a designed presence, not a placeholder. Same look
    /// everywhere, and Teal (the brand colour #369CAA) rather than the live accent, so it can't
    /// turn coral and the big and small avatars of one person always match.
    private var initialsView: some View {
        Circle()
            .fill(Color(hex: "#369CAA").opacity(colorScheme == .dark ? 0.30 : 0.16))
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(Color(hex: "#369CAA").opacity(colorScheme == .dark ? 0.45 : 0.30), lineWidth: 0.5))
            .overlay(
                Text(initials)
                    .font(.system(size: max(9, size * 0.38), weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(hex: colorScheme == .dark ? "#8ED4DE" : "#1E6B76"))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .padding(size * 0.12)
            )
    }

    /// "Ada Lovelace" -> "AL", "pip" -> "P". One initials rule for every avatar built from a name.
    static func initials(from name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "@" || $0 == "." }).prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "M" : letters
    }

    /// Round 22 polish: while the photo loads the monogram breathes softly instead of a spinner
    /// (a spinner in a 22pt avatar read as an error). Still under Reduce Motion.
    private var loadingView: some View {
        // Stable initials, no breathing opacity: a known person never
        // flashes through a placeholder state on the way to their
        // photo, and the memory cache seeds re-appearing avatars
        // with the photo itself.
        initialsView
            .accessibilityLabel("Loading profile avatar")
    }

    private var failureView: some View {
        // The person's initials, not a generic person icon.
        initialsView
            .accessibilityLabel("Profile avatar could not be loaded")
    }
}

/// Circular Profile tab glyph for the pre-iOS 26 custom tab bar.
struct ProfileTabIcon: View {
    var selected = false
    var size: CGFloat = 26
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Image(uiImage: app.profile.tabBarAvatar ?? ProfileTabAvatarRenderer.fallback(
            profile: app.profile.ownProfile,
            account: app.auth.account,
            accent: UIColor(app.appearance.liveAccent),
            pointSize: size
        ))
        .renderingMode(.original)
        .resizable()
        .scaledToFill()
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// SwiftUI `tabItem` snapshots flatten bitmaps into a template silhouette.
/// This keeps the real photo on the Profile `UITabBarItem` and on the
/// visible tab-button image view after Liquid Glass re-templates it.
struct ProfileTabBarAvatarApplicator: UIViewRepresentable {
    var image: UIImage?

    func makeUIView(context: Context) -> ProfileTabBarAvatarHook {
        let hook = ProfileTabBarAvatarHook()
        hook.avatar = image
        return hook
    }

    func updateUIView(_ hook: ProfileTabBarAvatarHook, context: Context) {
        hook.avatar = image
        hook.applySoon()
    }
}

final class ProfileTabBarAvatarHook: UIView {
    var avatar: UIImage? {
        didSet { applySoon() }
    }
    private weak var cachedBar: UITabBar?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applySoon()
    }

    func applySoon() {
        apply()
        DispatchQueue.main.async { [weak self] in self?.apply() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.apply() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.apply() }
    }

    func apply() {
        guard let avatar, let bar = TabBarIntrospection.tabBar(near: self, cached: &cachedBar) else { return }
        let prepared = avatar.withRenderingMode(.alwaysOriginal)
        // Logical index (not title or visual position) so this works in RTL
        // layouts and every localization.
        if let item = TabBarIntrospection.item(for: .profile, in: bar) {
            item.image = prepared
            item.selectedImage = prepared
        }
        if let button = TabBarIntrospection.button(for: .profile, in: bar) {
            let host = TabBarIntrospection.preferredIconView(in: button) ?? button
            pinOverlay(on: host, image: prepared)
        }
    }

    private func pinOverlay(on host: UIView, image: UIImage) {
        let badge: ProfileTabAvatarOverlay
        if let existing = existingAvatarOverlay(on: host) {
            badge = existing
        } else if let parent = host.superview {
            badge = ProfileTabAvatarOverlay(frame: host.bounds)
            badge.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.centerXAnchor.constraint(equalTo: host.centerXAnchor),
                badge.centerYAnchor.constraint(equalTo: host.centerYAnchor),
                badge.widthAnchor.constraint(equalTo: host.widthAnchor),
                badge.heightAnchor.constraint(equalTo: host.heightAnchor)
            ])
        } else {
            return
        }
        badge.image = image
        badge.isHidden = false
        if let imageView = host as? UIImageView {
            imageView.tintColor = .clear
        }
    }

    private func existingAvatarOverlay(on host: UIView) -> ProfileTabAvatarOverlay? {
        host.superview?.subviews.compactMap { $0 as? ProfileTabAvatarOverlay }.first
            ?? host.subviews.compactMap { $0 as? ProfileTabAvatarOverlay }.first
    }
}

/// Shared, RTL- and localization-safe lookup for the system `UITabBar`.
/// Tabs are matched by their logical index in the visible bar (`ShellTabBarLayout`), never by
/// English titles or left-to-right screen position. The bar is cached weakly
/// so repeated SwiftUI updates do not walk every window.
@MainActor
enum TabBarIntrospection {
    static func tabBar(near view: UIView, cached: inout UITabBar?) -> UITabBar? {
        if let bar = cached, bar.window != nil, bar.window === view.window || view.window == nil {
            return bar
        }
        cached = nil
        guard let window = view.window else { return nil }
        if let bar = firstTabBar(in: window) {
            cached = bar
            return bar
        }
        // The tab bar can live in a sibling window of the same scene (e.g. while
        // a sheet hosts the hook). Search only that scene, not every scene.
        for other in window.windowScene?.windows ?? [] where other !== window {
            if let bar = firstTabBar(in: other) {
                cached = bar
                return bar
            }
        }
        return nil
    }

    static func item(for tab: AppTab, in bar: UITabBar) -> UITabBarItem? {
        let visible = ShellTabBarLayout.visible
        guard let items = bar.items, items.count == visible.count,
              let index = visible.firstIndex(of: tab) else { return nil }
        return items[index]
    }

    static func button(for tab: AppTab, in bar: UITabBar) -> UIView? {
        let buttons = logicalTabButtons(in: bar)
        let visible = ShellTabBarLayout.visible
        guard buttons.count == visible.count,
              let index = visible.firstIndex(of: tab) else { return nil }
        return buttons[index]
    }

    /// Tab buttons in logical (leading → trailing) order for the bar's layout direction.
    static func logicalTabButtons(in bar: UITabBar) -> [UIView] {
        let visual = bar.subviews
            .filter { view in
                let name = String(describing: type(of: view))
                return name.localizedCaseInsensitiveContains("tabbarbutton")
                    || name.localizedCaseInsensitiveContains("tabbutton")
                    || (view is UIControl && view.frame.width > 20)
            }
            .sorted { $0.frame.minX < $1.frame.minX }
        return bar.effectiveUserInterfaceLayoutDirection == .rightToLeft ? visual.reversed() : visual
    }

    static func preferredIconView(in root: UIView) -> UIImageView? {
        var images: [UIImageView] = []
        walk(root) { view in
            guard let imageView = view as? UIImageView, !(view is ProfileTabAvatarOverlay) else { return }
            let width = imageView.bounds.width
            if width >= 12, width <= 56 { images.append(imageView) }
        }
        return images.min(by: { abs($0.bounds.width - 26) < abs($1.bounds.width - 26) })
    }

    static func firstView(in root: UIView, matching: (UIView) -> Bool) -> UIView? {
        if matching(root) { return root }
        for child in root.subviews {
            if let found = firstView(in: child, matching: matching) { return found }
        }
        return nil
    }

    private static func firstTabBar(in root: UIView) -> UITabBar? {
        firstView(in: root, matching: { $0 is UITabBar }) as? UITabBar
    }

    private static func walk(_ root: UIView, visit: (UIView) -> Void) {
        visit(root)
        for child in root.subviews { walk(child, visit: visit) }
    }
}

private final class ProfileTabAvatarOverlay: UIImageView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .scaleAspectFill
        clipsToBounds = true
        isUserInteractionEnabled = false
        layer.masksToBounds = true
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.width, bounds.height) / 2
    }
}

@MainActor
enum ProfileTabAvatarRenderer {
    private static var photos: [String: UIImage] = [:]

    static func cachedPhoto(for url: URL) -> UIImage? { photos[url.absoluteString] }

    static func storePhoto(_ image: UIImage, for url: URL) {
        photos[url.absoluteString] = image
    }

    static func initials(profile: ModulaProfile?, account: GreenfieldAccount?) -> String {
        if let profile { return profile.initials }
        if let name = account?.displayName, !name.isEmpty {
            let parts = name.split(separator: " ")
            if parts.count >= 2 {
                return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
            }
            return String(name.prefix(2)).uppercased()
        }
        if let handle = account?.primaryHandle, !handle.isEmpty {
            return String(handle.prefix(2)).uppercased()
        }
        return "M"
    }

    static func placeholder(initials: String, accent: UIColor, pointSize: CGFloat = 26) -> UIImage {
        image(photo: nil, initials: initials, accent: accent, pointSize: pointSize)
    }

    /// Speed audit #11: the tab avatar fallback was re-drawn with Core Graphics
    /// on every RootView body pass. Cache it by (initials, accent, pointSize,
    /// symbol) — the inputs that fully determine the drawn image.
    private static let fallbackCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 32
        return cache
    }()

    private static func fallbackCacheKey(initials: String, accent: UIColor, pointSize: CGFloat, symbol: String?) -> NSString {
        let components = (accent.cgColor.components ?? []).map { String(format: "%.3f", $0) }.joined(separator: ",")
        let space = accent.cgColor.colorSpace.map { String(describing: $0.name) } ?? ""
        return "\(initials)|\(space)|\(components)|\(pointSize)|\(symbol ?? "")" as NSString
    }

    static func fallback(profile: ModulaProfile?, account: GreenfieldAccount?, accent: UIColor, pointSize: CGFloat = 26) -> UIImage {
        if profile?.avatarURL != nil {
            let key = fallbackCacheKey(initials: "", accent: accent, pointSize: pointSize, symbol: "person.crop.circle")
            if let cached = fallbackCache.object(forKey: key) { return cached }
            let image = status(symbol: "person.crop.circle", accent: accent, pointSize: pointSize)
            fallbackCache.setObject(image, forKey: key)
            return image
        }
        let initialsValue = initials(profile: profile, account: account)
        let key = fallbackCacheKey(initials: initialsValue, accent: accent, pointSize: pointSize, symbol: nil)
        if let cached = fallbackCache.object(forKey: key) { return cached }
        let image = placeholder(initials: initialsValue, accent: accent, pointSize: pointSize)
        fallbackCache.setObject(image, forKey: key)
        return image
    }

    static func status(symbol: String, accent: UIColor, pointSize: CGFloat = 26) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        format.scale = UIScreen.main.scale
        return UIGraphicsImageRenderer(size: CGSize(width: pointSize, height: pointSize), format: format).image { _ in
            let inset = pointSize * 0.08
            let rect = CGRect(x: inset, y: inset, width: pointSize - inset * 2, height: pointSize - inset * 2)
            accent.withAlphaComponent(0.16).setFill()
            UIBezierPath(ovalIn: rect).fill()
            let configuration = UIImage.SymbolConfiguration(pointSize: rect.height * 0.46, weight: .semibold)
            if let icon = UIImage(systemName: symbol, withConfiguration: configuration)?.withTintColor(accent, renderingMode: .alwaysOriginal) {
                let origin = CGPoint(x: rect.midX - icon.size.width / 2, y: rect.midY - icon.size.height / 2)
                icon.draw(at: origin)
            }
        }.withRenderingMode(.alwaysOriginal)
    }

    static func image(
        photo: UIImage?,
        initials: String,
        accent: UIColor,
        pointSize: CGFloat = 26
    ) -> UIImage {
        let scale = UIScreen.main.scale
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        format.scale = scale
        let canvas = CGSize(width: pointSize, height: pointSize)
        let renderer = UIGraphicsImageRenderer(size: canvas, format: format)
        let rendered = renderer.image { _ in
            let inset = pointSize * 0.08
            let rect = CGRect(origin: .zero, size: canvas).insetBy(dx: inset, dy: inset)
            let clip = UIBezierPath(ovalIn: rect)
            clip.addClip()
            if let photo, photo.size.width > 0, photo.size.height > 0 {
                let photoSize = photo.size
                let fill = max(rect.width / photoSize.width, rect.height / photoSize.height)
                let draw = CGRect(
                    x: rect.midX - photoSize.width * fill / 2,
                    y: rect.midY - photoSize.height * fill / 2,
                    width: photoSize.width * fill,
                    height: photoSize.height * fill
                )
                photo.draw(in: draw)
            } else {
                drawInitials(initials, in: rect, accent: accent)
            }
            UIGraphicsGetCurrentContext()?.resetClip()
            let ring = UIBezierPath(ovalIn: rect)
            ring.lineWidth = 1
            UIColor.white.withAlphaComponent(0.9).setStroke()
            ring.stroke()
        }
        return rendered.withRenderingMode(.alwaysOriginal)
    }

    private static func drawInitials(_ initials: String, in rect: CGRect, accent: UIColor) {
        accent.setFill()
        UIBezierPath(ovalIn: rect).fill()
        let font = UIFont.systemFont(ofSize: rect.height * 0.36, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white
        ]
        let text = initials as NSString
        let size = text.size(withAttributes: attributes)
        let origin = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        text.draw(at: origin, withAttributes: attributes)
    }
}
struct ModulaBadge: View {
    var title: String
    var symbol: String?
    var tone: ModulaIndicatorTone = .accent
    var style: ModulaBadgeStyle = .tinted
    var selected = false

    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Group {
            if let symbol {
                Label(title, systemImage: symbol)
            } else {
                Text(title)
            }
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(background, in: Capsule())
        .overlay(Capsule().stroke(color.opacity(style == .outlined ? 0.7 : 0), lineWidth: 1))
        .foregroundStyle(foreground)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var color: Color { tone.color(accent: app.appearance.liveAccent) }
    private var background: Color {
        switch style {
        case .filled: color
        case .tinted: color.opacity(selected ? 0.22 : 0.14)
        case .outlined: .clear
        }
    }
    private var foreground: Color { style == .filled ? .white : color }
}
/// How a card surface washes a tint over the palette surface.
enum ModulaCardTint {
    /// No wash.
    case none
    /// One flat wash at a fixed opacity (ModulaCard's tint).
    case flat(Color, opacity: Double)
    /// A topLeading to bottomTrailing wash fading between two opacities
    /// (the Settings theme surface's tint).
    case gradient(Color, high: Double, low: Double)
}

/// Where a card surface draws its hairline: centred on the shape's edge
/// (an overlay stroke) or fully inside it (a stroke border).
enum ModulaCardStroke {
    case overlay(Color, lineWidth: CGFloat)
    case inside(Color, lineWidth: CGFloat)
}

/// THE card background: the resolved palette surface, an optional tint
/// wash, and one hairline, drawn by this single implementation.
/// ModulaCard and the Settings theme surface are both parameterisations
/// of it — each caller keeps its own palette resolution and its exact
/// tint and stroke choices, so adopting it changes no pixels; it ends
/// the second, hand-rolled copy of the recipe that Settings carried.
struct ModulaCardSurface: ViewModifier {
    var palette: ModulaPalette
    var radius: CGFloat
    var tint: ModulaCardTint = .none
    var stroke: ModulaCardStroke

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    /// The overlay hairline keeps the corner path ModulaCard has always
    /// drawn: a default (circular) rounded rectangle, not the continuous
    /// shape used for the fill — pixel parity with the pre-unification card.
    private var overlayStrokeShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius)
    }

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(palette.surface)
                    switch tint {
                    case .none:
                        EmptyView()
                    case .flat(let color, let opacity):
                        shape.fill(color.opacity(opacity))
                    case .gradient(let color, let high, let low):
                        shape.fill(LinearGradient(
                            colors: [color.opacity(high), color.opacity(low)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
            }
            .overlay {
                switch stroke {
                case .overlay(let color, let lineWidth):
                    overlayStrokeShape.stroke(color, lineWidth: lineWidth)
                case .inside(let color, let lineWidth):
                    shape.strokeBorder(color, lineWidth: lineWidth)
                }
            }
    }
}

extension View {
    /// Applies the shared card background (see `ModulaCardSurface`).
    func modulaCardSurface(palette: ModulaPalette, radius: CGFloat,
                           tint: ModulaCardTint = .none, stroke: ModulaCardStroke) -> some View {
        modifier(ModulaCardSurface(palette: palette, radius: radius, tint: tint, stroke: stroke))
    }
}


/// THE card: palette surface, hairline stroke, density-aware padding, shape-aware radius.
/// `tint` is an optional faint wash over the surface (A3: own In-Mail messages read
/// slightly tinted against incoming ones — the only tinted use so far; default nil keeps
/// every existing card exactly as it was).
struct ModulaCard<Content: View>: View {
    @ViewBuilder var content: Content
    var tint: Color? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme

    init(tint: Color? = nil, @ViewBuilder content: () -> Content) {
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        content
            .padding(ModulaSpacing.md * app.appearance.density.spacingScale)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modulaCardSurface(
                palette: ModulaPalette.resolve(app.appearance, scheme: scheme),
                radius: radius,
                tint: tint.map { .flat($0, opacity: 0.07) } ?? .none,
                stroke: .overlay(.primary.opacity(ModulaLayout.hairlineOpacity), lineWidth: 1))
            .environment(\.modulaContainerCornerRadius, CGFloat(radius))
            .accessibilityElement(children: .contain)
    }

    private var radius: Double {
        switch app.appearance.interfaceShape {
        case .soft: ModulaRadius.large
        case .balanced: ModulaRadius.balanced
        case .precise: ModulaRadius.small
        }
    }
}

private struct ModulaCanvasModifier: ViewModifier {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(ModulaPalette.resolve(app.appearance, scheme: scheme).canvas)
            .modulaSoftScrollEdge()
    }
}
extension View {
    func modulaCanvas() -> some View { modifier(ModulaCanvasModifier()) }

    @ViewBuilder
    func modulaMinimizedSearchToolbar() -> some View {
        if #available(iOS 26.0, *) {
            searchToolbarBehavior(.minimize)
        } else {
            self
        }
    }

    /// Settings-matching nav chrome on full-bleed heroes: keep the *system* bar
    /// (same glass size and slot as Settings) but hide the bar material.
    func modulaImmersiveSystemNavigation() -> some View {
        self
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}
/// How the shared list row dresses itself. `.glass` is the original
/// `ModulaListRow` rendering; `.settingsTile` and `.telegram` are the two
/// big Settings row families folded into the shared row in phase 2. Each
/// style keeps its own tile, metrics and trailing behaviour, so adoption
/// changes no pixels — only where the code lives.
enum ModulaListRowStyle {
    /// Glass icon disc, medium title, optional 16/12 insets (the original row).
    case glass
    /// Settings tile row: symbol-coloured tile, the value rides beside the
    /// title stack and the row stacks whole at accessibility sizes.
    case settingsTile
    /// Telegram-style row: lit tile in an explicit tint, badge and value on
    /// the trailing edge, chevron only on plain (untinted-title) rows.
    case telegram
}

/// The lit colour tile of the Telegram-style row: top-light gradient in the
/// tint plus a bright hairline rim, the glyph contrast-checked against it.
struct ModulaLitIconTile: View {
    let symbol: String
    let tint: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(SettingsTileContrast.glyph(on: tint, scheme: scheme))
            .shadow(color: .black.opacity(0.18), radius: 0.5, y: 0.5)
            .frame(width: 30, height: 30)
            .background {
                // Lit tile: top-light gradient + a bright hairline rim.
                let tile = RoundedRectangle(cornerRadius: 8, style: .continuous)
                tile.fill(LinearGradient(colors: [tint.mix(with: .white, by: 0.24), tint], startPoint: .top, endPoint: .bottom))
                    .overlay(tile.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 0.7))
            }
            .accessibilityHidden(true)
    }
}

/// THE tappable list row: glass icon disc, wrapping title / subtitle, chevron (Round 23 folded
/// ModulaGlassActionRow into it). `insets` adds the 16/12 padding used inside glass sheet sections.
/// Press: soft row highlight (shared `ModulaRowPressStyle`) and the chevron nudges right.
///
/// Phase 2 folded the Settings tile row (`SettingsTileRow`, also spelled
/// `SettingsNavigationRow`) and the Telegram-style row (`TelegramRow`) in
/// as the `.settingsTile` and `.telegram` styles. The extra slots are all
/// opt-in: with the default `.glass` style and no slots set, the rendering
/// is exactly the pre-phase-2 row. The `.settingsTile` and `.telegram`
/// styles tap with the selection haptic their old types played; `.glass`
/// keeps the icon bounce instead.
struct ModulaListRow: View {
    var title: String
    var subtitle: String?
    var symbol: String
    var insets = false
    var action: (() -> Void)?
    /// Visual family; `.glass` (the original row) unless a folded-in
    /// Settings family says otherwise.
    var style: ModulaListRowStyle = .glass
    /// Trailing value text. `.settingsTile` sets it beside the title stack
    /// (middle-truncated, read whole at accessibility sizes); `.telegram`
    /// and `.glass` set it on the trailing edge after the badge.
    var value: String?
    /// Trailing count badge, Telegram-style: red capsule, "99+" cap,
    /// hidden unless positive.
    var badge: Int?
    /// Tile tint for the `.telegram` lit tile.
    var tileTint: Color?
    /// Title colour override (`.telegram` tinted-title rows; also hides
    /// the chevron there, as `TelegramRow` did).
    var titleColor: Color?
    /// Chevron visibility override; `nil` keeps the style's own rule
    /// (`.glass`: when tappable; `.settingsTile`: shown; `.telegram`:
    /// on rows whose title is not tinted).
    var showsChevron: Bool?
    /// Search text to bold inside the title (`.settingsTile`, Settings
    /// search results).
    var highlight: String?
    @State private var taps = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if style == .glass {
            rowButton
                .accessibilityLabel(title)
                .accessibilityValue(accessibilitySummary)
        } else if style == .telegram {
            rowButton
                .accessibilityElement(children: .combine)
                .accessibilityValue(accessibilitySummary)
        } else {
            rowButton
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
        }
    }

    /// VoiceOver value for the `.glass` and `.telegram` styles: subtitle,
    /// then value, then the badge read as "N new". With no slots set this
    /// is exactly the old glass value (the subtitle, or ""); Telegram rows
    /// never carry a subtitle, so theirs is unchanged too.
    private var accessibilitySummary: String {
        [subtitle, value, badge.map { "\($0) new" }]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    private var showsChevronResolved: Bool {
        if let showsChevron { return showsChevron }
        switch style {
        case .glass: return action != nil
        case .settingsTile: return true
        case .telegram: return titleColor == nil
        }
    }

    private var horizontalPadding: CGFloat {
        switch style {
        case .glass: return insets ? 16 : 0
        case .settingsTile: return 0
        case .telegram: return 16
        }
    }

    private var rowButton: some View {
        Button {
            if style != .glass { HapticEngine.shared.play(.selection) }
            taps += 1
            action?()
        } label: {
            HStack(spacing: style == .settingsTile ? 12 : ModulaLayout.listRowSpacing) {
                leadingView
                if style == .settingsTile {
                    ModulaAdaptiveRow {
                        titleStack
                        if let value, !value.isEmpty {
                            Spacer(minLength: 8)
                            Text(value)
                                .foregroundStyle(.secondary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                                .truncationMode(.middle)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.trailing, showsChevronResolved ? 4 : 0)
                        }
                    }
                } else {
                    titleStack
                    Spacer(minLength: 8)
                    badgeView
                    valueView
                }
                if showsChevronResolved {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, style == .glass && insets ? 12 : 0)
            .frame(minHeight: style == .settingsTile ? 52 : ModulaLayout.listRowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaRowPressStyle(nudgesChevron: showsChevronResolved))
        .disabled(action == nil)
    }

    @ViewBuilder private var leadingView: some View {
        switch style {
        case .glass:
            ModulaGlassSheetIcon(symbol: symbol)
                .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? 0 : taps)
        case .settingsTile:
            SettingsIconTile(symbol: symbol)
        case .telegram:
            ModulaLitIconTile(symbol: symbol, tint: tileTint ?? .accentColor)
        }
    }

    @ViewBuilder private var titleStack: some View {
        switch style {
        case .glass:
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .settingsTile:
            VStack(alignment: .leading, spacing: 1) {
                Text(highlight.map { ModulaSearchHighlight.attributed(title, query: $0) } ?? AttributedString(title))
                    .foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        case .telegram:
            Text(title)
                .foregroundStyle(titleColor ?? .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var badgeView: some View {
        if let badge, badge > 0 {
            Text(badge > 99 ? "99+" : "\(badge)")
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .frame(minWidth: 22, minHeight: 22)
                .background(Color.red, in: Capsule())
        }
    }

    @ViewBuilder private var valueView: some View {
        if let value, !value.isEmpty {
            Text(value).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
        }
    }
}

/// THE settings toggle row (phase 2: `SettingsTileToggle` folded into the
/// design system beside `ModulaListRow`): tile · title (+ optional
/// subtitle) · system switch, 52pt, the `.settingsTile` row's metrics.
struct ModulaToggleRow: View {
    var title: String
    var subtitle: String? = nil
    var symbol: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                SettingsIconTile(symbol: symbol)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fixedSize(horizontal: false, vertical: true)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .toggleStyle(SettingsHapticToggleStyle())
        .frame(minHeight: 52)
    }
}

struct ModulaSection<Content: View>: View { var title: String; @ViewBuilder var content: Content; var body: some View { VStack(alignment: .leading, spacing: ModulaSpacing.sm) { ModulaText(text: title, role: .headline).accessibilityAddTraits(.isHeader); content }.frame(maxWidth: .infinity, alignment: .leading) } }
/// THE search field — one component for every search surface in the app.
///
/// Four styles, one per real pattern in the 2026-12-18 field survey:
/// - `.glass`: Liquid Glass capsule, leading magnifying glass, shared clear
///   button (the former `ModulaGlassSearchField` rendering, verbatim).
/// - `.bare`: glass capsule without the icon; callers opt into focus + clear
///   + submit (A11, In-Mail): pass a `FocusState` binding to drive focus from
///   outside, `showsClearButton` for the × that clears without dismissing,
///   and `onSubmit` for the Search return key, which dismisses the keyboard.
/// - `.compact`: the Messages variant — 40 pt, semibold icon, tap anywhere
///   to focus, programmatic focus via `focusTick` (the former
///   `MessagesGlassSearchField` rendering, verbatim).
/// - `.filled`: the Settings variant — a quiet `Color.primary` fill instead
///   of glass, 48 pt, text "Clear" button (the former SettingsAccountPages
///   relationships-search rendering, verbatim).
/// Each style reproduces its original rendering exactly; the styles exist so
/// adoption never changes a pixel.
struct ModulaSearchField: View {
    enum Style {
        case bare
        case glass
        case compact
        case filled
    }

    @Binding var text: String
    var prompt = "Search"
    var style: Style = .bare
    /// `.bare` only: drive focus from outside.
    var focus: FocusState<Bool>.Binding?
    /// `.bare` only: show the × that clears without dismissing.
    var showsClearButton = false
    /// `.compact` only: hide the in-field clear (thread search has its own Cancel).
    var showsClear = true
    /// `.compact` only: bump to focus the field (pull-to-search, "Search" in a menu).
    var focusTick = 0
    /// Accessibility identifier: the input for `.glass` (default
    /// "modula.search") and `.filled`; the whole control for `.compact`.
    var identifier: String?
    /// `.filled` only: accessibility identifier for the text Clear button.
    var clearIdentifier: String?
    /// `.glass` only: reports focus changes (the emoji panel morphs on it).
    var onFocusChange: ((Bool) -> Void)?
    var onSubmit: (() -> Void)?

    var body: some View {
        switch style {
        case .bare:
            ModulaBareSearchField(text: $text, prompt: prompt, focus: focus, showsClearButton: showsClearButton, onSubmit: onSubmit)
        case .glass:
            ModulaGlassSearchFieldCore(prompt: prompt, text: $text, onSubmit: onSubmit ?? {}, onFocusChange: onFocusChange, identifier: identifier ?? "modula.search")
        case .compact:
            ModulaCompactSearchFieldCore(text: $text, prompt: prompt, showsClear: showsClear, focusTick: focusTick, identifier: identifier)
        case .filled:
            ModulaFilledSearchFieldCore(text: $text, prompt: prompt, identifier: identifier, clearIdentifier: clearIdentifier)
        }
    }
}

/// The `.bare` search rendering: the original `ModulaSearchField` body.
private struct ModulaBareSearchField: View {
    @Binding var text: String
    var prompt = "Search"
    var focus: FocusState<Bool>.Binding?
    var showsClearButton = false
    var onSubmit: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            if let focus {
                TextField(prompt, text: $text)
                    .focused(focus)
                    .submitLabel(.search)
                    .onSubmit {
                        focus.wrappedValue = false
                        onSubmit?()
                    }
                    .accessibilityLabel(prompt)
            } else {
                TextField(prompt, text: $text)
                    .submitLabel(.search)
                    .onSubmit { onSubmit?() }
                    .accessibilityLabel(prompt)
            }
            if showsClearButton, !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier("modula.search.clear")
            }
        }
        .textFieldStyle(.plain)
        .padding(.horizontal, ModulaLayout.fieldHorizontalPadding)
        .frame(minHeight: ModulaLayout.minimumTouch)
        .modulaGlass(in: Capsule(), interactive: true)
    }
}

/// The `.glass` search rendering: the former `ModulaGlassSearchField` body.
private struct ModulaGlassSearchFieldCore: View {
    let prompt: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    /// Reports TextField focus changes (the emoji panel uses it to morph into search mode).
    var onFocusChange: ((Bool) -> Void)? = nil
    /// Accessibility identifier for the field itself (defaults to a generic one).
    var identifier: String = "modula.search"
    @FocusState private var focused: Bool
    @ModulaLivePalette private var palette

    var body: some View {
        HStack(spacing: ModulaSpacing.xs) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .foregroundStyle(palette.primary)
                .focused($focused)
                .onChange(of: focused) { _, new in onFocusChange?(new) }
                .accessibilityIdentifier(identifier)
                .submitLabel(.search)
                .onSubmit(onSubmit)
                .autocorrectionDisabled()
            ModulaClearFieldButton(isVisible: !text.isEmpty) { text = "" }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .modulaGlass(in: Capsule())
    }
}

/// The `.compact` search rendering: the former `MessagesGlassSearchField` body.
private struct ModulaCompactSearchFieldCore: View {
    @Binding var text: String
    var prompt = "Search"
    /// Thread search uses a single Cancel beside the field, so the in-field clear is hidden there.
    var showsClear = true
    /// Round 61: each change focuses the field (pull-to-search, "Search" in a menu).
    var focusTick = 0
    var identifier: String?
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
            ModulaClearFieldButton(isVisible: showsClear && !text.isEmpty) { text = "" }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .modulaGlass(in: Capsule(), interactive: true)
        .contentShape(Capsule())
        .onTapGesture { focused = true }
        .onChange(of: focusTick) { _, _ in focused = true }
        .accessibilityElement(children: .contain)
        .modifier(ModulaOptionalIdentifier(identifier: identifier))
    }
}

/// The `.filled` search rendering: the former SettingsAccountPages
/// relationships-search body.
private struct ModulaFilledSearchFieldCore: View {
    @Binding var text: String
    var prompt: String
    var identifier: String?
    var clearIdentifier: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .modifier(ModulaOptionalIdentifier(identifier: identifier))
            if !text.isEmpty {
                Button("Clear") { text = "" }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .modifier(ModulaOptionalIdentifier(identifier: clearIdentifier))
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }
}
struct ModulaMetric: View { var value: String; var label: String; var body: some View { VStack(alignment: .leading, spacing: ModulaSpacing.hairline) { ModulaText(text: value, role: .metric); ModulaText(text: label, role: .caption, color: .secondary) }.accessibilityElement(children: .combine) } }
/// THE chip (Round 23 folded ModulaAccentChip, OnboardingChip and ActivityPillButton into it).
/// - Selected / prominent: the black/white primary fill. Unselected: Liquid Glass (solid under
///   Reduce Transparency, handled by `modulaGlass`).
/// - `symbol` leads the title; a selection chip without a symbol grows a checkmark when selected.
/// - `.small` (30 pt, in-row actions), `.regular` (Dynamic-Type 36 pt, 44 pt touch), `.large` (48 pt, onboarding).
/// - `action == nil` renders a static info pill.
struct ModulaChip: View {
    enum Size: Sendable { case small, regular, large }

    var title: String
    var selected = false
    var symbol: String? = nil
    var size: Size = .regular
    /// Round 45: a small colour dot before the title (e.g. Moliboo family chips). Ignored when `symbol` is set.
    var dot: Color? = nil
    var action: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var regularHeight: CGFloat = 36

    var body: some View {
        if let action {
            Button {
                HapticEngine.shared.play(.selection)
                withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .spring(duration: 0.3, bounce: 0.35)) { action() }
            } label: { chip }
            .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
            .padding(.vertical, size == .regular ? max(0, (ModulaLayout.minimumTouch - regularHeight) / 2) : 0)
            .contentShape(Capsule())
            .accessibilityAddTraits(selected ? .isSelected : [])
        } else {
            chip.accessibilityElement(children: .combine)
        }
    }

    private var height: CGFloat {
        switch size {
        case .small: 30
        case .regular: regularHeight
        case .large: 48
        }
    }

    private var font: Font {
        switch size {
        case .small: .footnote.weight(.semibold)
        case .regular: .subheadline.weight(selected ? .semibold : .medium)
        case .large: .body.weight(.semibold)
        }
    }

    private var chip: some View {
        let still = ModulaEffectGate.reduceMotion(reduceMotion)
        return HStack(spacing: size == .small ? 5 : ModulaSpacing.xs) {
            if let symbol {
                Image(systemName: symbol)
            } else if let dot {
                Circle().fill(dot).frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0 : 0.12), lineWidth: 0.5))
                    .accessibilityHidden(true)
            } else if selected && size != .small {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .transition(still ? AnyTransition.opacity : AnyTransition.scale(scale: 0.3).combined(with: .opacity))
            }
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(font)
        .padding(.horizontal, size == .small ? 12 : ModulaSpacing.md)
        .frame(minHeight: height)
        .modifier(ModulaChipFill(selected: selected, interactive: action != nil))
        .animation(still ? nil : .spring(duration: 0.3, bounce: 0.35), value: selected)
    }
}

/// Fill shared by every chip: black/white CTA when selected, glass otherwise.
struct ModulaChipFill: ViewModifier {
    var selected: Bool
    var interactive = true
    func body(content: Content) -> some View {
        if selected {
            content.modulaPrimaryCTA()
        } else {
            content.foregroundStyle(.primary).modulaGlass(in: Capsule(), interactive: interactive)
        }
    }
}
struct ModulaToolbar<Content: View>: View { @ViewBuilder var content: Content; var body: some View { ModulaGlassGroup(spacing: 8) { HStack(spacing: 8) { content }.padding(6).modulaGlass(in: Capsule(), interactive: false) } } }
/// THE static info row: tinted icon tile, wrapping title and subtitle (Round 23 merged the identical
/// CommunityInfoRow and CommunityLocalInfoRow into it). The glyph gives one small bounce when it appears.
struct ModulaInfoRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .symbolEffect(.bounce, options: .nonRepeating, value: shown)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text(title).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.vertical, 6)
        .frame(minHeight: 64)
        .accessibilityElement(children: .combine)
        .onAppear { if !ModulaEffectGate.reduceMotion(reduceMotion) { shown = true } }
    }
}

/// THE page title row (Round 23 replaced the unused ModulaTopBar and the hand-built large-title
/// headers of Community, Modules dock, Storage, Storage & Files, Manage subscription and Premium settings).
/// Optional wordmark above, eyebrow, wrapping large title, subtitle, an accent note, and a trailing slot
/// (art, a close button). The title settles in once (blur to sharp); still under Reduce Motion.
struct ModulaPageTitle<Trailing: View>: View {
    var title: String
    var subtitle: String? = nil
    var eyebrow: String? = nil
    var note: String? = nil
    var showsWordmark = false
    var spacing: CGFloat = ModulaSpacing.xs
    @ViewBuilder var trailing: () -> Trailing

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false

    var body: some View {
        let still = ModulaEffectGate.reduceMotion(reduceMotion)
        HStack(alignment: .center, spacing: ModulaSpacing.sm) {
            VStack(alignment: .leading, spacing: spacing) {
                if showsWordmark { ModulaWordmark(height: 22) }
                if let eyebrow {
                    Text(eyebrow)
                        .font(.caption.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(.secondary)
                }
                Text(title)
                    .font(.largeTitle.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .blur(radius: settled || still ? 0 : 6)
                    .opacity(settled || still ? 1 : 0.4)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note {
                    Text(note)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .modulaGlass(in: Capsule(), interactive: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .onAppear {
            guard !settled else { return }
            withAnimation(still ? nil : .easeOut(duration: 0.45)) { settled = true }
        }
    }
}

extension ModulaPageTitle where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, eyebrow: String? = nil, note: String? = nil,
         showsWordmark: Bool = false, spacing: CGFloat = ModulaSpacing.xs) {
        self.init(title: title, subtitle: subtitle, eyebrow: eyebrow, note: note,
                  showsWordmark: showsWordmark, spacing: spacing) { EmptyView() }
    }
}
struct ModulaMenu<Content: View>: View { var title: String; @ViewBuilder var content: Content; var body: some View { Menu(title, content: { content }) } }
/// The one empty state for the whole app (Round 21 folded ModulaEmptyScene, ActivityLivelyEmptyState,
/// Lab30MascotEmptyState and the bespoke Messages empty layout into it).
/// Your Moliboo acts out the context symbol (or a Sprout illustration is shown), with a title, message,
/// optional footnote pill and up to two actions (primary is the black/white CTA, secondary is plain).
/// Identity tabs ask for empty states with no card behind them
/// (Andrei, 2026-12-16: "No outline / background there"). The tab
/// container sets this once, so every tab empty state sits plainly
/// on the page while full-screen empty states keep their card.
private struct ModulaPlainEmptyStateKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var modulaPlainEmptyState: Bool {
        get { self[ModulaPlainEmptyStateKey.self] }
        set { self[ModulaPlainEmptyStateKey.self] = newValue }
    }
}

extension View {
    /// Empty states below this point draw no background, outline or
    /// card: art, words and any real actions only.
    func modulaPlainEmptyStates() -> some View {
        environment(\.modulaPlainEmptyState, true)
    }
}

struct ModulaEmptyState: View {
    var title: String
    var message: String
    var symbol: String
    /// One character, in place of the symbol. Call sites that omit it keep the symbol.
    var illustration: SproutIllustration? = nil
    /// Small pill under the message (e.g. "Coming soon").
    var footnote: String? = nil
    var primaryTitle: String? = nil
    var primarySymbol: String? = nil
    var primaryAction: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil
    /// Overrides the Moliboo's mood (defaults to one that suits `symbol`).
    var mood: MascotMood? = nil
    /// True: centres in all the space it's given (full screens). False: hugs its content (list rows, sections).
    var fillsHeight = true
    /// Accessibility identifier for the primary button (UI tests).
    var primaryIdentifier: String? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modulaPlainEmptyState) private var plain
    @State private var pokes = 0
    @State private var hops = 0
    @State private var appeared = false
    /// Round 25: stroking the Moliboo floats hearts.
    @State private var pets = 0

    var body: some View {
        let still = ModulaEffectGate.reduceMotion(reduceMotion)
        VStack(spacing: ModulaSpacing.sm) {
            art
                .scaleEffect(appeared || still ? 1 : 0.82)
                .opacity(appeared || still ? 1 : 0)
            VStack(spacing: 6) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let footnote {
                    Text(footnote)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .modulaGlass(in: Capsule(), interactive: false)
                        .padding(.top, 2)
                }
            }
            if (primaryTitle != nil && primaryAction != nil) || (secondaryTitle != nil && secondaryAction != nil) {
                VStack(spacing: ModulaSpacing.xs) {
                    if let primaryTitle, let primaryAction {
                        Button {
                            HapticEngine.shared.play(.lightImpact)
                            primaryAction()
                        } label: {
                            Group {
                                if let primarySymbol { Label(primaryTitle, systemImage: primarySymbol) } else { Text(primaryTitle) }
                            }
                            .font(.body.weight(.semibold))
                            .padding(.horizontal, 22)
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
                        .modulaPrimaryCTA()
                        .accessibilityIdentifier(primaryIdentifier ?? "empty.primary")
                    }
                    if let secondaryTitle, let secondaryAction {
                        Button(secondaryTitle) {
                            HapticEngine.shared.play(.selection)
                            secondaryAction()
                        }
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, ModulaSpacing.xxs)
            }
        }
        .padding(.vertical, ModulaSpacing.lg)
        .padding(.horizontal, ModulaSpacing.lg)
        // Liquid Glass card that hugs the content, centred in whatever
        // space the caller gives -- unless the caller asked for plain,
        // in which case there is no background or outline at all. The
        // art, words, footnote pill and action controls are unchanged
        // either way, so light, dark, OLED and large text keep working.
        .frame(maxWidth: 440)
        .background {
            if !plain {
                let card = RoundedRectangle(cornerRadius: 30, style: .continuous)
                Color.clear.modulaGlass(in: card, interactive: false, specular: true)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil)
        .accessibilityElement(children: .contain)
        .modulaPageEntrance()
        .onAppear {
            guard !appeared else { return }
            withAnimation(still ? nil : .spring(response: 0.55, dampingFraction: 0.72)) { appeared = true }
        }
    }

    @ViewBuilder
    private var art: some View {
        if let illustration {
            SproutIllustrationView(illustration: illustration, height: 168)
                .accessibilityHidden(true)
        } else {
            // App-wide Moliboo empty state: the user's companion acts out the empty state,
            // with the context symbol as a small accent badge (keeps the meaning legible).
            MolibooEmptyArt(mood: mood ?? MolibooEmptyMood.mood(for: symbol), size: 50)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: symbol)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .modulaGlass(in: Circle(), interactive: false)
                        .offset(x: -6, y: -4)
                        .symbolEffect(.bounce, value: pokes)
                }
                // Delight: poke the Moliboo and it hops (flat 2D squash-and-stretch).
                .keyframeAnimator(initialValue: 0.0, trigger: hops) { content, stretch in
                    content.scaleEffect(x: 1 - 0.08 * stretch, y: 1 + 0.1 * stretch, anchor: .bottom)
                } keyframes: { _ in
                    SpringKeyframe(-1.0, duration: 0.1)
                    SpringKeyframe(1.0, duration: 0.16)
                    SpringKeyframe(0.0, duration: 0.3, spring: .bouncy)
                }
                .overlay { MolibooPetHearts(trigger: pets) }
                // Round 25: after a few pokes the Moliboo answers in a speech bubble.
                .overlay(alignment: .top) {
                    if let line = MolibooQuips.line(forPoke: pokes) {
                        MolibooSpeechBubble(text: line)
                            .id(pokes)
                            .fixedSize(horizontal: false, vertical: true)
                            .alignmentGuide(.top) { $0[.bottom] + 10 }
                            .transition(ModulaEffectGate.reduceMotion(reduceMotion) ? AnyTransition.opacity : AnyTransition.scale(scale: 0.7, anchor: .bottom).combined(with: .opacity))
                    }
                }
                .animation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .spring(duration: 0.3, bounce: 0.35), value: pokes)
                .contentShape(Rectangle())
                .onTapGesture {
                    pokes += 1
                    if !reduceMotion { hops += 1 }
                    HapticEngine.shared.play(.lightImpact)
                }
                .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { _ in
                    pets += 1
                    HapticEngine.shared.play(.selection)
                })
                .accessibilityHidden(true)
        }
    }
}
/// Enhancements-50: skeleton rows instead of a bare spinner (see ModulaPolishKit).
struct ModulaLoadingState: View { var title = "Loading…"; var body: some View { ModulaSkeletonList(title: title, rows: 3) } }
/// Enhancements-50: accent retry CTA, offline-aware copy, auto-retry on reconnect.
struct ModulaErrorState: View { var message: String; var retry: (() -> Void)?; var body: some View { ModulaRetryState(message: message, retry: retry) } }
struct ModulaHero<Content: View>: View { var title: String; var subtitle: String; @ViewBuilder var artwork: Content; var body: some View { ZStack(alignment: .bottomLeading) { artwork.frame(maxWidth: .infinity).frame(height: ModulaLayout.heroHeight).clipped(); LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom); VStack(alignment: .leading) { Text(title).font(.largeTitle.bold()); Text(subtitle) }.foregroundStyle(.white).padding(ModulaLayout.heroPadding) }.clipShape(RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous)) } }
struct ModulaMetadataRail: View { var values: [(String, String)]; var body: some View { HStack { ForEach(Array(values.enumerated()), id: \.offset) { _, value in ModulaMetric(value: value.0, label: value.1); Spacer() } }.padding(.vertical, 8) } }

// MARK: - Accessibility row and heading contracts (finds 665, 802)

/// One content builder in two layouts: a row at ordinary sizes, stacked
/// leading at accessibility Dynamic Type sizes. Because the same views
/// move between layouts instead of being built twice, a stateful control
/// in the content is never duplicated and reading order stays the order
/// the caller wrote. Callers keep fixed chrome (an icon tile, a chevron)
/// outside it, and must not truncate in the stacked layout what the row
/// truncated for width.
struct ModulaAdaptiveRow<Content: View>: View {
    var rowSpacing: CGFloat = 12
    var stackedSpacing: CGFloat = 2
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: stackedSpacing))
            : AnyLayout(HStackLayout(alignment: .center, spacing: rowSpacing))
        layout { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// A section heading with its level, not just the header trait, so
    /// VoiceOver can say where a section sits. Sections are level two:
    /// the page or panel title above them is the level-one name, and no
    /// caller here invents a deeper hierarchy than the page really has.
    /// Cards and rows never take this; only text that introduces a section.
    func modulaHeading(_ level: AccessibilityHeadingLevel = .h2) -> some View {
        accessibilityAddTraits(.isHeader).accessibilityHeading(level)
    }
}

/// The one section header for the whole app (Round 21 merged DiscoverRailHeader, ActivitySectionHeader,
/// InboxSectionHeader's chip, ModulaNumberSectionHeader and the per-screen `sectionHeader` / `sectionTitle`
/// helpers into it). Four looks, one component:
/// - `.title`: page sections (title3 bold, optional symbol, subtitle, trailing note, "See all →").
/// - `.compact`: smaller in-page groups (headline).
/// - `.capsule`: a glass chip with symbol and count, for timeline / inbox groups.
/// - `.caption`: grouped-list headers (footnote, secondary), like Settings.
struct ModulaSectionHeader: View {
    enum Style: Sendable { case title, compact, capsule, caption }

    var title: String
    var subtitle: String? = nil
    var symbol: String? = nil
    var count: Int? = nil
    /// Quiet text on the trailing edge (e.g. "#001–#050").
    var trailing: String? = nil
    /// Trailing action ("See all" by default when only `action` is given).
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var style: Style = .title
    var actionIdentifier: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch style {
        case .capsule: capsule
        case .caption: caption
        case .title, .compact: titled
        }
    }

    private var titled: some View {
        HStack(alignment: .firstTextBaseline, spacing: ModulaSpacing.xs) {
            if let symbol {
                Image(systemName: symbol)
                    .font(style == .title ? .headline : .subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(style == .title ? .title3.bold() : .headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .modulaHeading()
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Color.primary.opacity(0.68))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: ModulaSpacing.xs)
            if let count {
                Text(count.formatted())
                    .font(.caption.weight(.bold)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: Double(count)))
            }
            if let trailing {
                Text(trailing).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            if let action {
                ModulaSectionHeaderAction(title: actionTitle ?? "See all", action: action)
                    .accessibilityIdentifier(actionIdentifier ?? "section.action")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var capsule: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.caption2.weight(.bold)) }
            Text(title).font(.caption.weight(.semibold))
            if let count {
                Text(count.formatted())
                    .font(.caption2.weight(.bold)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: Double(count)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .modulaGlass(in: Capsule(), interactive: false)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: count)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .modulaHeading()
    }

    private var caption: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.caption.weight(.semibold)).accessibilityHidden(true) }
            Text(title).font(.footnote.weight(.semibold)).modulaHeading()
            Spacer(minLength: 0)
            if let action {
                ModulaSectionHeaderAction(title: actionTitle ?? "See all", action: action, compact: true)
                    .accessibilityIdentifier(actionIdentifier ?? "section.action")
            }
        }
        .foregroundStyle(.secondary)
        .textCase(nil)
    }
}

/// "See all →" with a little arrow nudge on press; one look everywhere.
struct ModulaSectionHeaderAction: View {
    var title: String
    var action: () -> Void
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var nudge = 0

    var body: some View {
        Button {
            HapticEngine.shared.play(.selection)
            if !reduceMotion { nudge += 1 }
            action()
        } label: {
            HStack(spacing: ModulaSpacing.xxs) {
                Text(title)
                Image(systemName: "arrow.right")
                    .symbolEffect(.wiggle.forward, value: nudge)
            }
            .font(compact ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}



// MARK: - Appear motion (t237u)

/// Fades and lifts content in once when it first appears, optionally staggered. Static under
/// Reduce Motion. Cheap: one opacity + offset animation, no layout change.
struct ModulaAppearModifier: ViewModifier {
    var delay: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            .onAppear {
                guard !shown else { return }
                if reduceMotion { shown = true } else {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.85).delay(delay)) { shown = true }
                }
            }
    }
}

extension View {
    func modulaAppear(delay: Double = 0) -> some View { modifier(ModulaAppearModifier(delay: delay)) }
    /// Same entrance, replayed every time `active` turns true (e.g. each time a drawer opens).
    func modulaAppear(delay: Double = 0, replayWhen active: Bool) -> some View {
        modifier(ModulaReplayAppearModifier(delay: delay, active: active))
    }
}

struct ModulaReplayAppearModifier: ViewModifier {
    var delay: Double = 0
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    /// Set once `active` went false while still mounted (closed but kept alive).
    @State private var needsReplay = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            // Always plays on mount (also when opened by a drag, before `active` flips).
            .onAppear { play() }
            .onChange(of: active) { _, now in
                if !now { needsReplay = true; return }
                guard needsReplay else { return }
                needsReplay = false
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { shown = false }
                play()
            }
    }

    private func play() {
        if reduceMotion { shown = true; return }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.85).delay(delay)) { shown = true }
    }
}
