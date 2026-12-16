import SwiftUI

// MARK: - Shared Liquid Glass primitives
//
// One place decides how a floating control is drawn:
// - iOS 26+: real Liquid Glass (`glassEffect`), interactive, morphing inside a
//   `ModulaGlassGroup` (GlassEffectContainer) via `modulaGlassID`.
// - Reduce Transparency (the system setting or Modula's own Appearance
//   choice, find 218), or iOS 18–25: an opaque-enough material with a
//   hairline, so text stays legible and nothing pretends to be glass.
//   Increased contrast from either source never gets clear glass or a
//   specular rim, and every branch carries a real border.

/// Appearance → Glass Intensity. Reduce Transparency always wins (opaque fallback).
enum ModulaGlassIntensity: String, CaseIterable, Identifiable {
    case clear, standard, frosted
    static let storageKey = "modula.appearance.glassIntensity"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .clear: "Clear"
        case .standard: "Standard"
        case .frosted: "Frosted"
        }
    }
}

/// Find 218: the one accessibility answer the shared glass kit draws from.
///
/// Before this, the shared modifier read only the system Reduce
/// Transparency setting, so Modula's own Appearance > "Reduce
/// Transparency" left every shared capsule and chrome panel fully glassy
/// (only hand-OR'd surfaces obeyed it), and increased contrast from either
/// source did nothing to glass at all. The two sources only ever add: the
/// in-app choice is one value (standard / higher contrast / reduce
/// transparency), so "conflicting" inputs like system Reduce Transparency
/// plus in-app Higher Contrast honour both, and in-app Standard never
/// switches a system setting off.
struct ModulaGlassAccessibility: Equatable {
    /// Either source asked for Reduce Transparency: no glass, no translucent material.
    var opaque: Bool
    /// Either source asked for increased contrast: never clear glass, no specular, a real border.
    var increasedContrast: Bool

    /// Border strength under increased contrast. One constant to tune on device.
    static let increasedContrastBorderOpacity = 0.4
    static let increasedContrastBorderWidth: CGFloat = 1

    static func resolve(systemReduceTransparency: Bool,
                        systemContrast: ColorSchemeContrast,
                        inApp: AppearanceStore.ContrastTransparency) -> ModulaGlassAccessibility {
        ModulaGlassAccessibility(
            opaque: systemReduceTransparency || inApp == .reduceTransparency,
            increasedContrast: systemContrast == .increased || inApp == .higherContrast)
    }

    /// Clear glass only where it was chosen, contrast allows it, and the
    /// surface carries no text that must stay readable over live content.
    /// A readable panel (Spaces) is regular Liquid Glass even under the
    /// Clear intensity: clear glass over a hero card left rows fighting
    /// the sharp colours and words behind them (2026-12-12 video), and
    /// the answer is the system's own regular glass -- which blurs and
    /// adapts what is behind it -- never a material slab laid under
    /// glass, which is what made Spaces read as opaque (2026-12-14).
    static func usesClearGlass(intensity: ModulaGlassIntensity,
                               increasedContrast: Bool,
                               neverClear: Bool) -> Bool {
        intensity == .clear && !increasedContrast && !neverClear
    }
}

private struct ModulaContrastTransparencyKey: EnvironmentKey {
    static let defaultValue = AppearanceStore.ContrastTransparency.standard
}

extension EnvironmentValues {
    /// Modula's own Appearance > Contrast & Transparency choice, injected
    /// at every root (ModulaApp above the call overlay, the browser and
    /// toast hosting roots) so auth, the shell, presented sheets and
    /// separate windows all read the same value. Standard by default, so a preview or
    /// test that never injects it keeps the system-only answer.
    var modulaContrastTransparency: AppearanceStore.ContrastTransparency {
        get { self[ModulaContrastTransparencyKey.self] }
        set { self[ModulaContrastTransparencyKey.self] = newValue }
    }
}

struct ModulaGlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
    }
}

