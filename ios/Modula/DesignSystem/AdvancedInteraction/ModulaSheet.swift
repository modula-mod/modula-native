import SwiftUI
import UIKit

/// System presenters with their own navigation, editor or 3D stage
/// already supply the sheet body. Share sizing without nesting containers.
enum ModulaSystemSheetSize {
    case form, full, stage, stageDetail

    var detents: Set<PresentationDetent> {
        switch self {
        case .form: [.medium, .large]
        case .full: [.large]
        case .stage: [.medium, .fraction(0.72)]
        case .stageDetail: [.fraction(0.72), .large]
        }
    }
}

extension View {
    func modulaSystemSheetSize(_ size: ModulaSystemSheetSize) -> some View {
        presentationDetents(size.detents)
    }
}

enum ModulaSheetDetent: String, CaseIterable, Identifiable, Sendable {
    case content
    case compact
    case medium
    case large
    case full

    var id: String { rawValue }

    /// Fixed system detent for this case. `.content` is measured at runtime by
    /// `ModulaSheet`; this is only its pre-measurement fallback (half height),
    /// never a shipped size.
    var presentationDetent: PresentationDetent {
        switch self {
        case .content: .medium
        case .compact: .fraction(0.3)
        case .medium: .medium
        case .large: .large
        case .full: .fraction(0.98)
        }
    }

    /// Height of this detent as a fraction of the screen height. `.content` has none.
    var fraction: CGFloat? {
        switch self {
        case .content: nil
        case .compact: 0.3
        case .medium: 0.5
        case .large: 1.0
        case .full: 0.98
        }
    }

    /// Point height of the fixed detents on this screen. `.content` has no fixed height.
    func pointHeight(screenHeight: CGFloat) -> CGFloat? {
        fraction.map { $0 * screenHeight }
    }
}

struct ModulaSheetState: Equatable, Sendable {
    var selectedDetent: ModulaSheetDetent
    var isDismissible: Bool
    private(set) var restoredDetent: ModulaSheetDetent?

    init(selectedDetent: ModulaSheetDetent = .large, isDismissible: Bool = true) {
        self.selectedDetent = selectedDetent
        self.isDismissible = isDismissible
    }

    mutating func select(_ detent: ModulaSheetDetent, from available: Set<ModulaSheetDetent>) -> Bool {
        guard available.contains(detent), detent != selectedDetent else { return false }
        selectedDetent = detent
        return true
    }

    mutating func remember() { restoredDetent = selectedDetent }
    mutating func restore() { if let restoredDetent { selectedDetent = restoredDetent } }
}

enum ModulaSheetBackground: Sendable {
    case automatic
    case material
    case opaque
}

/// How the sheet enters. `.system` is the slide users expect from a sheet.
/// `.morph` used to be a case here but was a no-op — the parameters were stored
/// and never used — so it was deleted (shared-sheet step 1). A sheet that must
/// grow out of its trigger is a `ModulaMorphSheetHost`, not a system sheet:
/// the OS owns a system sheet's entrance, and the hero-zoom machinery
/// (`navigationTransition(.zoom)`) only applies to pushed routes, not sheets.
enum ModulaSheetTransition: Sendable {
    case system
    case reducedMotion
}

/// Sizing for `ModulaSheet`. The sheet is as tall as its content, clamped —
/// no fixed detent may exceed the content's measured height at rest.
/// `.form` is the only sizing for genuinely scrollable content; `.content`
/// and `.card` are for content that fits and must not leave a void.
enum ModulaSheetSizing: Equatable {
    /// Measured content height, clamped to `maxHeight` (default `.large`).
    case content(maxHeight: ModulaSheetDetent = .large)
    /// Long scrollable forms/lists: [.medium, .large].
    case form
    /// Measured content height, capped at `.medium` (pickers, confirmations).
    case card
    /// Editors, galleries, media: [.large].
    case full
    /// Escape hatch; needs a comment at the call site saying why.
    case custom([ModulaSheetDetent])

    /// The detent cases this sizing presents. `.content` entries are measured
    /// at runtime and clamped to `contentCapFraction`.
    var detents: [ModulaSheetDetent] {
        switch self {
        case .content: [.content]
        case .form: [.medium, .large]
        case .card: [.content]
        case .full: [.large]
        case .custom(let detents): detents.isEmpty ? [.large] : detents
        }
    }

