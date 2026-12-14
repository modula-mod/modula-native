import SwiftUI

// Board wallpaper picker and the one Board wallpaper palette resolver.
//
// The Board used to borrow the chat palettes and then force the whole
// surface dark, so every wallpaper was a muted, veiled near-black in both
// schemes, "None" was the system background rather than the chosen canvas,
// an unknown stored name was black, and the picker tiles were fake dark
// gradients that matched nothing. Chat and calls still want those quiet
// palettes, so their renderers keep their defaults and take optional
// overrides; everything the Board draws — the wallpaper itself, the live
// preview, the picker tiles and the edge-blur tint — resolves here.
//
// Stored names are unchanged (no migration): "spectral", "mesh.<palette>",
// the nine nature scenes and "none". An unknown name resolves to the exact
// canvas and is never rewritten.

// MARK: - Pure colour

/// An sRGB colour as numbers, so the palettes can be mixed and checked in
/// tests without reading colours back out of SwiftUI.
struct BoardWallpaperColour: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    init?(hexString: String) {
        let trimmed = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard trimmed.count == 6, let value = UInt32(trimmed, radix: 16) else { return nil }
        self.init(hex: value)
    }

    static let black = BoardWallpaperColour(hex: 0x000000)
    static let white = BoardWallpaperColour(hex: 0xFFFFFF)

    var color: Color { Color(red: red, green: green, blue: blue) }

    var hex: String {
        String(format: "#%02X%02X%02X",
               Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    /// Straight sRGB mix: `amount` 0 keeps this colour, 1 gives `other`.
    func mixed(toward other: BoardWallpaperColour, amount: Double) -> BoardWallpaperColour {
        let t = min(1, max(0, amount))
        return BoardWallpaperColour(red: red + (other.red - red) * t,
                                    green: green + (other.green - green) * t,
                                    blue: blue + (other.blue - blue) * t)
    }

    /// WCAG relative luminance.
    var relativeLuminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func contrastRatio(to other: BoardWallpaperColour) -> Double {
        let mine = relativeLuminance
        let theirs = other.relativeLuminance
        return (max(mine, theirs) + 0.05) / (min(mine, theirs) + 0.05)
    }
}

// MARK: - Canvas context

/// The scheme and canvas a wallpaper resolves against. `canvas` is the
/// live palette's own colour (never a copy of it), so "None", an unknown
/// name and the accessibility veil are exactly the chosen canvas;
/// `canvasColour` is the same canvas as numbers for tests, pinned to the
/// generated contract by those tests.
struct BoardWallpaperContext: Equatable {
    /// How a built-in canvas flavours the anchors. A downloaded theme
    /// takes the scheme anchors untouched: its canvas is not ours to
    /// second-guess.
    enum Adjustment: Equatable, Sendable { case none, paper, dim, oled }

    let dark: Bool
    let canvas: Color
    let canvasColour: BoardWallpaperColour
    let adjustment: Adjustment

    init(dark: Bool, canvas: Color, canvasColour: BoardWallpaperColour, adjustment: Adjustment) {
        self.dark = dark
        self.canvas = canvas
        self.canvasColour = canvasColour
        self.adjustment = adjustment
    }

    init(selection: ModulaPaletteSelection, scheme: ColorScheme) {
        let dark = scheme == .dark
        let canvas = selection.palette(scheme: scheme).canvas
        if let downloaded = selection.downloaded {
            let tokens = dark ? downloaded.dark : downloaded.light
            self.init(dark: dark, canvas: canvas,
                      canvasColour: BoardWallpaperColour(hexString: tokens.canvas) ?? (dark ? .black : .white),
                      adjustment: .none)
            return
        }
        let colour: BoardWallpaperColour
        let adjustment: Adjustment
        if dark {
            switch selection.dark {
            case .standard: colour = BoardWallpaperColour(hex: 0x16181D); adjustment = .none
            case .dim: colour = BoardWallpaperColour(hex: 0x1D242E); adjustment = .dim
            case .oled: colour = BoardWallpaperColour(hex: 0x000000); adjustment = .oled
            case .midnight: colour = BoardWallpaperColour(hex: 0x0B1220); adjustment = .none
            case .forest: colour = BoardWallpaperColour(hex: 0x0D1712); adjustment = .none
            case .plum: colour = BoardWallpaperColour(hex: 0x191118); adjustment = .none
            }
        } else {
            switch selection.light {
            case .standard: colour = BoardWallpaperColour(hex: 0xF6F8FA); adjustment = .none
            case .paper: colour = BoardWallpaperColour(hex: 0xFAF6EE); adjustment = .paper
            }
        }
        self.init(dark: dark, canvas: canvas, canvasColour: colour, adjustment: adjustment)
    }
}

// MARK: - Resolution

/// Everything one Board wallpaper draws, resolved once.
struct BoardWallpaperResolution: Equatable {
    enum Kind: Equatable {
        case plain
        case spectral
        case mesh(ModulaMeshPalette)
        case nature(NatureWallpaperView.Kind)
    }

    let kind: Kind
    /// The stops text may sit on: the mesh grid, the nature gradient or
    /// the spectral base. Empty for the plain canvas.
    let baseStops: [BoardWallpaperColour]
    /// Spectral blooms only; empty otherwise.
    let blooms: [BoardWallpaperColour]
    /// What the edge blur settles into. Nil for the plain canvas, whose
    /// blur is the canvas itself.
    let edge: BoardWallpaperColour?
    /// Nature readability veil (the chat veil was roughly treble this).
    let veilOpacity: Double
    /// Spectral vignette strength.
    let vignetteOpacity: Double
    /// False only for a stored name this build does not know.
    let isKnown: Bool
}

enum BoardWallpaperPaletteResolver {
    /// The stored names, exactly as they have always been written.
    static let storedIDs: [String] = ["spectral"]
        + ModulaMeshPalette.allCases.map { "mesh.\($0.rawValue)" }
        + NatureWallpaperView.Kind.allCases.map(\.rawValue)
        + ["none"]

    static let natureVeilDark = 0.14
    static let natureVeilLight = 0.08
    /// Reduce Transparency / Increased Contrast canvas veils.
    static let reduceTransparencyVeil = 0.45
    static let increasedContrastVeil = 0.35

    static func resolve(_ name: String, context: BoardWallpaperContext) -> BoardWallpaperResolution {
        if name == "none" {
            return BoardWallpaperResolution(kind: .plain, baseStops: [], blooms: [], edge: nil,
                                            veilOpacity: 0, vignetteOpacity: 0, isKnown: true)
        }
        if name == "spectral" { return spectral(context) }
        if let palette = BoardWallpaper.meshPalette(name) { return mesh(palette, context) }
        if let kind = NatureWallpaperView.Kind(rawValue: name) { return nature(kind, context) }
        // Unknown: the exact canvas, and the stored name stays as it is.
        return BoardWallpaperResolution(kind: .plain, baseStops: [], blooms: [], edge: nil,
                                        veilOpacity: 0, vignetteOpacity: 0, isKnown: false)
    }

    // MARK: Anchors

    /// Deep / Glow / Counter per mesh palette, luminous in both schemes.
    private static func meshAnchors(_ palette: ModulaMeshPalette, dark: Bool)
        -> (deep: BoardWallpaperColour, glow: BoardWallpaperColour, counter: BoardWallpaperColour) {
        func c(_ hex: UInt32) -> BoardWallpaperColour { BoardWallpaperColour(hex: hex) }
        switch (palette, dark) {
        case (.lagoon, true): return (c(0x0B3642), c(0x14707E), c(0x0E5A52))
        case (.lagoon, false): return (c(0xD9F2F0), c(0xAFE3E2), c(0xC7EBD8))
        case (.nebula, true): return (c(0x2A1B57), c(0x4B2E83), c(0x1E2F6B))
        case (.nebula, false): return (c(0xEBE4FF), c(0xD3C2F7), c(0xDDE6FF))
        case (.lava, true): return (c(0x4A1E18), c(0x8A3B22), c(0x6B2436))
        case (.lava, false): return (c(0xFFE8D9), c(0xF8C3A5), c(0xF6D2D8))
        case (.sorbet, true): return (c(0x3D1F4A), c(0x7A3358), c(0x24456E))
        case (.sorbet, false): return (c(0xFFE3EE), c(0xE4D7FF), c(0xD9ECFF))
        case (.midnight, true): return (c(0x14294D), c(0x1E4A73), c(0x26366B))
        case (.midnight, false): return (c(0xE1EAF8), c(0xC3D4EF), c(0xD9E0F2))
        case (.citrus, true): return (c(0x2E3A14), c(0x556B1E), c(0x17504A))
        case (.citrus, false): return (c(0xF3F4CF), c(0xDCE8A8), c(0xD5EEDB))
        }
    }

    private static func natureStops(_ kind: NatureWallpaperView.Kind, dark: Bool) -> [BoardWallpaperColour] {
        func stops(_ hexes: UInt32...) -> [BoardWallpaperColour] { hexes.map(BoardWallpaperColour.init(hex:)) }
        switch (kind, dark) {
        case (.aurora, true): return stops(0x102A44, 0x0E4250, 0x123A3A)
        case (.aurora, false): return stops(0xDCEFF2, 0xCDEBE2, 0xE6E2F8)
        case (.waves, true): return stops(0x0F3355, 0x145678, 0x18708A)
        case (.waves, false): return stops(0xDFF2FB, 0xB9E0F2, 0x9FD0EA)
        case (.forest, true): return stops(0x173324, 0x1E4A30, 0x142E20)
        case (.forest, false): return stops(0xE6F0DC, 0xCBE0C2, 0xB7D3AE)
        case (.rain, true): return stops(0x243447, 0x30465E, 0x1E2C3E)
        case (.rain, false): return stops(0xE2EAF2, 0xC9D6E4, 0xDCE6EF)
        case (.snow, true): return stops(0x24385A, 0x324E75, 0x3C5A80)
        case (.snow, false): return stops(0xEEF4FB, 0xD8E6F5, 0xC7D9EE)
        case (.starry, true): return stops(0x151C42, 0x20295C, 0x2A2A5E)
        case (.starry, false): return stops(0xDDE3F8, 0xD2D8F2, 0xE8DEF2)
        case (.sunset, true): return stops(0x3A2456, 0x7A3550, 0x8F4A38)
        case (.sunset, false): return stops(0xFFE3CF, 0xFBC6AC, 0xF3AFB4)
        case (.fireflies, true): return stops(0x14301F, 0x1B4028, 0x122A1C)
        case (.fireflies, false): return stops(0xE3EFD8, 0xCBE0BC, 0xBBD6B4)
        case (.sakura, true): return stops(0x3B2238, 0x55304A, 0x2E243E)
        case (.sakura, false): return stops(0xFFEAF1, 0xFBD3E1, 0xF2C3D8)
        }
    }

    // MARK: Canvas flavour

    /// Paper warms every light colour a little toward the page.
    private static func papered(_ colours: [BoardWallpaperColour], _ context: BoardWallpaperContext) -> [BoardWallpaperColour] {
        guard context.adjustment == .paper else { return colours }
        let page = BoardWallpaperColour(hex: 0xFAF6EE)
        return colours.map { $0.mixed(toward: page, amount: 0.12) }
    }

    private static func mesh(_ palette: ModulaMeshPalette, _ context: BoardWallpaperContext) -> BoardWallpaperResolution {
        var anchors = meshAnchors(palette, dark: context.dark)
        switch context.adjustment {
        case .dim:
            // Dim is a lifted canvas, so Deep lifts toward Glow with it.
            anchors.deep = anchors.deep.mixed(toward: anchors.glow, amount: 0.10)
        case .oled:
            // Deep (the corner colour) sinks toward true black; Glow is
            // untouched, so the mesh still lights the middle.
            anchors.deep = anchors.deep.mixed(toward: .black, amount: 0.45)
        case .none, .paper:
            break
        }
        let d = anchors.deep
        let g = anchors.glow
        let c = anchors.counter
        let grid = papered([
            d, d.mixed(toward: g, amount: 0.45), d.mixed(toward: c, amount: 0.55),
            d.mixed(toward: c, amount: 0.35), g, g.mixed(toward: c, amount: 0.45),
            d.mixed(toward: g, amount: 0.25), d.mixed(toward: c, amount: 0.40), d,
        ], context)
        return BoardWallpaperResolution(kind: .mesh(palette), baseStops: grid, blooms: [],
                                        edge: grid.first, veilOpacity: 0, vignetteOpacity: 0, isKnown: true)
    }

    private static func nature(_ kind: NatureWallpaperView.Kind, _ context: BoardWallpaperContext) -> BoardWallpaperResolution {
        var stops = natureStops(kind, dark: context.dark)
        switch context.adjustment {
        case .dim:
            stops[0] = stops[0].mixed(toward: stops[1], amount: 0.10)
        case .oled:
            // The edges sink toward true black; the middle keeps its light.
            stops[0] = stops[0].mixed(toward: .black, amount: 0.45)
            stops[2] = stops[2].mixed(toward: .black, amount: 0.45)
        case .none, .paper:
            break
        }
        stops = papered(stops, context)
        return BoardWallpaperResolution(kind: .nature(kind), baseStops: stops, blooms: [],
                                        edge: stops.first,
                                        veilOpacity: context.dark ? natureVeilDark : natureVeilLight,
                                        vignetteOpacity: 0, isKnown: true)
    }

    private static func spectral(_ context: BoardWallpaperContext) -> BoardWallpaperResolution {
        func c(_ hex: UInt32) -> BoardWallpaperColour { BoardWallpaperColour(hex: hex) }
        var base = context.dark ? [c(0x241A4D), c(0x171233)] : [c(0xF1EEFF), c(0xE3DEFF)]
        var blooms = context.dark ? [c(0x6D4BD8), c(0x1E7FA8)] : [c(0xB9A6FF), c(0x9FD2F2)]
        switch context.adjustment {
        case .dim:
            base[1] = base[1].mixed(toward: blooms[0], amount: 0.10)
        case .oled:
            base = base.map { $0.mixed(toward: .black, amount: 0.45) }
        case .none, .paper:
            break
        }
        base = papered(base, context)
        blooms = papered(blooms, context)
        return BoardWallpaperResolution(kind: .spectral, baseStops: base, blooms: blooms,
                                        edge: base.last, veilOpacity: 0,
                                        vignetteOpacity: context.dark ? 0.55 : 0.40, isKnown: true)
    }
}

// MARK: - Picker

struct BoardWallpaperOption: Identifiable, Hashable, Sendable {
    let id: String
    let title: String

    /// Built once: Spectral, the mesh palettes, the nature scenes, then None.
    @MainActor static let all: [BoardWallpaperOption] = {
        var out = [BoardWallpaperOption(id: "spectral", title: "Spectral")]
        out += ModulaMeshPalette.allCases.map { BoardWallpaperOption(id: "mesh.\($0.rawValue)", title: $0.title) }
        out += NatureWallpaperView.Kind.allCases.map {
            BoardWallpaperOption(id: $0.rawValue, title: MessagesWallpaperTheme(rawValue: $0.rawValue)?.title ?? $0.rawValue.capitalized)
        }
        out.append(BoardWallpaperOption(id: "none", title: "None"))
        return out
    }()

    struct Section: Identifiable {
        let title: String
        let options: [BoardWallpaperOption]
        var id: String { title }
    }

    /// Picker sections, in order. Every option is in exactly one.
    @MainActor static let sections: [Section] = {
        let all = BoardWallpaperOption.all
        return [
            Section(title: "Signature", options: all.filter { $0.id == "spectral" }),
            Section(title: "Mesh", options: all.filter { $0.id.hasPrefix("mesh.") }),
            Section(title: "Nature", options: all.filter { NatureWallpaperView.Kind(rawValue: $0.id) != nil }),
            Section(title: "Plain", options: all.filter { $0.id == "none" }),
        ]
    }()
}

struct BoardWallpaperPicker: View {
    let current: String
    var onApply: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrast
    @State private var pending: String?
    /// Light/Dark for the preview and tiles only; nil follows the app.
    /// It changes no setting and is forgotten with the sheet.
    @State private var previewSchemeChoice: String?
    @ScaledMetric(relativeTo: .body) private var tileMinimum: CGFloat = 84
    @ScaledMetric(relativeTo: .body) private var tileHeight: CGFloat = 96

    private var shown: String { pending ?? current }
    private var previewScheme: ColorScheme {
        switch previewSchemeChoice {
        case "light": .light
        case "dark": .dark
        default: systemScheme
        }
    }
    private var increasedContrast: Bool { systemContrast == .increased || inAppContrast == .higherContrast }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    preview
                    ModulaSegmentedControl(
                        segments: [.init(id: "light", title: "Light"), .init(id: "dark", title: "Dark")],
                        selection: Binding(get: { previewScheme == .dark ? "dark" : "light" },
                                           set: { previewSchemeChoice = $0 }),
                        accessibilityLabel: "Preview appearance",
                        identifier: { "board.wallpaper.previewScheme.\($0)" })
                    ForEach(BoardWallpaperOption.sections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.title).font(.headline).accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: tileMinimum), spacing: 12)], spacing: 14) {
                                ForEach(section.options) { option in tile(option) }
                            }
                        }
                    }
                    HStack {
                        // The app-wide effects intensity, where the
                        // wallpaper it governs is chosen.
                        BoardEffectsMenuPicker()
                        Spacer()
                    }
                    .font(.headline)
                    .padding(.top, 4)
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, 24)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    HapticEngine.shared.play(.success)
                    onApply(shown)
                    dismiss()
                } label: {
                    Text(shown == current ? "Keep Wallpaper" : "Set Wallpaper").frame(maxWidth: .infinity)
                }
                .buttonStyle(.modulaPrimary)
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, 8)
                .accessibilityIdentifier("board.wallpaper.apply")
            }
            .navigationTitle("Wallpaper")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    /// The one animated wallpaper in the sheet, with mock glass widgets in
    /// the previewed scheme, so you see how faces read on it.
    private var preview: some View {
        ZStack {
            BoardWallpaper(name: shown, animated: !reduceMotion, schemeOverride: previewScheme, tilt: false)
                .id("\(shown)|\(previewScheme == .dark ? "dark" : "light")")
                .transition(.opacity)
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    mockWidget(symbol: "clock", wide: false)
                    mockWidget(symbol: "sun.max", wide: false)
                }
                mockWidget(symbol: "music.note", wide: true)
            }
            .padding(18)
            .environment(\.colorScheme, previewScheme)
        }
        .frame(height: 250)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
            .strokeBorder(Color.primary.opacity(increasedContrast ? 0.55 : 0.08),
                          lineWidth: increasedContrast ? 2 : 1))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of \(BoardWallpaperOption.all.first { $0.id == shown }?.title ?? shown) wallpaper")
        .accessibilityIdentifier("board.wallpaper.preview")
    }

    private func mockWidget(symbol: String, wide: Bool) -> some View {
        Image(systemName: symbol)
            .font(.title2.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .frame(height: wide ? 64 : 84)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
    }

    /// A faithful still of the real wallpaper — same resolver, same
    /// renderer, no animation and no tilt — never a lookalike gradient.
    private func tile(_ option: BoardWallpaperOption) -> some View {
        let selected = option.id == shown
        return Button {
            HapticEngine.shared.play(.selection)
            pending = option.id
        } label: {
            VStack(spacing: 6) {
                BoardWallpaper(name: option.id, animated: false, schemeOverride: previewScheme, tilt: false)
                    .frame(height: tileHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    // The renderers take no touches of their own; the tile must.
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(selected ? Color.primary
                                          : Color.primary.opacity(increasedContrast ? 0.55 : 0.1),
                                          lineWidth: selected ? 2.5 : (increasedContrast ? 2 : 1))
                            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selected)
                    }
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.callout)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Color.modulaOnPrimary, Color.modulaPrimaryFill)
                                .padding(6)
                                .transition(.identity)
                        }
                    }
                Text(option.title)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if option.id == current {
                    Text("Current").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityLabel(option.id == current ? "\(option.title), current wallpaper" : option.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("board.wallpaper.\(option.id)")
    }
}