private struct ModulaGlassModifier<S: Shape>: ViewModifier {
    let shape: S
    var interactive: Bool
    var tint: Color?
    var prominent = false
    var specular = false
    /// Real text over live content: regular glass even under Clear.
    var neverClear = false
    /// No decorative edge in any branch (hairline, specular rim,
    /// fallback shadow). Opt-in per surface only; the increased-
    /// contrast / Show Borders border below is never suppressed.
    var borderless = false
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency
    /// Find 561: Button Shapes, under its current SDK name
    /// (`accessibilityShowButtonShapes` is renamed to this; iOS 14+,
    /// back-deployed). Interactive glass gets a real border.
    @Environment(\.accessibilityShowBorders) private var showBorders
    @ModulaLivePalette private var palette

    private var accessibility: ModulaGlassAccessibility {
        ModulaGlassAccessibility.resolve(systemReduceTransparency: systemReduceTransparency,
                                         systemContrast: systemContrast,
                                         inApp: inAppContrastTransparency)
    }

    // One shared observable: an @AppStorage per glass view subscribed every capsule
    // in every feed row to UserDefaults.
    private var intensity: ModulaGlassIntensity { ModulaGlassSettings.shared.intensity }

    /// The increased-contrast border, identical in every branch below: a
    /// control's edge must not depend on which fill happened to draw it.
    private var needsBorder: Bool { accessibility.increasedContrast || (showBorders && interactive) }

    private var increasedContrastBorder: some View {
        shape.stroke(Color.primary.opacity(ModulaGlassAccessibility.increasedContrastBorderOpacity),
                     lineWidth: ModulaGlassAccessibility.increasedContrastBorderWidth)
            .allowsHitTesting(false)
    }

    func body(content: Content) -> some View {
        let accessibility = self.accessibility
        if ModulaGlassSettings.shared.lighter {
            // Lighter effects: an opaque fill, no glass sampling, no shadow pass.
            // Reduce Transparency makes that fill fully opaque, not 0.94.
            content
                .background(palette.surface.opacity(accessibility.opaque ? 1 : 0.94), in: shape)
                .background((tint ?? .clear).opacity(prominent ? 0.9 : 0.18), in: shape)
                .overlay {
                    if needsBorder {
                        increasedContrastBorder
                    } else if !borderless {
                        shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.7)
                    }
                }
        } else if #available(iOS 26.0, *), !accessibility.opaque {
            content
                // Frosted used to put an opaque-looking .thinMaterial under the glass (read as flat grey);
                // it is now a slightly whiter glass tint instead.
                .glassEffect(glass, in: shape)
                .overlay {
                    if needsBorder {
                        // No specular rim here: a bright fading edge is the
                        // opposite of what increased contrast asked for.
                        increasedContrastBorder
                    } else if specular && !borderless {
                        // Subtle specular rim: bright top edge fading out, faint shade at the bottom.
                        shape.stroke(
                            LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.06), .black.opacity(0.05)], startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.8
                        )
                        .allowsHitTesting(false)
                    }
                }
        } else {
            content
                .background(accessibility.opaque ? AnyShapeStyle(palette.surface) : AnyShapeStyle(.regularMaterial), in: shape)
                .background((tint ?? .clear).opacity(prominent ? 0.9 : 0.18), in: shape)
                .overlay {
                    if needsBorder {
                        increasedContrastBorder
                    } else if !borderless {
                        shape.stroke(
                            LinearGradient(colors: [.white.opacity(accessibility.opaque ? 0 : 0.5), Color.primary.opacity(0.08)], startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.7
                        )
                    }
                }
                .shadow(color: .black.opacity(borderless ? 0 : prominent ? 0.14 : 0.06), radius: prominent ? 6 : 4, y: 2)
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        // Clear glass is the one intensity increased contrast and a
        // readable text surface overrule (usesClearGlass).
        var value = ModulaGlassAccessibility.usesClearGlass(
            intensity: intensity,
            increasedContrast: accessibility.increasedContrast,
            neverClear: neverClear) ? Glass.clear : Glass.regular
        if let tint { value = value.tint(prominent ? tint : tint.opacity(0.55)) }
        else if intensity == .frosted { value = value.tint(.white.opacity(0.12)) }
        return interactive ? value.interactive() : value
    }
}