    /// The cap a measured `.content` detent clamps to, as a fraction of screen height.
    var contentCapFraction: CGFloat {
        switch self {
        case .content(let maxHeight): maxHeight.fraction ?? 1.0
        case .form, .full: 1.0
        case .card: 0.5
        case .custom(let detents): detents.compactMap(\.fraction).max() ?? 1.0
        }
    }
}

/// The sheet's one primary action. Rendered with `.modulaPrimary` styling in
/// the header trailing, next to the close button — never a bare icon circle.
struct ModulaSheetAction {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }
}

/// Pure sizing rules for `ModulaSheet`, kept free of view state so unit tests
/// can exercise them directly.
enum ModulaSheetMetrics {
    /// The 30% compact detent leaves no room for header + content on small
    /// phones (iPhone SE/mini) or at accessibility text sizes. Codified here
    /// from the `PostCommentsSheet` rule; call sites must not re-implement it.
    static let compactDropScreenHeight: CGFloat = 750

    /// Height of the drag-indicator zone at the top of a sheet, in points.
    /// The measured content height excludes it, so the detent adds it back.
    static let dragIndicatorAllowance: CGFloat = 20

    /// A sheet is never shorter than this, even for empty content.
    static let minimumSheetHeight: CGFloat = 160

    static func dropsCompact(screenHeight: CGFloat, dynamicTypeSize: DynamicTypeSize) -> Bool {
        screenHeight < compactDropScreenHeight || dynamicTypeSize.isAccessibilitySize
    }

    /// The detent set a sheet actually presents, with the compact rule applied.
    /// A set that would become empty falls back to [.medium].
    static func effectiveDetents(
        _ detents: [ModulaSheetDetent],
        screenHeight: CGFloat,
        dynamicTypeSize: DynamicTypeSize
    ) -> [ModulaSheetDetent] {
        let dropCompact = dropsCompact(screenHeight: screenHeight, dynamicTypeSize: dynamicTypeSize)
        let kept = detents.filter { !($0 == .compact && dropCompact) }
        return kept.isEmpty ? [.medium] : kept
    }

    /// The `.height()` value for a measured-content detent: the measured content
    /// height plus the sheet chrome (drag indicator + bottom safe area), clamped
    /// to the cap and floored so an empty view never makes a sliver.
    static func contentDetentHeight(
        measured: CGFloat?,
        capFraction: CGFloat,
        screenHeight: CGFloat,
        chromeAllowance: CGFloat
    ) -> CGFloat {
        let capHeight = screenHeight * capFraction
        let contentHeight = measured ?? screenHeight * 0.5
        return min(max(contentHeight + chromeAllowance, minimumSheetHeight), capHeight)
    }
}

/// The grabber for same-hierarchy and custom drawers alone (Round 22 folded the five
/// hand-drawn `Capsule().frame(width: 36, height: 5)` copies into it). A system sheet
/// never draws it: the presentation drag indicator is that sheet's one grabber, and
/// this beside it stood as a second overlapping bar (Andrei, 2026-12-16). It stretches
/// once when the drawer lands, a quiet "you can drag me" cue, and stays still under
/// Reduce Motion.
struct ModulaSheetHandle: View {
    var topPadding: CGFloat = ModulaSpacing.xs
    var bottomPadding: CGFloat = ModulaSpacing.xs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stretched = false

    var body: some View {
        Capsule()
            .fill(.secondary.opacity(0.45))
            .frame(width: stretched ? 46 : 36, height: 5)
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
            .accessibilityHidden(true)
            .task {
                guard !ModulaEffectGate.reduceMotion(reduceMotion) else { return }
                try? await Task.sleep(for: .milliseconds(320))
                withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { stretched = true }
                try? await Task.sleep(for: .milliseconds(220))
                withAnimation(.spring(response: 0.42, dampingFraction: 0.7)) { stretched = false }
            }
    }
}

struct ModulaSheetHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: ModulaSpacing.sm) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                Text(title).font(.headline)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.bottom, ModulaSpacing.sm)
    }
}

extension ModulaSheetHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = { EmptyView() }
    }
}

