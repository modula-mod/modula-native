import SwiftUI
import UIKit
import Observation

@MainActor @Observable
final class AppearanceStore {
    enum Theme: String, CaseIterable, Codable, Identifiable { case system, light, dark; var id: Self { self } }
    /// The dark canvas. Standard, Dim and OLED used to be the whole list,
    /// and Standard resolved to the system background — pure black in
    /// dark mode, identical to OLED. Every style now owns an opaque
    /// palette in the design contract (dark = Standard there), and
    /// Midnight / Forest / Plum are real tinted canvases, not washes.
    enum DarkStyle: String, CaseIterable, Codable, Identifiable {
        case standard, dim, oled, midnight, forest, plum
        var id: Self { self }
        var title: String { self == .oled ? "OLED" : rawValue.capitalized }
        var character: String {
            switch self {
            case .standard: "Charcoal, the everyday dark"
            case .dim: "Softer blue-grey, easier at night"
            case .oled: "True black, pixels off"
            case .midnight: "Deep navy"
            case .forest: "Dark green, calm"
            case .plum: "Warm dark violet"
            }
        }
    }
    /// The light canvas. Paper is a warm off-white; Standard stays cool.
    enum LightStyle: String, CaseIterable, Codable, Identifiable {
        case standard, paper
        var id: Self { self }
        var title: String { rawValue.capitalized }
        var character: String { self == .paper ? "Warm, like a page" : "Cool and clean" }
    }
    enum Accent: String, CaseIterable, Codable, Identifiable {
        case modulaTeal, ocean, violet, coral, moss, graphite
        var id: Self { self }
        var title: String { switch self { case .modulaTeal: "modula Teal"; default: rawValue.capitalized } }
        var hex: String { switch self { case .modulaTeal: "#369CAA"; case .ocean: "#3478F6"; case .violet: "#7656D6"; case .coral: "#D66056"; case .moss: "#4E8B67"; case .graphite: "#667085" } }
        var color: Color { Color(hex: hex) }
    }
    enum FontFamily: String, CaseIterable, Codable, Identifiable { case system, rounded, humanist, geometric, editorial, mono; var id: Self { self } }
    enum TextSize: String, CaseIterable, Codable, Identifiable { case compact, standard, large; var id: Self { self }; var scale: Double { switch self { case .compact: 0.94; case .standard: 1; case .large: 1.12 } } }
    /// The Home Screen icon. Cases map one-to-one onto the alternate
    /// icons declared in Info.plist (CFBundleAlternateIcons) and the app
    /// icon sets in the asset catalogue, every one drawn from the real
    /// modula flower. `AppIconService` is the only door to the system
    /// alternate-icon API, and the system value is the truth the picker
    /// reconciles against — this stored value is a cache, never proof.
    enum AppIcon: String, CaseIterable, Codable, Identifiable {
        case `default`, ember, porcelain, neon, mono
        case amber, coral, crimson, violet, indigo, ocean, forest, graphite
        case newYear2027, halloween, christmas, christmasCosy
        case spectrum, spectrumGlass, spectrumPearl, spectrumPop
        var id: Self { self }

        /// The name iOS knows this icon by; nil is the primary icon.
        var alternateIconName: String? {
            switch self {
            case .default: nil
            case .ember: "AppIconEmber"
            case .porcelain: "AppIconPorcelain"
            case .neon: "AppIconNeon"
            case .mono: "AppIconMono"
            case .amber: "AppIconAmber"
            case .coral: "AppIconCoral"
            case .crimson: "AppIconCrimson"
            case .violet: "AppIconViolet"
            case .indigo: "AppIconIndigo"
            case .ocean: "AppIconOcean"
            case .forest: "AppIconForest"
            case .graphite: "AppIconGraphite"
            case .newYear2027: "AppIconNewYear"
            case .halloween: "AppIconHalloween"
            case .christmas: "AppIconChristmas"
            case .christmasCosy: "AppIconChristmasCosy"
            case .spectrum: "AppIconSpectrum"
            case .spectrumGlass: "AppIconSpectrumGlass"
            case .spectrumPearl: "AppIconSpectrumPearl"
            case .spectrumPop: "AppIconSpectrumPop"
            }
        }

        static func fromAlternateIconName(_ name: String?) -> AppIcon {
            allCases.first { $0.alternateIconName == name } ?? .default
        }

        var title: String {
            switch self {
            case .default: "Original"
            case .ember: "Ember"
            case .porcelain: "Porcelain"
            case .neon: "Neon"
            case .mono: "Mono"
            case .amber: "Amber"
            case .coral: "Coral"
            case .crimson: "Crimson"
            case .violet: "Violet"
            case .indigo: "Indigo"
            case .ocean: "Ocean"
            case .forest: "Forest"
            case .graphite: "Graphite"
            case .newYear2027: "New Year 2027"
            case .halloween: "Halloween"
            case .christmas: "Christmas"
            case .christmasCosy: "Christmas Cosy"
            case .spectrum: "Spectrum"
            case .spectrumGlass: "Spectrum Glass"
            case .spectrumPearl: "Spectrum Pearl"
            case .spectrumPop: "Spectrum Pop"
            }
        }

        var iconDescription: String {
            switch self {
            case .default: "The classic modula flower on its teal gradient."
            case .ember: "The white flower over deep charcoal and a warm ember glow."
            case .porcelain: "The teal flower on a clean, bright porcelain white."
            case .neon: "A bright flower with a neon teal glow on near-black."
            case .mono: "The flower in chalk white on a soft charcoal ground."
            case .amber: "The classic modula flower on a warm amber gradient."
            case .coral: "The classic modula flower on a soft coral gradient."
            case .crimson: "The classic modula flower on a deep crimson gradient."
            case .violet: "The classic modula flower on a rich violet gradient."
            case .indigo: "The classic modula flower on a deep indigo gradient."
            case .ocean: "The classic modula flower on a deep ocean-blue gradient."
            case .forest: "The classic modula flower on a calm forest-green gradient."
            case .graphite: "The classic modula flower on a quiet graphite gradient."
            case .newYear2027: "The black flower edged in gold over midnight fireworks, welcoming 2027."
            case .halloween: "The black flower glowing orange for Halloween, witch's hat and all."
            case .christmas: "The glossy red flower dressed for Christmas with a Santa hat and bow."
            case .christmasCosy: "The black flower with a warm glow and a Santa hat, over soft festive colour."
            case .spectrum: "The navy flower flat on bold colour — teal, amber, coral, violet and blue."
            case .spectrumGlass: "The glowing flower behind glass, over the Spectrum colour field."
            case .spectrumPearl: "The pearl-white flower floating over sweeping colour waves."
            case .spectrumPop: "The glossy flower split four ways over a pop-art colour grid."
            }
        }

        /// Asset-catalogue preview image; the same artwork as the icon set.
        var previewImageName: String {
            switch self {
            case .default: "ModulaAppIcon"
            case .ember: "AppIconEmberPreview"
            case .porcelain: "AppIconPorcelainPreview"
            case .neon: "AppIconNeonPreview"
            case .mono: "AppIconMonoPreview"
            case .amber: "AppIconAmberPreview"
            case .coral: "AppIconCoralPreview"
            case .crimson: "AppIconCrimsonPreview"
            case .violet: "AppIconVioletPreview"
            case .indigo: "AppIconIndigoPreview"
            case .ocean: "AppIconOceanPreview"
            case .forest: "AppIconForestPreview"
            case .graphite: "AppIconGraphitePreview"
            case .newYear2027: "AppIconNewYearPreview"
            case .halloween: "AppIconHalloweenPreview"
            case .christmas: "AppIconChristmasPreview"
            case .christmasCosy: "AppIconChristmasCosyPreview"
            case .spectrum: "AppIconSpectrumPreview"
            case .spectrumGlass: "AppIconSpectrumGlassPreview"
            case .spectrumPearl: "AppIconSpectrumPearlPreview"
            case .spectrumPop: "AppIconSpectrumPopPreview"
            }
        }

        var accessibilityDescription: String {
            switch self {
            case .default: "White modula flower on a teal gradient"
            case .ember: "Warm white modula flower on deep charcoal with an orange glow"
            case .porcelain: "Teal modula flower on bright white"
            case .neon: "Bright white modula flower with a teal glow on near-black"
            case .mono: "Chalk white modula flower on charcoal grey"
            case .amber: "White modula flower on an amber gradient"
            case .coral: "White modula flower on a coral gradient"
            case .crimson: "White modula flower on a crimson gradient"
            case .violet: "White modula flower on a violet gradient"
            case .indigo: "White modula flower on an indigo gradient"
            case .ocean: "White modula flower on a deep blue gradient"
            case .forest: "White modula flower on a forest green gradient"
            case .graphite: "White modula flower on a graphite grey gradient"
            case .newYear2027: "Black modula flower with a gold glow over a midnight-blue fireworks sky"
            case .halloween: "Black modula flower with an orange glow, wearing a witch's hat, with bats and a ghost"
            case .christmas: "Glossy red modula flower wearing a Santa hat with a red bow and holly"
            case .christmasCosy: "Black modula flower with a warm orange glow wearing a Santa hat, over soft pastel colour with snowflakes"
            case .spectrum: "Navy modula flower on bold flat colour blobs in teal, amber, coral, violet and blue"
            case .spectrumGlass: "Glowing modula flower inside a glass tile over soft colour blobs"
            case .spectrumPearl: "Pearl-white glossy modula flower over sweeping teal, orange, pink and purple waves"
            case .spectrumPop: "Glossy modula flower in red, blue, yellow and purple over a four-panel colour grid"
            }
        }

