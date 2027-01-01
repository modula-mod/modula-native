import SwiftUI
import UIKit

struct ModulaTabItem<ID: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    let id: ID
    var title: String
    var systemImage: String?
    var badgeCount: Int?
    var showsNotificationDot = false
    var isEnabled = true
}

struct ModulaTabSelection<ID: Hashable & Sendable>: Equatable, Sendable {
    private(set) var selectedID: ID

    init(_ selectedID: ID) { self.selectedID = selectedID }

    @discardableResult
    mutating func select(_ id: ID, available: Set<ID>) -> Bool {
        guard available.contains(id), id != selectedID else { return false }
        selectedID = id
        return true
    }
}

enum ModulaTabLayout: String, CaseIterable, Sendable {
    case intrinsic
    case equalWidth
    case scrollable
}

struct ModulaTabBadge: View {
    var count: Int?
    var showsNotificationDot = false
    var selected = false

    var body: some View {
        Group {
            if let count, count > 0 {
                ModulaUnreadIndicator(count: count, tone: selected ? .accent : .muted)
                    .scaleEffect(0.82)
            } else if showsNotificationDot {
                ModulaNotificationDot(tone: selected ? .accent : .muted, size: 7)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The identity shelf's exact measures, in the shared tab home so
/// Home's row (Andrei, 2026-12-16: "make the home the same like on
/// profile") and the plain actions beside it read one set of
/// numbers instead of restating them: 18 pt between words, a 48 pt
/// row, a 3.5 pt underline, 12 pt from the tabs to the trailing
/// actions, 4 pt between those actions, 6 pt of air inside a plain
/// action, and the 0.5 pt hairline at 12% primary under the bar.
enum ModulaQuietTextTabMetrics {
    static let tabSpacing: CGFloat = 18
    static let minimumHeight: CGFloat = 48
    static let underlineHeight: CGFloat = 3.5
    static let rowSpacing: CGFloat = 12
    static let actionSpacing: CGFloat = 4
    static let actionContentSpacing: CGFloat = 3
    static let actionHorizontalPadding: CGFloat = 6
    static let hairlineHeight: CGFloat = 0.5
    static let hairlineOpacity = 0.12
    /// The travelling underline's spring: quick, with only a
    /// whisper of overshoot, so the capsule slides and stretches
    /// between words the way X's top tabs do and settles without
    /// wobbling.
    static let indicatorSpringResponse: Double = 0.36
    static let indicatorSpringDamping: Double = 0.8
    /// How far a pressed word dips, on a short spring.
    static let pressedScale: CGFloat = 0.94

    /// Whether the underline travels between words. Under Reduce
    /// Motion (the system setting or modula's extra reduction) it
    /// lands on the new word at once instead.
    static func indicatorTravels(reduceMotion: Bool) -> Bool { !reduceMotion }

    static var indicatorAnimation: Animation {
        .spring(response: indicatorSpringResponse, dampingFraction: indicatorSpringDamping)
    }
}

/// The one X-style underline both quiet rows draw -- Home's feeds
/// (the quiet text tabs) and the identity shelf
/// (`IdentityShelfTabBar`) -- so they cannot drift apart: a
/// full-strength accent capsule at the shared 3.5 pt, with rounded
/// ends, as wide as the word it sits under (the caller sizes it to
/// a bold ghost of the label, never the whole touch target).
struct ModulaQuietTextTabIndicator: View {
    var color: Color

    var body: some View {
        Capsule(style: .continuous)
            .fill(color)
            .frame(height: ModulaQuietTextTabMetrics.underlineHeight)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// The segmented control's button style: the quiet word's spring
/// press for the quiet row, the plain style every other
/// presentation always had.
private struct ModulaSegmentButtonStyle: ViewModifier {
    let quiet: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if quiet {
            content.buttonStyle(ModulaQuietTextTabPressStyle())
        } else {
            content.buttonStyle(.plain)
        }
    }
}

/// A quiet word's press: a small spring dip while the finger is
/// down, none under Reduce Motion. No haptic of its own -- the
/// selection tick stays with the control, so a press never ticks
/// twice.
struct ModulaQuietTextTabPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let reduce = ModulaEffectGate.reduceMotion(systemReduceMotion)
        configuration.label
            .scaleEffect(configuration.isPressed && !reduce
                         ? ModulaQuietTextTabMetrics.pressedScale : 1)
            .animation(reduce ? nil : .spring(response: 0.22, dampingFraction: 0.62),
                       value: configuration.isPressed)
    }
}

/// A plain action beside quiet text tabs, at the identity View /
/// Edit measure: subheadline semibold on the page itself, with no
/// capsule, card, background, fill, border, rim, shadow or glass.
/// The glyph or word stays small; the target does not -- at least
/// the minimum touch width and the tabs' own 48-point row height,
/// growing with Dynamic Type. The caller owns the button, its
/// colour and its accessibility; this owns only the measure, so a
/// word, an icon, or an icon naming an active choice cannot drift
/// from the tabs beside it.
struct ModulaQuietTextTabActionLabel<Content: View>: View {
    @ViewBuilder var content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, ModulaQuietTextTabMetrics.actionHorizontalPadding)
            .frame(minWidth: ModulaLayout.minimumTouch,
                   minHeight: ModulaQuietTextTabMetrics.minimumHeight)
            .contentShape(Rectangle())
    }
}

/// THE segmented control. Every tab row, scope picker, filter strip and `Picker(.segmented)` in the app
/// renders through this (enforced by `scripts/verify-boundaries.py` and `ModulaComponentUnificationTests`),
/// in one of its presentations below -- never as a bespoke row beside it.
/// - Default, Apple-like: neutral glass track, raised neutral thumb that slides between segments (no accent).
/// - `textTabs()`: plain text tabs with a travelling underline, for a page's own top-level
///   navigation rather than a picker inside a page.
/// - `quietTextTabs()`: the identity shelf's smaller row of words, always scrolling in its
///   own slot with the shared X-style travelling underline (Home's feeds).
/// - Up to 5 segments share the width; more scroll horizontally and the selection auto-scrolls into view.
/// - Selection haptic, VoiceOver traits/values, Reduce Motion (no slide) and Reduce Transparency (opaque track).
struct ModulaSegmentedControl<ID: Hashable>: View {
    struct Segment: Identifiable {
        let id: ID
        var title: String
        var systemImage: String? = nil
        var badgeCount: Int? = nil
        var showsNotificationDot = false
        var isEnabled = true
    }

