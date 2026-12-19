import SwiftUI
import UIKit

// MARK: - Island-morph shell banner
//
// Single presenter for `NavigationCoordinator.banner` / `flash(...)`.
// Client-only gooey morph: black island material drips downward from a
// Dynamic Island–sized seed (or notch/status fallback), stays visually
// connected via a metaball neck, then collapses back. No ActivityKit.
//
// Technique: explicit dual-circle metaball Bézier bridges (crisp black
// silhouette matching banking-app drip refs). Canvas blur+threshold was too
// soft / detached on device. Reduce Motion: fade the settled toast only.

struct ModulaIslandBannerHost: View {
    var banner: ModulaBanner?

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    @State private var displayed: ModulaBanner?
    /// 0 = island seed only · 1 = fully expanded toast hanging under the island.
    @State private var morph: CGFloat = 0
    @State private var calmVisible = false
    @State private var dismissGeneration = 0

    private var calm: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    var body: some View {
        GeometryReader { geo in
            let metrics = IslandBannerMetrics.resolve(
                safeAreaTop: geo.safeAreaInsets.top,
                containerWidth: geo.size.width
            )
            ZStack(alignment: .top) {
                if let displayed {
                    Group {
                        if calm {
                            calmToast(displayed, metrics: metrics, containerWidth: geo.size.width)
                        } else {
                            IslandGooeyToast(
                                banner: displayed,
                                metrics: metrics,
                                containerWidth: geo.size.width,
                                morph: morph
                            )
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityIdentifier("shell.islandBanner")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        // Ephemeral confirmations must never steal Edge Picker / tab / feed hits.
        .allowsHitTesting(false)
        .onAppear { sync(to: banner) }
        .onChange(of: banner?.id) { _, _ in sync(to: banner) }
    }

    @ViewBuilder
    private func calmToast(
        _ banner: ModulaBanner,
        metrics: IslandBannerMetrics,
        containerWidth: CGFloat
    ) -> some View {
        let settled = IslandGooeyLayout.resolve(metrics: metrics, morph: 1, containerWidth: containerWidth)
        ZStack(alignment: .top) {
            Capsule(style: .continuous)
                .fill(Color.black)
                .frame(width: settled.bodyWidth, height: settled.bodyHeight)
                .padding(.top, settled.contentTop)
            labelRow(banner)
                .frame(width: settled.bodyWidth, height: settled.bodyHeight)
                .padding(.top, settled.contentTop)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .padding(.top, metrics.topPadding)
        .opacity(calmVisible ? 1 : 0)
        .ignoresSafeArea(edges: .top)
    }

    private func labelRow(_ banner: ModulaBanner) -> some View {
        HStack(spacing: ModulaSpacing.xs) {
            IslandBannerLeadingMark(symbol: banner.symbol)
            Text(banner.message)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
    }

    private func sync(to next: ModulaBanner?) {
        dismissGeneration += 1
        let generation = dismissGeneration

        if let next {
            let swapping = displayed != nil && displayed?.id != next.id
            displayed = next
            if calm {
                calmVisible = false
                withAnimation(.easeOut(duration: 0.16)) { calmVisible = true }
                return
            }
            if swapping, morph > 0.85 {
                // Already morph-expanded: soft content swap, no re-collapse.
                return
            }
            morph = 0
            withAnimation(expandAnimation) { morph = 1 }
            return
        }

        // Dismiss: collapse into the seed, then drop the view.
        guard displayed != nil else { return }
        if calm {
            withAnimation(.easeOut(duration: 0.14)) { calmVisible = false }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(160))
                guard generation == dismissGeneration, banner == nil else { return }
                displayed = nil
            }
            return
        }
        withAnimation(collapseAnimation) { morph = 0 }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(480))
            guard generation == dismissGeneration, banner == nil else { return }
            displayed = nil
        }
    }

    private var expandAnimation: Animation {
        // Slightly slower spring so the mid-morph drip reads clearly on device.
        ModulaMotion.animation(.morph, personality: app.appearance.motion, reduceMotion: false)
            ?? .spring(response: 0.62, dampingFraction: 0.78)
    }

    private var collapseAnimation: Animation {
        ModulaMotion.animation(.dismissal, personality: app.appearance.motion, reduceMotion: false)
            ?? .spring(response: 0.44, dampingFraction: 0.90)
    }
}

// MARK: - Animatable gooey toast (per-frame path + label)

private struct IslandGooeyToast: View, @MainActor Animatable {
    var banner: ModulaBanner
    var metrics: IslandBannerMetrics
    var containerWidth: CGFloat
    var morph: CGFloat

    var animatableData: CGFloat {
        get { morph }
        set { morph = newValue }
    }

    var body: some View {
        let layout = IslandGooeyLayout.resolve(
            metrics: metrics,
            morph: morph,
            containerWidth: containerWidth
        )
        let labelOpacity = Double(smoothstep(0.62, 0.90, morph))

        ZStack(alignment: .top) {
            IslandGooeyCanvas(layout: layout, fill: .black)
                .frame(width: containerWidth, height: layout.canvasHeight)

            HStack(spacing: ModulaSpacing.xs) {
                IslandBannerLeadingMark(symbol: banner.symbol)
                Text(banner.message)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(width: layout.bodyWidth, height: layout.bodyHeight)
            .opacity(layout.bodyVisible ? labelOpacity : 0)
            .padding(.top, layout.contentTop)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .padding(.top, metrics.topPadding)
        .ignoresSafeArea(edges: .top)
    }
}

/// The leading mark, Telegram-style: the glyph sits in a filled
/// disc of its own tone — the same chip the toast window's
/// content row uses — never a bare glyph floating on the black
/// material. The row's words align to the disc, one clean row.
private struct IslandBannerLeadingMark: View {
    var symbol: String

    var body: some View {
        let tone = ModulaToastTone.infer(symbol: symbol)
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(tone.tint)
            .symbolRenderingMode(.hierarchical)
            .frame(width: 30, height: 30)
            .background(Circle().fill(tone.tint.opacity(0.28)))
    }
}

// MARK: - Crisp metaball silhouette

struct IslandGooeyCanvas: View {
    var layout: IslandGooeyLayout
    var fill: Color = .black

    var body: some View {
        IslandMetaballShape(layout: layout)
            .fill(fill)
            .allowsHitTesting(false)
    }
}

/// Island capsule + drip circle + toast body, fused with classic 2-circle metaball bridges.
struct IslandMetaballShape: Shape {
    var layout: IslandGooeyLayout

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addPath(Capsule(style: .continuous).path(in: layout.islandRect))

        if layout.dripVisible {
            path.addEllipse(in: layout.dripRect)
            if let bridge = MetaballBridge.path(
                c1: CGPoint(x: layout.islandRect.midX, y: layout.islandRect.maxY - layout.islandRect.height * 0.28),
                r1: layout.islandRect.height * 0.42,
                c2: CGPoint(x: layout.dripRect.midX, y: layout.dripRect.midY),
                r2: layout.dripRect.width * 0.5
            ) {
                path.addPath(bridge)
            }
        }

        if layout.bodyVisible {
            path.addPath(Capsule(style: .continuous).path(in: layout.bodyRect))
            // One island→body bridge between two on-axis circles.
            // The old second bridge (drip→body, landing on a small
            // circle inside the wide body) plus the separate neck
            // ellipse stacked three competing outlines at the
            // waist, and the morph read lumpy and asymmetric on
            // device (Andrei, 2026-12-19: the "Link copied"
            // dumbbell). Every primitive here is centred on the
            // cutout's axis and every bridge joins two on-axis
            // circles, so the union is mirror-symmetric about the
            // axis at every morph value. At the settled drop the
            // bridge's reach runs out and the strand alone joins
            // the shapes — by design, not detachment.
            if let bridge = MetaballBridge.path(
                c1: CGPoint(x: layout.islandRect.midX, y: layout.islandRect.maxY - layout.islandRect.height * 0.2),
                r1: layout.islandRect.height * 0.45,
                c2: CGPoint(x: layout.bodyRect.midX, y: layout.bodyRect.minY + layout.bodyRect.height * 0.28),
                r2: min(layout.bodyRect.height * 0.5, layout.bodyRect.width * 0.2)
            ) {
                path.addPath(bridge)
            }
            // The strand itself: a centred capsule from inside
            // the island to inside the body, at every morph value.
            if layout.neckVisible {
                path.addPath(Capsule(style: .continuous).path(in: layout.neckRect))
            }
        }

        return path
    }
}

/// Classic 2-circle metaball bridge (Tobias Ahlin / Paper.js-style handles).
enum MetaballBridge {
    static func path(
        c1: CGPoint,
        r1: CGFloat,
        c2: CGPoint,
        r2: CGFloat,
        handleSize: CGFloat = 2.35,
        v: CGFloat = 0.5
    ) -> Path? {
        let dx = c2.x - c1.x
        let dy = c2.y - c1.y
        let d = hypot(dx, dy)
        guard r1 > 0.5, r2 > 0.5, d > 0.5 else { return nil }

        let maxDist = r1 + r2 * 2.35
        guard d < maxDist, d > abs(r1 - r2) else { return nil }

        let u1: CGFloat
        let u2: CGFloat
        if d < r1 + r2 {
            u1 = acos(clampedCos(((r1 * r1) + (d * d) - (r2 * r2)) / (2 * r1 * d)))
            u2 = acos(clampedCos(((r2 * r2) + (d * d) - (r1 * r1)) / (2 * r2 * d)))
        } else {
            u1 = 0
            u2 = 0
        }

        let angleBetween = atan2(dy, dx)
        let maxSpread = acos(clampedCos((r1 - r2) / d))
        let angle1 = angleBetween + u1 + (maxSpread - u1) * v
        let angle2 = angleBetween - u1 - (maxSpread - u1) * v
        let angle3 = angleBetween + .pi - u2 - (.pi - u2) * v
        let angle4 = angleBetween - .pi + u2 + (.pi - u2) * v

        let p1 = point(on: c1, radius: r1, angle: angle1)
        let p2 = point(on: c1, radius: r1, angle: angle2)
        let p3 = point(on: c2, radius: r2, angle: angle3)
        let p4 = point(on: c2, radius: r2, angle: angle4)

        let totalRadius = r1 + r2
        let d2Base = min(v * handleSize, hypot(p1.x - p3.x, p1.y - p3.y) / totalRadius)
        let d2 = d2Base * min(1, (d * 2) / totalRadius)

        let h1 = r1 * d2
        let h2 = r2 * d2
        let leftAngle = atan2(p1.y - p4.y, p1.x - p4.x)
        let rightAngle = atan2(p2.y - p3.y, p2.x - p3.x)

        let hp1 = point(on: p1, radius: h1, angle: leftAngle + .pi / 2)
        let hp2 = point(on: p2, radius: h1, angle: rightAngle - .pi / 2)
        let hp3 = point(on: p3, radius: h2, angle: rightAngle - .pi / 2)
        let hp4 = point(on: p4, radius: h2, angle: leftAngle + .pi / 2)

        var path = Path()
        path.move(to: p1)
        path.addCurve(to: p3, control1: hp1, control2: hp3)
        path.addLine(to: p4)
        path.addCurve(to: p2, control1: hp4, control2: hp2)
        path.closeSubpath()
        return path
    }

    private static func point(on center: CGPoint, radius: CGFloat, angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }

    private static func clampedCos(_ value: CGFloat) -> CGFloat {
        min(1, max(-1, value))
    }
}

// MARK: - Layout / progress → geometry

struct IslandGooeyLayout: Equatable {
    var canvasHeight: CGFloat
    var islandRect: CGRect
    var dripRect: CGRect
    var bodyRect: CGRect
    var neckRect: CGRect
    var dripVisible: Bool
    var bodyVisible: Bool
    var neckVisible: Bool
    /// Top inset for label row (matches body capsule).
    var contentTop: CGFloat
    var bodyWidth: CGFloat
    var bodyHeight: CGFloat

    /// Mid-morph drip should protrude below the island while still overlapping it.
    var isConnectedDrip: Bool {
        dripVisible && dripRect.maxY > islandRect.maxY && dripRect.minY < islandRect.maxY + 8
    }

    static func resolve(
        metrics: IslandBannerMetrics,
        morph: CGFloat,
        containerWidth: CGFloat
    ) -> Self {
        let t = morph.clamped(to: 0...1)
        let islandW = metrics.seedWidth
        let islandH = metrics.seedHeight
        let islandX = (containerWidth - islandW) / 2
        let islandRect = CGRect(x: islandX, y: 0, width: islandW, height: islandH)

        // Early phase: thick teardrop drip from island bottom-center (banking refs).
        let dripPhase = smoothstep(0.0, 0.42, t)
        let dripDiameter = lerp(12, min(islandW * 0.48, 52), dripPhase)
        let dripTravel = lerp(0, islandH * 0.85 + 18, dripPhase)
        let dripCenterY = islandRect.maxY - dripDiameter * 0.35 + dripTravel
        let dripRect = CGRect(
            x: containerWidth / 2 - dripDiameter / 2,
            y: dripCenterY - dripDiameter / 2,
            width: dripDiameter,
            height: dripDiameter
        )

        // Later phase: toast body grows from the drip while a neck stays attached.
        let bodyPhase = smoothstep(0.28, 1.0, t)
        let bodyW = lerp(max(dripDiameter * 1.05, 36), metrics.expandedWidth, bodyPhase)
        let bodyH = lerp(max(dripDiameter * 0.95, 28), metrics.expandedHeight, bodyPhase)
        // Short overlap under the island so the metaball neck stays concave, not a T-junction.
        let neckGap = lerp(-2, 4, bodyPhase)
        let bodyY = islandRect.maxY + neckGap + lerp(0, dripTravel * 0.35, 1 - bodyPhase)
        // Settled, the body rests BELOW the navigation header (the
        // metrics' settledBodyTop, in canvas coordinates), not in
        // the header band: at the old island + 5 settle the body
        // covered the wordmark and the header capsule on every
        // message (Andrei, 2026-12-18). The neck below spans the
        // whole drop, so the shape stays one piece anchored on
        // the cutout.
        let bodyYSettled = metrics.settledBodyTop - metrics.topPadding
        let bodyRect = CGRect(
            x: (containerWidth - bodyW) / 2,
            y: lerp(bodyY, bodyYSettled, bodyPhase),
            width: bodyW,
            height: bodyH
        )

        // The neck is a centred strand: it starts inside the
        // island and ends inside the body at EVERY morph value,
        // settled included. The old short ellipse stopped at the
        // island's foot (and neckVisible cut out at 0.98), so it
        // could never have bridged the longer drop to the
        // below-header settle.
        let neckW = lerp(dripDiameter * 0.55, min(36, bodyW * 0.22), bodyPhase)
        let neckTop = islandRect.maxY - 14
        let neckRect = CGRect(
            x: containerWidth / 2 - neckW / 2,
            y: neckTop,
            width: neckW,
            height: max(0, bodyRect.minY + 14 - neckTop)
        )

        let dripVisible = t > 0.02 && t < 0.88
        let bodyVisible = t > 0.22
        let neckVisible = t > 0.12

        let canvasHeight = max(
            islandRect.maxY,
            bodyVisible ? bodyRect.maxY : dripRect.maxY,
            neckVisible ? neckRect.maxY : 0
        ) + 16

        return Self(
            canvasHeight: canvasHeight,
            islandRect: islandRect,
            dripRect: dripRect,
            bodyRect: bodyRect,
            neckRect: neckRect,
            dripVisible: dripVisible,
            bodyVisible: bodyVisible,
            neckVisible: neckVisible,
            contentTop: bodyRect.minY,
            bodyWidth: bodyW,
            bodyHeight: bodyH
        )
    }
}

// MARK: Metrics

struct IslandBannerMetrics: Equatable {
    enum Style: Equatable { case island, notch, bar }

    var style: Style
    var seedWidth: CGFloat
    var seedHeight: CGFloat
    var expandedWidth: CGFloat
    var expandedHeight: CGFloat
    /// Distance from the absolute top of the screen to the seed’s top edge.
    var topPadding: CGFloat
    /// Absolute Y the settled toast body's top edge rests at:
    /// below the navigation header, never over it. The glass pill
    /// has always used this anchor (safe-area top + 52); the
    /// island body now settles at the same line and stays
    /// connected to the cutout by its neck (see IslandToastGeometry).
    var settledBodyTop: CGFloat

    /// The hardware Dynamic Island cutout, as a device class:
    /// ~125 × 37 pt (corner radius ~18.5, half the height) on
    /// every island phone — the same physical sensor pill at the
    /// same ~460 ppi density class from the 14 Pro on. NOT the
    /// 168 × 37 Minimal Live Activity footprint (cutout + side
    /// slots): the seed used 168 until 2026-12-19 and so overhung
    /// the real black cutout by ~21 pt on each side in every
    /// state, a root part of the "not aligned" and oversized-blob
    /// verdicts (Andrei's researched dimensions, 2026-12-19).
    static let cutoutWidth: CGFloat = 125
    static let cutoutHeight: CGFloat = 37

    static func resolve(safeAreaTop: CGFloat, containerWidth: CGFloat) -> Self {
        let expandedWidth = min(max(containerWidth - 48, 160), 300)
        // Tall enough for icon + label; still reads as island material, not a card.
        let expandedHeight: CGFloat = 44
        // The below-header anchor the glass pill already used:
        // the navigation header (44 pt bar + a little air) ends
        // here, so a settled body starting here covers nothing.
        let settledBodyTop = max(safeAreaTop, 20) + 52

        // Dynamic Island devices (14 Pro → current Pros / island phones): top inset ≥ 59.
        // The seed IS the hardware cutout: ~125 × 37 pt with its
        // top edge ~11 pt from the top of the screen, on every
        // island phone (see cutoutWidth). The 168 pt width used
        // until 2026-12-19 was the Minimal Live Activity
        // footprint, not the cutout: the app's black shape
        // overhung the hardware pill on both sides in every
        // state and its growth read as a separate, larger pill
        // floating around the notch (Andrei, 2026-12-18/19).
        if safeAreaTop >= 59 {
            return Self(
                style: .island,
                seedWidth: cutoutWidth,
                seedHeight: cutoutHeight,
                expandedWidth: expandedWidth,
                expandedHeight: expandedHeight,
                // Hardware island sits just under the top bezel (~11pt).
                topPadding: 11,
                settledBodyTop: settledBodyTop
            )
        }

        // Notch / tall status cutout: morph from a centered top capsule.
        if safeAreaTop >= 44 {
            return Self(
                style: .notch,
                seedWidth: 168,
                seedHeight: 30,
                expandedWidth: expandedWidth,
                expandedHeight: expandedHeight,
                topPadding: max(safeAreaTop - 34, 8),
                settledBodyTop: settledBodyTop
            )
        }

        // Home-button / thin status bar: grow from a slim top-center bar.
        return Self(
            style: .bar,
            seedWidth: 72,
            seedHeight: 6,
            expandedWidth: expandedWidth,
            expandedHeight: expandedHeight,
            topPadding: max(safeAreaTop - 2, 6),
            settledBodyTop: settledBodyTop
        )
    }
}

// MARK: - Math

private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
    a + (b - a) * t
}

private func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = ((x - edge0) / (edge1 - edge0)).clamped(to: 0...1)
    return t * t * (3 - 2 * t)
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

// MARK: - Unified toast system (PR K)
//
// One presenter for every confirmation in the app. Glass pill that grows out of
// (just below) the Dynamic Island, never over the status bar. Duplicates
// coalesce (×N + bump + timer reset), only one is visible, the rest queue.

enum ModulaToastTone: Sendable {
    case success, info, warning, error

    var tint: Color {
        switch self {
        case .success: .green
        case .info: .accentColor
        case .warning: .orange
        case .error: .red
        }
    }

    /// Infer tone from the SF Symbol legacy `flash` callers pass.
    static func infer(symbol: String) -> ModulaToastTone {
        if symbol.contains("xmark.octagon") || symbol.contains("exclamationmark.octagon") { return .error }
        if symbol.contains("exclamationmark") || symbol.contains("slash") && symbol.contains("wifi") { return .warning }
        if symbol.contains("checkmark") || symbol.contains("fill") { return .success }
        return .info
    }
}

/// Which lane an island item travels in (Dynamic Island notifications,
/// 2026-12-16). One presenter, one visible item: a held error or a real
/// notification preempts a plain confirmation, an ongoing session
/// (refresh, publishing, installing) shows only when nothing higher is
/// up and resumes afterwards, and offline is the quiet persistent floor.
/// Calls are CallKit's, never an island banner.
enum ModulaIslandLane: Int, Sendable {
    case offline = 0
    case session = 1
    case confirmation = 2
    case notification = 3
    case heldError = 4
}

struct ModulaToast: Identifiable, Equatable {
    var id = UUID()
    var message: String
    var symbol: String
    var tone: ModulaToastTone
    var actionTitle: String?
    var action: (@MainActor () -> Void)?
    var count = 1
    var bump = 0
    /// Rich notification copy. When `title` is set the presenters draw the
    /// expanded island (avatar or symbol, title, up to two body lines);
    /// `message` stays the one-line/accessibility summary.
    var title: String? = nil
    var body: String? = nil
    var avatarURL: URL? = nil
    var avatarInitials: String? = nil
    /// Stable identity for coalescing bursts (one chat, one store error)
    /// even when the words change between arrivals.
    var dedupeKey: String? = nil
    /// Tap destination, distinct from the button `action`.
    var onTap: (@MainActor () -> Void)? = nil
    /// Run only when the person puts the item away (swipe, close, the
    /// VoiceOver Dismiss action) -- never on a programmatic clear, so a
    /// store error is cleared exactly once, by its owner.
    var onDismiss: (@MainActor () -> Void)? = nil
    var lane: ModulaIslandLane = .confirmation
    /// No timer at all: leaves on dismissal, its action, or a reset.
    var held = false
    var showsProgress = false
    /// A real fraction only; nil while `showsProgress` is indeterminate.
    var fraction: Double? = nil
    var accessibilityID: String? = nil
    var enqueuedAt = Date()
    /// Account generation this toast was shown under (find 136). A toast
    /// from a previous generation is never presented and its action —
    /// which may capture the previous account's ids — never fires.
    var generation = 0

    static func == (a: ModulaToast, b: ModulaToast) -> Bool {
        a.id == b.id && a.count == b.count && a.bump == b.bump && a.message == b.message
            && a.title == b.title && a.body == b.body && a.symbol == b.symbol
            && a.fraction == b.fraction && a.held == b.held && a.lane == b.lane
            && a.actionTitle == b.actionTitle && a.avatarURL == b.avatarURL
    }

    var isRich: Bool { title != nil }

    /// An action only counts when both presenters can actually render it
    /// as a button. A closure with no (or a blank) title is not a recovery
    /// path, and must never be the reason a toast is held on screen.
    var hasReachableAction: Bool {
        action != nil && !(actionTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Pure hold and queue rules for toasts (council session 2, accessibility).
///
/// A toast carrying Undo is the recovery path for hiding, archiving and
/// removing things, so while VoiceOver or Switch Control is running it is
/// not timed at all: it leaves when the action is used, when Dismiss is
/// chosen, on an account change, or when assistive tech is switched off
/// and the ordinary timer resumes. Toasts without an action keep their
/// timer either way, because their announcement already carried them.
///
/// Holding one toast must not swallow the next ones. With assistive tech
/// running, action toasts are never coalesced into one another (the old
/// coalesce replaced the Undo closure, which would have silently lost the
/// first recovery), are never dropped as duplicates, and are never evicted
/// to make room: each waits its turn and is announced when it is presented.
/// Ordinary confirmations keep a bound -- at most three wait behind a held
/// toast, oldest first out -- so a held Undo cannot be followed by a long
/// tail of stale confirmations. With assistive tech off, coalescing and
/// the three-toast queue are exactly what they were.
enum ModulaToastPolicy {
    static func autoDismissDelay(hasReachableAction: Bool,
                                 voiceOverRunning: Bool,
                                 switchControlRunning: Bool) -> Double? {
        if hasReachableAction && (voiceOverRunning || switchControlRunning) { return nil }
        return hasReachableAction ? 4.0 : 2.0
    }

    static func shouldCoalesce(current: ModulaToast,
                               incoming: ModulaToast,
                               assistiveTechRunning: Bool) -> Bool {
        guard current.lane == incoming.lane else { return false }
        let sameKey = current.dedupeKey != nil && current.dedupeKey == incoming.dedupeKey
        // Keyed items coalesce by key alone: two chats saying "ok" are
        // two notifications, and one store's error is never another's.
        if current.dedupeKey != nil || incoming.dedupeKey != nil {
            guard sameKey else { return false }
        } else {
            guard current.message == incoming.message else { return false }
        }
        // Either toast carrying a recovery action keeps them separate:
        // coalescing would replace one Undo closure with the other, or
        // bury an action inside a plain confirmation's timer.
        if assistiveTechRunning && (current.hasReachableAction || incoming.hasReachableAction) {
            return false
        }
        return true
    }

    static func enqueue(_ toast: ModulaToast,
                        into queue: [ModulaToast],
                        assistiveTechRunning: Bool) -> [ModulaToast] {
        var queue = queue
        // A burst under one stable key (three messages in one chat) is
        // one waiting item with the real count and the latest words.
        if let key = toast.dedupeKey,
           let index = queue.firstIndex(where: { $0.dedupeKey == key }) {
            if toast.lane == .heldError {
                queue[index].message = toast.message
                queue[index].onDismiss = toast.onDismiss
                queue[index].action = toast.action
                queue[index].actionTitle = toast.actionTitle
            } else {
                queue[index].count += 1
                queue[index].title = toast.title
                queue[index].body = toast.body
                queue[index].message = toast.message
                queue[index].onTap = toast.onTap
                queue[index].enqueuedAt = toast.enqueuedAt
            }
            return queue
        }
        if assistiveTechRunning && toast.hasReachableAction {
            queue.append(toast)
            return queue
        }
        guard toast.lane != .confirmation
                || !queue.contains(where: { $0.message == toast.message && $0.lane == .confirmation })
        else { return queue }
        if toast.lane.rawValue >= ModulaIslandLane.notification.rawValue {
            // Ahead of plain confirmations, behind anything its own lane
            // or higher already waiting, and never ahead of a recovery.
            let index = queue.firstIndex {
                $0.lane.rawValue < toast.lane.rawValue && !$0.hasReachableAction
            } ?? queue.endIndex
            queue.insert(toast, at: index)
            return queue
        }
        queue.append(toast)
        if assistiveTechRunning {
            // The bound is on plain confirmations alone (review
            // 6382509642). A held error has no button and a
            // notification's tap is not a reachable action, so counting
            // "no action" here evicted a persistent error waiting behind
            // a held Undo -- without dismissal, without clearing its
            // store. Held items, notifications and recoveries are never
            // in the pool.
            let plain = { (item: ModulaToast) in
                item.lane == .confirmation && !item.hasReachableAction && !item.held
            }
            while queue.filter(plain).count > 3,
                  let oldest = queue.firstIndex(where: plain) {
                queue.remove(at: oldest)
            }
        } else if queue.allSatisfy({ $0.lane == .confirmation }) {
            while queue.count > 3 { queue.removeFirst() }
        } else {
            while queue.filter({ $0.lane == .confirmation }).count > 3,
                  let oldest = queue.firstIndex(where: { $0.lane == .confirmation }) {
                queue.remove(at: oldest)
            }
        }
        return queue
    }

    // MARK: Island lanes (2026-12-16)

    /// The toast-shaped timer rule. Held items are never timed; a
    /// notification the person can open is not timed under assistive
    /// tech either (the same promise an Undo already had), and sighted
    /// it gets long enough to read two lines and decide.
    static func autoDismissDelay(for toast: ModulaToast,
                                 voiceOverRunning: Bool,
                                 switchControlRunning: Bool) -> Double? {
        if toast.held { return nil }
        let assistive = voiceOverRunning || switchControlRunning
        if assistive && (toast.hasReachableAction || toast.onTap != nil) { return nil }
        if toast.lane == .notification { return 5.0 }
        return autoDismissDelay(hasReachableAction: toast.hasReachableAction,
                                voiceOverRunning: voiceOverRunning,
                                switchControlRunning: switchControlRunning)
    }

    /// A held error or a real notification takes the island from a plain
    /// confirmation; the confirmation is re-queued, never dropped. An
    /// assistive-held recovery action is never preempted.
    static func shouldPreempt(current: ModulaToast, incoming: ModulaToast,
                              assistiveTechRunning: Bool) -> Bool {
        guard incoming.lane.rawValue > current.lane.rawValue else { return false }
        if assistiveTechRunning && current.hasReachableAction { return false }
        return true
    }

    /// Stale low-priority items waiting behind a held error are dropped
    /// rather than replayed minutes later. Held items and recovery
    /// actions never expire.
    static func pruneStale(_ queue: [ModulaToast], now: Date) -> [ModulaToast] {
        queue.filter { toast in
            if toast.held || toast.hasReachableAction { return true }
            let age = now.timeIntervalSince(toast.enqueuedAt)
            return toast.lane == .notification ? age <= 60 : age <= 15
        }
    }

    // MARK: Sessions

    /// Begin (or join) an ongoing session. Joining the same id is the
    /// rapid-refresh coalesce: one island item, one token, a holder
    /// count, so the first finisher cannot end the second's refresh.
    static func beginSession(id: String, title: String, symbol: String,
                             generation: Int, in sessions: [ModulaIslandSession])
        -> (sessions: [ModulaIslandSession], token: UUID) {
        var sessions = sessions.filter { $0.generation == generation }
        if let index = sessions.firstIndex(where: { $0.id == id }) {
            sessions[index].holders += 1
            sessions[index].suppressed = false
            return (sessions, sessions[index].token)
        }
        let session = ModulaIslandSession(id: id, title: title, symbol: symbol,
                                          generation: generation)
        sessions.append(session)
        return (sessions, session.token)
    }

    /// End one holder. A stale token (an earlier episode of the same id,
    /// or a previous account) ends nothing.
    static func endSession(id: String, token: UUID,
                           in sessions: [ModulaIslandSession]) -> [ModulaIslandSession] {
        var sessions = sessions
        guard let index = sessions.firstIndex(where: { $0.id == id && $0.token == token })
        else { return sessions }
        sessions[index].holders -= 1
        if sessions[index].holders <= 0 { sessions.remove(at: index) }
        return sessions
    }

    static func updateSession(id: String, title: String?, fraction: Double??,
                              in sessions: [ModulaIslandSession]) -> [ModulaIslandSession] {
        var sessions = sessions
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return sessions }
        if let title { sessions[index].title = title }
        if let fraction { sessions[index].fraction = fraction.map { min(max($0, 0), 1) } }
        return sessions
    }
}

/// One ongoing piece of real work in the island: a refresh, a publish,
/// an install. `fraction` is set only from a real progress feed.
struct ModulaIslandSession: Identifiable, Equatable {
    var id: String
    var title: String
    var symbol: String
    var fraction: Double? = nil
    var holders = 1
    var generation: Int
    var token = UUID()
    var toastID = UUID()
    /// Swiped away by the person; the work continues, the island rests.
    var suppressed = false

    var toast: ModulaToast {
        ModulaToast(id: toastID, message: title, symbol: symbol, tone: .info,
                    dedupeKey: "session.\(id)", lane: .session,
                    showsProgress: true, fraction: fraction, generation: generation)
    }
}

@MainActor
@Observable
final class ModulaToastCenter {
    static let shared = ModulaToastCenter()

    private(set) var current: ModulaToast?
    private var queue: [ModulaToast] = []
    private(set) var sessions: [ModulaIslandSession] = []
    private(set) var offline = false
    private var offlineSuppressed = false
    private var offlineToastID = UUID()
    @ObservationIgnored private var identityKey: String?
    @ObservationIgnored private var identityKeyLearned = false
    /// Recent notification event ids, so the socket and a foreground
    /// push carrying the same message show it once, not as a burst of two.
    @ObservationIgnored private var seenNotificationEvents: [String] = []
    private var timer: Task<Void, Never>?
    /// The item `advance()` removed from the queue and is sleeping
    /// before presenting, and that sleeping task. Tracked so a held
    /// error cleared in the gap (its screen left) is cancelled rather
    /// than presented afterwards (review 6382509642).
    @ObservationIgnored private var pendingAdvance: ModulaToast?
    @ObservationIgnored private var advanceTask: Task<Void, Never>?
    /// Which banner instances currently own each held-error key. Two
    /// screens can share one key and store (Channels list/detail,
    /// InMail inbox/thread); the item leaves only when the last owner
    /// goes, so a disappearing instance can never clear the item
    /// another just presented, whatever SwiftUI's order.
    @ObservationIgnored private var heldErrorOwners: [String: Set<UUID>] = [:]
    private(set) var paused = false
    /// Bumped on every account change. Purging current/queue is not quite
    /// enough on its own: a dismiss already sleeping between toasts, or a
    /// timer already armed, holds the old toast outside both — the
    /// generation check is what stops those landing under the next account.
    private(set) var generation = 0
    @ObservationIgnored private var assistiveTechObservers: [NSObjectProtocol] = []

    init() {
        // The hold is a live condition, not a present-time snapshot:
        // switching VoiceOver or Switch Control on must stop a timer
        // already counting down an Undo, and switching it off must let
        // a held toast time out normally instead of sitting there.
        for name in [UIAccessibility.voiceOverStatusDidChangeNotification,
                     UIAccessibility.switchControlStatusDidChangeNotification] {
            assistiveTechObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.restartTimer() }
                }
            )
        }
    }

    private var assistiveTechRunning: Bool {
        UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
    }

    /// Find 136: nothing a previous account queued, paused or armed may
    /// appear — or run its Undo closure — under the next one.
    func resetForAccountChange() {
        generation &+= 1
        timer?.cancel()
        timer = nil
        advanceTask?.cancel()
        advanceTask = nil
        pendingAdvance = nil
        heldErrorOwners = [:]
        current = nil
        queue = []
        sessions = []
        seenNotificationEvents = []
        offlineSuppressed = false
        paused = false
    }

    /// An acting-identity switch is a reset too: a notification composed
    /// under one identity never survives into another. The first key
    /// learned at launch resets nothing.
    func setIdentityKey(_ key: String?) {
        guard identityKeyLearned else {
            identityKeyLearned = true
            identityKey = key
            return
        }
        guard identityKey != key else { return }
        identityKey = key
        resetForAccountChange()
    }

    /// What the island shows right now: the timed/held item first, then
    /// the newest ongoing session, then the offline floor. Observed only
    /// by the toast window -- never by Home or any list.
    var visible: ModulaToast? {
        if let current { return current }
        if let session = sessions.last(where: { !$0.suppressed && $0.generation == generation }) {
            return session.toast
        }
        guard offline, !offlineSuppressed else { return nil }
        return ModulaToast(id: offlineToastID,
                           message: "You're offline. Showing saved content",
                           symbol: "wifi.slash", tone: .warning,
                           dedupeKey: "offline", lane: .offline,
                           generation: generation)
    }

    func show(_ message: String, symbol: String, tone: ModulaToastTone? = nil,
              actionTitle: String? = nil, action: (@MainActor () -> Void)? = nil) {
        ModulaToastWindow.installIfNeeded()
        let resolvedTone = tone ?? ModulaToastTone.infer(symbol: symbol)
        admit(ModulaToast(message: message, symbol: symbol, tone: resolvedTone,
                          actionTitle: actionTitle, action: action, generation: generation))
    }

    /// Device-local switch for the notification lane only (Settings ->
    /// Notifications -> Push). Errors, refresh and confirmations are the
    /// app answering the person, so they are never gated by it.
    nonisolated static let inAppBannersKey = "settings.notifications.inAppBanners"
    static var inAppBannersEnabled: Bool {
        UserDefaults.standard.object(forKey: inAppBannersKey) as? Bool ?? true
    }

    /// A real notification: an incoming message, a foreground push.
    /// Callers compose and vet the copy (preview setting, quiet hours,
    /// lock); the centre only lanes, coalesces and times it.
    /// Returns whether an item was actually admitted, so a foreground
    /// push dropped for banners-off or an already-seen event does not
    /// still play its sound over nothing.
    @discardableResult
    func notify(title: String, body: String?, symbol: String = "bell.fill",
                avatarURL: URL? = nil, avatarInitials: String? = nil,
                dedupeKey: String, eventID: String? = nil,
                onTap: (@MainActor () -> Void)? = nil) -> Bool {
        guard Self.inAppBannersEnabled else { return false }
        if let eventID {
            guard !seenNotificationEvents.contains(eventID) else { return false }
            seenNotificationEvents.append(eventID)
            if seenNotificationEvents.count > 64 { seenNotificationEvents.removeFirst(seenNotificationEvents.count - 64) }
        }
        ModulaToastWindow.installIfNeeded()
        let summary = body.map { $0.isEmpty ? title : "\(title). \($0)" } ?? title
        admit(ModulaToast(message: summary, symbol: symbol, tone: .info,
                          title: title, body: body, avatarURL: avatarURL,
                          avatarInitials: avatarInitials, dedupeKey: dedupeKey,
                          onTap: onTap, lane: .notification, generation: generation))
        return true
    }

    /// A store failure that stays until the person puts it away. The same
    /// key updates in place; `onDismiss` clears the owning store.
    func showHeldError(key: String, message: String,
                       symbol: String = "exclamationmark.triangle",
                       accessibilityID: String? = nil,
                       actionTitle: String? = nil,
                       action: (@MainActor () -> Void)? = nil,
                       owner: UUID? = nil,
                       onDismiss: (@MainActor () -> Void)? = nil) {
        ModulaToastWindow.installIfNeeded()
        if let owner { heldErrorOwners[key, default: []].insert(owner) }
        if var pending = pendingAdvance, pending.dedupeKey == key, pending.lane == .heldError {
            // Already captured by a sleeping advance: update that item
            // in place rather than presenting a second copy beside it.
            pending.message = message
            pending.onDismiss = onDismiss
            pending.action = action
            pending.actionTitle = actionTitle
            pendingAdvance = pending
            return
        }
        if var shown = current, shown.dedupeKey == key, shown.lane == .heldError {
            shown.message = message
            shown.onDismiss = onDismiss
            shown.action = action
            shown.actionTitle = actionTitle
            current = shown
            return
        }
        admit(ModulaToast(message: message, symbol: symbol, tone: .error,
                          actionTitle: actionTitle, action: action,
                          dedupeKey: key, onDismiss: onDismiss,
                          lane: .heldError, held: true,
                          accessibilityID: accessibilityID, generation: generation))
    }

    /// The owning screen left, or its error resolved: drop the held item
    /// without running its dismissal (the store is not the person's tap).
    /// With an owner token the item drops only when the last owner of
    /// the key goes; a stale token (a previous account's banner) removes
    /// nothing another owner still holds. An item already captured by a
    /// sleeping advance is cancelled in the gap, never presented after
    /// its screen left, and the queue moves on without it.
    func clearHeldError(key: String, owner: UUID? = nil) {
        if let owner {
            heldErrorOwners[key]?.remove(owner)
            if let remaining = heldErrorOwners[key], !remaining.isEmpty { return }
        }
        heldErrorOwners[key] = nil
        queue.removeAll { $0.dedupeKey == key && $0.lane == .heldError }
        if let pending = pendingAdvance, pending.dedupeKey == key, pending.lane == .heldError {
            advanceTask?.cancel()
            advanceTask = nil
            pendingAdvance = nil
            if current == nil { advance() }
            return
        }
        guard let shown = current, shown.dedupeKey == key, shown.lane == .heldError else { return }
        timer?.cancel()
        current = nil
        advance()
    }

    // MARK: Sessions

    @discardableResult
    func beginSession(id: String, title: String, symbol: String = "arrow.clockwise") -> UUID {
        ModulaToastWindow.installIfNeeded()
        let isNew = !sessions.contains { $0.id == id }
        let result = ModulaToastPolicy.beginSession(
            id: id, title: title, symbol: symbol, generation: generation, in: sessions)
        sessions = result.sessions
        if isNew { AccessibilityNotification.Announcement(title).post() }
        return result.token
    }

    func updateSession(id: String, title: String? = nil, fraction: Double?? = nil) {
        // Progress callbacks fire often, including with no session up
        // or no change; assigning the array anyway invalidates the
        // toast window for nothing.
        let updated = ModulaToastPolicy.updateSession(id: id, title: title,
                                                      fraction: fraction, in: sessions)
        if updated != sessions { sessions = updated }
    }

    func endSession(id: String, token: UUID) {
        sessions = ModulaToastPolicy.endSession(id: id, token: token, in: sessions)
    }

    /// One real refresh in the island, ending neutrally: the stores
    /// swallow their own errors, so completion here never claims
    /// "Updated", a count, or success the caller did not prove.
    ///
    /// The work itself is never delayed -- this returns the moment it
    /// finishes. The *presentation* has a floor, though: #901 had
    /// none, the morph took longer than a fast Home refresh, and on
    /// Andrei's phone refresh looked exactly like before
    /// (2026-12-17). A session that cannot finish arriving is not a
    /// presentation; the island completes its morph, holds a beat,
    /// then melts back on its own task.
    func runRefresh(id: String = "refresh", title: String = "Refreshing",
                    minimumPresentation: Double = 1.05,
                    _ action: () async -> Void) async {
        let token = beginSession(id: id, title: title)
        let started = Date()
        await action()
        let remaining = minimumPresentation - Date().timeIntervalSince(started)
        guard remaining > 0 else {
            endSession(id: id, token: token)
            return
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(remaining * 1000)))
            self?.endSession(id: id, token: token)
        }
    }