        /// The icon's signature light, as a hex pair carried as pure
        /// data with the variant: glowHex is the artwork's own dominant
        /// colour, glowDeepHex the dark ground it settles into. A future
        /// icon only needs a case, its artwork and a pair here.
        var glowHex: String {
            switch self {
            case .default: "#369CAA"
            case .ember: "#F2701D"
            case .porcelain: "#BFE0E5"
            case .neon: "#26F2D9"
            case .mono: "#B8BCC4"
            case .amber: "#AA7E36"
            case .coral: "#AA4C36"
            case .crimson: "#AA3653"
            case .violet: "#6F36AA"
            case .indigo: "#3636AA"
            case .ocean: "#3670AA"
            case .forest: "#36AA63"
            case .graphite: "#9EA4AA"
            case .newYear2027: "#E9A93C"
            case .halloween: "#F2760A"
            case .christmas: "#D92323"
            case .christmasCosy: "#F2B183"
            case .spectrum: "#F2A007"
            case .spectrumGlass: "#35B6D9"
            case .spectrumPearl: "#F2637E"
            case .spectrumPop: "#7A4FD0"
            }
        }

        var glowDeepHex: String {
            switch self {
            case .default: "#07202B"
            case .ember: "#1A0D06"
            case .porcelain: "#12161D"
            case .neon: "#041210"
            case .mono: "#101012"
            case .amber: "#2B2407"
            case .coral: "#2B1407"
            case .crimson: "#2B0709"
            case .violet: "#1F072B"
            case .indigo: "#0E072B"
            case .ocean: "#07122B"
            case .forest: "#072B1C"
            case .graphite: "#27292B"
            case .newYear2027: "#0C1132"
            case .halloween: "#200B03"
            case .christmas: "#23060B"
            case .christmasCosy: "#26140E"
            case .spectrum: "#0D1B3E"
            case .spectrumGlass: "#0A2036"
            case .spectrumPearl: "#1E1032"
            case .spectrumPop: "#150A2C"
            }
        }

        var glowColor: Color { Color(hex: glowHex) }
        var glowDeepColor: Color { Color(hex: glowDeepHex) }

        /// The picker section this icon sits in. A future icon names
        /// its section here and nowhere else — the picker layout is
        /// driven by `groupedBySection`, never by the case list alone.
        var section: AppIconSection {
            switch self {
            case .default, .ember, .porcelain, .neon, .mono: .classics
            case .amber, .coral, .crimson, .violet, .indigo, .ocean, .forest, .graphite: .accents
            case .newYear2027, .halloween, .christmas, .christmasCosy: .seasonal
            case .spectrum, .spectrumGlass, .spectrumPearl, .spectrumPop: .spectrum
            }
        }

        /// Every section in display order with its icons in case
        /// order. Sections with no icons are omitted, so an empty
        /// section can never draw a header over nothing.
        static var groupedBySection: [(section: AppIconSection, icons: [AppIcon])] {
            AppIconSection.allCases.compactMap { section in
                let icons = allCases.filter { $0.section == section }
                return icons.isEmpty ? nil : (section: section, icons: icons)
            }
        }
    }
    /// A shelf of the App Icon picker: the everyday Classics, the
    /// Accents palette, the Seasonal set, and the Spectrum colour
    /// family. Accents is how icon customisation works on iOS: the
    /// classic flower pre-rendered in a palette of colours that ship
    /// in the app, because iOS only applies bundled icons — there is
    /// no live recolouring, and the shelf says so by being a palette.
    enum AppIconSection: String, CaseIterable, Codable, Identifiable {
        case classics, accents, seasonal, spectrum
        var id: Self { self }
        var title: String {
            switch self {
            case .classics: "Classics"
            case .accents: "Accents"
            case .seasonal: "Seasonal"
            case .spectrum: "Spectrum"
            }
        }

        /// One honest line under a shelf title, where a shelf needs
        /// explaining; nil keeps the other shelves title-only.
        var subtitle: String? {
            switch self {
            case .accents: "The classic flower, in your colour."
            case .classics, .seasonal, .spectrum: nil
            }
        }
    }
    enum Density: String, CaseIterable, Codable, Identifiable { case compact, standard, comfortable; var id: Self { self }; var spacingScale: Double { switch self { case .compact: 0.84; case .standard: 1; case .comfortable: 1.18 } } }
    enum MotionPersonality: String, CaseIterable, Codable, Identifiable { case calm, standard, expressive; var id: Self { self } }
    enum HapticIntensity: String, CaseIterable, Codable, Identifiable { case off, light, standard, strong; var id: Self { self } }
    enum ContrastTransparency: String, CaseIterable, Codable, Identifiable { case standard, higherContrast, reduceTransparency; var id: Self { self } }
    enum IconStyle: String, CaseIterable, Codable, Identifiable { case outline, balanced, filled; var id: Self { self } }
    enum InterfaceShape: String, CaseIterable, Codable, Identifiable { case soft, balanced, precise; var id: Self { self } }
    enum ModuleBranding: String, CaseIterable, Codable, Identifiable { case moduleIdentity, blend, preferUserAccent; var id: Self { self } }
    /// How a determinate progress bar is drawn (find 317). Plain is the
    /// system bar; the textures are static drawings of the same exact
    /// fraction, so Reduce Motion and Low Power need no special case and
    /// the percentage always stays as separate text or accessibility value.
    enum ProgressStyle: String, CaseIterable, Codable, Identifiable {
        case plain, bands, dots, threads
        var id: Self { self }
        var title: String { rawValue.capitalized }
    }
    /// The article / long-post writing surface (find 333). iOS does not let
    /// an app restyle the system keyboard, so this changes only the writing
    /// area itself: type design, line spacing and surface tint.
    enum WritingSurface: String, CaseIterable, Codable, Identifiable {
        case standard, paper, typewriter
        var id: Self { self }
        var title: String { rawValue.capitalized }
    }
    /// Home / chrome wordmark. Modula (default) or the Moliboos bubbly mark.
    enum BrandWordmark: String, CaseIterable, Codable, Identifiable {
        case modula, moliboos
        var id: Self { self }
        var title: String { switch self { case .modula: "Modula"; case .moliboos: "Moliboos" } }
    }

    /// Find 352, local half only: a named bundle of the built-in
    /// Appearance dials this snapshot owns. Navigation, the Edge Picker,
    /// the accessory bar, glass and effects intensity, media grid,
    /// readable width and downloaded themes are deliberately not in a
    /// look, and the page says so. No sync and no share-by-code: looks
    /// stay on this iPhone, like the dials themselves.
    struct NamedLook: Equatable, Identifiable {
        var name: String
        var theme: Theme
        var darkStyle: DarkStyle
        var lightStyle: LightStyle
        var accent: Accent
        var customAccentHex: String?
        var fontFamily: FontFamily
        var textSize: TextSize
        var density: Density
        var motion: MotionPersonality
        var haptics: HapticIntensity
        var contrastTransparency: ContrastTransparency
        var iconStyle: IconStyle
        var interfaceShape: InterfaceShape
        var moduleBranding: ModuleBranding
        var brandWordmark: BrandWordmark
        var progressStyle: ProgressStyle
        var writingSurface: WritingSurface
        /// Names are unique case-insensitively, so the folded name is the id.
        var id: String { name.lowercased() }
    }

    static let namedLooksKey = "modula.native.appearance.namedLooks.v1"
    static let namedLookLimit = 24
    static let namedLookNameLimit = 40

    private let defaults: UserDefaults
    private let key = "modula.native.appearance.v2"
    var theme: Theme { didSet { save() } }
    var darkStyle: DarkStyle { didSet { save() } }
    var lightStyle: LightStyle { didSet { save() } }
    var accent: Accent { didSet { save() } }
    var fontFamily: FontFamily { didSet { save() } }
    var textSize: TextSize { didSet { save() } }
    var appIcon: AppIcon { didSet { save() } }
    var density: Density { didSet { save() } }
    var motion: MotionPersonality { didSet { save() } }
    var haptics: HapticIntensity { didSet { save() } }
    var contrastTransparency: ContrastTransparency { didSet { save() } }
    var iconStyle: IconStyle { didSet { save() } }
    var interfaceShape: InterfaceShape { didSet { save() } }
    var moduleBranding: ModuleBranding { didSet { save() } }
    var brandWordmark: BrandWordmark { didSet { save() } }
    var progressStyle: ProgressStyle { didSet { save() } }
    var writingSurface: WritingSurface { didSet { save() } }
    /// A colour chosen from the wheel. Nil means the named `accent` swatch is in use.
    /// Stored on this iPhone only: `PATCH /v1/accounts/me/appearance` has no declared body.
    var customAccentHex: String? { didSet { save() } }
    /// Edge Picker personalization. Nested under Appearance; reset separately via `resetEdgePicker()`.
    var edgePicker: EdgePickerPreferences { didSet { save() } }
    /// Custom navigation: bottom tab bar destinations, in order (Home always first, 2…5).
    var tabBar: [AppTab] { didSet { save() } }
    /// Tab bar v2: the visible accessory bar above the tab capsule —
    /// where it shows and which real contexts it carries, in order.
    /// Same store (and same scoping) as the tab set it sits beside.
    var accessoryBar: AccessoryBarCustomization { didSet { save() } }
    /// Installed downloadable themes and the applied one, if any. Bytes
    /// live in DownloadedThemeStore (re-verified on every load), never in
    /// this snapshot; nil applied means the eight built-in canvases.
    let downloadedThemeStore: DownloadedThemeStore
    var appliedDownloadedTheme: DownloadedTheme?
    var downloadedThemeEntries: [DownloadedThemeStore.Entry] = []
    /// Why downloaded themes are not running, when the data itself is the
    /// problem (damaged index, a purge that did not finish). Shown in
    /// Appearance with a way to discard the data — never swallowed.
    var downloadedThemeError: String?
    /// Find 352: saved looks, in the order they were first saved.
    private(set) var namedLooks: [NamedLook] = []