private struct ModulaGlassIDModifier: ViewModifier {
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffectID(id, in: namespace)
        } else {
            content.matchedGeometryEffect(id: id, in: namespace, isSource: true)
        }
    }
}

/// The chrome panel's own modifier (find 218): it has to read the
/// environment, because a plain view extension always laid the translucent
/// material under the glass — so Reduce Transparency still had a material
/// layer in the stack. Opaque drops that layer entirely and keeps the shared
/// kit's opaque answer at identical geometry; increased contrast keeps the
/// heavy matte material and the glass modifier adds its border.
private struct ModulaChromePanelModifier<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency
    @ModulaLivePalette private var palette

    func body(content: Content) -> some View {
        let accessibility = ModulaGlassAccessibility.resolve(
            systemReduceTransparency: systemReduceTransparency,
            systemContrast: systemContrast,
            inApp: inAppContrastTransparency)
        if accessibility.opaque {
            content.modulaGlass(in: shape, interactive: false)
        } else {
            content
                // Canvas wash over the material (later backgrounds sit
                // behind earlier ones), so the frost keeps the chosen
                // canvas's hue instead of reading system grey.
                .background(palette.canvas.opacity(0.38), in: shape)
                .background(.regularMaterial, in: shape)
                .modulaGlass(in: shape, interactive: false)
        }
    }
}

extension View {
    /// Liquid Glass on iOS 26 (material fallback when unavailable or with Reduce Transparency).
    func modulaGlass<S: Shape>(in shape: S, interactive: Bool = true, tint: Color? = nil, prominent: Bool = false, specular: Bool = false, neverClear: Bool = false, borderless: Bool = false) -> some View {
        modifier(ModulaGlassModifier(shape: shape, interactive: interactive, tint: tint, prominent: prominent, specular: specular, neverClear: neverClear, borderless: borderless))
    }

    /// A temporary chrome panel carrying real text over live content
    /// (identity, the accessory panel): frosted material under
    /// the shared glass, never clear glass alone. Clear Liquid Glass is
    /// for controls; over a hero card it left panel rows fighting the
    /// sharp colours and words behind them (2026-12-12 video, 0:16 and
    /// 0:24). One system material layer, no per-row blur; Reduce
    /// Transparency (system or Modula's own, find 218) drops the material
    /// layer and keeps the shared kit's opaque answer at identical
    /// geometry; pre-26 keeps the material one. No decorative gradient, no
    /// generic AI skin (find 37): Modula's own canvas, frosted.
    func modulaChromePanel<S: Shape>(in shape: S) -> some View {
        modifier(ModulaChromePanelModifier(shape: shape))
    }

    /// Identity for glass morphing between states inside a `ModulaGlassGroup`.
    func modulaGlassID(_ id: String, in namespace: Namespace.ID) -> some View {
        modifier(ModulaGlassIDModifier(id: id, namespace: namespace))
    }
}

/// Round Liquid Glass icon button (attach, mic, close, reload…).
struct ModulaGlassIconButton: View {
    let title: String
    let systemImage: String
    var size: CGFloat = 44
    var tint: Color? = nil
    var foreground: Color = .primary
    var enabled = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .contentShape(Circle())
                .contentShape(.hoverEffect, Circle())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Circle(), tint: tint, specular: true)
        .hoverEffect(.highlight)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityLabel(title)
    }
}

/// Tinted, interactive Liquid Glass send button. Prominent (full accent tint, white glyph) when
/// `ready`; plain glass otherwise. Pair with `modulaGlassID` inside a `ModulaGlassGroup` to morph.
struct ModulaGlassSendButton: View {
    var title = "Send"
    var systemImage = "arrow.up"
    var ready: Bool
    var busy = false
    var size: CGFloat = 44
    var tint: Color = .accentColor
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Visible disc is smaller than the 44pt touch target; no glow ring or scale-up.
        let disc = min(size, 44) * 0.8
        let active = ready || busy
        let ink = active ? Self.ink(on: tint) : Color.secondary
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(active ? AnyShapeStyle(tint) : AnyShapeStyle(Color.primary.opacity(0.08)))
                    .frame(width: disc, height: disc)
                if busy {
                    ProgressView().controlSize(.small).tint(ink)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: disc * 0.46, weight: .bold))
                        .foregroundStyle(ink)
                        .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace))
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        // Busy means a send is already in flight: the spinner shows and
        // the button takes no more taps (a tap here used to re-fire
        // `action` while the first send was still running).
        .disabled(!ready || busy)
        .animation(.snappy(duration: 0.18), value: active)
        .accessibilityLabel(busy ? "Sending" : title)
    }

    private static func ink(on color: Color) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.62 ? .black : .white
    }
}