    func setOffline(_ value: Bool) {
        guard offline != value else { return }
        offline = value
        offlineSuppressed = false
        if value { offlineToastID = UUID(); ModulaToastWindow.installIfNeeded() }
    }

    /// One burst item with the real count and the latest words, whether
    /// it is on the island now or captured by a sleeping advance.
    private func coalesced(_ existing: ModulaToast, with toast: ModulaToast) -> ModulaToast {
        var shown = existing
        shown.count += 1
        shown.bump += 1
        if toast.hasReachableAction { shown.action = toast.action; shown.actionTitle = toast.actionTitle }
        if toast.lane == .notification {
            shown.title = toast.title
            shown.body = toast.body
            shown.message = toast.message
            shown.onTap = toast.onTap
            shown.avatarURL = toast.avatarURL
            shown.avatarInitials = toast.avatarInitials
        }
        return shown
    }

    /// A preempting arrival must not jump over its own burst (review
    /// 6383334654). `admit` coalesces against the shown or pending
    /// item, and `enqueue` merges a waiting same-key item, but the
    /// preempt paths did neither for the queue: a chat whose first
    /// message queued behind a paused confirmation (or behind a
    /// pending recovery) showed the second message with count 1,
    /// then replayed the stale first one afterwards. Take every
    /// queued item under the same key and lane out of the queue
    /// before presenting, and for a notification carry its real
    /// count into the latest words. A held error keeps the incoming
    /// item as it is, exactly as its in-place updates do -- errors
    /// are not a burst count.
    private func absorbingQueuedSameKey(_ toast: ModulaToast) -> ModulaToast {
        guard let key = toast.dedupeKey else { return toast }
        let queued = queue.filter { $0.dedupeKey == key && $0.lane == toast.lane }
        guard !queued.isEmpty else { return toast }
        queue.removeAll { $0.dedupeKey == key && $0.lane == toast.lane }
        var merged = toast
        if toast.lane == .notification {
            merged.count += queued.reduce(0) { $0 + $1.count }
        }
        return merged
    }