    let segments: [Segment]
    @Binding var selection: ID
    var forceScroll = false
    var compact = false
    var accessibilityLabel = "Tabs"
    /// Per-segment UI-test identifier (keeps existing ids such as `discover.scope.people`).
    var identifier: ((ID) -> String)? = nil
    var onSelection: ((ID) -> Void)?
    /// Horizontal content inset when the row scrolls (full-bleed rail that never cuts off a segment).
    var scrollContentInset: CGFloat = 0

    /// Lets a scrolling row run edge to edge with `inset` of leading/trailing content margin.
    func scrollInset(_ inset: CGFloat) -> Self { var copy = self; copy.scrollContentInset = inset; return copy }

    /// Shows the edge fade on both sides even at rest, instead of only where more
    /// content is hidden. The media panel's tab row: at offset 0 the leading tab is
    /// fully visible, so only the trailing edge faded and the row read as cut off
    /// on the right only. Opt-in — every other tab row keeps the directional fade.
    var showsSymmetricEdgeFade = false
    func symmetricEdgeFade() -> Self { var copy = self; copy.showsSymmetricEdgeFade = true; return copy }

    /// No glass track behind the segments: the sliding thumb alone marks the selection.
    /// Opt-in — every other caller keeps the glass capsule track.
    var showsTrack = true
    func trackless() -> Self { var copy = self; copy.showsTrack = false; return copy }

    /// Icon segments share the whole width evenly, however many there are,
    /// with larger symbols and a 44 pt target height. Opt-in for the emoji
    /// panel's category bar (Andrei, 2026-12-14: the bottom icons were too
    /// small): eight categories passed the five-segment fixed limit, so the
    /// row scrolled at intrinsic compact size and clustered at the leading
    /// edge, leaving half the panel empty. The segment count no longer
    /// decides the layout here; only a row that genuinely cannot fit (the
    /// largest accessibility text sizes) still falls back to scrolling,
    /// through the same ViewThatFits every fixed row uses. Icon-only
    /// (compact) rows are the intended caller; the titles stay as the
    /// VoiceOver labels either way.
    var fillsWidth = false
    func fullWidthIconBar() -> Self { var copy = self; copy.fillsWidth = true; return copy }

    /// Segments stacked full width instead of a row: the Accessories
    /// header at accessibility text sizes, where a horizontal row would
    /// scroll under that header's own paging drag and hide a context.
    /// Same segments, thumb, traits and identifiers; only the axis and
    /// the track's corners change. Opt-in -- every other caller keeps
    /// the row (and its scrolling fallback).
    var isStacked = false
    func stacked() -> Self { var copy = self; copy.isStacked = true; return copy }

    /// The caller owns the selection haptic: the Accessories header's
    /// is gated by the Custom navigation haptics choice, and its
    /// paging drag fires the same one, so the control ticking too
    /// would double it and ignore that choice. Opt-in -- every other
    /// caller keeps the control's own tick.
    var playsSelectionHaptic = true
    func withoutSelectionHaptic() -> Self { var copy = self; copy.playsSelectionHaptic = false; return copy }

    /// The caller animates what the selection changes, so this control
    /// must not animate the change as well: two springs on one change was
    /// the Board gallery's ghost (the thumb's spring interpolating the
    /// preview's geometry while the preview ran its own). Opt-in -- the
    /// selection then lands at once and the caller is the sole owner.
    var animatesSelection = true
    func withoutSelectionAnimation() -> Self { var copy = self; copy.animatesSelection = false; return copy }

    /// Plain text tabs instead of a segmented capsule (Andrei,
    /// 2026-12-15, Home's feeds: "I don't want them to be segmented
    /// controls"; 2026-12-16, on the glass capsules that replaced
    /// them: "They shouldn't be buttons"). No track, no thumb, no
    /// icons and no glass: the selected title is bold in the palette's
    /// primary text with a short accent underline travelling under it,
    /// the rest are muted, and a caller may draw a hairline under its
    /// whole row (Channels does). Home has since moved to the quiet
    /// identity measure below. Selection is weight plus a shape,
    /// never colour alone. The row shares the width while every title
    /// fits and scrolls -- clipped to its own frame, so it can never
    /// run under a button beside it -- when one does not, through the
    /// same ViewThatFits every fixed row uses. Opt-in -- every other
    /// caller keeps the glass capsule.
    var isTextTabs = false
    func textTabs() -> Self { var copy = self; copy.isTextTabs = true; return copy }

    /// The identity shelf's quiet row of words, as a presentation of
    /// this shared control (Andrei, 2026-12-16: "Can you make the
    /// home the same like on profile"). Subheadline titles, bold
    /// primary for the selection and medium secondary for the rest,
    /// 18 pt apart in a 48 pt row, a 3.5 pt full-strength
    /// accent underline under the selected word, and no capsule,
    /// glass, icon or edge chevron. The underline is the shared
    /// X-style capsule, as wide as the bold word, sliding and
    /// stretching to the new word on a spring (at once under
    /// Reduce Motion), the same one the identity shelf draws. The row
    /// always scrolls inside its own slot -- never sharing the width
    /// out between titles, never running under a plain action beside
    /// it -- the selection is scrolled to the centre, and a title
    /// with more tabs beyond it fades inside the slot through the
    /// same edge treatment the identity row answers (plain clipped
    /// row under increased contrast, Reduce Transparency, Reduce
    /// Motion, Effects Off or Low Power; gradient points chosen for
    /// the layout direction). The measures live in
    /// `ModulaQuietTextTabMetrics`, so a caller drawing the hairline
    /// and the plain trailing actions beside the tabs cannot drift
    /// from them. Identity itself still renders its profile-typed
    /// row in this slice -- a parallel identity change owns those
    /// files -- so this is its exact treatment in the shared home,
    /// ready for that row to adopt, not a Home-only copy. Opt-in:
    /// Channels keeps `textTabs()` and every other caller the glass
    /// capsule.
    var isQuietTextTabs = false
    func quietTextTabs() -> Self {
        var copy = self
        copy.isTextTabs = true
        copy.isQuietTextTabs = true
        return copy
    }