/// Liquid Glass search field used by every custom search bar.
struct ModulaGlassSearchField: View {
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

// MARK: - Shared filled accent CTA
//
// One style for every primary/filled call to action: a solid fill in the user's live accent
// (custom or preset) with white text, so the single strongest action on a screen always looks
// the same (Von Restorff). On iOS 26 the fill stays fully opaque with a thin specular glass rim
// (tinted Liquid Glass over the fill read as a washed-out, disabled-looking pastel on device);
// with Reduce Transparency or on iOS 18–25 it is a plain solid capsule.
// MARK: - Shared button styles (t169u)
//
// Primary   = solid black (light) / solid white (dark), inverted label. Never the accent.
// Secondary = neutral Liquid Glass, primary-colour label.
// Coral is reserved for notification badges. `scripts/verify-boundaries.py` and
// `ModulaComponentUnificationTests` fail on accent-tinted buttons and bespoke segmented controls.

extension Color {
    /// Primary action fill: black in light mode, white in dark mode.
    static var modulaPrimaryFill: Color { Color(uiColor: .label) }
    /// Label on a primary fill (inverse of `modulaPrimaryFill`).
    static var modulaOnPrimary: Color { Color(uiColor: .systemBackground) }
}

enum ModulaButtonShape: Sendable {
    case capsule, circle, rounded(CGFloat)

    var shape: AnyShape {
        switch self {
        case .capsule: AnyShape(Capsule())
        case .circle: AnyShape(Circle())
        case .rounded(let r): AnyShape(RoundedRectangle(cornerRadius: r, style: .continuous))
        }
    }
}

struct ModulaPrimaryButtonStyle: ButtonStyle {
    var shape: ModulaButtonShape = .capsule
    var fullWidth = false
    var haptic: HapticSemantic? = .lightImpact

    func makeBody(configuration: Configuration) -> some View {
        ModulaPrimaryLabel(configuration: configuration, shape: shape, fullWidth: fullWidth, haptic: haptic)
    }
}

private struct ModulaPrimaryLabel: View {
    let configuration: ButtonStyleConfiguration
    let shape: ModulaButtonShape
    let fullWidth: Bool
    let haptic: HapticSemantic?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, ModulaLayout.contentInset)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 44)
            .modulaPrimaryCTA(in: shape.shape)
            // iPad pointer / trackpad: lift on hover.
            .contentShape(.hoverEffect, shape.shape)
            .hoverEffect(.lift)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed, isEnabled, let haptic { HapticEngine.shared.play(haptic) }
            }
    }
}

struct ModulaSecondaryButtonStyle: ButtonStyle {
    var shape: ModulaButtonShape = .capsule
    var fullWidth = false
    var haptic: HapticSemantic? = .selection

    func makeBody(configuration: Configuration) -> some View {
        ModulaSecondaryLabel(configuration: configuration, shape: shape, fullWidth: fullWidth, haptic: haptic)
    }
}

private struct ModulaSecondaryLabel: View {
    let configuration: ButtonStyleConfiguration
    let shape: ModulaButtonShape
    let fullWidth: Bool
    let haptic: HapticSemantic?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .tint(.primary)
            .padding(.horizontal, { if case .circle = shape { return 0 } else { return 16 } }())
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 36)
            .contentShape(shape.shape)
            .modulaGlass(in: shape.shape, interactive: true)
            .contentShape(.hoverEffect, shape.shape)
            .hoverEffect(.highlight)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed, isEnabled, let haptic { HapticEngine.shared.play(haptic) }
            }
    }
}