    private func admit(_ toast: ModulaToast) {
        if let shown = current, shown.generation == generation,
           ModulaToastPolicy.shouldCoalesce(current: shown, incoming: toast,
                                            assistiveTechRunning: assistiveTechRunning) {
            current = coalesced(shown, with: toast)
            HapticEngine.shared.play(.selection)
            restartTimer()
            return
        }
        if let shown = current {
            if !paused, ModulaToastPolicy.shouldPreempt(
                current: shown, incoming: toast, assistiveTechRunning: assistiveTechRunning) {
                timer?.cancel()
                let arrival = absorbingQueuedSameKey(toast)
                queue.insert(shown, at: 0)
                present(arrival)
                return
            }
            queue = ModulaToastPolicy.enqueue(toast, into: queue,
                                               assistiveTechRunning: assistiveTechRunning)
            return
        }
        if let pending = pendingAdvance {
            // The 260 ms gap is not an empty island (review 6382664191):
            // the pending item already owns it, so an arrival here is
            // laned against that item exactly as it would be against a
            // shown one. Presenting it merely because `current` is nil
            // let a dismissal inside the gap run advance() a second
            // time and overwrite the single pending slot, losing a held
            // error outright -- neither shown, queued, nor dismissed.
            if pending.generation == generation,
               ModulaToastPolicy.shouldCoalesce(current: pending, incoming: toast,
                                                assistiveTechRunning: assistiveTechRunning) {
                // A burst continuing into the gap stays one item with
                // the real count; the sleeping task presents the
                // tracked value, so the latest words are what shows.
                pendingAdvance = coalesced(pending, with: toast)
                return
            }
            if !paused, ModulaToastPolicy.shouldPreempt(
                current: pending, incoming: toast, assistiveTechRunning: assistiveTechRunning) {
                // A higher lane in the gap -- a held error over a pending
                // confirmation -- takes the island now, and the pending
                // item goes back to the head of the queue, never dropped.
                // shouldPreempt already refuses an assistive-held
                // recovery, and a paused island is not preempted either,
                // so both keep their place and the arrival queues below.
                advanceTask?.cancel()
                advanceTask = nil
                pendingAdvance = nil
                let arrival = absorbingQueuedSameKey(toast)
                queue.insert(pending, at: 0)
                present(arrival)
                return
            }
            queue = ModulaToastPolicy.enqueue(toast, into: queue,
                                               assistiveTechRunning: assistiveTechRunning)
            return
        }
        present(toast)
    }