    var colorScheme: ColorScheme? { switch theme { case .system: nil; case .light: .light; case .dark: .dark } }
    /// Named swatch, or the wheel colour when one is stored. This is the one
    /// accent value every surface reads — shell, declarative modules and the
    /// module environment alike. Modules used to be handed `accent.hex`, the
    /// named swatch, so a wheel colour showed everywhere except inside them.
    var liveAccentHex: String {
        // An applied theme owns the accent while it is applied: its accent
        // was validated against its own canvases, a wheel colour was not.
        appliedDownloadedTheme?.accent ?? storedAccentHex
    }
    /// The person's own accent, theme or no theme: what the built-in
    /// canvases draw, and what returns when a theme is left.
    var storedAccentHex: String { customAccentHex.flatMap(Self.normalizedHex) ?? accent.hex }
    var storedAccent: Color { Color(hex: storedAccentHex) }
    var liveAccent: Color { Color(hex: liveAccentHex) }
    var accentTitle: String { customAccentHex == nil ? accent.title : "Custom" }

    func selectNamedAccent(_ value: Accent) {
        if customAccentHex != nil { customAccentHex = nil }
        accent = value
    }

    /// Saves a wheel colour only when it stays visible on both canvases.
    /// Returns false — leaving the live accent untouched — for a malformed
    /// value or one below the contrast floor, so the caller can say why in
    /// words. A colour stored before this check existed is never silently
    /// rewritten on launch; the floor applies to new choices only.
    @discardableResult
    func selectCustomAccent(hex: String) -> Bool {
        guard let normalized = Self.normalizedHex(hex), Self.isReadableAccent(hex: normalized) else { return false }
        customAccentHex = normalized
        return true
    }

    /// 3:1 is the WCAG floor for user-interface components and large shapes.
    /// It is not small-text compliance, and accent must never be the only
    /// signal — every accent use keeps its label, icon or shape.
    nonisolated static let accentContrastFloor = 3.0
    /// The canvases an accent has to survive: the light surface, Paper
    /// (the warm light canvas — Modula Teal clears it at exactly 3.00:1)
    /// and Dim, the lightest dark canvas. A colour that clears Dim clears
    /// every darker canvas by more, and one that clears white and Paper
    /// clears the cool light canvas between them. Raised surfaces are
    /// closer to mid-tone, so accent there is never the only signal.
    nonisolated static let accentCanvases = ["#FFFFFF", "#FAF6EE", "#1D242E"]

    nonisolated static func isReadableAccent(hex: String) -> Bool {
        guard let normalized = normalizedHex(hex) else { return false }
        return accentCanvases.allSatisfy { (contrastRatio(normalized, $0) ?? 0) >= accentContrastFloor }
    }

