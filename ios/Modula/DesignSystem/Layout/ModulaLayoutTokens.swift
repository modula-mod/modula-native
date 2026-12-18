import SwiftUI

// MARK: - Round 7: one shared spacing / radius / grid token set
//
// The contract tokens (`ModulaSpacing`, `ModulaRadius`, `ModulaLayout`) are generated from
// packages/design-contracts. These extensions add the *semantic* names the app was missing, so
// screens stop picking their own magic numbers (an audit found 18, 20, 22, 24, 26 and 28 pt card
// corners side by side, and 2/3/8/10/12/14 pt grid gutters). Prefer these names in new code.

extension ModulaRadius {
    /// Chips, pills, small thumbnails, text fields inside cards.
    static let control: CGFloat = 12
    /// Grid tiles, icon tiles, media thumbnails in lists.
    static let tile: CGFloat = 14
    /// Post images in feed cards, post detail and multi-image grids:
    /// one shared value so a post picture rounds the same everywhere
    /// (Andrei, 2026-12-18: "just a little, little bit of border
    /// radius, a little").
    static let postMedia: CGFloat = 10
    /// The standard content card: glass cards, grouped rows, post cards.
    static let card: CGFloat = 18
    /// Large panels: sheet sections, hero cards, composer panels.
    static let panel: CGFloat = 22

    /// Concentric corners: a shape inset `inset` points inside a container with corner `outer`
    /// should use `outer - inset` so both curves share a centre (never below `minimum`).
    static func concentric(outer: CGFloat, inset: CGFloat, minimum: CGFloat = 4) -> CGFloat {
        max(outer - inset, minimum)
    }
}

extension ModulaSpacing {
    /// Gap between cards in a card grid or carousel (Discover topics, modules, Moliboo, Board).
    static let gutter: CGFloat = 12
    /// Gap between photo/video tiles in an edge-to-edge media grid (profile, saved, collections).
    static let mediaGutter: CGFloat = 2
    /// Vertical gap between major sections on a scrolling screen.
    static let section: CGFloat = 24
    /// Horizontal padding inside sheets (matches the content inset of full screens' cards).
    static let sheet: CGFloat = 20
}

extension ModulaLayout {
    /// Text-heavy content never runs wider than this (iPad, landscape Pro Max); centred instead.
    static let readableWidth: CGFloat = 680
    /// Minimum height of a tappable list row (matches `listRowMinHeight`, as CGFloat).
    static let rowHeight: CGFloat = 48
    /// Edge of the rounded icon tile at the start of a settings-style row.
    static let iconTile: CGFloat = 30
    /// Gap between that icon tile and the row title.
    static let iconRowSpacing: CGFloat = 12
    /// Minimum height of a row that starts with an icon tile (Settings, Appearance, Privacy…).
    static let iconRowHeight: CGFloat = 52
    /// Leading inset of row text when a row has an icon tile (tile + spacing), so separators start
    /// exactly under the titles across Settings, Activity and the inbox.
    static let iconRowTextInset: CGFloat = iconTile + iconRowSpacing
}

// MARK: - Even grids

/// How big media tiles are in grids (profile media, saved, collections). Stored per device.
enum ModulaGridSize: String, CaseIterable, Identifiable, Sendable {
    case large, standard, compact
    var id: String { rawValue }
    static let storageKey = "layout.mediaGrid.size"
    var title: String {
        switch self {
        case .large: "Large"
        case .standard: "Standard"
        case .compact: "Compact"
        }
    }
    /// Target tile edge on a phone; columns are derived from the real width so tiles stay square
    /// and gutters equal on every width (mini → Pro Max → iPad → landscape).
    var targetTile: CGFloat {
        switch self {
        case .large: 180
        case .standard: 128
        case .compact: 96
        }
    }
}