extension ButtonStyle where Self == ModulaPrimaryButtonStyle {
    static var modulaPrimary: ModulaPrimaryButtonStyle { ModulaPrimaryButtonStyle() }
    static var modulaPrimaryWide: ModulaPrimaryButtonStyle { ModulaPrimaryButtonStyle(fullWidth: true) }
}

extension ButtonStyle where Self == ModulaSecondaryButtonStyle {
    static var modulaSecondary: ModulaSecondaryButtonStyle { ModulaSecondaryButtonStyle() }
    static var modulaSecondaryWide: ModulaSecondaryButtonStyle { ModulaSecondaryButtonStyle(fullWidth: true) }
}

/// Surface for a primary action drawn by hand (custom label layouts): solid label-colour fill,
/// inverted foreground. Disabled = neutral outline (never washed-out, never accent).
private struct ModulaPrimaryCTAModifier<S: Shape>: ViewModifier {
    let shape: S
    /// Frameless surfaces pass false: the fill alone, no drop shadow.
    var castsShadow = true
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if !isEnabled {
            content
                .foregroundStyle(Color.secondary)
                .tint(Color.secondary)
                .background(Color.primary.opacity(0.06), in: shape)
                .overlay(shape.stroke(Color.primary.opacity(contrast == .increased ? 0.6 : 0.25), lineWidth: 1))
        } else {
            content
                .foregroundStyle(Color.modulaOnPrimary)
                .tint(Color.modulaOnPrimary)
                .background(shape.fill(Color.modulaPrimaryFill))
                .shadow(color: castsShadow ? .black.opacity(0.12) : .clear, radius: GeneratedDesignContract.Elevation.medium.radius, y: GeneratedDesignContract.Elevation.medium.y)
        }
    }
}

extension View {
    /// The one filled primary CTA (black / white). Replaces the retired accent CTA.
    func modulaPrimaryCTA() -> some View { modifier(ModulaPrimaryCTAModifier(shape: Capsule())) }
    func modulaPrimaryCTA<S: Shape>(in shape: S, castsShadow: Bool = true) -> some View { modifier(ModulaPrimaryCTAModifier(shape: shape, castsShadow: castsShadow)) }
}


/// Glass intensity + Lighter effects, read once and shared by every glass surface.
@MainActor @Observable
final class ModulaGlassSettings {
    static let shared = ModulaGlassSettings()
    private(set) var intensity: ModulaGlassIntensity = .standard
    private(set) var lighter = false
    private(set) var glassBubbles = false
    static let glassBubblesKey = "messages.glassBubbles"
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var systemObservers: [NSObjectProtocol] = []

    private init() {
        read()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ModulaGlassSettings.shared.read() }
        }
        // Speed: Low Power Mode or a serious/critical thermal state switch glass to the opaque
        // "lighter" path automatically (live blur is the most expensive thing we draw while scrolling).
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            systemObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { ModulaGlassSettings.shared.read() }
            })
        }
    }

    /// Glass is thinned by the system, not the user: Low Power Mode or thermal pressure.
    var systemConstrained: Bool {
        let info = ProcessInfo.processInfo
        return info.isLowPowerModeEnabled || info.thermalState == .serious || info.thermalState == .critical
    }

    func read() {
        let defaults = UserDefaults.standard
        let nextIntensity = ModulaGlassIntensity(rawValue: defaults.string(forKey: ModulaGlassIntensity.storageKey) ?? "") ?? .standard
        if nextIntensity != intensity { intensity = nextIntensity }
        // Root cause of "flat grey capsules" on device: `settings.battery.reduceMotionExtra` (the
        // Battery → "Extra motion reduction" switch, ON on Andy's phone) also flipped every glass
        // surface to an opaque secondarySystemBackground fill. Motion settings no longer touch glass;
        // only Reduce Transparency (system or Modula's own) gets the solid fallback (in ModulaGlassModifier).
        let nextLighter = false
        if nextLighter != lighter { lighter = nextLighter }
        let nextBubbles = defaults.bool(forKey: Self.glassBubblesKey)
        if nextBubbles != glassBubbles { glassBubbles = nextBubbles }
    }
}