    nonisolated static func contrastRatio(_ first: String, _ second: String) -> Double? {
        guard let a = relativeLuminance(hex: first), let b = relativeLuminance(hex: second) else { return nil }
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// WCAG relative luminance of a `#RRGGBB` colour.
    nonisolated static func relativeLuminance(hex: String) -> Double? {
        guard let normalized = normalizedHex(hex),
              let value = UInt64(normalized.dropFirst(), radix: 16) else { return nil }
        func linear(_ channel: UInt64) -> Double {
            let srgb = Double(channel) / 255
            return srgb <= 0.04045 ? srgb / 12.92 : pow((srgb + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear((value >> 16) & 255)
            + 0.7152 * linear((value >> 8) & 255)
            + 0.0722 * linear(value & 255)
    }

    nonisolated static func normalizedHex(_ raw: String) -> String? {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit) else { return nil }
        return "#\(hex)"
    }

    static func hex(from color: Color) -> String {
        let ui = UIColor(color)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        if ui.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            return formatHex(red, green, blue)
        }
        let space = CGColorSpaceCreateDeviceRGB()
        let resolved = ui.cgColor.converted(to: space, intent: .defaultIntent, options: nil) ?? ui.cgColor
        if let components = resolved.components, components.count >= 3 {
            return formatHex(components[0], components[1], components[2])
        }
        return "#369CAA"
    }

    private static func formatHex(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }
    var fontDesign: Font.Design { switch fontFamily { case .rounded, .geometric: .rounded; case .editorial: .serif; case .mono: .monospaced; default: .default } }
    var appearance: LegacyAppearance {
        get { if theme == .system { .system } else if theme == .light { .light } else if darkStyle == .oled { .oled } else { .dark } }
        set {
            switch newValue {
            case .system: theme = .system
            case .light: theme = .light
            case .dark: theme = .dark; darkStyle = .standard
            case .oled: theme = .dark; darkStyle = .oled
            }
        }
    }
    enum LegacyAppearance: String, CaseIterable, Codable { case system, light, dark, oled }

    init(defaults: UserDefaults = .standard, downloadedThemeStore: DownloadedThemeStore = DownloadedThemeStore()) {
        self.defaults = defaults
        let saved = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
        theme = saved?.theme ?? .system
        darkStyle = saved?.darkStyle.flatMap(DarkStyle.init(rawValue:)) ?? .standard
        lightStyle = saved?.lightStyle.flatMap(LightStyle.init(rawValue:)) ?? .standard
        accent = saved?.accent ?? .modulaTeal
        fontFamily = saved?.fontFamily ?? .system
        textSize = saved?.textSize ?? .standard
        appIcon = saved?.appIcon ?? .default
        density = saved?.density ?? .standard
        motion = saved?.motion ?? .standard
        haptics = saved?.haptics ?? .standard
        contrastTransparency = saved?.contrastTransparency ?? .standard
        iconStyle = saved?.iconStyle ?? .balanced
        interfaceShape = saved?.interfaceShape ?? .balanced
        moduleBranding = saved?.moduleBranding ?? .blend
        brandWordmark = saved?.brandWordmark ?? .modula
        progressStyle = saved?.progressStyle.flatMap(ProgressStyle.init(rawValue:)) ?? .plain
        writingSurface = saved?.writingSurface.flatMap(WritingSurface.init(rawValue:)) ?? .standard
        customAccentHex = saved?.customAccentHex.flatMap(Self.normalizedHex)
        edgePicker = saved?.edgePicker ?? .default
        tabBar = AppTab.sanitizedBar((saved?.tabBar ?? []).compactMap(AppTab.init(rawValue:)))
        accessoryBar = (saved?.accessoryBar ?? .default).sanitized
        namedLooks = Self.sanitizedLooks(
            defaults.data(forKey: Self.namedLooksKey)
                .flatMap { try? JSONDecoder().decode([NamedLook].self, from: $0) } ?? [])
        self.downloadedThemeStore = downloadedThemeStore
        appliedDownloadedTheme = nil
        if saved == nil, let legacy = LegacyAppearance(rawValue: defaults.string(forKey: "modula.native.appearance.v1") ?? "") { appearance = legacy }
        refreshDownloadedThemes()
    }

    /// Full Appearance reset — includes Edge Picker defaults.
    func reset() {
        theme = .system; darkStyle = .standard; lightStyle = .standard; accent = .modulaTeal; fontFamily = .system; textSize = .standard
        appIcon = .default; density = .standard; motion = .standard; haptics = .standard
        contrastTransparency = .standard; iconStyle = .balanced; interfaceShape = .balanced; moduleBranding = .blend
        brandWordmark = .modula; progressStyle = .plain; writingSurface = .standard
        customAccentHex = nil
        edgePicker = .default
        tabBar = AppTab.defaultBar
        accessoryBar = .default
        // The dials that live outside this snapshot are Appearance too:
        // glass intensity, effects, media grid and centre-wide layouts.
        // "Restore defaults" used to leave every one of them where it was.
        // Defaults are the built-in canvases; installed themes stay
        // installed, just no longer applied. A failure is said, not hidden:
        // refresh then shows whatever is actually still applied.
        var failure: String?
        do { try downloadedThemeStore.apply(id: nil) }
        catch { failure = Self.themeErrorText(error) }
        refreshDownloadedThemes()
        if let failure { downloadedThemeError = failure }
        defaults.removeObject(forKey: ModulaGlassIntensity.storageKey)
        defaults.removeObject(forKey: ModulaEffectsIntensity.storageKey)
        defaults.removeObject(forKey: ModulaGridSize.storageKey)
        defaults.removeObject(forKey: ModulaReadableWidthPreference.storageKey)
        ModulaGlassSettings.shared.read()
        flushPendingSave()
    }

    /// Custom navigation › Restore to default.
    func resetTabBar() {
        tabBar = AppTab.defaultBar
        accessoryBar = .default
        flushPendingSave()
    }

    /// Resets only Edge Picker preferences to canonical defaults.
    func resetEdgePicker() {
        edgePicker = .default
        flushPendingSave()
    }

    // MARK: Named looks (find 352)

    /// Trimmed, non-empty, bounded. Nil is a refusal, never a silent edit
    /// of the person's name beyond surrounding whitespace.
    static func validatedLookName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= namedLookNameLimit else { return nil }
        return name
    }

    /// A stored list this build can trust: valid names, first of each
    /// case-insensitive name, normalised custom accent, capped. A dial
    /// value this build does not know already fell back to its default in
    /// `NamedLook` decoding, so one future dial never costs every look.
    static func sanitizedLooks(_ looks: [NamedLook]) -> [NamedLook] {
        var seen: Set<String> = []
        var out: [NamedLook] = []
        for var look in looks {
            guard let name = validatedLookName(look.name),
                  seen.insert(name.lowercased()).inserted else { continue }
            look.name = name
            look.customAccentHex = look.customAccentHex.flatMap(normalizedHex)
            out.append(look)
            if out.count == namedLookLimit { break }
        }
        return out
    }

    private func currentLook(named name: String) -> NamedLook {
        NamedLook(name: name, theme: theme, darkStyle: darkStyle, lightStyle: lightStyle,
                  accent: accent, customAccentHex: customAccentHex, fontFamily: fontFamily,
                  textSize: textSize, density: density, motion: motion, haptics: haptics,
                  contrastTransparency: contrastTransparency, iconStyle: iconStyle,
                  interfaceShape: interfaceShape, moduleBranding: moduleBranding,
                  brandWordmark: brandWordmark, progressStyle: progressStyle,
                  writingSurface: writingSurface)
    }

    private func persistNamedLooks() {
        defaults.set(try? JSONEncoder().encode(namedLooks), forKey: Self.namedLooksKey)
    }

    private func lookIndex(_ name: String) -> Int? {
        namedLooks.firstIndex { $0.name.lowercased() == name.lowercased() }
    }

    /// Saves the dials on screen now. Returns the refusal in words, or nil.
    /// While a downloaded theme is applied it owns the canvas and accent,
    /// so the stored built-in dials are not what the phone is showing and
    /// saving them under a name would be a lie. A same-name save replaces
    /// that look in place; the cap only refuses a genuinely new look.
    @discardableResult
    func saveCurrentLook(named raw: String) -> String? {
        guard appliedDownloadedTheme == nil else {
            return "A downloaded theme is in use, so the built-in dials are not what you are seeing. Use a built-in canvas first, then save the look."
        }
        guard let name = Self.validatedLookName(raw) else {
            return "Give the look a name of up to \(Self.namedLookNameLimit) characters."
        }
        let look = currentLook(named: name)
        if let index = lookIndex(name) {
            namedLooks[index] = look
        } else {
            guard namedLooks.count < Self.namedLookLimit else {
                return "You already have \(Self.namedLookLimit) looks. Delete one before saving another."
            }
            namedLooks.append(look)
        }
        persistNamedLooks()
        return nil
    }

    /// True only when every bundled dial matches and no downloaded theme
    /// is drawing over them, so "Current" in the page is never colour alone
    /// and never claimed for a canvas the phone is not showing.
    func matchesCurrent(_ look: NamedLook) -> Bool {
        appliedDownloadedTheme == nil && currentLook(named: look.name) == look
    }

    /// Applying a look is the same explicit choice a built-in canvas tap
    /// makes: leave a downloaded theme first. All-or-nothing — if leaving
    /// the theme fails, no dial changes and the reason comes back in words.
    /// A custom accent stored before the contrast floor keeps the store's
    /// rule: normalised only, never silently rewritten or re-refused.
    @discardableResult
    func applyLook(named name: String) -> String? {
        guard let index = lookIndex(name) else { return "That look is no longer saved." }
        let look = namedLooks[index]
        if appliedDownloadedTheme != nil {
            do { try applyDownloadedTheme(id: nil) }
            catch { return Self.themeErrorText(error) }
        }
        theme = look.theme; darkStyle = look.darkStyle; lightStyle = look.lightStyle
        accent = look.accent; customAccentHex = look.customAccentHex.flatMap(Self.normalizedHex)
        fontFamily = look.fontFamily; textSize = look.textSize; density = look.density
        motion = look.motion; haptics = look.haptics
        contrastTransparency = look.contrastTransparency; iconStyle = look.iconStyle
        interfaceShape = look.interfaceShape; moduleBranding = look.moduleBranding
        brandWordmark = look.brandWordmark; progressStyle = look.progressStyle
        writingSurface = look.writingSurface
        flushPendingSave()
        return nil
    }

    /// "Name copy", then "Name copy 2" and so on, with the base shortened
    /// only as far as the name limit forces.
    static func uniqueCopyName(for name: String, existing: [String]) -> String {
        let taken = Set(existing.map { $0.lowercased() })
        var attempt = 1
        while true {
            let suffix = attempt == 1 ? " copy" : " copy \(attempt)"
            let base = String(name.prefix(max(1, namedLookNameLimit - suffix.count)))
                .trimmingCharacters(in: .whitespaces)
            let candidate = base + suffix
            if !taken.contains(candidate.lowercased()) { return candidate }
            attempt += 1
        }
    }

    @discardableResult
    func duplicateLook(named name: String) -> String? {
        guard let index = lookIndex(name) else { return "That look is no longer saved." }
        guard namedLooks.count < Self.namedLookLimit else {
            return "You already have \(Self.namedLookLimit) looks. Delete one before duplicating another."
        }
        var copy = namedLooks[index]
        copy.name = Self.uniqueCopyName(for: copy.name, existing: namedLooks.map(\.name))
        namedLooks.insert(copy, at: index + 1)
        persistNamedLooks()
        return nil
    }

    @discardableResult
    func renameLook(named name: String, to raw: String) -> String? {
        guard let index = lookIndex(name) else { return "That look is no longer saved." }
        guard let newName = Self.validatedLookName(raw) else {
            return "Give the look a name of up to \(Self.namedLookNameLimit) characters."
        }
        if let other = lookIndex(newName), other != index {
            return "Another look is already called \(namedLooks[other].name)."
        }
        namedLooks[index].name = newName
        persistNamedLooks()
        return nil
    }

    func deleteLook(named name: String) {
        guard let index = lookIndex(name) else { return }
        namedLooks.remove(at: index)
        persistNamedLooks()
    }

    // MARK: Downloadable themes

    static func themeErrorText(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "Downloaded theme data could not be read."
    }

    /// One store read. Damaged data means no theme runs and the reason is
    /// kept for Appearance to show, not an empty shelf pretending nothing
    /// was ever installed.
    func refreshDownloadedThemes() {
        do {
            let snapshot = try downloadedThemeStore.snapshot()
            appliedDownloadedTheme = snapshot.applied
            downloadedThemeEntries = snapshot.entries
            downloadedThemeError = nil
        } catch {
            appliedDownloadedTheme = nil
            downloadedThemeEntries = []
            downloadedThemeError = Self.themeErrorText(error)
        }
    }

    /// The one install entry point, for the Hub path once server theme
    /// distribution exists: only registry-verified bytes, exact digest and
    /// id/version, never a revoked release. Installing changes nothing that
    /// is drawn — a first install stays unapplied and an update to an
    /// installed theme waits until the person chooses it.
    @discardableResult
    func installDownloadedTheme(data: Data, expectedSHA256: String, expectedID: String,
                                expectedVersion: String, trustVerified: Bool, revoked: Bool) throws -> DownloadedTheme {
        let theme = try downloadedThemeStore.install(
            data: data, expectedSHA256: expectedSHA256, expectedID: expectedID,
            expectedVersion: expectedVersion, trustVerified: trustVerified, revoked: revoked)
        refreshDownloadedThemes()
        return theme
    }

    func applyDownloadedTheme(id: String?) throws {
        try downloadedThemeStore.apply(id: id)
        refreshDownloadedThemes()
    }

    /// The explicit choice to move to a waiting update.
    func usePendingDownloadedThemeUpdate(id: String) throws {
        try downloadedThemeStore.usePendingUpdate(id: id)
        refreshDownloadedThemes()
    }

    func rollbackDownloadedTheme(id: String) throws {
        try downloadedThemeStore.rollback(id: id)
        refreshDownloadedThemes()
    }

    func removeDownloadedTheme(id: String) throws {
        try downloadedThemeStore.remove(id: id)
        refreshDownloadedThemes()
    }

    /// A registry revocation: the release stops running at once and the
    /// built-in canvas takes over.
    func revokeDownloadedTheme(id: String, sha256: String) throws {
        try downloadedThemeStore.revoke(id: id, sha256: sha256)
        refreshDownloadedThemes()
    }

    /// One identity per device: installed themes go with the account. The
    /// store's purge marker lands before the delete, so a delete that fails
    /// still cannot resurrect them; the failure is kept and shown, and
    /// discarding the data from Appearance retries the purge.
    func clearDownloadedThemesForAccountChange() {
        // Find 352: look names are the person's own words, so they go
        // with the account in memory and on disk (the key is also in
        // AccountScopedDefaultsPurge, so the central purge agrees).
        namedLooks = []
        defaults.removeObject(forKey: Self.namedLooksKey)
        var failure: String?
        do { try downloadedThemeStore.purge() }
        catch { failure = Self.themeErrorText(error) }
        refreshDownloadedThemes()
        if let failure {
            // Whatever is still on disk, the next identity does not draw it.
            appliedDownloadedTheme = nil
            downloadedThemeEntries = []
            if downloadedThemeError == nil { downloadedThemeError = failure }
        }
    }

    /// The person's way out of damaged or half-purged theme data.
    func discardDownloadedThemeData() throws {
        try downloadedThemeStore.purge()
        refreshDownloadedThemes()
    }

    /// Coalesces the per-`didSet` writes: flipping accent → tab bar → density
    /// in one interaction used to re-encode and write the whole snapshot 3
    /// times. The write runs ~200 ms after the last change, encoding the
    /// then-current values, so a burst collapses to one write.
    private var pendingSaveTask: Task<Void, Never>?

    private func save() {
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.writeSnapshot()
        }
    }

    /// Writes the snapshot now, cancelling any debounced write. Explicit user
    /// actions (resets) flush immediately so a backgrounded app can't lose
    /// them inside the 200 ms window.
    func flushPendingSave() {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        writeSnapshot()
    }