/// Standardizes sheet detents, background policy, interaction, and semantic feedback.
///
/// Sizing is content-measured by default (`sizing: .content()`): the sheet is as
/// tall as its content, clamped to the max detent. Pass a `title` to get the
/// shared header — room for the system drag indicator, the title row (`ModulaPageTitle` sizing,
/// headline sizing for `.card`), one `ModulaCloseButton(style: .inline)`, and the
/// optional primary action in `.modulaPrimary` styling. Sheets without a title
/// keep their own header, exactly as before.
struct ModulaSheet<Content: View>: View {
    var sizing: ModulaSheetSizing = .content()
    var title: String?
    var subtitle: String?
    var primaryAction: ModulaSheetAction?
    /// The caller's detent binding, when one was given. Without one the
    /// sheet owns its detent in `internalDetent`: the old `.constant`
    /// default silently dropped every detent SwiftUI wrote back, so a
    /// sheet dragged to large was re-presented at its first detent on
    /// the next render.
    private let externalDetent: Binding<ModulaSheetDetent>?
    @State private var internalDetent: ModulaSheetDetent
    private var selectedDetent: ModulaSheetDetent {
        get { externalDetent?.wrappedValue ?? internalDetent }
        nonmutating set {
            if let externalDetent { externalDetent.wrappedValue = newValue }
            else { internalDetent = newValue }
        }
    }
    var dismissible = true
    var dragEnabled = true
    var background: ModulaSheetBackground = .automatic
    var backgroundInteractionEnabled = false
    var transition: ModulaSheetTransition = .system
    /// Scrolling inside the sheet scrolls content rather than changing detent.
    var contentScrolls = false
    @ViewBuilder var content: () -> Content

    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Last measured intrinsic height of the sheet content, if it has one.
    @State private var measuredContentHeight: CGFloat?
    /// Bottom safe area under the sheet content (home indicator), read from the
    /// layout itself; 34 pt until the first measurement lands.
    @State private var bottomSafeArea: CGFloat = 34

    /// The detent cases this sheet presents (the sizing's set, compact rule applied).
    var detents: [ModulaSheetDetent] { sizing.detents }

    init(
        sizing: ModulaSheetSizing = .content(),
        selectedDetent: Binding<ModulaSheetDetent>? = nil,
        title: String? = nil,
        subtitle: String? = nil,
        primaryAction: ModulaSheetAction? = nil,
        dismissible: Bool = true,
        dragEnabled: Bool = true,
        background: ModulaSheetBackground = .automatic,
        backgroundInteractionEnabled: Bool = false,
        transition: ModulaSheetTransition = .system,
        contentScrolls: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.sizing = sizing
        self.title = title
        self.subtitle = subtitle
        self.primaryAction = primaryAction
        self.externalDetent = selectedDetent
        self._internalDetent = State(initialValue: selectedDetent?.wrappedValue ?? sizing.detents.first ?? .large)
        self.dismissible = dismissible
        self.dragEnabled = dragEnabled
        self.background = background
        self.backgroundInteractionEnabled = backgroundInteractionEnabled
        self.transition = transition
        self.contentScrolls = contentScrolls
        self.content = content
    }