    private func present(_ toast: ModulaToast) {
        guard toast.generation == generation else { return }
        current = toast
        let announcement = toast.hasReachableAction
            ? toast.actionTitle.map { "\(toast.message). \($0) available" } ?? toast.message
            : toast.message
        AccessibilityNotification.Announcement(announcement).post()
        switch toast.tone {
        case .error, .warning: HapticEngine.shared.play(.lightImpact)
        default: HapticEngine.shared.play(.selection)
        }
        restartTimer()
    }

    private func restartTimer() {
        timer?.cancel()
        guard !paused, let toast = current else { return }
        // Nil is the held case: no timer is armed at all, rather than a
        // longer one. Re-evaluated on every assistive-tech status change.
        guard let hold = ModulaToastPolicy.autoDismissDelay(
            for: toast,
            voiceOverRunning: UIAccessibility.isVoiceOverRunning,
            switchControlRunning: UIAccessibility.isSwitchControlRunning
        ) else { return }
        let id = toast.id
        let armed = generation
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(hold))
            guard !Task.isCancelled, let self, self.generation == armed, self.current?.id == id else { return }
            self.expireCurrent()
        }
    }

    func setPaused(_ value: Bool) {
        paused = value
        if value { timer?.cancel() } else { restartTimer() }
    }

    /// The timer ran out: the item leaves, but nobody dismissed it, so a
    /// store's error is never cleared from here (held items have no timer
    /// anyway; this keeps the two doors distinct).
    private func expireCurrent() {
        timer?.cancel()
        current = nil
        advance()
    }

    func dismiss() {
        guard let shown = current else {
            // A session or the offline floor was swiped away: the work
            // and the state continue, the island rests until they change.
            if let index = sessions.lastIndex(where: { !$0.suppressed }) {
                sessions[index].suppressed = true
            } else if offline {
                offlineSuppressed = true
            }
            return
        }
        timer?.cancel()
        current = nil
        if shown.generation == generation { shown.onDismiss?() }
        advance()
    }

    private func advance() {
        // One pending slot, one owner (review 6382664191): until the
        // sleeping task presents its item, or a clear or reset cancels
        // it, no second advance may remove the next queued item and
        // overwrite the slot -- the first task would wake to a different
        // id, return, and its item would be gone without a dismissal.
        guard pendingAdvance == nil else { return }
        queue.removeAll { $0.generation != generation }
        queue = ModulaToastPolicy.pruneStale(queue, now: Date())
        guard !queue.isEmpty else { return }
        let next = queue.removeFirst()
        pendingAdvance = next
        let armed = generation
        advanceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            // An account change during the gap drops `next` outright — it
            // is not re-queued behind the next account's toasts. So does
            // a held-error clear in the gap: the pending item must still
            // be this one, and the value presented is the tracked one,
            // so an in-place update during the sleep is what shows.
            guard !Task.isCancelled, let self, self.generation == armed,
                  let pending = self.pendingAdvance, pending.id == next.id,
                  pending.generation == armed else { return }
            self.pendingAdvance = nil
            self.advanceTask = nil
            guard self.current == nil else { self.queue.insert(pending, at: 0); return }
            self.present(pending)
        }
    }

    func performAction() {
        // The closure captures ids from the account that showed the toast;
        // a stale one is dropped, never run under whoever signed in since.
        guard let toast = current, toast.generation == generation else {
            current = nil
            return
        }
        toast.action?()
        dismiss()
    }

    /// Tap opens the destination the notification was composed with.
    func performTap() {
        guard let toast = current, toast.generation == generation, let onTap = toast.onTap else { return }
        timer?.cancel()
        current = nil
        onTap()
        advance()
    }
}