/// Round 32: gallery helpers. Category counts are built once (they were refiltered for every chip on
/// every gallery render); "On Board" counts how many of a kind your Board already has.
enum BoardGalleryFacts {
    @MainActor static let categoryCounts: [BoardWidgetCategory: Int] = {
        // The gallery's own list, so a chip never counts a gated widget
        // the list does not offer.
        var counts: [BoardWidgetCategory: Int] = [.all: BoardWidgetKind.galleryOrder.count]
        for kind in BoardWidgetKind.galleryOrder { counts[kind.category, default: 0] += 1 }
        return counts
    }()

    /// A query searches every widget, not the selected category: the
    /// gallery opens on Modula, so a category-scoped search answered
    /// "Clock" with the empty state. No query, the category rules.
    static func kinds(category: BoardWidgetCategory, query: String) -> [BoardWidgetKind] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.isEmpty else {
            return BoardWidgetKind.galleryOrder.filter {
                $0.title.lowercased().contains(q) || $0.blurb.lowercased().contains(q)
            }
        }
        return BoardWidgetKind.galleryOrder.filter { category == .all || $0.category == category }
    }

    static func onBoardCount(_ kind: BoardWidgetKind, in layout: BoardLayout) -> Int {
        layout.pages.reduce(0) { total, page in total + page.widgets.filter { $0.kinds.contains(kind) }.count }
    }
}