    private func writeSnapshot() {
        let value = Snapshot(
            theme: theme, darkStyle: darkStyle.rawValue, lightStyle: lightStyle.rawValue, accent: accent, fontFamily: fontFamily, textSize: textSize,
            appIcon: appIcon, density: density, motion: motion, haptics: haptics,
            contrastTransparency: contrastTransparency, iconStyle: iconStyle,
            interfaceShape: interfaceShape, moduleBranding: moduleBranding,
            brandWordmark: brandWordmark, customAccentHex: customAccentHex, edgePicker: edgePicker,
            tabBar: tabBar.map(\.rawValue), accessoryBar: accessoryBar,
            progressStyle: progressStyle.rawValue, writingSurface: writingSurface.rawValue
        )
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private struct Snapshot: Codable {
        var theme: Theme
        /// Raw strings, optional: a blob from a build that knows a canvas
        /// this one does not (or an older blob with no lightStyle at all)
        /// falls back to Standard instead of failing the whole snapshot
        /// decode and losing every other appearance choice. The JSON shape
        /// is unchanged — darkStyle was already its raw string.
        var darkStyle: String?
        var lightStyle: String?
        var accent: Accent; var fontFamily: FontFamily; var textSize: TextSize
        var appIcon: AppIcon; var density: Density; var motion: MotionPersonality; var haptics: HapticIntensity
        var contrastTransparency: ContrastTransparency; var iconStyle: IconStyle; var interfaceShape: InterfaceShape
        var moduleBranding: ModuleBranding
        var brandWordmark: BrandWordmark?
        /// Optional so existing v2 blobs without this field decode to defaults.
        var customAccentHex: String?
        /// Optional so existing v2 blobs without this field decode to defaults.
        var edgePicker: EdgePickerPreferences?
        /// Optional so older blobs decode to the default bar.
        var tabBar: [String]?
        /// Optional so blobs written before tab bar v2 decode to its defaults.
        var accessoryBar: AccessoryBarCustomization?
        /// Raw strings, optional: an older blob has no key and a future
        /// blob may hold a value this build does not know. Either way the
        /// dial falls back to its default instead of failing the whole
        /// snapshot decode and losing every other appearance choice.
        var progressStyle: String?
        var writingSurface: String?

        init(
            theme: Theme, darkStyle: String?, lightStyle: String? = nil, accent: Accent, fontFamily: FontFamily, textSize: TextSize,
            appIcon: AppIcon, density: Density, motion: MotionPersonality, haptics: HapticIntensity,
            contrastTransparency: ContrastTransparency, iconStyle: IconStyle, interfaceShape: InterfaceShape,
            moduleBranding: ModuleBranding, brandWordmark: BrandWordmark, customAccentHex: String?, edgePicker: EdgePickerPreferences,
            tabBar: [String]? = nil, accessoryBar: AccessoryBarCustomization? = nil,
            progressStyle: String? = nil, writingSurface: String? = nil
        ) {
            self.theme = theme; self.darkStyle = darkStyle; self.lightStyle = lightStyle; self.accent = accent
            self.fontFamily = fontFamily; self.textSize = textSize; self.appIcon = appIcon
            self.density = density; self.motion = motion; self.haptics = haptics
            self.contrastTransparency = contrastTransparency; self.iconStyle = iconStyle
            self.interfaceShape = interfaceShape; self.moduleBranding = moduleBranding; self.brandWordmark = brandWordmark
            self.customAccentHex = customAccentHex
            self.edgePicker = edgePicker
            self.tabBar = tabBar
            self.accessoryBar = accessoryBar
            self.progressStyle = progressStyle
            self.writingSurface = writingSurface
        }
    }
}

/// Hand-decoded from raw strings, exactly as the appearance snapshot's
/// newer dials are: an older look with a missing key or a future look with
/// a dial value this build does not know falls back on that one dial,
/// never a failed decode that loses every saved look.
extension AppearanceStore.NamedLook: Codable {
    private enum CodingKeys: String, CodingKey {
        case name, theme, darkStyle, lightStyle, accent, customAccentHex, fontFamily,
             textSize, density, motion, haptics, contrastTransparency, iconStyle,
             interfaceShape, moduleBranding, brandWordmark, progressStyle, writingSurface
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func raw(_ key: CodingKeys) -> String? {
            (try? c.decodeIfPresent(String.self, forKey: key)).flatMap { $0 }
        }
        name = raw(.name) ?? ""
        theme = raw(.theme).flatMap(AppearanceStore.Theme.init(rawValue:)) ?? .system
        darkStyle = raw(.darkStyle).flatMap(AppearanceStore.DarkStyle.init(rawValue:)) ?? .standard
        lightStyle = raw(.lightStyle).flatMap(AppearanceStore.LightStyle.init(rawValue:)) ?? .standard
        accent = raw(.accent).flatMap(AppearanceStore.Accent.init(rawValue:)) ?? .modulaTeal
        customAccentHex = raw(.customAccentHex).flatMap(AppearanceStore.normalizedHex)
        fontFamily = raw(.fontFamily).flatMap(AppearanceStore.FontFamily.init(rawValue:)) ?? .system
        textSize = raw(.textSize).flatMap(AppearanceStore.TextSize.init(rawValue:)) ?? .standard
        density = raw(.density).flatMap(AppearanceStore.Density.init(rawValue:)) ?? .standard
        motion = raw(.motion).flatMap(AppearanceStore.MotionPersonality.init(rawValue:)) ?? .standard
        haptics = raw(.haptics).flatMap(AppearanceStore.HapticIntensity.init(rawValue:)) ?? .standard
        contrastTransparency = raw(.contrastTransparency)
            .flatMap(AppearanceStore.ContrastTransparency.init(rawValue:)) ?? .standard
        iconStyle = raw(.iconStyle).flatMap(AppearanceStore.IconStyle.init(rawValue:)) ?? .balanced
        interfaceShape = raw(.interfaceShape).flatMap(AppearanceStore.InterfaceShape.init(rawValue:)) ?? .balanced
        moduleBranding = raw(.moduleBranding).flatMap(AppearanceStore.ModuleBranding.init(rawValue:)) ?? .blend
        brandWordmark = raw(.brandWordmark).flatMap(AppearanceStore.BrandWordmark.init(rawValue:)) ?? .modula
        progressStyle = raw(.progressStyle).flatMap(AppearanceStore.ProgressStyle.init(rawValue:)) ?? .plain
        writingSurface = raw(.writingSurface).flatMap(AppearanceStore.WritingSurface.init(rawValue:)) ?? .standard
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(theme.rawValue, forKey: .theme)
        try c.encode(darkStyle.rawValue, forKey: .darkStyle)
        try c.encode(lightStyle.rawValue, forKey: .lightStyle)
        try c.encode(accent.rawValue, forKey: .accent)
        try c.encodeIfPresent(customAccentHex, forKey: .customAccentHex)
        try c.encode(fontFamily.rawValue, forKey: .fontFamily)
        try c.encode(textSize.rawValue, forKey: .textSize)
        try c.encode(density.rawValue, forKey: .density)
        try c.encode(motion.rawValue, forKey: .motion)
        try c.encode(haptics.rawValue, forKey: .haptics)
        try c.encode(contrastTransparency.rawValue, forKey: .contrastTransparency)
        try c.encode(iconStyle.rawValue, forKey: .iconStyle)
        try c.encode(interfaceShape.rawValue, forKey: .interfaceShape)
        try c.encode(moduleBranding.rawValue, forKey: .moduleBranding)
        try c.encode(brandWordmark.rawValue, forKey: .brandWordmark)
        try c.encode(progressStyle.rawValue, forKey: .progressStyle)
        try c.encode(writingSurface.rawValue, forKey: .writingSurface)
    }
}

typealias SettingsStore = AppearanceStore

extension AppearanceStore.WritingSurface {
    /// Standard follows the person's app-wide font family; Paper and
    /// Typewriter name their own design, which is the point of the choice.
    func fontDesign(appDesign: Font.Design) -> Font.Design {
        switch self {
        case .standard: appDesign
        case .paper: .serif
        case .typewriter: .monospaced
        }
    }

    var lineSpacing: CGFloat {
        switch self {
        case .standard: 0
        case .paper: 6
        case .typewriter: 4
        }
    }

    /// Nil for Standard, so each editor keeps the surface it already had.
    /// Paper is warm in both schemes — a cream page with white dark-mode
    /// text on it would be unreadable, so dark Paper is a warm dark tint
    /// (primary text clears 14:1 on both).
    func background(scheme: ColorScheme) -> Color? {
        switch self {
        case .standard: nil
        case .paper: Color(hex: scheme == .dark ? "#2A251D" : "#F7F0E1")
        case .typewriter: Color(.systemBackground)
        }
    }
}

/// A determinate progress bar in the person's chosen style (find 317).
/// Only ever used where a real fraction exists — indeterminate work keeps
/// the system spinner, and this view never invents a number. The textures
/// are one static Canvas drawing of the exact fraction: nothing animates,
/// so Reduce Motion and Low Power need no special case, and the percentage
/// is announced as the accessibility value rather than drawn into the fill.
struct AppearanceProgressView: View {
    let value: Double
    let style: AppearanceStore.ProgressStyle
    var tint: Color
    var label: String = "Progress"

