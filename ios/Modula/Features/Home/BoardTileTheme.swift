import SwiftUI

// Tile themes: what replaced Board wallpapers (2026-12-17).
//
// The Board's full-bleed wallpapers are deleted. There is no picture
// behind the tiles any more, on the Board or anywhere else: the
// ambience moved inside the tiles themselves, as a quiet tonal
// gradient drawn from one small global set of themes. The same
// treatment is applied by BoardWidgetChrome (every Board tile, in the
// Board panel, the Home Board section and the gallery) and by Home's
// card sections, so Home feels of a piece without a wallpaper behind
// any of it. Subtle on purpose: two muted hues at whisper opacity,
// angled per tile by seed so neighbours do not line up in stripes.
//
// A person's old wallpaper name is never rewritten and never crashes
// the decode: BoardStore seeds the theme once from the saved name
// (see migrated(fromWallpaper:)) and persists the theme under its own
// key from then on.

enum BoardTileTheme: String, CaseIterable, Identifiable, Sendable {
    case graphite
    case dusk
    case ocean
    case ember
    case forest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .graphite: "Graphite"
        case .dusk: "Dusk"
        case .ocean: "Ocean"
        case .ember: "Ember"
        case .forest: "Forest"
        }
    }

    /// The two hues the tile gradient breathes between, as numbers so
    /// tests can pin them without reading colours back out of SwiftUI.
    var hues: (first: BoardWallpaperColour, second: BoardWallpaperColour) {
        switch self {
        case .graphite: (BoardWallpaperColour(hex: 0x3A3F4A), BoardWallpaperColour(hex: 0x22252C))
        case .dusk: (BoardWallpaperColour(hex: 0x6E579E), BoardWallpaperColour(hex: 0x39518C))
        case .ocean: (BoardWallpaperColour(hex: 0x2E7D8C), BoardWallpaperColour(hex: 0x274B73))
        case .ember: (BoardWallpaperColour(hex: 0xA86438), BoardWallpaperColour(hex: 0x63384C))
        case .forest: (BoardWallpaperColour(hex: 0x4E7A4F), BoardWallpaperColour(hex: 0x2C5A66))
        }
    }

    /// Gradient stop opacities: a whisper, stronger at the seed end.
    /// Dark tiles carry a little more colour because the glass over
    /// them is smoked; light tiles less, because the glass is lifted.
    static func stopOpacities(dark: Bool) -> (first: Double, second: Double) {
        dark ? (0.22, 0.10) : (0.13, 0.06)
    }

    /// The one-way door from the deleted wallpapers: a stored wallpaper
    /// name chooses the tile theme a saved Board starts with. Unknown
    /// and future names land on Graphite, the plain canvas theme --
    /// the same promise the wallpaper resolver always made.
    static func migrated(fromWallpaper name: String) -> BoardTileTheme {
        switch name {
        case "none": return .graphite
        case "spectral": return .dusk
        case "aurora", "starry", "sakura": return .dusk
        case "waves", "rain": return .ocean
        case "forest", "fireflies": return .forest
        case "sunset": return .ember
        case "snow": return .graphite
        default: break
        }
        if name.hasPrefix("mesh.") {
            switch String(name.dropFirst(5)) {
            case "lagoon": return .ocean
            case "nebula", "midnight": return .dusk
            case "lava", "sorbet": return .ember
            case "citrus": return .forest
            default: return .graphite
            }
        }
        return .graphite
    }
}

/// Per-tile variation, as numbers: which diagonal the gradient runs
/// along, hashed from the tile's seed so the same tile always angles
/// the same way and neighbours rarely agree.
enum BoardTileAmbienceMath {
    static let orientationCount = 4

    static func orientationIndex(seed: String) -> Int {
        let hash = seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 997 }
        return hash % orientationCount
    }

    /// The gradient's endpoints for an orientation index, as unit
    /// points in numbers (x, y), so tests never touch UnitPoint.
    static func endpoints(orientation: Int) -> (start: (x: Double, y: Double), end: (x: Double, y: Double)) {
        switch ((orientation % orientationCount) + orientationCount) % orientationCount {
        case 0: return ((0, 0), (1, 1))
        case 1: return ((1, 0), (0, 1))
        case 2: return ((0, 0.25), (1, 0.75))
        default: return ((0.25, 0), (0.75, 1))
        }
    }
}

/// The quiet gradient itself, drawn inside a tile (BoardWidgetChrome
/// clips it to the tile shape) or behind a Home card section. Nothing
/// here ever sits behind a whole page: ambience is a property of
/// tiles, not a wallpaper.
struct BoardTileAmbienceView: View {
    let theme: BoardTileTheme
    let seed: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let hues = theme.hues
        let opacities = BoardTileTheme.stopOpacities(dark: scheme == .dark)
        let points = BoardTileAmbienceMath.endpoints(
            orientation: BoardTileAmbienceMath.orientationIndex(seed: seed))
        LinearGradient(
            colors: [
                hues.first.color.opacity(opacities.first),
                hues.second.color.opacity(opacities.second)
            ],
            startPoint: UnitPoint(x: points.start.x, y: points.start.y),
            endPoint: UnitPoint(x: points.end.x, y: points.end.y))
        .accessibilityHidden(true)
    }
}