// MARK: - Sheets

/// Sheet background: on iOS 26 leave the system Liquid Glass sheet alone (partial detents float as glass,
/// large detents go opaque on their own). Reduce Transparency gets a solid background; increased
/// contrast and older systems get `fallback`. Find 218: the same resolver as the shared glass, so
/// Modula's own Appearance choice reaches sheets too — the system sheet cannot know about it, which
/// is why increased contrast stops leaving the glass sheet alone and takes the matte fallback.
private struct ModulaGlassPresentation: ViewModifier {
    var fallback: AnyShapeStyle
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency
    @ModulaLivePalette private var palette

    func body(content: Content) -> some View {
        let accessibility = ModulaGlassAccessibility.resolve(
            systemReduceTransparency: systemReduceTransparency,
            systemContrast: systemContrast,
            inApp: inAppContrastTransparency)
        if accessibility.opaque {
            content.presentationBackground(palette.canvas)
        } else if #available(iOS 26.0, *), !accessibility.increasedContrast, !ModulaGlassSettings.shared.lighter {
            content
        } else {
            content.presentationBackground(fallback)
        }
    }
}

/// t169u — the ONE drawer/sheet style. Every bottom sheet uses the system (concentric) corner radius,
/// a visible grabber, scroll-first content interaction and the shared Liquid Glass background
/// (opaque under Reduce Transparency). Do not set `presentationCornerRadius` / `presentationBackground`
/// / `presentationDragIndicator` at call sites; `verify-boundaries.py` flags them.
struct ModulaSheetChrome: ViewModifier {
    var dragIndicator: Visibility = .visible

    func body(content: Content) -> some View {
        content
            .presentationDragIndicator(dragIndicator)
            .presentationContentInteraction(.scrolls)
            // A sheet has no shell chrome over it: do not inherit the tab
            // stack's bottom scroll clearance for the Tools row and tab bar.
            // A screen that sets its own bottom margin still wins.
            .contentMargins(.bottom, 0, for: .scrollContent)
            .modulaGlassPresentation()
            // Instruments: SheetOpen = the presenting tap's "Mark"/hitch → this event; see PERF_PLAN.md.
            .onAppear { ModulaSignpost.event("SheetOpen") }
            .onDisappear { ModulaSignpost.event("SheetClose") }
    }
}

extension View {
    /// Apply after `.presentationDetents(...)` on any sheet root.
    func modulaSheetStyle(dragIndicator: Visibility = .visible) -> some View {
        modifier(ModulaSheetChrome(dragIndicator: dragIndicator))
    }
}

extension View {
    func modulaGlassPresentation(fallback: some ShapeStyle = .regularMaterial) -> some View {
        modifier(ModulaGlassPresentation(fallback: AnyShapeStyle(fallback)))
    }
}

// MARK: - Concise VoiceOver cards (find 563)

/// A card speaks its name and decisive state first (its label); the
/// rest is structured custom content VoiceOver reads on demand, from
/// the same loaded fields the card already shows. Nil or empty fields
/// are absent, never spoken as blanks. Native SwiftUI only — no RN
/// equivalent is claimed.
struct ModulaAccessibleCardDetails: ViewModifier {
    let publisher: String?
    let summary: String?

    func body(content: Content) -> some View {
        switch (publisher?.isEmpty == false ? publisher : nil,
                summary?.isEmpty == false ? summary : nil) {
        case let (publisher?, summary?):
            content
                .accessibilityCustomContent(Text("Publisher"), Text(verbatim: publisher))
                .accessibilityCustomContent(Text("About"), Text(verbatim: summary))
        case let (publisher?, nil):
            content.accessibilityCustomContent(Text("Publisher"), Text(verbatim: publisher))
        case let (nil, summary?):
            content.accessibilityCustomContent(Text("About"), Text(verbatim: summary))
        case (nil, nil):
            content
        }
    }
}
