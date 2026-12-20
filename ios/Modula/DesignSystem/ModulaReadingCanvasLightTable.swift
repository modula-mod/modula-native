import CryptoKit
import SwiftUI
import UIKit

// MARK: - Find 475: nested corners that follow their container
//
// One shared rule, stated once so every platform can carry the same tokens
// (Swift here; Kotlin / Svelte / React Native use the identical arithmetic,
// not a second design): a surface inset by `d` from a container of radius
// `R` gets `max(minimum, R - d)`. Concentric is the default, never a
// surprise: far insets would resolve to zero (a square corner nobody
// chose), so a floor keeps a deliberate minimum, and `uniform` is the
// escape hatch when off-centre insets would make corners visibly uneven.
// Radius also never exceeds half the shorter side, so large Dynamic Type
// shrinking a surface cannot produce a capsule by accident.

enum ModulaNestedCorners {
    /// The floor below which a nested surface stops following its container.
    static let minimumRadius: CGFloat = 6

    static func radius(container: CGFloat, inset: CGFloat,
                       minimum: CGFloat = minimumRadius,
                       size: CGSize? = nil) -> CGFloat {
        var value = max(minimum, container - max(0, inset))
        if let size { value = min(value, max(0, min(size.width, size.height) / 2)) }
        return value
    }

    struct CornerInsets: Equatable, Sendable {
        var topLeading: CGFloat; var topTrailing: CGFloat
        var bottomLeading: CGFloat; var bottomTrailing: CGFloat
        init(_ all: CGFloat) { topLeading = all; topTrailing = all; bottomLeading = all; bottomTrailing = all }
        init(topLeading: CGFloat, topTrailing: CGFloat, bottomLeading: CGFloat, bottomTrailing: CGFloat) {
            self.topLeading = topLeading; self.topTrailing = topTrailing
            self.bottomLeading = bottomLeading; self.bottomTrailing = bottomTrailing
        }
    }

    /// Per-corner radii for an off-centre surface. `uniform` collapses to the
    /// smallest corner so the surface reads as one shape, not four.
    static func radii(container: CGFloat, insets: CornerInsets, uniform: Bool = false,
                      minimum: CGFloat = minimumRadius) -> RectangleCornerRadii {
        let tl = radius(container: container, inset: insets.topLeading, minimum: minimum)
        let tr = radius(container: container, inset: insets.topTrailing, minimum: minimum)
        let bl = radius(container: container, inset: insets.bottomLeading, minimum: minimum)
        let br = radius(container: container, inset: insets.bottomTrailing, minimum: minimum)
        if uniform {
            let one = min(tl, tr, bl, br)
            return RectangleCornerRadii(topLeading: one, bottomLeading: one, bottomTrailing: one, topTrailing: one)
        }
        return RectangleCornerRadii(topLeading: tl, bottomLeading: bl, bottomTrailing: br, topTrailing: tr)
    }
}

private struct ModulaContainerRadiusKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }

extension EnvironmentValues {
    /// Radius of the surface this view sits inside, published by containers
    /// such as `ModulaCard`. Nil means "no rounded container": nested
    /// surfaces then keep their own fallback instead of inventing one.
    var modulaContainerCornerRadius: CGFloat? {
        get { self[ModulaContainerRadiusKey.self] }
        set { self[ModulaContainerRadiusKey.self] = newValue }
    }
}

private struct ModulaNestedSurface: ViewModifier {
    let inset: CGFloat
    let fallback: CGFloat
    @Environment(\.modulaContainerCornerRadius) private var container
    func body(content: Content) -> some View {
        let radius = container.map { ModulaNestedCorners.radius(container: $0, inset: inset) } ?? fallback
        content
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .environment(\.modulaContainerCornerRadius, radius)
    }
}

extension View {
    /// Find 475: clip to the concentric radius for `inset` inside the
    /// current container, and publish that radius to anything nested deeper.
    func modulaNestedSurface(inset: CGFloat, fallback: CGFloat = 12) -> some View {
        modifier(ModulaNestedSurface(inset: inset, fallback: fallback))
    }
}