    /// A soft edge fade where text tabs are hidden, instead of the
    /// circled chevrons. Opt-in for a text row sharing its line with a
    /// control beside it: the titles fade out before the control instead of
    /// being clipped mid-word against it or covered by a chevron disc.
    /// Only the side that actually hides tabs fades, through the same
    /// scroll geometry the chevrons read. Every other caller keeps the
    /// chevrons.
    var usesTextEdgeFade = false
    func textEdgeFade() -> Self { var copy = self; copy.usesTextEdgeFade = true; return copy }

    /// Individual Liquid Glass tab buttons (Andrei, 2026-12-15 21:06:
    /// "I want those buttons to be actually Liquid Glass in the home
    /// tabs"). No segmented track, no travelling thumb and no underline:
    /// each tab is its own interactive glass capsule through the shared
    /// kit, 8 pt apart inside one glass group whose spacing stays below
    /// the layout spacing so nothing blends at rest. Selection is accent
    /// tint plus bold primary text plus the selected trait, never colour
    /// alone. The group lives inside the horizontal scroll view when the
    /// row scrolls, so the scroll view clips the capsules cleanly; there
    /// are no edge chevrons to cover a label and no fade mask over glass.
    var isGlassTabs = false
    func glassTabs() -> Self { var copy = self; copy.isGlassTabs = true; return copy }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ModulaLivePalette private var palette
    /// The underline grows with the titles it sits under, within reason.
    @ScaledMetric(relativeTo: .callout) private var underlineHeight: CGFloat = 3
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Read only by the quiet row's edge treatment, exactly as the
    /// identity row reads them, so modula's own Appearance choice
    /// counts beside the system settings.
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency
    @Environment(\.layoutDirection) private var layoutDirection
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue
    @Namespace private var thumb
    /// Scrolling rows run to the screen edge: how far past each side to bleed (measured).
    @State private var bleed = ModulaRailBleed()
    /// Edge fades, each shown only while there is more content in that direction.
    @State private var fade = ModulaRailFade()

    static var maxFixedSegments: Int { 5 }

    /// 36/32 pt is the resting chrome size, below the 44 pt target Apple
    /// asks for. At accessibility text sizes the labels are already large
    /// and the row scrolls rather than truncating, so the target grows to
    /// 44 instead of staying a small strip under big text (find 56).
    static func minimumHeight(compact: Bool, accessibilitySize: Bool, fillsWidth: Bool = false) -> CGFloat {
        accessibilitySize || fillsWidth ? 44 : (compact ? 32 : 36)
    }

    /// Text tabs are a page's top-level navigation, not chrome beside
    /// content: a full touch target with room for the underline under
    /// the title, at every text size. The titles themselves grow past
    /// it at accessibility sizes -- this is a floor, never a cap.
    static var textTabMinimumHeight: CGFloat { 48 }

    init(segments: [Segment], selection: Binding<ID>, forceScroll: Bool = false, compact: Bool = false,
         accessibilityLabel: String = "Tabs", identifier: ((ID) -> String)? = nil, onSelection: ((ID) -> Void)? = nil) {
        self.segments = segments
        self.identifier = identifier
        self._selection = selection
        self.forceScroll = forceScroll
        self.compact = compact
        self.accessibilityLabel = accessibilityLabel
        self.onSelection = onSelection
    }

    /// Fixed list of (value, title) pairs — the replacement for `Picker { Text(..).tag(..) }.pickerStyle(.segmented)`.
    init(_ accessibilityLabel: String, selection: Binding<ID>, segments: [(ID, String)], compact: Bool = false,
         identifier: ((ID) -> String)? = nil, onSelection: ((ID) -> Void)? = nil) {
        self.init(segments: segments.map { Segment(id: $0.0, title: $0.1) }, selection: selection, compact: compact,
                  accessibilityLabel: accessibilityLabel, identifier: identifier, onSelection: onSelection)
    }

    /// Options + title (and optional symbol) closures, e.g. `options: Tab.allCases`.
    init<C: Sequence>(_ accessibilityLabel: String, selection: Binding<ID>, options: C, compact: Bool = false,
                      symbol: ((ID) -> String?)? = nil, identifier: ((ID) -> String)? = nil, onSelection: ((ID) -> Void)? = nil,
                      title: (ID) -> String) where C.Element == ID {
        self.init(segments: options.map { Segment(id: $0, title: title($0), systemImage: symbol?($0)) }, selection: selection,
                  compact: compact, accessibilityLabel: accessibilityLabel, identifier: identifier, onSelection: onSelection)
    }

    /// The quiet row always scrolls in its own slot, as the identity
    /// row does: titles keep their natural width and their 18 pt
    /// spacing whether four fit or fourteen do not, instead of
    /// spreading to share a width that changes with the count.
    private var scrolls: Bool {
        !fillsWidth && (isQuietTextTabs || forceScroll || segments.count > Self.maxFixedSegments)
    }

    /// Reduce Motion as the quiet row answers it -- the system
    /// setting or modula's extra motion reduction, through the one
    /// effect gate. Every other presentation keeps the system
    /// setting it always read.
    private var textRowReduceMotion: Bool {
        isQuietTextTabs ? ModulaEffectGate.reduceMotion(reduceMotion) : reduceMotion
    }