    static func clamped(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    private var fraction: Double { Self.clamped(value) }

    var body: some View {
        if style == .plain {
            ProgressView(value: fraction)
                .tint(tint)
        } else {
            Canvas { context, size in
                let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
                context.fill(track, with: .color(tint.opacity(0.22)))
                let filled = size.width * fraction
                guard filled > 0 else { return }
                // The pattern is drawn across the whole bar and clipped to
                // the exact fraction, so a texture can never round the
                // value up or down to its own segments.
                context.clip(to: track)
                context.clip(to: Path(CGRect(x: 0, y: 0, width: filled, height: size.height)))
                switch style {
                case .plain:
                    break
                case .bands:
                    var x: CGFloat = 0
                    while x < size.width {
                        context.fill(Path(CGRect(x: x, y: 0, width: 6, height: size.height)), with: .color(tint))
                        x += 10
                    }
                case .dots:
                    let diameter: CGFloat = 7
                    var x: CGFloat = 4
                    while x < size.width + diameter {
                        context.fill(
                            Path(ellipseIn: CGRect(x: x - diameter / 2, y: (size.height - diameter) / 2, width: diameter, height: diameter)),
                            with: .color(tint)
                        )
                        x += 11
                    }
                case .threads:
                    for (offset, opacity) in [(CGFloat(-2.5), 0.5), (CGFloat(0), 1.0), (CGFloat(2.5), 0.5)] {
                        var line = Path()
                        let y = size.height / 2 + offset
                        line.move(to: CGPoint(x: 0, y: y))
                        line.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(line, with: .color(tint.opacity(opacity)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    }
                }
            }
            .frame(height: 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
        }
    }
}

extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        self.init(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}


// MARK: - Custom navigation options (t226u/t227u)

enum TabIconTint: String, CaseIterable, Codable, Identifiable {
    case mono, red, orange, yellow, green, mint, teal, blue, indigo, purple, pink, brown
    var id: Self { self }
    var title: String { self == .mono ? "Monochrome" : rawValue.capitalized }
    var uiColor: UIColor? {
        switch self {
        case .mono: nil
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .mint: .systemMint
        case .teal: .systemTeal
        case .blue: .systemBlue
        case .indigo: .systemIndigo
        case .purple: .systemPurple
        case .pink: .systemPink
        case .brown: .systemBrown
        }
    }
    var color: Color? { uiColor.map(Color.init(uiColor:)) }
}

enum TabIconStyle: String, CaseIterable, Codable, Identifiable {
    case automatic, filled, outline
    var id: Self { self }
    var title: String { switch self { case .automatic: "Auto"; case .filled: "Filled"; case .outline: "Outline" } }
}

enum TabBarSize: String, CaseIterable, Codable, Identifiable {
    case automatic, compact, regular
    var id: Self { self }
    var title: String { switch self { case .automatic: "Auto"; case .compact: "Compact"; case .regular: "Regular" } }
}

enum TabBadgeStyle: String, CaseIterable, Codable, Identifiable {
    case count, dot, off
    var id: Self { self }
    var title: String { switch self { case .count: "Count"; case .dot: "Dot"; case .off: "Off" } }
}

extension AppTab {
    /// Find 1000: the tabs ModulaTabBarCounts supplies a count for —
    /// unread Activity, unread Chats (the server unread summary), and
    /// unsent Drafts on this device. A surface whose count is not wired
    /// into that snapshot gets no badge choice here; a dot invented
    /// for symmetry would be a fake.
    static let badgedTabs: [AppTab] = [.activity, .messages, .drafts]
    var hasTabBadge: Bool { Self.badgedTabs.contains(self) }
}

enum TabReselectAction: String, CaseIterable, Codable, Identifiable {
    case scrollToTop, refresh, backToStart, nothing
    var id: Self { self }
    var title: String {
        switch self {
        case .scrollToTop: "Scroll to top"
        case .refresh: "Refresh"
        case .backToStart: "Back to start"
        case .nothing: "Nothing"
        }
    }
}

struct TabIconChoice: Hashable {
    let outline: String
    let filled: String
}

extension AppTab {
    /// Index 0 is the default icon; the rest are alternates (Custom navigation › Icon).
    var iconChoices: [TabIconChoice] {
        let base = TabIconChoice(outline: icon, filled: selectedIcon)
        let extra: [(String, String)]
        switch self {
        case .home: extra = [("house.circle", "house.circle.fill"), ("square.grid.2x2", "square.grid.2x2.fill")]
        case .discover: extra = [("sparkles", "sparkles"), ("star", "star.fill")]
        case .modules: extra = [("square.stack.3d.up", "square.stack.3d.up.fill"), ("puzzlepiece", "puzzlepiece.fill")]
        case .accessories: extra = [("square.grid.2x2", "square.grid.2x2.fill"), ("puzzlepiece", "puzzlepiece.fill")]
        case .activity: extra = [("heart", "heart.fill"), ("bolt", "bolt.fill")]
        case .profile: extra = [("person", "person.fill")]
        case .messages: extra = [("message", "message.fill"), ("bubble.left", "bubble.left.fill")]
        case .search: extra = [("magnifyingglass.circle", "magnifyingglass.circle.fill")]
        case .reels: extra = [("film", "film.fill"), ("play.circle", "play.circle.fill")]
        case .saved: extra = [("star", "star.fill"), ("folder", "folder.fill")]
        case .drafts: extra = [("square.and.pencil", "square.and.pencil"), ("pencil.line", "pencil.line")]
        case .communities: extra = [("person.2", "person.2.fill"), ("globe", "globe")]
        case .channels: extra = [("megaphone", "megaphone.fill"), ("speaker.wave.2", "speaker.wave.2.fill")]
        case .teams: extra = [("briefcase", "briefcase.fill"), ("building.2", "building.2.fill")]
        case .phone: extra = [("phone.circle", "phone.circle.fill"), ("phone.bubble", "phone.bubble.fill")]
        case .inMail: extra = [("tray", "tray.fill"), ("envelope.open", "envelope.open.fill")]
        case .moliboo: extra = [("face.smiling", "face.smiling.fill"), ("sparkles", "sparkles")]
        case .connect: extra = [("simcard", "simcard.fill"), ("network", "network")]
        case .board: extra = [("rectangle.3.group", "rectangle.3.group.fill"), ("square.grid.3x3", "square.grid.3x3.fill"), ("gauge.with.dots.needle.67percent", "gauge.with.dots.needle.67percent")]
        }
        return [base] + extra.map { TabIconChoice(outline: $0.0, filled: $0.1) }
    }
}

// MARK: - Accessory bar customisation (tab bar v2)

/// Where the accessory layer above the tab capsule can appear.
/// `ShellChromePolicy` still decides whether the chrome exists at all;
/// this only chooses, inside bar-visible routes, which of them carry
/// it. `off` is the pre-2026-12-16 stored spelling, kept so an old
/// snapshot (or a downgrade reading a new one) still decodes; a live
/// value never holds it -- turning the layer off is
/// `AccessoryBarPresentation.off`, and the scope it had is kept for
/// when it comes back.
enum AccessoryBarVisibility: String, CaseIterable, Codable, Identifiable, Sendable {
    case homeOnly, allTabs, off
    var id: Self { self }
    var title: String {
        switch self {
        case .homeOnly: "Home only"
        case .allTabs: "All tabs"
        case .off: "Off"
        }
    }
    /// The scopes Settings offers; off lives in the presentation now.
    static let scopes: [AccessoryBarVisibility] = [.homeOnly, .allTabs]
}

/// How the accessory layer stands (Andrei, 2026-12-16: the permanent
/// second bar was "getting too much", and the ask was smaller, or a
/// gesture to open it). On demand is the default: one bar, a small
/// liquid handle above it, and the same contexts and actions in a
/// compact tray when summoned. Always show is the old bar, kept whole
/// -- a redesign is an offer, never a removal -- and Off is off.
enum AccessoryBarPresentation: String, CaseIterable, Codable, Identifiable, Sendable {
    case always, onDemand, off
    var id: Self { self }
    var title: String {
        switch self {
        case .always: "Always show"
        case .onDemand: "On demand"
        case .off: "Off"
        }
    }
}

/// One real context the accessory bar can show. The actions behind each
/// case are the tray's existing, wired actions (`ShellAccessoryActions`) —
/// a context exists here only because those actions do.
enum AccessoryBarContext: String, CaseIterable, Codable, Identifiable, Sendable {
    case tools, modules, quick
    var id: Self { self }
    var title: String {
        switch self {
        case .tools: "Tools"
        case .modules: "Modules"
        case .quick: "Quick"
        }
    }
    var symbol: String {
        switch self {
        case .tools: "wrench.and.screwdriver"
        case .modules: "square.grid.3x3"
        case .quick: "bolt"
        }
    }
    /// What the context actually holds, for Settings. Home's Tools are the
    /// only route tools verified live; off Home the bar offers Modules and
    /// Quick only, and this copy says so rather than promising route tools
    /// the audit found unreachable and duplicative.
    var blurb: String {
        switch self {
        case .tools: "Feeds, Summary and Refresh, on Home"
        case .modules: "Product Hub, Modules Dock and Updates"
        case .quick: "Search, Command Centre, Saved and Drafts"
        }
    }
}

/// What holding the identity circle does (tab bar v2). Named,
/// pre-arbitrated choices only — never free-form gesture assignment, and
/// no choice strands anything: swipe up on the circle always opens the
/// panel, and VoiceOver always carries both named actions.
enum IdentityLongPressAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case focus, panel, off
    var id: Self { self }
    var title: String {
        switch self {
        case .focus: "Focus"
        case .panel: "Identity panel"
        case .off: "Off"
        }
    }
}

/// The user's accessory bar, versioned and sanitised on load exactly as the
/// tab set is. Order is the default: the first enabled context that the
/// current route can perform is the resting one, so there is no separate
/// default setting to disagree with the order.
///
/// v2 of this value adds the identity long-press choice, now that the
/// gesture exists; a v1 snapshot simply has no key and defaults to Focus.
/// v3 adds the presentation: a snapshot without the key was saved when
/// the bar was permanent, so it migrates to on demand (the new
/// default) with its scope, contexts and order untouched, and a
/// stored off stays off.
/// Deliberately still absent: a tab-scrub toggle. Scrub was not built —
/// the Modules summon's recogniser re-decides engagement on every change
/// and judges Reduce Motion / spatial-off only on release, so locking a
/// horizontal owner at 16 pt would change the loved summon, and the
/// design gate says Modules wins. A stored setting for a gesture that
/// does not exist would be a fake knob.
struct AccessoryBarCustomization: Equatable, Sendable {
    static let currentVersion = 3
    var version: Int
    var visibility: AccessoryBarVisibility
    /// Always show, on demand (the tray), or off. See the enum.
    var presentation: AccessoryBarPresentation
    /// Enabled contexts, in the user's order. Never empty after sanitising:
    /// a bar with no contexts is `.off`, said plainly in Settings, not an
    /// empty capsule.
    var contexts: [AccessoryBarContext]
    /// Hold identity: Focus direct by default, the panel, or off.
    var identityLongPress: IdentityLongPressAction

    static let `default` = AccessoryBarCustomization(
        visibility: .homeOnly, contexts: AccessoryBarContext.allCases)

    init(version: Int = AccessoryBarCustomization.currentVersion,
         visibility: AccessoryBarVisibility,
         contexts: [AccessoryBarContext],
         identityLongPress: IdentityLongPressAction = .focus,
         presentation: AccessoryBarPresentation = .onDemand) {
        self.version = version
        // The old spelling of off normalises here, once, so no caller
        // can build a value whose scope and presentation disagree.
        self.visibility = visibility == .off ? .homeOnly : visibility
        self.presentation = visibility == .off ? .off : presentation
        self.contexts = contexts
        self.identityLongPress = identityLongPress
    }

    /// Unknown ids and duplicates dropped, empty falls back to all three.
    static func sanitizedContexts(_ ids: [String]) -> [AccessoryBarContext] {
        var out: [AccessoryBarContext] = []
        for id in ids {
            guard let context = AccessoryBarContext(rawValue: id), !out.contains(context) else { continue }
            out.append(context)
        }
        return out.isEmpty ? AccessoryBarContext.allCases : out
    }

    var sanitized: AccessoryBarCustomization {
        AccessoryBarCustomization(
            version: Self.currentVersion,
            visibility: visibility,
            contexts: Self.sanitizedContexts(contexts.map(\.rawValue)),
            identityLongPress: identityLongPress,
            presentation: presentation)
    }

    /// The contexts this route can actually perform, in the user's order.
    /// Tools is Home's (Feeds / Summary / Refresh); navigation never
    /// rewrites the stored setting, it just does not render what it cannot do.
    func availableContexts(isHome: Bool) -> [AccessoryBarContext] {
        sanitized.contexts.filter { isHome || $0 != .tools }
    }

    /// Whether the accessory layer exists on this route at all -- the
    /// permanent bar, or the handle and its tray. Policy rules first:
    /// where `ShellChromePolicy` hides the tab bar, this is gone with
    /// it. (The name predates the tray; the shell's one decider call
    /// keeps it.)
    func showsBar(bottomBarVisible: Bool, isHome: Bool) -> Bool {
        guard bottomBarVisible, presentation != .off else { return false }
        switch visibility {
        case .off: return false
        case .homeOnly: guard isHome else { return false }
        case .allTabs: break
        }
        return !availableContexts(isHome: isHome).isEmpty
    }

    /// The context button's tap: the next available context, wrapping.
    static func cycled(after current: AccessoryBarContext,
                       in available: [AccessoryBarContext]) -> AccessoryBarContext? {
        guard let index = available.firstIndex(of: current), available.count > 1 else { return nil }
        return available[(index + 1) % available.count]
    }

    /// A horizontal swipe's step: one context, no wrap-around — swiping
    /// past the end does nothing rather than teleporting to the start.
    static func neighbour(of current: AccessoryBarContext, step: Int,
                          in available: [AccessoryBarContext]) -> AccessoryBarContext? {
        guard let index = available.firstIndex(of: current) else { return nil }
        let target = index + step
        return available.indices.contains(target) ? available[target] : nil
    }
}

extension AccessoryBarCustomization: Codable {
    private enum CodingKeys: String, CodingKey { case version, visibility, contexts, identityLongPress, presentation, scope }

    /// Hand-decoded from raw strings so a context or visibility this build
    /// does not know is dropped/defaulted, never a failed decode that would
    /// take the whole appearance snapshot down with it.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let storedVisibility = (try? container.decodeIfPresent(String.self, forKey: .visibility))
            .flatMap { $0 }
            .flatMap(AccessoryBarVisibility.init(rawValue:)) ?? .homeOnly
        // A new snapshot writes the scope beside the legacy visibility
        // (which reads off while the layer is off, so a downgrade
        // honours it); an old one has only the visibility.
        let scope = (try? container.decodeIfPresent(String.self, forKey: .scope))
            .flatMap { $0 }
            .flatMap(AccessoryBarVisibility.init(rawValue:))
        let presentation = (try? container.decodeIfPresent(String.self, forKey: .presentation))
            .flatMap { $0 }
            .flatMap(AccessoryBarPresentation.init(rawValue:))
            ?? (storedVisibility == .off ? .off : .onDemand)
        let visibility = scope ?? (storedVisibility == .off ? .homeOnly : storedVisibility)
        let ids = (try? container.decodeIfPresent([String].self, forKey: .contexts)) ?? nil
        // Absent in a v1 snapshot, unknown in a future one: either way
        // Focus, the default, never a failed decode.
        let identityLongPress = (try? container.decodeIfPresent(String.self, forKey: .identityLongPress))
            .flatMap { $0 }
            .flatMap(IdentityLongPressAction.init(rawValue:)) ?? .focus
        self.init(version: Self.currentVersion,
                  visibility: visibility,
                  contexts: Self.sanitizedContexts(ids ?? []),
                  identityLongPress: identityLongPress,
                  presentation: presentation)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentVersion, forKey: .version)
        // The legacy key still says off plainly, so an older build
        // reading this snapshot never resurrects a bar that was
        // turned off; the scope rides beside it for this build.
        try container.encode((presentation == .off ? AccessoryBarVisibility.off : visibility).rawValue,
                             forKey: .visibility)
        try container.encode(visibility.rawValue, forKey: .scope)
        try container.encode(presentation.rawValue, forKey: .presentation)
        try container.encode(contexts.map(\.rawValue), forKey: .contexts)
        try container.encode(identityLongPress.rawValue, forKey: .identityLongPress)
    }
}

/// One-tap tab bar presets (Custom navigation).
enum TabBarPreset: String, CaseIterable, Identifiable {
    case social, creator, messenger, minimal
    var id: Self { self }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .social: "person.2"
        case .creator: "camera"
        case .messenger: "bubble.left.and.bubble.right"
        case .minimal: "circle.dashed"
        }
    }
    var tabs: [AppTab] {
        // Every preset carries Accessories (tab bar v2 audit): all four
        // used to omit it, so one tap on a preset silently removed the
        // Modules Dock's visible, tappable door. Removing it by hand in
        // the editor still wins — customisation is the user's — and the
        // capsule swipe-up plus the accessory bar's Modules context
        // remain doors either way; a preset just never strands the Dock.
        switch self {
        case .social: [.home, .discover, .messages, .accessories, .activity]
        case .creator: [.home, .reels, .drafts, .accessories, .activity]
        case .messenger: [.home, .messages, .phone, .accessories, .activity]
        case .minimal: [.home, .accessories, .activity]
        }
    }
}