// MARK: - Find 479: alignment snaps, visible first, feedback by input
//
// The guide is the interface; the tick is a courtesy. A tick fires once per
// newly entered alignment set, never per drag event, and only through an
// input that can actually feel it: direct touch on a phone gets one light
// impact through the one gated HapticEngine; a Pencil/trackpad canvas
// needs UIKit's canvas alignment feedback attached to a real canvas view,
// which the SwiftUI Board drag does not have, so that path is named here
// and deliberately NOT claimed. Unknown input (iPad SwiftUI drags do not
// say whether a finger or a Pencil is down) stays visible-only.
// Simulator proof is insufficient for any of this: the physical-device
// matrix (iPhone touch, iPad touch, Pencil Pro, trackpad) is still owed
// and no cell of it is marked tested by this code.

enum ModulaSnapInput: String, Sendable { case directTouch, pencilOrTrackpad, unknown, keyboard }

enum ModulaSnapFeedback: String, Sendable { case lightImpact, canvasAlignmentNeedsUIKitCanvas, visibleOnly }

struct ModulaAlignment: Hashable, Sendable {
    enum Axis: String, Sendable { case vertical, horizontal }
    var axis: Axis
    /// Guide position in the drag coordinate space.
    var position: CGFloat
    /// Which edges met, e.g. "leading" / "centre" / "trailing".
    var edge: String
}

enum ModulaSnapGuides {
    static let threshold: CGFloat = 6

    static func feedback(for input: ModulaSnapInput) -> ModulaSnapFeedback {
        switch input {
        case .directTouch: .lightImpact
        case .pencilOrTrackpad: .canvasAlignmentNeedsUIKitCanvas
        case .unknown, .keyboard: .visibleOnly
        }
    }

    /// Alignments between the dragged frame and its neighbours: edges and
    /// centres within `threshold`. Pure, so it is tested without a device.
    static func alignments(dragged: CGRect, others: [CGRect],
                           threshold: CGFloat = threshold) -> [ModulaAlignment] {
        let xs: [(String, CGFloat)] = [("leading", dragged.minX), ("centre", dragged.midX), ("trailing", dragged.maxX)]
        let ys: [(String, CGFloat)] = [("top", dragged.minY), ("centre", dragged.midY), ("bottom", dragged.maxY)]
        var found: [ModulaAlignment] = []
        for other in others {
            for (edge, value) in xs {
                for target in [other.minX, other.midX, other.maxX] where abs(value - target) <= threshold {
                    found.append(ModulaAlignment(axis: .vertical, position: target, edge: edge))
                }
            }
            for (edge, value) in ys {
                for target in [other.minY, other.midY, other.maxY] where abs(value - target) <= threshold {
                    found.append(ModulaAlignment(axis: .horizontal, position: target, edge: edge))
                }
            }
        }
        // One guide per axis+position, stable order.
        var seen = Set<String>(); var out: [ModulaAlignment] = []
        for item in found.sorted(by: { ($0.axis.rawValue, $0.position, $0.edge) < ($1.axis.rawValue, $1.position, $1.edge) }) {
            let key = "\(item.axis.rawValue)|\(item.position)"
            if seen.insert(key).inserted { out.append(item) }
        }
        return out
    }

    /// One tick per newly entered set: staying aligned, or sliding along
    /// the same guide, never re-ticks; leaving and returning does.
    static func shouldTick(previous: Set<ModulaAlignment>, current: Set<ModulaAlignment>) -> Bool {
        // Guide identity is axis+position only: the same guide meeting a
        // differently labelled edge is still the same guide, never a
        // second tick.
        let identity = { (guide: ModulaAlignment) in "\(guide.axis.rawValue)|\(guide.position)" }
        let currentIDs = Set(current.map(identity))
        return !currentIDs.isEmpty && !currentIDs.isSubset(of: Set(previous.map(identity)))
    }
}