    var body: some View {
        Group {
            if isStacked {
                stackedColumn
            } else if scrolls {
                scrollingRow
            } else {
                // Never truncate: share the width when every label fits at its natural size,
                // otherwise fall back to a horizontally scrolling row.
                ViewThatFits(in: .horizontal) {
                    row(scrolling: false).padding(.horizontal, scrollContentInset)
                    scrollingRow
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier("modula.segmented")
    }

    /// Text tabs scrolling: clipped to the frame the caller gave them,
    /// with no bleed and no edge fade. The capsule row below bleeds to
    /// the screen edges and fades where content hides; a text row can
    /// have buttons beside it (Home's Filters and +), and a bleed
    /// measured from the screen edge would run the titles under them,
    /// while a fade would soften a row whose whole point is plain
    /// text on the canvas. The selection still scrolls into view.
    private var textScrollingRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                row(scrolling: true)
            }
            // The rail hygiene every horizontal rail needs: without it
            // the tab shell's bottom scroll content margin (the whole
            // accessory strip plus tab capsule) leaked into this row,
            // inflating it by that height -- tabs at the top, a large
            // empty gap, and Home's Filters and + alone at the bottom
            // of the row (2026-12-15 video).
            .modulaHorizontalRail()
            // Booleans only, from the shared scroll-edge metrics the
            // identity row reads, so the state changes when an edge
            // starts or stops hiding tabs, never per scroll frame,
            // and an edge hiding nothing is never faded.
            .onScrollGeometryChange(for: ModulaRailFade.self) { geometry in
                ModulaScrollEdgeFadeMetrics.hidden(
                    contentOffsetX: geometry.contentOffset.x,
                    containerWidth: geometry.containerSize.width,
                    contentWidth: geometry.contentSize.width,
                    insetLeading: geometry.contentInsets.leading,
                    insetTrailing: geometry.contentInsets.trailing)
            } action: { _, value in
                if value != fade { fade = value }
            }
            .mask { textScrollingMask }
            .modulaTabRowEdgeBlur(enabled: isQuietTextTabs)
            // Edge affordance only where tabs are actually hidden, so a
            // selection scrolled off-screen is never a silent mystery.
            // Not hit-testable: the finger scrolling the tabs wins. A
            // row that asked for the edge fade gets the fade alone, and
            // the quiet row never wears a chevron disc at all.
            .overlay(alignment: .leading) { textTabEdgeChevron("chevron.left", shown: fade.leading && !isGlassTabs && !usesTextEdgeFade && !isQuietTextTabs) }
            .overlay(alignment: .trailing) { textTabEdgeChevron("chevron.right", shown: fade.trailing && !isGlassTabs && !usesTextEdgeFade && !isQuietTextTabs) }
            .onAppear { proxy.scrollTo(selection, anchor: .center) }
            .onChange(of: selection) { _, value in
                withAnimation(textRowReduceMotion || !animatesSelection ? nil : .snappy(duration: 0.3)) { proxy.scrollTo(value, anchor: .center) }
            }
            // The identity row's own guard: a fresh set of tabs (a
            // feed pinned or unpinned under Home) starts at the
            // leading edge, so without this the selection could
            // stand scrolled off and the row show no selection.
            .onChange(of: segments.map(\.id)) { _, _ in
                guard isQuietTextTabs else { return }
                proxy.scrollTo(selection, anchor: .center)
            }
        }
    }