/// Local-only look and behaviour of the tab bar (Settings › Appearance › Custom navigation).
@MainActor @Observable
final class TabBarCustomization {
    static let shared = TabBarCustomization()
    private static let key = "modula.tabBarCustomization.v1"

    private struct Snapshot: Codable {
        var tints: [String: String] = [:]
        var icons: [String: Int] = [:]
        var showLabels = false
        var iconStyle: TabIconStyle = .automatic
        var size: TabBarSize = .automatic
        /// The pre-find-1000 one-style-for-every-tab choice. Kept as the
        /// fallback each tab starts from, so an existing Dot or Off is
        /// honoured until that tab is chosen for itself.
        var badgeStyle: TabBadgeStyle = .count
        /// Find 1000 per-tab choices, keyed by the tab's stable raw
        /// value. Optional so a snapshot saved before this field
        /// existed still decodes whole instead of resetting the bar.
        var badgeStyles: [String: String]? = nil
        var reselect: TabReselectAction = .scrollToTop
        var longPressMenu = true
        var haptics = true
    }

    private var state: Snapshot { didSet { save() } }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
            state = saved
        } else {
            state = Snapshot()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    var showLabels: Bool { get { state.showLabels } set { state.showLabels = newValue } }
    var iconStyle: TabIconStyle { get { state.iconStyle } set { state.iconStyle = newValue } }
    var size: TabBarSize { get { state.size } set { state.size = newValue } }
    /// Find 1000: one tab's own Count / Dot / Off. This changes the
    /// tab bar only — push and the app-icon badge keep their own
    /// routes, so turning a dot off here never silences a notice.
    func badgeStyle(for tab: AppTab) -> TabBadgeStyle {
        Self.effectiveBadgeStyle(tab: tab, overrides: state.badgeStyles ?? [:],
                                 fallback: state.badgeStyle)
    }
    func setBadgeStyle(_ style: TabBadgeStyle, for tab: AppTab) {
        guard tab.hasTabBadge else { return }
        var overrides = state.badgeStyles ?? [:]
        overrides[tab.rawValue] = style.rawValue
        state.badgeStyles = overrides
    }
    /// A tab outside that snapshot is always Off, whatever a stale or
    /// hand-edited snapshot says; an unrecognised stored style falls
    /// back to the old whole-bar choice rather than guessing.
    nonisolated static func effectiveBadgeStyle(tab: AppTab, overrides: [String: String],
                                                fallback: TabBadgeStyle) -> TabBadgeStyle {
        guard tab.hasTabBadge else { return .off }
        return overrides[tab.rawValue].flatMap(TabBadgeStyle.init(rawValue:)) ?? fallback
    }
    var reselect: TabReselectAction { get { state.reselect } set { state.reselect = newValue } }
    var longPressMenu: Bool { get { state.longPressMenu } set { state.longPressMenu = newValue } }
    var haptics: Bool { get { state.haptics } set { state.haptics = newValue } }

    func tint(for tab: AppTab) -> TabIconTint {
        state.tints[tab.rawValue].flatMap(TabIconTint.init(rawValue:)) ?? .mono
    }
    func setTint(_ tint: TabIconTint, for tab: AppTab) {
        state.tints[tab.rawValue] = tint == .mono ? nil : tint.rawValue
    }
    func iconIndex(for tab: AppTab) -> Int {
        let i = state.icons[tab.rawValue] ?? 0
        return tab.iconChoices.indices.contains(i) ? i : 0
    }
    func setIconIndex(_ index: Int, for tab: AppTab) {
        state.icons[tab.rawValue] = index == 0 ? nil : index
    }
    func symbol(for tab: AppTab, selected: Bool) -> String {
        let choice = tab.iconChoices[iconIndex(for: tab)]
        switch iconStyle {
        case .automatic: return selected ? choice.filled : choice.outline
        case .filled: return choice.filled
        case .outline: return choice.outline
        }
    }
    /// True when any per-tab or bar option differs from the defaults.
    var isCustomised: Bool {
        let d = Snapshot()
        return !state.tints.isEmpty || !state.icons.isEmpty || state.showLabels != d.showLabels
            || state.iconStyle != d.iconStyle || state.size != d.size
            || AppTab.badgedTabs.contains { badgeStyle(for: $0) != d.badgeStyle }
            || state.reselect != d.reselect || state.longPressMenu != d.longPressMenu || state.haptics != d.haptics
    }
    func reset() { state = Snapshot() }
    func applyPresetLook(_ preset: TabBarPreset) {
        state.showLabels = preset != .minimal
        if preset == .minimal { state.iconStyle = .outline } else if state.iconStyle == .outline { state.iconStyle = .automatic }
    }
}