/// The visible guides: a solid accent hairline across the board, so
/// alignment is seen in position, not inferred from a tick.
struct ModulaSnapGuideOverlay: View {
    let alignments: [ModulaAlignment]
    let bounds: CGSize
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(alignments.enumerated()), id: \.offset) { _, guide in
                if guide.axis == .vertical {
                    Rectangle().fill(Color.accentColor)
                        .frame(width: 1.5, height: bounds.height)
                        .offset(x: guide.position - 0.75)
                } else {
                    Rectangle().fill(Color.accentColor)
                        .frame(width: bounds.width, height: 1.5)
                        .offset(y: guide.position - 0.75)
                }
            }
        }
        .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Find 470: named reusable reading views + exact reader return
//
// The browser Reader already existed (themes, fonts, size, on-device
// Listen). The gaps built here: a reading view can be named, saved,
// re-applied, renamed by saving over its name, and deleted; line spacing
// joins the saved shape; spoken words are highlighted in place (call site);
// and leaving Reader returns to the exact scroll point. Appearance only:
// a named view names no site, so it lives with the other Reader settings
// and Clear browsing data removes it. Positions are the opposite: keyed by
// a hash of the page, held in memory for the session, written to disk only
// while Keep browsing data is on, and wiped with retained browsing data
// and on account change. Nothing here sends text anywhere: speech is the
// device's own synthesiser, so encrypted content is never routed to a
// server by this path (and this Reader only ever holds a web page the
// person opened, never a decrypted chat or note).

struct ModulaNamedReadingView: Codable, Equatable, Identifiable, Sendable {
    var name: String
    var theme: String
    var font: String
    var sizeStep: Double
    var lineSpacing: Double
    var id: String { name.lowercased() }
}

enum ModulaReadingViewStore {
    static let key = "browser.reader.namedViews.v1"
    static let spacingKey = "browser.reader.lineSpacing"
    static let capacity = 24

    static func cleanedName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(48))
    }

    /// Save-over is rename/replace by name (case-insensitive), newest first.
    static func updated(_ views: [ModulaNamedReadingView], saving view: ModulaNamedReadingView) -> [ModulaNamedReadingView] {
        Array(([view] + views.filter { $0.id != view.id }).prefix(capacity))
    }

    static func load(_ defaults: UserDefaults = .standard) -> [ModulaNamedReadingView] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([ModulaNamedReadingView].self, from: data)) ?? []
    }

    static func save(_ view: ModulaNamedReadingView, _ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(updated(load(defaults), saving: view)), forKey: key)
    }

    static func delete(name: String, _ defaults: UserDefaults = .standard) {
        let rest = load(defaults).filter { $0.id != name.lowercased() }
        defaults.set(try? JSONEncoder().encode(rest), forKey: key)
    }
}

@MainActor
enum ModulaReaderExactPosition {
    static let key = "browser.reader.positions.v1"
    static let capacity = 60
    private static var session: [String: Double] = [:]