    /// Legacy detent-list init. Kept for the call sites migration steps 3–5 own
    /// (`RootView`, `PostCommentsSheet`, `ModuleVersionsSection`, `DebugSettingsHarness`).
    /// New call sites use `sizing:`.
    init(
        detents: [ModulaSheetDetent] = [.large],
        selectedDetent: Binding<ModulaSheetDetent>? = nil,
        dismissible: Bool = true,
        dragEnabled: Bool = true,
        background: ModulaSheetBackground = .automatic,
        backgroundInteractionEnabled: Bool = false,
        transition: ModulaSheetTransition = .system,
        contentScrolls: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            sizing: .custom(detents),
            selectedDetent: selectedDetent,
            dismissible: dismissible,
            dragEnabled: dragEnabled,
            background: background,
            backgroundInteractionEnabled: backgroundInteractionEnabled,
            transition: transition,
            contentScrolls: contentScrolls,
            content: content
        )
    }

    var body: some View {
        sheetBody
            .background(safeAreaReader)
            .modulaPageEntrance(delay: 0.05)
            .presentationDetents(Set(resolvedDetents), selection: presentationSelection)
            .presentationDragIndicator(dragEnabled ? .visible : .hidden)
            .presentationContentInteraction(contentScrolls ? .scrolls : .automatic)
            .interactiveDismissDisabled(!dismissible)
            .modifier(ModulaSheetPresentationBackground(style: background == .material ? nil : backgroundStyle))
            .presentationBackgroundInteraction(backgroundInteractionEnabled ? .enabled : .disabled)
            .transaction { transaction in
                if reduceMotion || transition == .reducedMotion { transaction.animation = nil }
            }
            .onChange(of: selectedDetent) { _, _ in
                HapticEngine.shared.play(.sheetDetentReached)
            }
            .accessibilityIdentifier("modula.sheet")
    }

    /// The sheet content, with the shared header when a title is given.
    /// The whole block is measured so a `.content` detent sizes to header + content.
    /// The measurement is live: a Dynamic Type change re-lays out the content,
    /// re-measures, and the detent follows.
    @ViewBuilder private var sheetBody: some View {
        if let title {
            VStack(spacing: 0) {
                // The system presentation indicator is the sheet's
                // only grabber; this only keeps the title clear of
                // it. A hand-drawn handle here overlapped it as a
                // second bar (Andrei, 2026-12-16, View sheet).
                Color.clear
                    .frame(height: ModulaSheetMetrics.dragIndicatorAllowance)
                    .accessibilityHidden(true)
                headerTitleRow(title: title)
                content()
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { adoptMeasurement($0) }
        } else {
            content()
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { adoptMeasurement($0) }
        }
    }

    /// The shared header: title row, one close button, one primary action.
    /// Large-title sizing (`ModulaPageTitle`) for content/form/full; headline
    /// sizing (`ModulaSheetHeader`) for `.card`.
    @ViewBuilder private func headerTitleRow(title: String) -> some View {
        let trailing = HStack(spacing: ModulaSpacing.sm) {
            if let primaryAction {
                Button(primaryAction.title, action: primaryAction.action)
                    .buttonStyle(.modulaPrimary)
            }
            ModulaCloseButton(style: .inline)
        }
        if sizing == .card {
            ModulaSheetHeader(title: title, subtitle: subtitle) { trailing }
        } else {
            ModulaPageTitle(title: title, subtitle: subtitle) { trailing }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, ModulaSpacing.sm)
        }
    }

    /// Adopts a measured content height for the `.content` detent.
    /// Greedy content (a `ScrollView`, a `Spacer`) reports the sheet height, not
    /// its own height — when the measured height equals the space the sheet already
    /// gives the content, there is nothing to learn, so it is ignored. Without this
    /// guard a greedy sheet would grow to its cap one frame at a time.
    /// `.content` sizing is for content that fits; scrollable content uses `.form`.
    private func adoptMeasurement(_ height: CGFloat) {
        guard height > 0, effectiveDetents.contains(.content) else { return }
        let currentArea = selectedDetentPointHeight - chromeAllowance
        guard abs(height - currentArea) > 1 else { return }
        guard measuredContentHeight != height else { return }
        measuredContentHeight = height
    }

    private var resolvedDetents: [PresentationDetent] {
        effectiveDetents.map { resolvedDetent(for: $0) }
    }

    private var effectiveDetents: [ModulaSheetDetent] {
        ModulaSheetMetrics.effectiveDetents(
            sizing.detents,
            screenHeight: UIScreen.main.bounds.height,
            dynamicTypeSize: dynamicTypeSize
        )
    }

    private func resolvedDetent(for detent: ModulaSheetDetent) -> PresentationDetent {
        detent == .content ? .height(contentDetentHeight) : detent.presentationDetent
    }

    private var contentDetentHeight: CGFloat {
        ModulaSheetMetrics.contentDetentHeight(
            measured: measuredContentHeight,
            capFraction: sizing.contentCapFraction,
            screenHeight: UIScreen.main.bounds.height,
            chromeAllowance: chromeAllowance
        )
    }

    /// The chrome a measured detent adds back: the drag-indicator zone plus the
    /// bottom safe area. The measured content height excludes both.
    private var chromeAllowance: CGFloat {
        (dragEnabled ? ModulaSheetMetrics.dragIndicatorAllowance : 0) + bottomSafeArea
    }

    /// Reads the bottom safe area from the layout without affecting it: the
    /// reader lives in the background, so it never changes the content size.
    private var safeAreaReader: some View {
        GeometryReader { proxy in
            Color.clear
                .onChange(of: proxy.safeAreaInsets.bottom, initial: true) { _, bottom in
                    if bottomSafeArea != bottom { bottomSafeArea = bottom }
                }
        }
    }

    /// Point height of the currently selected detent (the `.content` case uses
    /// its measured height). Used to tell greedy content apart from short content.
    private var selectedDetentPointHeight: CGFloat {
        switch selectedDetent {
        case .content: contentDetentHeight
        case .compact, .medium, .large, .full:
            selectedDetent.pointHeight(screenHeight: UIScreen.main.bounds.height) ?? UIScreen.main.bounds.height
        }
    }

    private var presentationSelection: Binding<PresentationDetent> {
        Binding(
            get: {
                let selected = effectiveDetents.contains(selectedDetent)
                    ? selectedDetent
                    : (effectiveDetents.first ?? .large)
                return resolvedDetent(for: selected)
            },
            set: { next in
                if let match = effectiveDetents.first(where: { resolvedDetent(for: $0) == next }) {
                    selectedDetent = match
                }
            }
        )
    }

    private var backgroundStyle: AnyShapeStyle {
        switch background {
        // Follow the app palette (Dim/OLED) instead of the system background.
        case .automatic: AnyShapeStyle(ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas)
        case .material: AnyShapeStyle(.regularMaterial)
        case .opaque: AnyShapeStyle(ModulaPalette.resolve(app.appearance, scheme: colorScheme).surface)
        }
    }
}