/// Coloured tab icons: the system bar tints template images, so a coloured icon is rendered
/// once as an original-mode image and cached.
@MainActor
enum TabIconRenderer {
    private static var cache: [String: UIImage] = [:]
    static func image(_ symbol: String, color: UIColor, selected: Bool) -> UIImage {
        let key = "\(symbol)|\(color.hashValue)|\(selected)"
        if let hit = cache[key] { return hit }
        let config = UIImage.SymbolConfiguration(pointSize: 19, weight: selected ? .semibold : .regular)
        let base = UIImage(systemName: symbol, withConfiguration: config) ?? UIImage(systemName: "circle", withConfiguration: config) ?? UIImage()
        let out = base.withTintColor(color, renderingMode: .alwaysOriginal)
        cache[key] = out
        return out
    }
}

// MARK: - Post & Media presentation preferences

/// Feed card vertical density (Settings › Appearance › Post & Media).
enum FeedCardDensity: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case cozy
    case balanced
    case compact

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cozy: "Cozy"
        case .balanced: "Balanced"
        case .compact: "Compact"
        }
    }

    var subtitle: String {
        switch self {
        case .cozy: "Generous spacing and full-height media previews."
        case .balanced: "Standard feed rhythm with moderate media height."
        case .compact: "Tighter vertical padding so more posts fit on screen."
        }
    }

    var topInset: CGFloat {
        switch self {
        case .cozy: 10
        case .balanced: 8
        case .compact: 5
        }
    }

    var bottomInset: CGFloat {
        switch self {
        case .cozy: 6
        case .balanced: 4
        case .compact: 2
        }
    }

    var contentSpacing: CGFloat {
        switch self {
        case .cozy: 10
        case .balanced: 8
        case .compact: 5
        }
    }

    var mediaStackSpacing: CGFloat {
        switch self {
        case .cozy: 10
        case .balanced: 8
        case .compact: 6
        }
    }

    var avatarSize: CGFloat {
        switch self {
        case .cozy: 40
        case .balanced: 38
        case .compact: 34
        }
    }

    var mediaHeightScale: CGFloat {
        switch self {
        case .cozy: 1.0
        case .balanced: 0.92
        case .compact: 0.78
        }
    }

    var standardSpacingMultiplier: Double {
        switch self {
        case .cozy: 1.05
        case .balanced: 0.92
        case .compact: 0.78
        }
    }
}

/// How photos and videos are framed in feed cards (Settings › Appearance › Post & Media).
enum PostMediaFraming: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case rounded
    case edgeToEdge = "edge-to-edge"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rounded: "Rounded"
        case .edgeToEdge: "Edge-to-edge"
        }
    }

    var subtitle: String {
        switch self {
        case .rounded: "Soft rounded corners that match modula cards."
        case .edgeToEdge: "Full-bleed square corners for unobstructed photos and video."
        }
    }

    var imageCornerRadius: CGFloat {
        switch self {
        case .rounded: ModulaRadius.postMedia
        case .edgeToEdge: 0
        }
    }

    var videoCornerRadius: CGFloat {
        switch self {
        case .rounded: FramelessFeedPostPolicy.mediaCornerRadius
        case .edgeToEdge: 0
        }
    }
}

/// Real quick-action tools in the post composer bar (matches `CreationStudioView.dockTool`).
enum ComposerQuickAction: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case photo
    case camera
    case video
    case file
    case poll
    case media
    case voice
    case mention
    case schedule

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photo: "Photo"
        case .camera: "Camera"
        case .video: "Video"
        case .file: "Files & audio"
        case .poll: "Poll"
        case .media: "Emoji & GIFs"
        case .voice: "Voice note"
        case .mention: "Mention"
        case .schedule: "Schedule"
        }
    }

    var symbol: String {
        switch self {
        case .photo: "photo.on.rectangle.angled"
        case .camera: "camera"
        case .video: "video"
        case .file: "doc.richtext"
        case .poll: "chart.bar.xaxis"
        case .media: "face.smiling"
        case .voice: "mic"
        case .mention: "at"
        case .schedule: "calendar.badge.clock"
        }
    }

    static let defaultOrder: [ComposerQuickAction] = [
        .photo, .camera, .video, .file, .poll, .media, .voice, .mention, .schedule
    ]
}

/// Persisted local preferences for feed post density, media framing, and composer quick-actions.
@MainActor @Observable
final class PostPresentationPreferences {
    static let shared = PostPresentationPreferences()
    static let storageKey = "modula.postPresentation.v1"

    private struct Snapshot: Codable, Equatable {
        var feedCardDensity: FeedCardDensity = .cozy
        var mediaFraming: PostMediaFraming = .rounded
        var composerActionOrder: [ComposerQuickAction] = ComposerQuickAction.defaultOrder
        var disabledComposerActions: [ComposerQuickAction] = []
    }

    private var state: Snapshot { didSet { save() } }
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
            state = Self.sanitized(saved)
        } else {
            state = Snapshot()
        }
    }

    private static func sanitized(_ snapshot: Snapshot) -> Snapshot {
        var next = snapshot
        var seen = Set<ComposerQuickAction>()
        var ordered: [ComposerQuickAction] = []
        for action in snapshot.composerActionOrder where seen.insert(action).inserted {
            ordered.append(action)
        }
        for action in ComposerQuickAction.defaultOrder where seen.insert(action).inserted {
            ordered.append(action)
        }
        next.composerActionOrder = ordered

        let uniqueDisabled = Array(Set(snapshot.disabledComposerActions))
        if uniqueDisabled.count >= ComposerQuickAction.defaultOrder.count {
            next.disabledComposerActions = []
        } else {
            next.disabledComposerActions = uniqueDisabled
        }
        return next
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    var feedCardDensity: FeedCardDensity {
        get { state.feedCardDensity }
        set { state.feedCardDensity = newValue }
    }

    var mediaFraming: PostMediaFraming {
        get { state.mediaFraming }
        set { state.mediaFraming = newValue }
    }

    var composerActionOrder: [ComposerQuickAction] {
        get { state.composerActionOrder }
        set {
            var next = state
            next.composerActionOrder = newValue
            state = Self.sanitized(next)
        }
    }

    var enabledComposerActions: [ComposerQuickAction] {
        state.composerActionOrder.filter { !state.disabledComposerActions.contains($0) }
    }

    func isComposerActionEnabled(_ action: ComposerQuickAction) -> Bool {
        !state.disabledComposerActions.contains(action)
    }

    /// Returns false if disabling `action` would leave zero enabled quick-actions.
    @discardableResult
    func setComposerAction(_ action: ComposerQuickAction, enabled: Bool) -> Bool {
        if enabled {
            state.disabledComposerActions.removeAll { $0 == action }
            return true
        }
        guard isComposerActionEnabled(action) else { return true }
        guard enabledComposerActions.count > 1 else { return false }
        state.disabledComposerActions.append(action)
        return true
    }

    func moveComposerAction(from sourceIndex: Int, to destinationIndex: Int) {
        var order = state.composerActionOrder
        guard order.indices.contains(sourceIndex),
              order.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        let moved = order.remove(at: sourceIndex)
        order.insert(moved, at: destinationIndex)
        state.composerActionOrder = order
    }

    func moveComposerAction(_ action: ComposerQuickAction, direction: Int) {
        guard let index = state.composerActionOrder.firstIndex(of: action) else { return }
        let target = index + direction
        moveComposerAction(from: index, to: target)
    }

    /// Orders and filters live composer tool IDs from `CreationStudioView.availableToolIDs`.
    /// Unknown or extension tool IDs (e.g. `captionHelp`, `forge.*`) are preserved at the end.
    func orderedEnabledComposerToolIDs(from availableIDs: [String]) -> [String] {
        let availableSet = Set(availableIDs)
        var result: [String] = []
        var handled = Set<String>()

        for action in state.composerActionOrder {
            let id = action.rawValue
            handled.insert(id)
            if availableSet.contains(id) && isComposerActionEnabled(action) {
                result.append(id)
            }
        }
        for id in availableIDs where !handled.contains(id) {
            result.append(id)
        }
        return result
    }

    var isDefault: Bool {
        state == Snapshot()
    }

    var summary: String {
        "\(feedCardDensity.title) · \(mediaFraming.title) · \(enabledComposerActions.count) tools"
    }

    func reset() {
        state = Snapshot()
    }
}