    /// The text row's mask: the directional fade when the caller asked
    /// for it, otherwise a mask larger than the row, so glass capsules
    /// sharing this scrolling row keep their rim and shadow unclipped.
    @ViewBuilder
    private var textScrollingMask: some View {
        if isQuietTextTabs {
            // The shared tab-row edge blur owns this row's mask.
            Color.black
        } else if usesTextEdgeFade {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: fade.leading ? ModulaRailFade.width : 0)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: fade.trailing ? ModulaRailFade.width : 0)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: fade)
        } else {
            Color.black.padding(-12)
        }
    }

    @ViewBuilder
    private func textTabEdgeChevron(_ symbol: String, shown: Bool) -> some View {
        if shown {
            Image(systemName: symbol)
                .font(.caption2.weight(.bold))
                .foregroundStyle(palette.secondary)
                .frame(width: 18, height: 18)
                .background(palette.elevated, in: Circle())
                .overlay(Circle().strokeBorder(palette.separator, lineWidth: 1))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Full-bleed scrolling row: spans the screen edge to edge, first/last segment still line up
    /// with the page margin at rest, soft fades on the sides only where more content is hidden.
    @ViewBuilder
    private var scrollingRow: some View {
        if isTextTabs || isGlassTabs {
            textScrollingRow
        } else {
            capsuleScrollingRow
        }
    }

    private var capsuleScrollingRow: some View {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        row(scrolling: true).padding(.horizontal, ModulaSpacing.hairline)
                    }
                    .contentMargins(.leading, scrollContentInset + bleed.leading, for: .scrollContent)
                    .contentMargins(.trailing, scrollContentInset + bleed.trailing, for: .scrollContent)
                    .modulaHorizontalRail()
                    .scrollClipDisabled()
                    .onScrollGeometryChange(for: ModulaRailFade.self) { geo in
                        let start = -geo.contentInsets.leading
                        let end = geo.contentSize.width + geo.contentInsets.trailing - geo.containerSize.width
                        return ModulaRailFade(leading: geo.contentOffset.x > start + 1,
                                              trailing: geo.contentOffset.x < end - 1)
                    } action: { _, value in
                        if value != fade { fade = value }
                    }
                    .mask {
                        HStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                                .frame(width: (fade.leading || showsSymmetricEdgeFade) ? ModulaRailFade.width : 0)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: (fade.trailing || showsSymmetricEdgeFade) ? ModulaRailFade.width : 0)
                        }
                        // Room for the glass edge/shadow above and below the track.
                        .padding(.vertical, -12)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: fade)
                    }
                    .padding(.leading, -bleed.leading)
                    .padding(.trailing, -bleed.trailing)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        let next = ModulaRailBleed.measure(frame: frame, screenWidth: UIScreen.main.bounds.width)
                        if next != bleed { bleed = next }
                    }
                    .onAppear { proxy.scrollTo(selection, anchor: .center) }
                    .onChange(of: selection) { _, value in
                        withAnimation(reduceMotion || !animatesSelection ? nil : .snappy(duration: 0.3)) { proxy.scrollTo(value, anchor: .center) }
                    }
                }
    }

    private func row(scrolling: Bool) -> some View {
        Group {
            if isGlassTabs {
                ModulaGlassGroup(spacing: 6) {
                    segmentsRow(scrolling: scrolling)
                }
            } else if showsTrack, !isTextTabs {
                ModulaSegmentGlassContainer {
                    segmentsRow(scrolling: scrolling)
                        .padding(3)
                        .modulaGlass(in: Capsule(), interactive: false)
                }
            } else {
                segmentsRow(scrolling: scrolling)
            }
        }
    }

    /// The stacked axis: full-width segments on a rounded glass track,
    /// labels leading like the list they now are. Never scrolls -- the
    /// caller stacks precisely so every segment stays on screen.
    private var stackedColumn: some View {
        Group {
            if showsTrack {
                ModulaSegmentGlassContainer {
                    segmentsColumn
                        .padding(3)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large,
                                                           style: .continuous),
                                     interactive: false)
                }
            } else {
                segmentsColumn
            }
        }
    }

    private var segmentsColumn: some View {
        VStack(spacing: ModulaSpacing.hairline) {
            ForEach(segments) { segment in
                button(segment, scrolling: false)
                    .frame(maxWidth: .infinity)
                    .id(segment.id)
            }
        }
    }

    private func segmentsRow(scrolling: Bool) -> some View {
        HStack(spacing: isQuietTextTabs ? ModulaQuietTextTabMetrics.tabSpacing
                        : isGlassTabs ? 8 : ModulaSpacing.hairline) {
            ForEach(segments) { segment in
                button(segment, scrolling: scrolling)
                    .frame(maxWidth: scrolling || isGlassTabs ? nil : .infinity)
                    .id(segment.id)
            }
        }
    }

    /// The animation a tap's selection change runs in. The quiet
    /// row answers Reduce Motion through the effect gate, as its
    /// scroll already does, and travels on the shared indicator
    /// spring; every other presentation keeps its own spring and
    /// the system setting it always read.
    private var selectionAnimation: Animation? {
        guard animatesSelection else { return nil }
        if isQuietTextTabs {
            return ModulaQuietTextTabMetrics.indicatorTravels(reduceMotion: textRowReduceMotion)
                ? ModulaQuietTextTabMetrics.indicatorAnimation : nil
        }
        return reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.12)
    }

    private func button(_ segment: Segment, scrolling: Bool) -> some View {
        let selected = selection == segment.id
        return Button {
            guard segment.isEnabled, !selected else { return }
            withAnimation(selectionAnimation) { selection = segment.id }
            if playsSelectionHaptic { HapticEngine.shared.play(.selection) }
            onSelection?(segment.id)
        } label: {
            segmentLabel(segment, selected: selected, scrolling: scrolling)
        }
        .modifier(ModulaSegmentButtonStyle(quiet: isQuietTextTabs))
        .disabled(!segment.isEnabled)
        .accessibilityLabel(segment.title)
        .accessibilityValue(segment.badgeCount.map { "\($0) new" } ?? "")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityShowsLargeContentViewer {
            if let image = segment.systemImage { Label(segment.title, systemImage: image) } else { Text(segment.title) }
        }
        .accessibilityIdentifier(identifier?(segment.id) ?? "modula.segmented.\(segment.title)")
    }

    @ViewBuilder
    private func segmentLabel(_ segment: Segment, selected: Bool, scrolling: Bool) -> some View {
        if isGlassTabs {
            glassTabLabel(segment, selected: selected)
        } else if isQuietTextTabs {
            quietTextTabLabel(segment, selected: selected)
        } else if isTextTabs {
            textTabLabel(segment, selected: selected, scrolling: scrolling)
        } else {
            capsuleLabel(segment, selected: selected, scrolling: scrolling)
        }
    }

    /// One glass tab button: label sized first, real glass second,
    /// the 44 pt target outside the glass. Titles never truncate --
    /// a row that cannot fit them scrolls, clipped to its frame.
    private func glassTabLabel(_ segment: Segment, selected: Bool) -> some View {
        HStack(spacing: 6) {
            Text(segment.title).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            ModulaTabBadge(count: segment.badgeCount, showsNotificationDot: segment.showsNotificationDot, selected: selected)
        }
        .font(.subheadline.weight(selected ? .bold : .semibold))
        .foregroundStyle(!segment.isEnabled ? palette.tertiary : selected ? palette.primary : palette.secondary)
        .padding(.horizontal, 14)
        .frame(minHeight: 38)
        .modulaGlass(in: Capsule(), interactive: true,
                     tint: selected ? palette.accent : nil, neverClear: true)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    /// One quiet word, at the identity measure: subheadline, bold
    /// primary when selected and medium secondary otherwise, at
    /// least the minimum touch width in the 48-point row. The word
    /// is laid out by a hidden bold copy of itself with the visible
    /// weight drawn over it, so turning bold never changes its
    /// width and the neighbours never shift. The underline is the
    /// shared X-style capsule, as wide as that bold word (plus a
    /// real badge beside it), not the whole touch target: one
    /// shape that slides and stretches to the new word on the
    /// shared spring, or lands there at once under Reduce Motion.
    /// A real badge, if a caller ever carries one, sits beside the
    /// word rather than being dropped. Titles never truncate: the
    /// row scrolls. A disabled tab, which the identity row never
    /// has, keeps the shared tertiary text.
    private func quietTextTabLabel(_ segment: Segment, selected: Bool) -> some View {
        let travels = ModulaQuietTextTabMetrics.indicatorTravels(reduceMotion: textRowReduceMotion)
        return HStack(spacing: ModulaQuietTextTabMetrics.actionContentSpacing) {
            Text(segment.title)
                .fontWeight(.bold)
                .hidden()
                .overlay {
                    Text(segment.title)
                        .fontWeight(selected ? .bold : .medium)
                        .foregroundStyle(!segment.isEnabled ? palette.tertiary
                                         : selected ? Color.primary : Color.secondary)
                }
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            ModulaTabBadge(count: segment.badgeCount, showsNotificationDot: segment.showsNotificationDot, selected: selected)
        }
        .font(.subheadline)
        .foregroundStyle(!segment.isEnabled ? palette.tertiary : selected ? Color.primary : Color.secondary)
        .animation(travels && animatesSelection ? .easeOut(duration: 0.18) : nil, value: selected)
        .frame(minWidth: ModulaLayout.minimumTouch,
               minHeight: ModulaQuietTextTabMetrics.minimumHeight)
        .overlay(alignment: .bottom) {
            // A bold ghost of the label sizes the capsule: drawn in
            // clear, never faded with opacity, because opacity would
            // also fade the capsule laid over it. The capsule fills
            // the ghost's width and sits at the row's bottom edge.
            HStack(spacing: ModulaQuietTextTabMetrics.actionContentSpacing) {
                Text(segment.title)
                    .fontWeight(.bold)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                ModulaTabBadge(count: segment.badgeCount, showsNotificationDot: segment.showsNotificationDot, selected: selected)
                    .opacity(0)
            }
            .font(.subheadline)
            .foregroundStyle(.clear)
            .overlay(alignment: .bottom) {
                if selected {
                    if travels {
                        ModulaQuietTextTabIndicator(color: palette.accent)
                            .matchedGeometryEffect(id: "modula.segmented.quiet.underline", in: thumb)
                    } else {
                        ModulaQuietTextTabIndicator(color: palette.accent)
                    }
                }
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
    }

    /// One text tab: the title alone, bold and primary when selected,
    /// muted otherwise, with the accent underline under the selected
    /// title -- as wide as the title, not the whole cell, so a short
    /// feed never carries a long bar. The underline is one shape
    /// travelling between titles; under Reduce Motion it is withheld
    /// from the matched geometry and simply lands on the new title.
    /// Titles never truncate: a row that cannot fit them scrolls.
    private func textTabLabel(_ segment: Segment, selected: Bool, scrolling: Bool) -> some View {
        HStack(spacing: 6) {
            Text(segment.title).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            ModulaTabBadge(count: segment.badgeCount, showsNotificationDot: segment.showsNotificationDot, selected: selected)
        }
        .font(.callout.weight(selected ? .bold : .semibold))
        .foregroundStyle(!segment.isEnabled ? palette.tertiary : selected ? palette.primary : palette.secondary)
        // The underline spans the title plus this much air each side;
        // the wider padding below is the touch target, not the bar.
        .padding(.horizontal, 2)
        .frame(minHeight: Self.textTabMinimumHeight)
        .overlay(alignment: .bottom) {
            if selected {
                Group {
                    if reduceMotion {
                        underline
                    } else {
                        underline.matchedGeometryEffect(id: "modula.segmented.underline", in: thumb)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: scrolling ? nil : .infinity)
        .contentShape(Rectangle())
    }

    private var underline: some View {
        Capsule(style: .continuous)
            .fill(palette.accent)
            .frame(height: underlineHeight)
            .accessibilityHidden(true)
    }

    private func capsuleLabel(_ segment: Segment, selected: Bool, scrolling: Bool) -> some View {
        HStack(spacing: 6) {
            if let image = segment.systemImage {
                Image(systemName: image)
                    .symbolVariant(selected ? .fill : .none)
                    // A full-width icon bar is the panel's main navigation,
                    // not chrome beside a label: title3 symbols, still
                    // Dynamic Type, so they grow with the text size.
                    .font(fillsWidth ? Font.title3.weight(.semibold) : Font.footnote.weight(.semibold))
                    .accessibilityHidden(true)
            }
            if !compact || segment.systemImage == nil {
                Text(segment.title).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
            ModulaTabBadge(count: segment.badgeCount, showsNotificationDot: segment.showsNotificationDot, selected: selected)
        }
        .font(.subheadline.weight(selected ? .semibold : .medium))
        .foregroundStyle(segment.isEnabled ? Color.primary : Color.secondary)
        // Compact tabs are icon-only rails on narrow phones: 5 pt keeps
        // five icons inside the ~199 pt slot beside the Posts toggle on a
        // 375 pt phone (measured SE: 202 pt of content at 10 pt, Saved cut
        // off past the slot edge; ~152 pt at 5 pt). Wider tabs keep 14 pt.
        .padding(.horizontal, fillsWidth ? 0 : (compact ? 5 : 14))
        .frame(maxWidth: scrolling ? nil : .infinity,
               minHeight: Self.minimumHeight(compact: compact, accessibilitySize: dynamicTypeSize.isAccessibilitySize, fillsWidth: fillsWidth),
               alignment: isStacked ? .leading : .center)
        .background {
            if selected {
                ModulaSegmentThumb(dark: scheme == .dark)
                    .matchedGeometryEffect(id: "modula.segmented.thumb", in: thumb)
            }
        }
        .contentShape(Capsule())
    }
}

extension ModulaSegmentedControl where ID: Sendable {
    /// Bridge for `ModulaTabItem` (badges, dots, disabled) — the former `ModulaTabStrip` signature.
    init(items: [ModulaTabItem<ID>], selection: Binding<ID>, layout: ModulaTabLayout = .intrinsic, compact: Bool = false,
         accessibilityLabel: String = "Tabs", onSelection: ((ID) -> Void)? = nil) {
        self.init(segments: items.map {
            Segment(id: $0.id, title: $0.title, systemImage: $0.systemImage, badgeCount: $0.badgeCount,
                    showsNotificationDot: $0.showsNotificationDot, isEnabled: $0.isEnabled)
        }, selection: selection, forceScroll: layout == .scrollable, compact: compact,
           accessibilityLabel: accessibilityLabel, onSelection: onSelection)
    }
}

/// How far a scrolling segmented row bleeds past its frame to reach the screen edges. Only an
/// edge that sits within a page margin (plus a little) of the screen bleeds, so a row sharing
/// its line with other buttons (Discover's collapsed bar) never runs under them.
struct ModulaRailBleed: Equatable {
    var leading: CGFloat = 0
    var trailing: CGFloat = 0
    static let maxBleed: CGFloat = ModulaLayout.contentInset + 40

    static func measure(frame: CGRect, screenWidth: CGFloat) -> ModulaRailBleed {
        let lead = frame.minX.rounded()
        let trail = (screenWidth - frame.maxX).rounded()
        return ModulaRailBleed(
            leading: lead > 0 && lead <= maxBleed ? lead : 0,
            trailing: trail > 0 && trail <= maxBleed ? trail : 0
        )
    }
}

/// Which sides of a scrolling row currently hide more content.
struct ModulaRailFade: Equatable {
    var leading = false
    var trailing = false
    static let width: CGFloat = 28
}

/// Neutral raised thumb (white on light, graphite on dark) — never the accent.
private struct ModulaSegmentThumb: View {
    var dark: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if #available(iOS 26.0, *), !reduceTransparency, !ModulaGlassSettings.shared.lighter {
            // Liquid Glass selected pill (interactive), morphing inside the track's glass container.
            Capsule()
                .fill(Color.white.opacity(dark ? 0.06 : 0.35))
                .glassEffect(.regular.interactive(), in: Capsule())
                .accessibilityHidden(true)
        } else {
            // Reduce Transparency / Lighter effects: solid raised thumb.
            Capsule()
                .fill(dark ? Color(white: 0.36) : Color.white)
                .shadow(color: .black.opacity(dark ? 0.3 : 0.12), radius: 3, y: 1)
                .accessibilityHidden(true)
        }
    }
}

/// The shell tab bar's selected-cell background. It lives HERE, in the one
/// segmented-control home the boundary script enforces, because it is the
/// same idea as `ModulaSegmentThumb` — one neutral shape that travels to
/// the selected cell — and the bar must not grow a bespoke sliding
/// indicator of its own. The bar itself cannot BE a `ModulaSegmentedControl`:
/// Accessories is an action that never selects, re-taps pop to root, badges
/// pulse, and Home carries a long-press. So the thumb is shared, the
/// control is not.
///
/// Neutral, never accent-filled: selection is pill + accent icon + weight,
/// so it survives Differentiate Without Colour and a saturated photo
/// scrolling through the glass. Under Reduce Motion the matched geometry
/// is withheld and the shape crossfades at its final cell.
struct ModulaShellTabSelectionBackground: View {
    var isSelected: Bool
    var namespace: Namespace.ID
    var horizontalStretch: CGFloat = 1.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isSelected {
            Group {
                if reduceMotion {
                    shape.transition(.opacity)
                } else {
                    shape
                        .scaleEffect(x: horizontalStretch, y: horizontalStretch > 1 ? 0.94 : 1.0, anchor: .center)
                        .matchedGeometryEffect(id: "modula.shell.tab.pill", in: namespace)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private var shape: some View {
        Capsule(style: .continuous)
            .fill(fill)
    }

    private var fill: Color {
        let increased = contrast == .increased
        return scheme == .dark
            ? Color.white.opacity(increased ? 0.22 : 0.14)
            : Color.black.opacity(increased ? 0.14 : 0.08)
    }
}

/// Elevated Liquid Glass highlight lens for the main bottom tab bar.
/// Lifts taller than the bar on touch/drag/tap, stretches horizontally with
/// finger speed, refracts underlying icons through iOS 26 clear Liquid Glass,
/// and settles cleanly back into the resting neutral capsule on release.
struct ModulaTabBarGlassLens<Content: View>: View {
    var width: CGFloat
    var height: CGFloat
    var stretchX: CGFloat = 1.0
    var squashY: CGFloat = 1.0
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if !reduceTransparency {
                ZStack {
                    // Crystal-clear optical glass body: transparent center, subtle luminous meniscus near rim
                    Capsule(style: .continuous)
                        .fill(
                            RadialGradient(
                                gradient: Gradient(stops: [
                                    .init(color: Color.white.opacity(scheme == .dark ? 0.02 : 0.03), location: 0.0),
                                    .init(color: Color.white.opacity(scheme == .dark ? 0.05 : 0.07), location: 0.62),
                                    .init(color: Color.white.opacity(scheme == .dark ? 0.16 : 0.24), location: 0.92),
                                    .init(color: Color.white.opacity(scheme == .dark ? 0.24 : 0.36), location: 1.0)
                                ]),
                                center: .center,
                                startRadius: 2,
                                endRadius: max(width, height) * 0.54
                            )
                        )

                    // Top/bottom curved glass specular reflection arc
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(scheme == .dark ? 0.26 : 0.42), location: 0.0),
                                    .init(color: Color.white.opacity(0.0), location: 0.30),
                                    .init(color: Color.white.opacity(0.0), location: 0.74),
                                    .init(color: Color.white.opacity(scheme == .dark ? 0.14 : 0.22), location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    // Magnified icon row clipped cleanly to the optical lens capsule
                    content()
                        .frame(width: width, height: height)
                        .clipShape(Capsule(style: .continuous))
                }
                .frame(width: width, height: height)
                .overlay {
                    // Slight prismatic colour fringe along the curved glass rim
                    Capsule(style: .continuous)
                        .inset(by: 1.1)
                        .strokeBorder(
                            AngularGradient(
                                gradient: Gradient(colors: [
                                    Color(red: 0.18, green: 0.78, blue: 1.0).opacity(scheme == .dark ? 0.48 : 0.44),
                                    Color.white.opacity(scheme == .dark ? 0.66 : 0.88),
                                    Color(red: 1.0, green: 0.36, blue: 0.74).opacity(scheme == .dark ? 0.42 : 0.38),
                                    Color(red: 1.0, green: 0.78, blue: 0.24).opacity(scheme == .dark ? 0.36 : 0.34),
                                    Color.white.opacity(scheme == .dark ? 0.46 : 0.78),
                                    Color(red: 0.18, green: 0.78, blue: 1.0).opacity(scheme == .dark ? 0.48 : 0.44)
                                ]),
                                center: .center
                            ),
                            lineWidth: 1.5
                        )
                        .allowsHitTesting(false)
                }
                .overlay {
                    // Bright inner specular bevel
                    Capsule(style: .continuous)
                        .inset(by: 0.5)
                        .strokeBorder(
                            LinearGradient(
                                colors: scheme == .dark
                                    ? [Color.white.opacity(0.68), Color.white.opacity(0.14), Color.white.opacity(0.38)]
                                    : [Color.white.opacity(0.95), Color.white.opacity(0.24), Color.white.opacity(0.75)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.4
                        )
                        .allowsHitTesting(false)
                }
                .overlay {
                    // Crisp outer optical boundary so the clear lens reads distinctly over light and dark bars
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: scheme == .dark
                                    ? [Color.white.opacity(contrast == .increased ? 0.74 : 0.52),
                                       Color.white.opacity(0.16),
                                       Color.white.opacity(0.34)]
                                    : [Color.black.opacity(contrast == .increased ? 0.28 : 0.16),
                                       Color.black.opacity(contrast == .increased ? 0.32 : 0.20),
                                       Color.black.opacity(contrast == .increased ? 0.30 : 0.22)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.9
                        )
                        .allowsHitTesting(false)
                }
                .shadow(
                    color: Color.black.opacity(scheme == .dark ? 0.48 : 0.16),
                    radius: 12,
                    x: 0,
                    y: 5
                )
            } else {
                content()
                    .frame(width: width, height: height)
                    .background(
                        Capsule(style: .continuous)
                            .fill(scheme == .dark ? Color(white: 0.26).opacity(0.92) : Color.white.opacity(0.94))
                    )
                    .clipShape(Capsule(style: .continuous))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.38 : 0.18), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.36 : 0.14), radius: 10, x: 0, y: 3)
            }
        }
        .scaleEffect(
            x: reduceMotion ? 1.0 : stretchX,
            y: reduceMotion ? 1.0 : squashY,
            anchor: .center
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Groups the segmented track and its glass pill so iOS 26 blends/morphs them as one glass.
private struct ModulaSegmentGlassContainer<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 2) { content }
        } else {
            content
        }
    }
}

struct ModulaSpace<ID: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    let id: ID
    var title: String
    var systemImage: String
    var badgeCount: Int?
    var showsNotificationDot = false
}

struct ModulaSpaceBadge: View {
    var count: Int?
    var showsNotificationDot = false
    var selected = false

    var body: some View {
        ModulaTabBadge(
            count: count,
            showsNotificationDot: showsNotificationDot,
            selected: selected
        )
    }
}

enum ModulaSpaceOrder {
    static func moving<ID>(_ ids: [ID], from source: Int, to destination: Int) -> [ID] {
        guard ids.indices.contains(source), destination >= 0, destination <= ids.count else { return ids }
        var result = ids
        let item = result.remove(at: source)
        result.insert(item, at: min(destination, result.count))
        return result
    }
}

struct ModulaSpaceSwitcher<ID: Hashable & Sendable>: View {
    let spaces: [ModulaSpace<ID>]
    @Binding var selection: ID
    var compact = false
    var onSelection: ((ID) -> Void)?

    var body: some View {
        ModulaSegmentedControl(
            items: spaces.map {
                ModulaTabItem(
                    id: $0.id,
                    title: $0.title,
                    systemImage: $0.systemImage,
                    badgeCount: $0.badgeCount,
                    showsNotificationDot: $0.showsNotificationDot
                )
            },
            selection: $selection,
            layout: .scrollable,
            compact: compact,
            accessibilityLabel: "Spaces",
            onSelection: onSelection
        )
        .accessibilityIdentifier("modula.space.switcher")
    }
}

struct ModulaSpaceItem<ID: Hashable & Sendable>: View {
    let space: ModulaSpace<ID>
    var selected: Bool
    var action: () -> Void

    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: space.systemImage)
                    .frame(width: 28)
                    .foregroundStyle(selected ? app.appearance.liveAccent : .secondary)
                Text(space.title)
                    .font(.body.weight(selected ? .semibold : .regular))
                Spacer()
                ModulaSpaceBadge(
                    count: space.badgeCount,
                    showsNotificationDot: space.showsNotificationDot,
                    selected: selected
                )
                if selected { Image(systemName: "checkmark").foregroundStyle(.primary) }
            }
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(space.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

struct ModulaSpaceEditorRow<ID: Hashable & Sendable>: View {
    let space: ModulaSpace<ID>
    var enabled = true
    var onToggle: () -> Void

    var body: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Image(systemName: space.systemImage).frame(width: 24)
            Text(space.title)
            Spacer()
            Button(action: onToggle) {
                Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
            }
            .accessibilityLabel(enabled ? "Hide \(space.title)" : "Show \(space.title)")
        }
        .accessibilityElement(children: .contain)
    }
}