/// The one island item both presenters draw: the black Dynamic Island
/// morph and the glass fallback (no island, Reduce Motion, landscape).
/// Message and buttons stay separate accessibility elements -- they used
/// to be combined into one static text, which left the Undo button
/// inside it unreachable by VoiceOver and Switch Control while the
/// announcement promised it. The symbol is decorative and the repeat
/// count is folded into the label, so the tree is the words, then the
/// buttons. No AppEnvironment is read here: the toast window has none,
/// and the avatar is cache-only for exactly that reason.
struct ModulaIslandToastContent: View {
    var toast: ModulaToast
    var center: ModulaToastCenter
    /// True on the black island material, false on the glass pill.
    var dark: Bool
    var calm: Bool
    var maxWidth: CGFloat

    private var primary: Color { dark ? .white : .primary }
    private var secondary: Color { dark ? .white.opacity(0.72) : .secondary }

    var body: some View {
        // Telegram's banner discipline: the circular mark (photo,
        // initials or tone disc) is optically centred against the
        // words at any height — one clean row, never top-hung.
        HStack(alignment: .center, spacing: 10) {
            leading
            words
            if toast.count > 1 {
                Text("×\(toast.count)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(secondary)
                    .contentTransition(.numericText())
                    .accessibilityHidden(true)
            }
            if toast.hasReachableAction, let title = toast.actionTitle {
                Button(title) { center.performAction() }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plain)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    // A real pill, not bare text floating on the
                    // material: on the black island a quiet white
                    // capsule, on glass a soft accent wash.
                    .background(Capsule().fill(dark ? Color.white.opacity(0.16)
                                                  : Color.accentColor.opacity(0.12)))
                    .contentShape(Capsule())
                    .padding(.leading, ModulaSpacing.xxs)
                    .accessibilityIdentifier("shell.toast.action")
                    .accessibilityAction(named: "Dismiss") { center.dismiss() }
            }
            if toast.held {
                Button { center.dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
                .accessibilityIdentifier("shell.toast.dismiss")
            }
        }
        .padding(.horizontal, toast.isRich ? 14 : ModulaLayout.contentInset)
        .padding(.vertical, toast.isRich ? 10 : 0)
        .frame(minWidth: toast.showsProgress ? 196 : nil, minHeight: toast.showsProgress ? 52 : 46)
        .frame(maxWidth: maxWidth)
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onTapGesture { if toast.onTap != nil { center.performTap() } }
    }

    @ViewBuilder
    private var leading: some View {
        if toast.showsProgress {
            progressMark
                .accessibilityHidden(true)
        } else if toast.isRich, toast.avatarURL != nil || toast.avatarInitials != nil {
            IslandCachedAvatar(url: toast.avatarURL, initials: toast.avatarInitials ?? "",
                               dark: dark)
                .accessibilityHidden(true)
        } else {
            // The tone chip: the symbol sits in a soft disc of its
            // own tone, so the row opens with a designed mark
            // instead of a bare glyph floating on the material.
            Image(systemName: toast.symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(toast.tone.tint)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 30, height: 30)
                .background(Circle().fill(toast.tone.tint.opacity(dark ? 0.28 : 0.15)))
                .contentTransition(calm ? .identity : .symbolEffect(.replace))
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var progressMark: some View {
        if let fraction = toast.fraction {
            // A real fraction, drawn as a ring; never a percentage the
            // feed did not send.
            ZStack {
                Circle().stroke(secondary.opacity(0.35), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: max(fraction, 0.02))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 18, height: 18)
            .animation(calm ? nil : .easeOut(duration: 0.2), value: fraction)
        } else {
            ProgressView()
                .controlSize(.regular)
                .tint(dark ? .white : Color.accentColor)
        }
    }

    @ViewBuilder
    private var words: some View {
        if let title = toast.title {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(primary)
                    .lineLimit(1)
                if let body = toast.body, !body.isEmpty {
                    Text(body)
                        .font(.subheadline)
                        .foregroundStyle(secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityIdentifier(toast.accessibilityID ?? "shell.toast")
            .accessibilityAddTraits(toast.onTap == nil ? [] : .isButton)
            .accessibilityAction { if toast.onTap != nil { center.performTap() } }
            .accessibilityAction(named: "Dismiss") { center.dismiss() }
        } else {
            Text(toast.message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(primary)
                .lineLimit(toast.held ? 3 : 2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(label)
                .accessibilityIdentifier(toast.accessibilityID ?? "shell.toast")
                .accessibilityAction(named: "Dismiss") { center.dismiss() }
        }
    }

    private var label: String {
        toast.count > 1 ? "\(toast.message), ×\(toast.count)" : toast.message
    }
}

/// Cache-only avatar for the toast window. `ModulaAvatar` and
/// `ModulaRemoteImage` read AppEnvironment, which this window does not
/// inject -- using either here would crash. A photo already decoded for
/// a list (the shared small tier, same `avatar:` key) shows at once;
/// anything else is the person's initials, never a network fetch from
/// a notification and never a previous account's pixels (the account
/// reset purges the whole cache).
private struct IslandCachedAvatar: View {
    var url: URL?
    var initials: String
    var dark: Bool

    var body: some View {
        Group {
            if let url, let image = ModulaRemoteImageCache.shared.image(for: "avatar:\(url.path)") {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Circle()
                    .fill(Color.accentColor.opacity(dark ? 0.35 : 0.18))
                    .overlay(
                        Text(initials.isEmpty ? "m" : initials)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(dark ? .white : Color.accentColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    )
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(Circle())
    }
}

/// Which presenter a toast takes, kept pure so the matrix can be
/// proved without a phone. On a Dynamic Island device in portrait
/// the island always presents: the gooey morph when motion is
/// allowed, the settled island body (fade only) when the motion
/// policy is reduced. The detached glass pill remains for
/// notch/bar devices and for landscape, where the island sits on
/// the side and cannot host a top-centre item.
enum ModulaToastPresenterChoice: Equatable {
    case islandMorph
    case islandSettled
    case glass

    static func resolve(style: IslandBannerMetrics.Style, calm: Bool, portrait: Bool) -> Self {
        guard style == .island, portrait else { return .glass }
        return calm ? .islandSettled : .islandMorph
    }
}

struct ModulaToastHost: View {
    @State private var center = ModulaToastCenter.shared
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ModulaLivePalette private var palette
    @GestureState private var drag: CGFloat = 0
    @State private var bumpScale: CGFloat = 1

    private var calm: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    var body: some View {
        GeometryReader { geo in
            let metrics = IslandBannerMetrics.resolve(safeAreaTop: ModulaToastWindow.effectiveSafeAreaTop(geo.safeAreaInsets.top), containerWidth: geo.size.width)
            ZStack {
                // An island phone in portrait always presents from
                // the island. Calm (Reduce Motion, Extra motion
                // reduction, Passenger Calm, thermal shed) changes
                // HOW it presents -- settled body, fade only -- never
                // WHERE: before this, any reduced-motion state
                // silently swapped every confirmation for a detached
                // glass pill under the header, so on a calm phone
                // only the pull seed (motion-exempt by design) ever
                // touched the island (Andrei, 2026-12-18: "it's only
                // refresh... it also needs to be the rest").
                switch ModulaToastPresenterChoice.resolve(
                    style: metrics.style, calm: calm,
                    portrait: geo.size.height >= geo.size.width) {
                case .islandMorph, .islandSettled:
                    IslandToastPresenter(center: center, metrics: metrics, containerWidth: geo.size.width, calm: calm)
                case .glass:
                    glassHost(geo)
                }
                IslandSendLayer(size: geo.size, safeTop: geo.safeAreaInsets.top, calm: calm)
            }
        }
    }

    @ViewBuilder
    private func glassHost(_ geo: GeometryProxy) -> some View {
        Group {
            // Just below the island / notch, inside the safe area.
            // Below the navigation header (44 pt bar + a little air), so a toast such as
            // "Message sent · Undo" never covers the chat title or its buttons.
            // The toast window's own inset can be small (see
            // effectiveSafeAreaTop); trusting it here laid the
            // glass pill over the header and the identity's
            // joined line (2026-12-17 video). The app windows'
            // real inset puts it below the bar in every host.
            let top = geo.size.width > geo.size.height ? 12 : max(ModulaToastWindow.effectiveSafeAreaTop(geo.safeAreaInsets.top), 20) + 52
            ZStack(alignment: .top) {
                if let toast = center.visible {
                    pill(toast)
                        .id(toast.id)
                        .scaleEffect(bumpScale)
                        .offset(y: min(drag, 0))
                        .padding(.top, top)
                        .padding(.horizontal, ModulaSpacing.lg)
                        .transition(calm
                            ? .opacity
                            : .asymmetric(
                                insertion: .scale(scale: 0.35, anchor: .top).combined(with: .offset(y: -top * 0.6)).combined(with: .opacity),
                                removal: .scale(scale: 0.5, anchor: .top).combined(with: .offset(y: -top * 0.6)).combined(with: .opacity)
                            ))
                        .gesture(swipe)
                        .onLongPressGesture(minimumDuration: 0.05, maximumDistance: 30, pressing: { center.setPaused($0) }, perform: {})
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: .top)
            .animation(calm ? .easeOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 0.78), value: center.visible?.id)
            .onChange(of: center.visible?.bump) { _, _ in
                guard !calm else { return }
                bumpScale = 1.06
                withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) { bumpScale = 1 }
            }
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($drag) { value, state, _ in state = value.translation.height }
            .onEnded { value in
                if value.translation.height < -16 || value.predictedEndTranslation.height < -40 {
                    center.dismiss()
                }
            }
    }

    private func pill(_ toast: ModulaToast) -> some View {
        let shape = RoundedRectangle(cornerRadius: toast.isRich || toast.held ? 28 : 999,
                                     style: .continuous)
        return ModulaIslandToastContent(toast: toast, center: center, dark: false,
                                        calm: calm, maxWidth: 420)
            .background {
                if reduceTransparency { shape.fill(palette.surface) }
            }
            .modulaGlass(in: shape)
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            .fixedSize(horizontal: false, vertical: true)
    }
}


// MARK: - Island toast: emerges from and melts back into the Dynamic Island

/// Same metaball technique as Settings' Telegram avatar merge (`IslandAvatarMerge`):
/// black shapes drawn in a Canvas layer with blur + alpha threshold so the island
/// capsule and the growing toast body fuse with a gooey neck. Only used on Dynamic
/// Island devices in portrait: with motion allowed it flows, with the motion
/// policy reduced the same silhouette fades settled in place; everything else
/// (notch/bar devices, landscape) uses the glass pill.
private struct IslandToastPresenter: View {
    var center: ModulaToastCenter
    var metrics: IslandBannerMetrics
    var containerWidth: CGFloat
    /// Reduced motion: the settled island body fades in and out;
    /// no morph, no blur, no bump. The surface is the same island.
    var calm: Bool

    @State private var displayed: ModulaToast?
    @State private var morph: CGFloat = 0
    @State private var contentSize = CGSize(width: 200, height: 44)
    @State private var generation = 0
    @State private var bumpScale: CGFloat = 1
    @State private var calmOpacity: Double = 0
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        // Swiping up pulls the toast back toward the island.
        let pull = !calm && drag < 0 ? max(0, 1 + drag / 140) : 1
        let m = morph * pull
        ZStack(alignment: .top) {
            if let toast = displayed {
                IslandToastMorph(metrics: metrics, containerWidth: containerWidth,
                                 bodySize: contentSize, morph: m, bump: bumpScale)
                    .allowsHitTesting(false)
                content(toast)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { contentSize = $0 }
                    .opacity(Double(smoothstepToast(0.5, 0.88, m)))
                    .blur(radius: (1 - smoothstepToast(0.5, 0.92, m)) * 5)
                    .scaleEffect(bumpScale * (0.9 + 0.1 * smoothstepToast(0.45, 1, m)), anchor: .top)
                    .padding(.top, bodyTop(m))
                    .gesture(swipe)
                    .onLongPressGesture(minimumDuration: 0.05, maximumDistance: 30, pressing: { center.setPaused($0) }, perform: {})
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(edges: .top)
        // Calm: the settled silhouette fades as one shape; there is
        // no morph for the fade to travel through.
        .opacity(calm ? calmOpacity : 1)
        .onAppear { sync(center.visible) }
        // Find 136: `displayed` outlives `current` by the closing morph, so
        // an account change cuts it at once rather than fading the previous
        // account's words out over the next account's screen.
        .onChange(of: center.generation) { _, _ in
            generation += 1
            displayed = nil
            morph = 0
            calmOpacity = 0
        }
        .onChange(of: center.visible?.id) { _, _ in sync(center.visible) }
        // Same item, new words or a real progress fraction: update in
        // place, never re-morph.
        .onChange(of: center.visible) { _, next in
            if let next, next.id == displayed?.id { displayed = next }
        }
        .onChange(of: center.visible?.bump) { _, _ in
            guard !calm else { return }
            bumpScale = 1.05
            withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) { bumpScale = 1 }
        }
    }

    /// Top of the toast body: tucked into the island at 0, hanging
    /// from it at 1. The silhouette reads the same numbers, so the
    /// words can never sit in a body the black shape left behind.
    private func bodyTop(_ m: CGFloat) -> CGFloat {
        IslandToastGeometry.bodyTop(metrics: metrics, morph: m)
    }

    private func sync(_ next: ModulaToast?) {
        generation += 1
        let gen = generation
        if let next {
            if calm {
                // Reduced motion: no morph. The settled silhouette
                // (island + neck + body at morph 1) fades in and
                // out in place -- the confirmation still comes from
                // the island, it simply does not travel to get there.
                displayed = next
                morph = 1
                withAnimation(.easeOut(duration: 0.16)) { calmOpacity = 1 }
                return
            }
            if displayed != nil, morph > 0.85 {
                // Already open: swap content in place.
                withAnimation(.easeInOut(duration: 0.2)) { displayed = next }
                return
            }
            displayed = next
            morph = 0
            // The liquid flow: a soft, under-damped spring so the
            // shape pours out of the cutout, overshoots a breath
            // past settled (the geometry follows it, capped) and
            // settles -- Telegram's banner elasticity, not a cut.
            // The old 0.36/0.78 spring was over before the eye
            // could follow it and read as instant on device.
            withAnimation(.spring(response: 0.52, dampingFraction: 0.66)) { morph = 1 }
            return
        }
        guard displayed != nil else { return }
        if calm {
            withAnimation(.easeOut(duration: 0.14)) { calmOpacity = 0 }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(160))
                guard gen == generation, center.visible == nil else { return }
                displayed = nil
            }
            return
        }
        // The melt back: the same film in reverse -- body shrinks,
        // bead reforms, strand swallows it into the cutout. Nearly
        // critically damped so it pours home without bouncing,
        // and the view outlives the whole journey.
        withAnimation(.spring(response: 0.46, dampingFraction: 0.86)) { morph = 0 }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(580))
            guard gen == generation, center.visible == nil else { return }
            displayed = nil
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($drag) { value, state, _ in state = value.translation.height }
            .onEnded { value in
                if value.translation.height < -16 || value.predictedEndTranslation.height < -40 {
                    // Continue from the pulled position so it keeps melting upward.
                    if !calm { morph = max(0, 1 + value.translation.height / 140) }
                    center.dismiss()
                }
            }
    }

    private func content(_ toast: ModulaToast) -> some View {
        ModulaIslandToastContent(toast: toast, center: center, dark: true, calm: calm,
                                 maxWidth: containerWidth - 32)
            .frame(width: toast.isRich ? min(containerWidth - 32, 380) : nil)
            .fixedSize(horizontal: !toast.isRich && !toast.held, vertical: true)
            // `displayed` outlives `visible` by the closing morph; a toast
            // already dismissed must not leave a focusable Undo behind it.
            .accessibilityHidden(center.visible?.id != toast.id)
    }
}

/// The island silhouette's measures, pure so the connection can
/// be proved without a phone.
///
/// The settled body used to hang 8 pt below the island while its
/// neck was deliberately shrunk to 40% on arrival -- a 10.4 pt
/// ellipse starting 12 pt above the island's foot, ending before
/// the island did. Nothing bridged the gap at rest, so a refresh
/// read as a detached black pill that happened to be near the
/// Dynamic Island (Andrei, 2026-12-17: pull to refresh is not
/// coming from the Dynamic Island). The neck now overlaps the
/// island and the body at every morph value, including settled:
/// one black shape, anchored on the cutout, for the whole session.
///
/// Apple's limit, stated plainly: no app can draw inside the
/// hardware Dynamic Island, and a Live Activity is for an ongoing
/// activity the person leaves the app with, not an in-app refresh
/// spinner. What an app can do -- and this does -- is align a
/// black seed exactly on the cutout and grow the state out of it,
/// in the app's own window. A system expansion (screen recording,
/// a call) owns the island while it is up and will cover the seed's
/// middle; the body and neck below it stay visible.
///
/// 2026-12-19: the settle moved — from the island's foot to
/// below the navigation header (see bodyTop). Hanging in the
/// header band was the deeper fault: that band has only ~116 pt
/// of free middle, so no real message fits it and the body
/// covered the wordmark or the header capsule on every
/// presentation. The neck's span grew with the settle; the
/// connection proof is unchanged in kind.
enum IslandToastGeometry {
    /// How far the neck reaches into the island and into the body,
    /// so blur and threshold can never pinch it apart.
    static let neckOverlap: CGFloat = 14
    /// How far past settled the expansion spring's overshoot may
    /// carry the geometry. The spring itself settles near 0.06;
    /// the cap keeps a wild value from blowing the shape up.
    static let maxOvershoot: CGFloat = 0.16

    struct Layout: Equatable {
        var island: CGRect
        var body: CGRect
        var neck: CGRect
        /// The liquid bead that leads the flow out of the island:
        /// it swells at the cutout's foot, rides the neck down
        /// into the forming body and is absorbed before the shape
        /// settles. Zero-size at rest and at settled.
        var drip: CGRect
        var stretch: CGFloat
        var widen: CGFloat
        /// 0 at rest and at settled, 1 mid-flow: the shape is
        /// travelling, not parked.
        var flow: CGFloat
        /// Spring overshoot past settled (0 at and below morph 1).
        var overshoot: CGFloat
    }

    static func bodyTop(metrics: IslandBannerMetrics, morph: CGFloat) -> CGFloat {
        let t = min(max(morph, 0), 1)
        let over = min(max(morph - 1, 0), maxOvershoot)
        // Settled (morph 1) and rest (morph 0) are exact -- the
        // tests pin them. Overshoot dips the body a breath lower
        // before the spring pulls it back up into place.
        //
        // The settle used to be the island's foot + 6 pt, which
        // IS the header band: every message covered the wordmark
        // or the header capsule (Andrei, 2026-12-18). The body
        // now travels to the below-header anchor the glass pill
        // already used (metrics.settledBodyTop) and rests there;
        // the neck spans the whole drop at every morph value, so
        // the shape is still one piece grown from the cutout.
        return metrics.topPadding
            + (metrics.settledBodyTop - metrics.topPadding) * t
            + over * 20
    }

    static func resolve(metrics: IslandBannerMetrics, containerWidth: CGFloat,
                        bodySize: CGSize, morph: CGFloat, bump: CGFloat = 1) -> Layout {
        let island = CGRect(x: (containerWidth - metrics.seedWidth) / 2, y: metrics.topPadding,
                            width: metrics.seedWidth, height: metrics.seedHeight)
        let t = min(max(morph, 0), 1)
        let over = min(max(morph - 1, 0), maxOvershoot)
        // Stretch leads, widen trails: the shape pours down out of
        // the cutout first, then spreads sideways into the toast.
        // The old staging (stretch done by 0.55, widen from 0.3)
        // read as a quick pop; the flow now has a visible journey.
        let stretch = smoothstepToast(0, 0.5, t)
        let widen = smoothstepToast(0.32, 1, t)
        let flow = sin(.pi * t)
        // Mid-flow the forming body runs a little long and wide --
        // liquid under tension -- and the overshoot swells it once
        // more before it settles into the pinned settled shape.
        let swell = 1 + flow * 0.03 + over * 0.5
        let w = (island.width + (bodySize.width - island.width) * widen) * bump * swell
        let h = (island.height + (bodySize.height - island.height) * widen) * (1 + over * 0.35)
            + flow * 5 * stretch
        let body = CGRect(x: (containerWidth - w) / 2,
                          y: bodyTop(metrics: metrics, morph: morph), width: w, height: h)
        // The neck is a strand: widest while the shape is still
        // mostly island, thinnest while the flow is running, and
        // it always starts inside the island and ends inside the
        // body, at every morph value including the overshoot.
        let neckW = island.width * (0.58 - 0.16 * widen - 0.14 * flow - over * 0.2)
        let neckTop = island.maxY - neckOverlap
        let neck = CGRect(x: (containerWidth - neckW) / 2, y: neckTop, width: neckW,
                          height: max(0, body.minY + neckOverlap - neckTop))
        // The bead. Pure function of morph, so dismissal runs the
        // same film backwards: the body shrinks, the bead reforms
        // at its head and is swallowed back into the cutout.
        let dripAmount = smoothstepToast(0.03, 0.2, t) * (1 - smoothstepToast(0.52, 0.82, t))
        let dripDiameter = 34 * dripAmount
        let dripTravel = smoothstepToast(0.05, 0.58, t)
        let dripRestY = island.maxY - 2
        let dripSettledY = body.minY + min(body.height * 0.42, 20)
        let dripCenterY = dripRestY + (dripSettledY - dripRestY) * dripTravel
        let drip = CGRect(x: (containerWidth - dripDiameter) / 2,
                          y: dripCenterY - dripDiameter / 2,
                          width: dripDiameter, height: dripDiameter)
        return Layout(island: island, body: body, neck: neck, drip: drip,
                      stretch: stretch, widen: widen, flow: flow, overshoot: over)
    }
}

/// The black island + toast silhouette, fused with blur + alpha threshold.
private struct IslandToastMorph: View, @MainActor Animatable {
    var metrics: IslandBannerMetrics
    var containerWidth: CGFloat
    var bodySize: CGSize
    var morph: CGFloat
    var bump: CGFloat

    var animatableData: CGFloat {
        get { morph }
        set { morph = newValue }
    }

    var body: some View {
        let layout = IslandToastGeometry.resolve(
            metrics: metrics, containerWidth: containerWidth,
            bodySize: bodySize, morph: morph, bump: bump)
        let island = layout.island
        let body = layout.body
        let neck = layout.neck
        Canvas { ctx, _ in
            ctx.addFilter(.alphaThreshold(min: 0.5, color: .black))
            // One blur at every morph value. The old radius breathed
            // with the flow (6 → 11 → 6), so the threshold fusion
            // fattened the island cluster more than the body
            // mid-flight and the silhouette read lumpy and
            // asymmetric on device (Andrei, 2026-12-19). A constant
            // fusion behaves identically at every value; the
            // spring alone carries the motion.
            ctx.addFilter(.blur(radius: 8))
            ctx.drawLayer { layer in
                layer.fill(Path(roundedRect: island, cornerRadius: island.height / 2), with: .color(.black))
                if morph > 0.01 {
                    // Continuous radius: the old 58 pt switch
                    // popped the body's corners mid-morph.
                    layer.fill(Path(roundedRect: body, cornerRadius: min(28, body.height / 2, body.width / 2)), with: .color(.black))
                    if neck.height > 0 {
                        // A capsule, not an ellipse: an ellipse is
                        // thinnest exactly where it meets the two
                        // shapes it has to join.
                        layer.fill(Path(roundedRect: neck, cornerRadius: neck.width / 2), with: .color(.black))
                    }
                    if layout.drip.width > 1 {
                        // The bead leading the flow; under blur +
                        // threshold it never reads as a separate
                        // circle, only as the strand swelling as it
                        // pours -- and swelling again on the way
                        // back as the toast melts into the island.
                        layer.fill(Path(ellipseIn: layout.drip), with: .color(.black))
                    }
                }
            }
        }
        .frame(width: containerWidth, height: max(body.maxY + 30, island.maxY + 30))
        .frame(maxWidth: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }
}

private func smoothstepToast(_ e0: CGFloat, _ e1: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = min(max((x - e0) / (e1 - e0), 0), 1)
    return t * t * (3 - 2 * t)
}

/// Passthrough overlay window so toasts sit above sheets and full-screen covers.
@MainActor
enum ModulaToastWindow {
    private static var window: UIWindow?

    /// The toast lives in its own alert-level window, whose hosting
    /// controller is not guaranteed the device safe area -- and if it
    /// reports a small inset the presenter believes there is no
    /// Dynamic Island and draws the old glass pill below the header
    /// (2026-12-17: "refresh and notification are the same like
    /// before"). The app's own windows know the real inset; take the
    /// largest any of them reports.
    static func effectiveSafeAreaTop(_ reported: CGFloat) -> CGFloat {
        let fromWindows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .map(\.safeAreaInsets.top)
            .max() ?? 0
        return max(reported, fromWindows)
    }

    static func installIfNeeded() {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        let w = PassthroughToastWindow(windowScene: scene)
        let host = UIHostingController(rootView: ModulaToastHost().modulaSeparateAppearanceRoot())
        host.view.backgroundColor = .clear
        w.rootViewController = host
        w.windowLevel = .alert + 1
        w.backgroundColor = .clear
        w.isHidden = false
        window = w
    }
}

private final class PassthroughToastWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        // Only the pill itself takes touches; everything else falls through.
        return hit === rootViewController?.view ? nil : hit
    }
}


// MARK: - Send into the Dynamic Island (AirDrop-style)

/// Fire-and-forget visual for "sent": a floating card rises with an iridescent edge glow,
/// genie-squeezes into the Dynamic Island (top-centre pill without one), and a ripple
/// ring + accent flash mark the absorption. Purely decorative and non-blocking.
@MainActor @Observable
final class IslandSendEffect {
    static let shared = IslandSendEffect()
    private(set) var token = 0
    private(set) var title = "Sent"
    private(set) var symbol = "paperplane.fill"
    var accent: Color = .accentColor

    func fire(_ title: String = "Sent", symbol: String = "paperplane.fill", accent: Color? = nil) {
        ModulaToastWindow.installIfNeeded()
        self.title = title
        self.symbol = symbol
        if let accent { self.accent = accent }
        token &+= 1
        HapticEngine.shared.play(.lightImpact)
    }
}

struct IslandSendLayer: View {
    var size: CGSize
    var safeTop: CGFloat
    var calm: Bool
    @State private var effect = IslandSendEffect.shared
    @State private var start: Date?
    @State private var run = 0

    private let duration: Double = 1.2
    private var hasIsland: Bool { safeTop >= 58 }
    private var island: CGRect {
        // Same cutout the toast seed uses (IslandBannerMetrics):
        // the true ~125 × 37 hardware pill, not the 168 pt
        // Minimal Live Activity footprint the seed used before
        // 2026-12-19.
        let w: CGFloat = hasIsland ? IslandBannerMetrics.cutoutWidth : 110
        let h: CGFloat = hasIsland ? IslandBannerMetrics.cutoutHeight : 30
        let y = hasIsland ? max(safeTop - 48, 9) : max(safeTop, 20) + 4
        return CGRect(x: (size.width - w) / 2, y: y, width: w, height: h)
    }

    var body: some View {
        ZStack {
            if let start {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { ctx in
                    let t = min(1, ctx.date.timeIntervalSince(start) / (calm ? 0.45 : duration))
                    if calm { calmFrame(t) } else { frame(t, time: ctx.date.timeIntervalSince(start)) }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: effect.token) { _, _ in
            run &+= 1
            let mine = run
            start = Date()
            Task { @MainActor in
                if calm {
                    ModulaToastCenter.shared.show(effect.title, symbol: "checkmark.circle")
                    try? await Task.sleep(for: .milliseconds(480))
                } else {
                    try? await Task.sleep(for: .milliseconds(Int(duration * 0.82 * 1000)))
                    guard mine == run else { return }
                    HapticEngine.shared.play(.success)
                    try? await Task.sleep(for: .milliseconds(Int(duration * 0.2 * 1000)))
                }
                if mine == run { start = nil }
            }
        }
    }

    private func ease(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    private func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }

    @ViewBuilder
    private func frame(_ t: Double, time: Double) -> some View {
        // 0–0.15 detach (scale into card) · 0.15–0.72 rise · 0.72–0.86 genie squeeze · 0.86–1 ripple.
        let detach = ease(clamp(t / 0.15))
        let rise = ease(clamp((t - 0.15) / 0.57))
        let squeeze = ease(clamp((t - 0.72) / 0.14))
        let ripple = clamp((t - 0.84) / 0.16)
        let startW = min(size.width - 48, 340), startH: CGFloat = 132
        let cardW = startW * (1 - 0.12 * detach) * (1 - 0.35 * rise)
        let cardH = startH * (1 - 0.12 * detach) * (1 - 0.35 * rise)
        let w = cardW + (island.width - cardW) * squeeze
        let h = cardH + (island.height - cardH) * squeeze
        let startY = size.height - 150
        let cy = startY + (island.midY + cardH * 0.35 - startY) * rise + (island.midY - (island.midY + cardH * 0.35)) * squeeze
        let radius = 26 + (h / 2 - 26) * squeeze
        let intensity = 0.25 + 0.75 * rise
        ZStack {
            if squeeze < 1 {
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(squeeze > 0.4 ? AnyShapeStyle(Color.black) : AnyShapeStyle(.regularMaterial))
                    if squeeze < 0.5 {
                        HStack(spacing: 10) {
                            Image(systemName: effect.symbol)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(effect.accent)
                            Text(effect.title)
                                .font(.headline)
                        }
                        .opacity(1 - squeeze * 2)
                        .scaleEffect(1 - 0.3 * squeeze)
                    }
                    Rectangle()
                        .fill(.white)
                        .colorEffect(ShaderLibrary.islandSendGlow(.float2(w + 40, h + 40), .float(time), .float(intensity), .float(radius)))
                        .frame(width: w + 40, height: h + 40)
                        .blendMode(.plusLighter)
                        .opacity(1 - squeeze)
                }
                .frame(width: w, height: h)
                // Genie: the bottom pinches harder than the top as it is sucked upward.
                .scaleEffect(x: 1 - 0.25 * squeeze * (1 - squeeze) * 4, y: 1, anchor: .top)
                .shadow(color: effect.accent.opacity(0.35 * intensity), radius: 18)
                .position(x: size.width / 2, y: cy)
            }
            if ripple > 0 {
                Capsule(style: .continuous)
                    .strokeBorder(effect.accent.opacity(0.9 * (1 - ripple)), lineWidth: 2.5)
                    .frame(width: island.width + 70 * ripple, height: island.height + 40 * ripple)
                    .position(x: island.midX, y: island.midY)
                Capsule(style: .continuous)
                    .fill(effect.accent.opacity(0.55 * (1 - ripple)))
                    .frame(width: island.width, height: island.height)
                    .blur(radius: 6)
                    .position(x: island.midX, y: island.midY)
                    .blendMode(.plusLighter)
            }
        }
    }

    @ViewBuilder
    private func calmFrame(_ t: Double) -> some View {
        HStack(spacing: 10) {
            Image(systemName: effect.symbol).foregroundStyle(effect.accent)
            Text(effect.title).font(.headline)
        }
        .padding(.horizontal, 22)
        .frame(height: 64)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false)
        .opacity(1 - t)
        .position(x: size.width / 2, y: size.height - 150)
    }
}