    /// A hash, never the address: the stored value cannot be read back as
    /// a list of pages.
    static func pageID(_ url: URL) -> String? {
        // External web pages only, hashed or not: a reserved flow
        // read in Reader leaves no position behind, in the session
        // or on disk.
        guard ModulaIncomingLink.isExternalWeb(url),
              let page = ModulaBrowserReadingPosition.pageKey(url) else { return nil }
        return SHA256.hash(data: Data(page.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func offset(for url: URL, _ defaults: UserDefaults = .standard) -> Double? {
        guard let id = pageID(url) else { return nil }
        if let value = session[id] { return value }
        guard ModulaBrowserRetention.isEnabled(defaults) else { return nil }
        return (defaults.dictionary(forKey: key) as? [String: Double])?[id]
    }

    static func save(_ offset: Double, for url: URL, _ defaults: UserDefaults = .standard) {
        guard let id = pageID(url), offset.isFinite else { return }
        session[id] = max(0, offset)
        guard ModulaBrowserRetention.isEnabled(defaults) else { return }
        var all = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        all[id] = max(0, offset)
        while all.count > capacity, let drop = all.keys.first(where: { $0 != id }) { all[drop] = nil }
        defaults.set(all, forKey: key)
    }

    static func clearAll(_ defaults: UserDefaults = .standard) {
        session = [:]
        defaults.removeObject(forKey: key)
    }
}

/// Spoken-word highlight as data: the synthesiser reports an NSRange in the
/// utterance string; this turns it into an attributed run, clamped, so a
/// stale range can never crash or highlight the wrong text.
enum ModulaSpokenHighlight {
    static func attributed(_ text: String, range: NSRange?) -> AttributedString {
        var result = AttributedString(text)
        guard let range, range.length > 0,
              let swift = Range(range, in: text) else { return result }
        let lower = AttributedString.Index(swift.lowerBound, within: result)
        let upper = AttributedString.Index(swift.upperBound, within: result)
        guard let lower, let upper, lower < upper else { return result }
        result[lower..<upper].backgroundColor = Color.accentColor.opacity(0.28)
        result[lower..<upper].underlineStyle = .single
        return result
    }
}

// MARK: - Find 483: light table
//
// Compare two photos with one pair of hands: one zoom and one pan drive
// both panes, blink flips between them full-size, and the pair walks the
// gallery adjacently. The keeper is a mark and nothing else — there is no
// delete in this view at all, so nothing can be removed without a separate
// review elsewhere. Only real facts are shown: titles, captions and the
// decoded pixel sizes once an image has actually loaded; different aspect
// ratios are called out because synchronised pan cannot mean the same
// crop on both.

enum ModulaLightTableMath {
    /// Adjacent pair starting at `index`, clamped so the last photo pairs
    /// with the one before it instead of wrapping silently.
    static func pair(count: Int, index: Int) -> (Int, Int)? {
        guard count >= 2 else { return nil }
        let first = min(max(0, index), count - 2)
        return (first, first + 1)
    }

    static func clampZoom(_ zoom: CGFloat) -> CGFloat { min(max(zoom, 1), 5) }

    /// Pan stays inside the zoomed image; at 1x there is nowhere to pan.
    static func clampPan(_ pan: CGSize, zoom: CGFloat, pane: CGSize) -> CGSize {
        guard zoom > 1 else { return .zero }
        let x = pane.width * (zoom - 1) / 2, y = pane.height * (zoom - 1) / 2
        return CGSize(width: min(max(pan.width, -x), x), height: min(max(pan.height, -y), y))
    }

    /// One button step (a quarter pane) for the pan controls, clamped
    /// through the same clampPan as the drag, so buttons and gesture can
    /// never reach different crops. At 1x this is always zero.
    static func steppedPan(_ pan: CGSize, x: CGFloat, y: CGFloat, zoom: CGFloat, pane: CGSize) -> CGSize {
        clampPan(CGSize(width: pan.width + x * pane.width / 4,
                        height: pan.height + y * pane.height / 4),
                 zoom: zoom, pane: pane)
    }

    /// Find 608: the photo area inside a pane (the title row below it
    /// is not photo), and a pinch start in the two-pane row mapped
    /// back into the one pane it began in. Both panes share one zoom
    /// and pan, so the anchor is a pane point, whichever photo the
    /// fingers were on; a start in the gap or the title row is
    /// clamped to the photo's edge rather than solved outside it.
    static func imageSize(pane: CGSize) -> CGSize {
        CGSize(width: pane.width, height: max(0, pane.height - 44))
    }

    static func anchor(location: CGPoint, pane: CGSize, blinking: Bool,
                       spacing: CGFloat) -> CGPoint {
        let size = imageSize(pane: pane)
        var x = location.x
        if !blinking, x > pane.width { x -= pane.width + spacing }
        return CGPoint(x: min(max(x, 0), size.width),
                       y: min(max(location.y, 0), size.height))
    }

    static func aspectsDiffer(_ a: CGSize?, _ b: CGSize?) -> Bool {
        guard let a, let b, a.height > 0, b.height > 0 else { return false }
        return abs(a.width / a.height - b.width / b.height) > 0.02
    }
}

struct ModulaLightTableView: View {
    let items: [ModulaMediaViewerItem]
    var onClose: () -> Void
    @State private var index: Int
    @State private var zoom: CGFloat = 1
    @State private var settledZoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var settledPan: CGSize = .zero
    /// Find 608: the shared transform committed before the current
    /// pinch, as in the viewer.
    @State private var pinchBase: ModulaAnchoredZoom.Transform?
    @State private var blinking = false
    @State private var blinkShowsSecond = false
    /// A mark for this comparison only. Deliberately not persisted and
    /// never a delete: the gallery itself owns any removal, with review.
    @State private var keeperID: String?
    @State private var pixelSizes: [String: CGSize] = [:]
    /// Last laid-out pane size, so the pan/zoom buttons below the
    /// GeometryReader clamp against the real pane.
    @State private var currentPane: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(items: [ModulaMediaViewerItem], startIndex: Int, onClose: @escaping () -> Void) {
        self.items = items
        self.onClose = onClose
        _index = State(initialValue: ModulaLightTableMath.pair(count: items.count, index: startIndex)?.0 ?? 0)
    }

    private var pair: (ModulaMediaViewerItem, ModulaMediaViewerItem)? {
        guard let (a, b) = ModulaLightTableMath.pair(count: items.count, index: index) else { return nil }
        return (items[a], items[b])
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let (first, second) = pair {
                VStack(spacing: ModulaSpacing.sm) {
                    header(first, second)
                    GeometryReader { geo in
                        let pane = CGSize(width: blinking ? geo.size.width : (geo.size.width - ModulaSpacing.sm) / 2,
                                          height: geo.size.height)
                        HStack(spacing: ModulaSpacing.sm) {
                            if blinking {
                                paneView(blinkShowsSecond ? second : first, pane: pane)
                            } else {
                                paneView(first, pane: pane)
                                paneView(second, pane: pane)
                            }
                        }
                        .gesture(magnify(pane: pane))
                        .simultaneousGesture(drag(pane: pane))
                        .onChange(of: pane, initial: true) { _, newPane in
                            currentPane = newPane
                            // The pane shrinks coming back from blink to
                            // side by side (and on rotation): a pan that
                            // was legal full-size is re-clamped, never
                            // left showing past the edge.
                            pan = ModulaLightTableMath.clampPan(pan, zoom: zoom, pane: newPane)
                            settledPan = pan
                        }
                    }
                    differences(first, second)
                    controls(first, second)
                }
                .padding(ModulaSpacing.md)
            } else {
                ContentUnavailableView("Nothing to compare", systemImage: "photo.on.rectangle",
                                       description: Text("Comparing needs at least two photos."))
                    .foregroundStyle(.white)
            }
        }
        .accessibilityIdentifier("media.lightTable")
    }

    private func header(_ first: ModulaMediaViewerItem, _ second: ModulaMediaViewerItem) -> some View {
        HStack {
            ModulaCloseButton(title: "Close comparison", size: ModulaLayout.minimumTouch, action: onClose)
            Spacer()
            Text("Compare \(index + 1) and \(index + 2) of \(items.count)")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Spacer()
            Color.clear.frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                .accessibilityHidden(true)
        }
    }

    private func paneView(_ item: ModulaMediaViewerItem, pane: CGSize) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Color.white.opacity(0.06)
                image(item)
                    .scaleEffect(zoom)
                    .offset(pan)
            }
            .frame(width: pane.width, height: max(0, pane.height - 44))
            .environment(\.modulaContainerCornerRadius, ModulaRadius.large)
            .modulaNestedSurface(inset: 0, fallback: ModulaRadius.large)
            HStack(spacing: 6) {
                Text(item.title).font(.caption).foregroundStyle(.white).lineLimit(1)
                if keeperID == item.id {
                    Label("Keeper", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(.green)
                }
                Spacer()
                Button(keeperID == item.id ? "Unmark" : "Keeper") {
                    keeperID = keeperID == item.id ? nil : item.id
                    HapticEngine.shared.play(.selection)
                }
                .font(.caption.weight(.semibold))
                .frame(minWidth: ModulaLayout.minimumTouch, minHeight: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
                .accessibilityHint("Marks this photo only. Nothing is deleted here.")
            }
        }
        .frame(width: pane.width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.accessibilityDescription)
    }

    @ViewBuilder private func image(_ item: ModulaMediaViewerItem) -> some View {
        switch item.source {
        case .remote(let url):
            ModulaRemoteImage(url: url, cacheKey: "viewer:\(item.id)", maximumPixelSize: 1_600) { phase in
                switch phase {
                case .success(let ui):
                    Image(uiImage: ui).resizable().scaledToFit()
                        .onAppear {
                            if let cg = ui.cgImage {
                                pixelSizes[item.id] = CGSize(width: cg.width, height: cg.height)
                            }
                        }
                case .loading: ProgressView().tint(.white)
                case .failure: Label("Photo unavailable", systemImage: "photo").foregroundStyle(.white.opacity(0.7))
                }
            }
        case .asset(let name):
            Image(name).resizable().scaledToFit()
        default:
            Label("Not a photo", systemImage: "photo").foregroundStyle(.white.opacity(0.7))
        }
    }

    @ViewBuilder private func differences(_ first: ModulaMediaViewerItem, _ second: ModulaMediaViewerItem) -> some View {
        let a = pixelSizes[first.id], b = pixelSizes[second.id]
        VStack(alignment: .leading, spacing: 2) {
            if let a, let b {
                Text("\(Int(a.width)) × \(Int(a.height))  ·  \(Int(b.width)) × \(Int(b.height)) pixels as loaded")
                if ModulaLightTableMath.aspectsDiffer(a, b) {
                    Text("Different shapes, so the shared pan is not the same crop on both.")
                }
            } else {
                Text("Sizes appear once both photos have loaded.")
            }
            if let keeperID, keeperID == first.id || keeperID == second.id {
                Text("Keeper is a mark in this comparison only. Deleting anything happens elsewhere, with its own review.")
            }
        }
        .font(.caption).foregroundStyle(.white.opacity(0.8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // Rows, never one crowded line: each button carries its own 44pt
    // minimum target, and the text buttons stack at accessibility
    // Dynamic Type instead of overflowing.
    private func controls(_ first: ModulaMediaViewerItem, _ second: ModulaMediaViewerItem) -> some View {
        VStack(spacing: ModulaSpacing.sm) {
            HStack(spacing: ModulaSpacing.sm) {
                controlButton("chevron.left", label: "Previous pair", disabled: index == 0) { move(-1) }
                controlButton("chevron.right", label: "Next pair", disabled: index >= items.count - 2) { move(1) }
                Spacer(minLength: 0)
                // Gesture alternatives: every gesture has a button.
                controlButton("minus.magnifyingglass", label: "Zoom both out", disabled: zoom <= 1) { setZoom(zoom / 1.5) }
                controlButton("plus.magnifyingglass", label: "Zoom both in", disabled: zoom >= 5) { setZoom(zoom * 1.5) }
                controlButton("arrow.counterclockwise", label: "Reset zoom and pan") { reset() }
            }
            if zoom > 1 {
                // The drag alternative: once zoomed, VoiceOver and switch
                // users move the shared crop a quarter pane at a time,
                // clamped exactly as the drag is.
                HStack(spacing: ModulaSpacing.sm) {
                    controlButton("arrow.left", label: "Pan both photos left") { stepPan(x: -1, y: 0) }
                    controlButton("arrow.up", label: "Pan both photos up") { stepPan(x: 0, y: -1) }
                    controlButton("arrow.down", label: "Pan both photos down") { stepPan(x: 0, y: 1) }
                    controlButton("arrow.right", label: "Pan both photos right") { stepPan(x: 1, y: 0) }
                }
                .frame(maxWidth: .infinity)
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: ModulaSpacing.sm) { blinkButtons }
            } else {
                HStack(spacing: ModulaSpacing.sm) { Spacer(minLength: 0); blinkButtons }
            }
        }
        .foregroundStyle(.white)
    }

    private func controlButton(_ systemName: String, label: String, disabled: Bool = false,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .frame(minWidth: ModulaLayout.minimumTouch, minHeight: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
        }
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    @ViewBuilder private var blinkButtons: some View {
        Button {
            if blinking { blinkShowsSecond.toggle() } else { blinking = true; blinkShowsSecond = false }
            HapticEngine.shared.play(.selection)
        } label: {
            Text(blinking ? (blinkShowsSecond ? "Show first" : "Show second") : "Blink")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, ModulaSpacing.md)
                .frame(minWidth: ModulaLayout.minimumTouch, minHeight: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
        }
        if blinking {
            Button { blinking = false } label: {
                Text("Side by side")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, ModulaSpacing.md)
                    .frame(minWidth: ModulaLayout.minimumTouch, minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
            }
        }
    }

    private func move(_ delta: Int) {
        index = ModulaLightTableMath.pair(count: items.count, index: index + delta)?.0 ?? index
        // The keeper belongs to its pair: walking to a pair that does not
        // contain it clears the mark instead of noting a photo not shown.
        if let keeperID, let pair, keeperID != pair.0.id, keeperID != pair.1.id { self.keeperID = nil }
        reset()
        HapticEngine.shared.play(.selection)
    }

    private func setZoom(_ value: CGFloat) {
        let next = ModulaLightTableMath.clampZoom(value)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            zoom = next; settledZoom = next
            // Zero at 1x, and a zoom-out cannot leave the pan past the
            // smaller zoomed edge either.
            pan = ModulaLightTableMath.clampPan(pan, zoom: next, pane: currentPane)
            settledPan = pan
        }
    }

    private func stepPan(x: CGFloat, y: CGFloat) {
        guard zoom > 1, currentPane.width > 0 else { return }
        let next = ModulaLightTableMath.steppedPan(pan, x: x, y: y, zoom: zoom, pane: currentPane)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            pan = next; settledPan = next
        }
    }

    private func reset() { zoom = 1; settledZoom = 1; pan = .zero; settledPan = .zero }

    private func magnify(pane: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                // Find 608: anchored in the pane the fingers began in,
                // from the committed transform, clamped before the
                // translation. Centre scaling with the old shared pan
                // jumped on every pinch after the first.
                let base = pinchBase
                    ?? ModulaAnchoredZoom.Transform(scale: settledZoom, offset: settledPan)
                pinchBase = base
                let next = ModulaAnchoredZoom.pinch(
                    base: base, magnification: value.magnification,
                    anchor: ModulaLightTableMath.anchor(
                        location: value.startLocation, pane: pane,
                        blinking: blinking, spacing: ModulaSpacing.sm),
                    size: ModulaLightTableMath.imageSize(pane: pane),
                    maximum: 5)
                zoom = next.scale
                pan = next.offset
            }
            .onEnded { _ in settledZoom = zoom; settledPan = pan; pinchBase = nil }
    }

    private func drag(pane: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                // Find 608: the pinch owns the shared transform while
                // it runs; the drag does not write the same pan.
                guard zoom > 1, pinchBase == nil else { return }
                pan = ModulaLightTableMath.clampPan(
                    CGSize(width: settledPan.width + value.translation.width,
                           height: settledPan.height + value.translation.height),
                    zoom: zoom, pane: pane)
            }
            .onEnded { _ in settledPan = pan }
    }
}