enum ModulaGrid {
    /// Column count for an edge-to-edge square media grid. Phones get 3 at Standard (the familiar
    /// layout), bigger widths get more columns rather than giant tiles. Accessibility text sizes
    /// drop a column so overlays (likes, badges) stay legible.
    static func mediaColumns(width: CGFloat, size: ModulaGridSize = .standard, accessibilitySize: Bool = false) -> Int {
        guard width > 0 else { return 3 }
        let raw = Int(((width + ModulaSpacing.mediaGutter) / (size.targetTile + ModulaSpacing.mediaGutter)).rounded())
        var count = min(max(raw, 2), 8)
        if accessibilitySize { count = max(2, count - 1) }
        return count
    }

    /// Column count for a card grid with a minimum card width (Discover topics, module tiles).
    static func cardColumns(width: CGFloat, minimumCard: CGFloat, accessibilitySize: Bool = false, maximum: Int = 4) -> Int {
        guard width > 0 else { return accessibilitySize ? 1 : 2 }
        if accessibilitySize { return width >= 2 * minimumCard * 1.4 + ModulaSpacing.gutter ? 2 : 1 }
        let fit = Int((width + ModulaSpacing.gutter) / (minimumCard + ModulaSpacing.gutter))
        return min(max(fit, 1), maximum)
    }

    /// `count` equal flexible columns separated by `spacing`: the only way grids are built, so
    /// gutters are identical horizontally and vertically.
    static func columns(_ count: Int, spacing: CGFloat) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: spacing), count: max(count, 1))
    }

    /// Exact square tile edge for `count` columns in `width` with `spacing` gutters.
    static func tileEdge(width: CGFloat, columns count: Int, spacing: CGFloat) -> CGFloat {
        let n = CGFloat(max(count, 1))
        return max(0, (width - spacing * (n - 1)) / n)
    }
}

// MARK: - Spatial diagram options (X find 466)

/// One tappable diagram for a setting the app really applies. The
/// count is never decorative: it comes from the same `ModulaGrid`
/// calculation the media grid itself uses at this width and Dynamic
/// Type size, so the diagram shows the arrangement that choosing it
/// produces here. There is deliberately no option for a layout the
/// app cannot apply (the Board, for example, is a fixed four-column
/// pack, so it gets no column diagram).
struct MediaGridDiagramOption: Equatable, Identifiable, Sendable {
    let size: ModulaGridSize
    let columns: Int
    var id: String { size.id }
    /// The number in words beside the diagram, so the choice never
    /// depends on counting tiles or on colour alone.
    var countText: String { columns == 1 ? "1 column" : "\(columns) columns" }
    var accessibilityLabel: String { "\(size.title), \(countText) at this width" }

    /// Every real media-grid size at `width`. Empty until a real
    /// width is measured: `mediaColumns(width: 0)` falls back to
    /// three for every size, and drawing that would show diagrams
    /// that do not match any result.
    static func options(width: CGFloat, accessibilitySize: Bool = false) -> [MediaGridDiagramOption] {
        guard width > 0 else { return [] }
        return ModulaGridSize.allCases.map {
            MediaGridDiagramOption(
                size: $0,
                columns: ModulaGrid.mediaColumns(width: width, size: $0,
                                                 accessibilitySize: accessibilitySize))
        }
    }
}

// MARK: - Readable width

/// Settings › Appearance › "Centre Wide Layouts" (on by default).
enum ModulaReadableWidthPreference {
    static let storageKey = "layout.readableWidth.enabled"
}

private struct ModulaReadableWidth: ViewModifier {
    var maxWidth: CGFloat
    @AppStorage(ModulaReadableWidthPreference.storageKey) private var enabled = true
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: enabled ? maxWidth : .infinity)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    /// Centres the content and caps it at the readable width (no effect on phones in portrait).
    func modulaReadableWidth(_ maxWidth: CGFloat = ModulaLayout.readableWidth) -> some View {
        modifier(ModulaReadableWidth(maxWidth: maxWidth))
    }

    /// Reports the view's width (rounded to whole points, so tiny layout jitter doesn't re-render).
    func modulaMeasureWidth(_ width: Binding<CGFloat>) -> some View {
        onGeometryChange(for: CGFloat.self) { proxy in proxy.size.width.rounded() } action: { value in
            if abs(width.wrappedValue - value) >= 1 { width.wrappedValue = value }
        }
    }
}