/// A same-hierarchy morph host for entry surfaces such as the GAIA accessory.
/// Unlike a system sheet, source and destination remain in one render tree so the
/// material can visibly grow from the originating control.
/// This is the one real morph-for-sheets in the app: `ModulaSheet` is a system
/// sheet whose entrance the OS owns, so it has no morph of its own.
struct ModulaMorphSheetHost<Content: View, Source: View, SheetContent: View>: View {
    @Binding var isPresented: Bool
    var alignment: Alignment = .bottomTrailing
    var dismissible = true
    @ViewBuilder var content: () -> Content
    @ViewBuilder var source: () -> Source
    @ViewBuilder var sheet: () -> SheetContent

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var morphNamespace

    var body: some View {
        ZStack(alignment: alignment) {
            content()
                .allowsHitTesting(!isPresented)

            if isPresented {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture { if dismissible { dismiss() } }

                VStack(spacing: 0) {
                    ModulaSheetHandle()
                    sheet()
                }
                .frame(maxWidth: .infinity)
                .frame(maxHeight: 620, alignment: .top)
                .modulaMaterial(.floating, in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), depth: .overlay)
                .matchedGeometryEffect(id: "modula.morph.sheet", in: morphNamespace)
                .padding(.horizontal, ModulaSpacing.xs)
                .padding(.bottom, ModulaSpacing.xs)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.95, anchor: .bottomTrailing).combined(with: .opacity))
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(named: "Dismiss") { if dismissible { dismiss() } }
            } else {
                Button {
                    withAnimation(animation) { isPresented = true }
                    HapticEngine.shared.play(.contextOpened)
                } label: {
                    source()
                }
                .buttonStyle(.plain)
                .matchedGeometryEffect(id: "modula.morph.sheet", in: morphNamespace)
                .transition(.opacity)
                .padding(ModulaSpacing.md)
                .accessibilityLabel("Open sheet")
            }
        }
        .animation(animation, value: isPresented)
    }

    private var animation: Animation? {
        ModulaMotion.animation(.morph, personality: app.appearance.motion, reduceMotion: reduceMotion)
    }

    private func dismiss() {
        withAnimation(animation) { isPresented = false }
    }
}

/// `.material` sheets become the system Liquid Glass sheet on iOS 26 (opaque under Reduce Transparency);
/// palette-backed sheets keep their explicit canvas/surface for legibility.
private struct ModulaSheetPresentationBackground: ViewModifier {
    let style: AnyShapeStyle?

    func body(content: Content) -> some View {
        if let style {
            content.presentationBackground(style)
        } else {
            content.modulaGlassPresentation()
        }
    }
}
