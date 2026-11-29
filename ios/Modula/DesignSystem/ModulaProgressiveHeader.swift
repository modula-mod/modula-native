import SwiftUI

/// Clamps scroll-driven chrome progress into 0...1 for progressive headers.
enum ModulaScrollProgress {
    static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), 1)
    }

    /// Maps content offset into progress over a collapse distance (points).
    static func progress(offsetY: CGFloat, collapseDistance: CGFloat = 56) -> CGFloat {
        guard collapseDistance > 0 else { return 0 }
        return clamp(offsetY / collapseDistance)
    }

    /// Which top-edge dissolve path is active for acceptance recording.
    static var softEdgePathLabel: String {
        if #available(iOS 26.0, *) {
            return "native-soft-edge"
        }
        return "fallback-masked-material"
    }
}

private struct ModulaScrollOffsetKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Progressive top chrome: large title dissolves into compact centered title without a hard material bar.
/// Blur/fade extends under the status bar so content softens from the top of the screen.
struct ModulaProgressiveHeader<Trailing: View>: View {
    let largeTitle: String
    let compactTitle: String
    var progress: CGFloat
    /// Optional compact identity (avatar + name cluster). When set, replaces the centered title.
    var compactInitials: String? = nil
    var compactAvatarURL: URL? = nil
    var compactSubtitle: String? = nil
    /// For full-bleed parents that ignore the top safe area — pad the content row so it
    /// shares the same band as `FloatingHeroControls` (status bar + floating top pad).
    var topChromeInset: CGFloat = 0
    @ViewBuilder var trailing: () -> Trailing

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppEnvironment.self) private var app

    private var clamped: CGFloat { ModulaScrollProgress.clamp(progress) }
    private var showsCompactIdentity: Bool { compactInitials != nil }
    private var immersive: Bool { topChromeInset > 0 }

    var body: some View {
        ZStack(alignment: immersive ? .top : .bottom) {
            fadeBackdrop
            contentRow
                .padding(.top, immersive ? topChromeInset + ModulaChromeMetrics.floatingTopPad : 4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.progressiveHeader")
        .accessibilityValue(ModulaScrollProgress.softEdgePathLabel)
    }

    private var contentRow: some View {
        ZStack {
            if showsCompactIdentity {
                compactIdentity
                    .opacity(reduceMotion ? (clamped > 0.5 ? 1 : 0) : Double(clamped))
                    .offset(y: reduceMotion ? 0 : CGFloat(1 - clamped) * 8)
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(clamped < 0.15)
            } else {
                // Compact centered title — keep clear of the shared top-trailing capsule.
                Text(compactTitle)
                    .font(.headline.weight(.semibold))
                    .opacity(reduceMotion ? (clamped > 0.5 ? 1 : 0) : Double(clamped))
                    .offset(y: reduceMotion ? 0 : CGFloat(1 - clamped) * 8)
                    .frame(maxWidth: .infinity)
                    .padding(.trailing, ModulaChromeMetrics.trailingCapsuleReserve)
                    .allowsHitTesting(false)
                    .accessibilityHidden(clamped < 0.15)
            }

            HStack(alignment: .center, spacing: ModulaSpacing.sm) {
                if reduceMotion {
                    Text(clamped > 0.5 ? " " : largeTitle)
                        .font(.largeTitle.bold())
                        .opacity(clamped > 0.5 ? 0 : 1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else {
                    Text(largeTitle)
                        .font(.largeTitle.bold())
                        .opacity(Double(1 - clamped))
                        .scaleEffect(1 - (0.18 * clamped), anchor: .leading)
                        .offset(y: CGFloat(clamped) * -10)
                }
                Spacer(minLength: 8)
                trailing()
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.bottom, ModulaSpacing.xs)
        .padding(.top, immersive ? 0 : 4)
        .frame(height: ModulaLayout.minimumTouch)
    }

    private var compactIdentity: some View {
        HStack(alignment: .center, spacing: 10) {
            if let compactInitials {
                ModulaAvatar(initials: compactInitials, url: compactAvatarURL, size: 28)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(compactTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let compactSubtitle, !compactSubtitle.isEmpty {
                    Text(compactSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.trailing, ModulaChromeMetrics.trailingCapsuleReserve)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([compactTitle, compactSubtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
    }

    @ViewBuilder
    private var fadeBackdrop: some View {
        let opaque = reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
        let base = ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas
        let strength = 0.12 + (0.78 * Double(clamped))
        let fadeHeight = 148 + max(0, topChromeInset)
        Group {
            if opaque {
                // Solid progressive veil — no material rectangle edge.
                LinearGradient(
                    stops: [
                        .init(color: base.opacity(0.97), location: 0),
                        .init(color: base.opacity(0.72), location: 0.35),
                        .init(color: base.opacity(0.28), location: 0.7),
                        .init(color: base.opacity(0), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                ZStack {
                    // Soft canvas tint from the very top (under status bar).
                    LinearGradient(
                        stops: [
                            .init(color: base.opacity(0.55 + 0.35 * Double(clamped)), location: 0),
                            .init(color: base.opacity(0.18 * Double(clamped)), location: 0.55),
                            .init(color: base.opacity(0), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    if colorScheme == .dark {
                        LinearGradient(
                            colors: [
                                Color.black.opacity(0.45 * Double(clamped)),
                                Color.black.opacity(0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    // Masked material: dense at top, fully transparent at bottom — no slab edge.
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .white.opacity(1.0), location: 0),
                                .init(color: .white.opacity(0.85), location: 0.22),
                                .init(color: .white.opacity(0.45), location: 0.5),
                                .init(color: .white.opacity(0.12), location: 0.78),
                                .init(color: .white.opacity(0), location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
                // Always keep a light top dissolve so status-bar content never stays razor-sharp.
                .opacity(max(0.42, strength))
            }
        }
        .frame(maxWidth: .infinity)
        // Tall enough to cover status bar + large title row without a hard bottom edge.
        .frame(height: fadeHeight)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct ModulaScrollProgressReader: View {
    var coordinateSpace: String = "modula.progressive"

    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: ModulaScrollOffsetKey.self,
                value: -proxy.frame(in: .named(coordinateSpace)).minY
            )
        }
        .frame(height: 0)
    }
}

extension View {
    /// Apply on the `ScrollView`; pair with `ModulaScrollProgressReader` at the top of content.
    func modulaScrollProgressTracking(
        coordinateSpace: String = "modula.progressive",
        collapseDistance: CGFloat = 56,
        progress: Binding<CGFloat>
    ) -> some View {
        self
            .coordinateSpace(name: coordinateSpace)
            .onPreferenceChange(ModulaScrollOffsetKey.self) { offset in
                progress.wrappedValue = ModulaScrollProgress.progress(offsetY: offset, collapseDistance: collapseDistance)
            }
    }

    /// Home’s progressive top blur. Apply on every page-level ScrollView / List / Form.
    @ViewBuilder
    func modulaSoftScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        } else {
            self
        }
    }
}

// MARK: - Scroll hygiene (rails, reaction lock)

extension View {
    /// Apply to every horizontal `ScrollView` rail. The tab shell sets
    /// `contentMargins(.bottom, accessoryClearance)` and a soft top/bottom scroll-edge effect
    /// for the whole NavigationStack; both leaked into horizontal rails, adding an empty
    /// band under the cards with a grey soft-edge blur (the "clipping box" look).
    func modulaHorizontalRail() -> some View {
        modifier(ModulaHorizontalRailModifier(edgeToEdge: false, inset: 0))
    }

    /// A horizontal rail inside page content padded by `inset`: scrolls edge to edge (cards no
    /// longer clip at the page margins), the first/last card still align with the content inset,
    /// and glass/shadows aren't clipped vertically.
    func modulaEdgeToEdgeRail(inset: CGFloat = ModulaLayout.contentInset) -> some View {
        modifier(ModulaHorizontalRailModifier(edgeToEdge: true, inset: inset))
    }

    /// Apply to a vertical feed `ScrollView`: while any descendant reports
    /// `postReactionPickerPresented(true)` (hold-to-react picker / emoji scrub), the scroll
    /// view stops scrolling so the scrub drag can't also move the feed.
    func modulaFreezesScrollDuringReactions() -> some View {
        modifier(ModulaReactionScrollLock())
    }
}

private struct ModulaHorizontalRailModifier: ViewModifier {
    let edgeToEdge: Bool
    let inset: CGFloat

    func body(content: Content) -> some View {
        // Vertical only: the parents' margins (shell accessory clearance, Profile's
        // full-bleed top/bottom margins, chat's bottom margin) are meant for the page scroll.
        // Horizontal margins a rail sets itself are left alone unless it opts into edge-to-edge.
        content
            .contentMargins(.vertical, 0, for: .scrollContent)
            .modifier(HorizontalRailEdgeEffect())
            .modifier(EdgeToEdgeRail(enabled: edgeToEdge, inset: inset))
    }
}

private struct EdgeToEdgeRail: ViewModifier {
    let enabled: Bool
    let inset: CGFloat
    func body(content: Content) -> some View {
        if enabled {
            content
                .contentMargins(.horizontal, inset, for: .scrollContent)
                .scrollClipDisabled()
                .padding(.horizontal, -inset)
        } else {
            content
        }
    }
}

private struct HorizontalRailEdgeEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}

private struct ModulaReactionScrollLock: ViewModifier {
    @State private var pickerPresented = false

    func body(content: Content) -> some View {
        content
            .scrollDisabled(pickerPresented)
            .onPreferenceChange(PostReactionPickerPresentedKey.self) { presented in
                if pickerPresented != presented { pickerPresented = presented }
            }
    }
}

/// Shared top progressive blur (Profile, Discover…) (replaces the old clipped header fade, the progress-driven nav
/// background and the separate pinned-tabs backing, which stacked into a hard, uneven edge).
/// Stacked materials, each masked to end lower down, so blur is strongest at the very top and
/// ramps smoothly to fully clear; no slab edge at any height.
struct ModulaTopProgressiveBlur: View {
    /// Fade below the 44pt bar while the tabs are not pinned.
    static let restingFade: CGFloat = 34
    /// Pinned tabs (8 + 38 + 8) plus a fade below them.
    static let pinnedShelfExtent: CGFloat = 54 + 30

    /// nil = fill the space it's given (e.g. as a header background).
    var height: CGFloat?
    let tint: Color
    let reduceTransparency: Bool

    var body: some View {
        Group {
            if reduceTransparency {
                tint.mask(ramp(solidUntil: 0.6, end: 1))
            } else {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial).mask(ramp(solidUntil: 0.5, end: 1.0))
                    Rectangle().fill(.thinMaterial).mask(ramp(solidUntil: 0.3, end: 0.72))
                    Rectangle().fill(.regularMaterial).mask(ramp(solidUntil: 0.12, end: 0.45))
                    tint.opacity(0.42).mask(ramp(solidUntil: 0.25, end: 0.85))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: height == nil ? .infinity : nil)
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func ramp(solidUntil: CGFloat, end: CGFloat) -> LinearGradient {
        LinearGradient(stops: [
            .init(color: .black, location: 0),
            .init(color: .black, location: solidUntil),
            .init(color: .black.opacity(0.5), location: solidUntil + (end - solidUntil) * 0.45),
            .init(color: .black.opacity(0), location: end)
        ], startPoint: .top, endPoint: .bottom)
    }
}
