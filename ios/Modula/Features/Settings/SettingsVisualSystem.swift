import SwiftUI

// MARK: - Geometry

enum SettingsVisualMetrics {
    static let coverHeight: CGFloat = 132
    static let avatarSize: CGFloat = 88
    static let avatarOverlap: CGFloat = 38
    static let avatarBorder: CGFloat = 3
    static let graphicHeight: CGFloat = 168
    static let cardRadius: CGFloat = 26
    static let sectionSpacing: CGFloat = 26
    static let maxCoverStretch: CGFloat = 32
}

// MARK: - One flow: page and surface (2026-12-14)
//
// Settings used to draw every grouped card as non-interactive Liquid
// Glass. Glass is for controls and floating chrome; a screenful of
// glass slabs samples whatever is behind it, reads grey on tinted
// canvases (Dim, Forest, Plum, Paper), and lets the page underneath
// ghost through during a push. Content now sits on the live palette's
// own opaque surface, in all eight themes and any downloaded one,
// with the palette separator as its edge. An optional tint is a faint
// wash of a colour the content already owns (the live accent, a
// Moliboo's DNA), never a decorative gradient of its own. Opaque also
// means Reduce Transparency and increased contrast need no second
// answer here: the palette already resolves contrast, and there is
// no transparency to reduce.

struct SettingsThemeSurfaceModifier: ViewModifier {
    var radius: CGFloat = 24
    var tint: Color? = nil
    @ModulaLivePalette private var palette

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(palette.surface)
                    if let tint {
                        shape.fill(LinearGradient(
                            colors: [tint.opacity(0.09), tint.opacity(0.02)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
            }
            .overlay { shape.strokeBorder(palette.separator, lineWidth: 1) }
    }
}

/// A Settings page as one opaque sheet of the live canvas, safe areas
/// included. `modulaCanvas()` painted only the scroll view's own
/// frame, so the bands under the navigation bar and the floating
/// chrome could show the previous page through a push. Applied by
/// `SettingsScrollCanvas`; the destination host can apply it once so
/// Form and List pages that never touch the canvas get the same page.
struct SettingsFlowPageModifier: ViewModifier {
    @ModulaLivePalette private var palette

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(palette.canvas.ignoresSafeArea())
    }
}

extension View {
    /// Opaque theme surface for Settings content (see above). Controls
    /// and floating chrome keep Liquid Glass; cards do not.
    func settingsThemeSurface(radius: CGFloat = 24, tint: Color? = nil) -> some View {
        modifier(SettingsThemeSurfaceModifier(radius: radius, tint: tint))
    }

    /// The opaque canvas page every Settings destination shares.
    func settingsFlowPage() -> some View {
        modifier(SettingsFlowPageModifier())
    }
}

// MARK: - Search focus

struct SettingsSearchEntry: Identifiable, Hashable, Sendable {
    var id: String { RouteSerializer.serialize(.settings(destination.route)) + (anchor ?? "") }
    let destination: SettingsDestination
    let anchor: String?
}

extension SettingsRegistry {
    static func searchEntries(query: String, includeDeveloper: Bool) -> [SettingsSearchEntry] {
        search(query: query, includeDeveloper: includeDeveloper).map {
            SettingsSearchEntry(destination: $0, anchor: SettingsAnchorResolver.anchor(for: $0.route, registered: $0.anchor, query: query))
        }
    }
}

/// Which control a search result should land on (S07). Most destinations are
/// their own page and need no anchor; the registry carries one only where
/// several routes share a page (Appearance, the behaviour page, Privacy).
/// Battery and Network share a page AND one destination covers several
/// named controls, so the words the person typed choose the control: a
/// search for the data saver must not land on Low Power, and a plain
/// "battery" search lands at the top rather than guessing. Pure, so the
/// matrix is unit-tested without a device.
enum SettingsAnchorResolver {
    static func anchor(for route: SettingsRoute, registered: String?, query: String) -> String? {
        let q = SettingsRegistry.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        switch route {
        case .battery(_):
            if q.contains("data saver") { return "battery.dataSaver" }
            if q.contains("low power") { return "battery.lowPower" }
            if q.contains("cellular") { return "network.autoplayCellular" }
            if q.contains("motion") { return "settings.battery.reduceMotionExtra" }
            if q.contains("download") { return "settings.network.downloadsWiFiOnly" }
            if q.contains("quality") { return "settings.media.videoQuality" }
            if q.contains("preload") || q.contains("prefetch") { return "settings.network.preloadMedia" }
            if q.contains("autoplay") { return "settings.network.autoplayVideos" }
            return nil
        case .network(_):
            if q.contains("cellular") || q.contains("autoplay") { return "network.autoplayCellular" }
            if q.contains("preload") { return "settings.network.preloadMedia" }
            if q.contains("wi-fi") || q.contains("wifi") || q.contains("upload") { return "settings.network.preferWiFiUploads" }
            return registered
        case .gestures(_):
            // Only anchors that exist on the shared behaviour page today.
            // Pull-to-Search, chat effects, keep-awake, the edge reel and the
            // chat swipe pickers carry accessibility identifiers but no
            // settingsAnchor (SettingsChrome, owned elsewhere), so those
            // queries land on the Gestures group rather than a guessed id.
            if q.contains("shake") { return "settings.gestures.shakeUndo" }
            if q.contains("edge swipe") || q.contains("go back") { return "gestures.edgeBack" }
            if q.contains("swipe posts") || q.contains("save or share") { return "gestures.postSwipeActions" }
            if q.contains("swipe to reply") { return "settings.gestures.swipeReply" }
            if q.contains("double") && q.contains("like") { return "settings.gestures.doubleTapLike" }
            return registered
        case .keyboard(_):
            if q.contains("autocorrect") { return "settings.keyboard.periodShortcut" }
            if q.contains("capital") { return "settings.keyboard.capsLock" }
            return registered
        case .finder(_):
            if q.contains("modules") { return "settings.finder.includeModules" }
            if q.contains("people first") { return "settings.finder.peopleFirst" }
            return registered
        case .sharing(_):
            if q.contains("copy link") { return "settings.sharing.copyAsLink" }
            if q.contains("handle") { return "settings.sharing.includeHandle" }
            if q.contains("share sheet") || q.contains("system") { return "sharing.sheet" }
            return registered
        case .photos(_):
            if q.contains("stories") { return "settings.photos.autoSaveStories" }
            if q.contains("photo access") || q.contains("library") { return "settings.photos.limitedLibraryHint" }
            return registered
        case .focus(_):
            if q.contains("badges") { return "settings.focus.hideBadges" }
            if q.contains("dim") { return "focus.dimActivity" }
            if q.contains("mentions") { return "settings.focus.allowMentions" }
            return registered
        default:
            return registered
        }
    }
}

struct SettingsAnchorHighlight: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let anchor: String
    @Environment(AppEnvironment.self) private var app
    @State private var emphasized = false
    @AccessibilityFocusState private var assistiveFocused: Bool

    private var policy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }

    func body(content: Content) -> some View {
        content
            .id(anchor)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(app.appearance.liveAccent.opacity(emphasized ? 0.18 : 0))
            }
            // M05: the landing is not visual only. VoiceOver (and Switch
            // Control) focus moves to the control the person searched for,
            // after the scroll has settled so focus is not placed off-screen.
            .accessibilityFocused($assistiveFocused)
            .onAppear { landIfNeeded() }
            .onChange(of: app.navigation.settingsFocusAnchor) { _, _ in landIfNeeded() }
    }

    private func landIfNeeded() {
        guard app.navigation.settingsFocusAnchor == anchor else { return }
        withAnimation(policy.animation(.spring(response: 0.35, dampingFraction: 0.86))) { emphasized = true }
        let reduced = policy.isReduced
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduced ? 50 : 400))
            guard app.navigation.settingsFocusAnchor == anchor else { return }
            assistiveFocused = true
            try? await Task.sleep(for: .milliseconds(1200))
            withAnimation(policy.animation(.spring(response: 0.4, dampingFraction: 0.9))) { emphasized = false }
            if app.navigation.settingsFocusAnchor == anchor {
                app.navigation.settingsFocusAnchor = nil
            }
        }
    }
}

/// Scrolls a Settings page to the searched-for anchor, and expires an anchor
/// whose target never appeared so a stale one cannot fire on a later page
/// (S07). Reduced motion means no animated scroll at all, not the 0.12 s
/// positional ease-out ModulaMotion timing would give.
struct SettingsAnchorScrolling: ViewModifier {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.task(id: app.navigation.settingsFocusAnchor) {
                guard let anchor = app.navigation.settingsFocusAnchor else { return }
                // One runloop of layout first: scrolling in onAppear can run
                // before a lazy stack knows its content.
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, app.navigation.settingsFocusAnchor == anchor else { return }
                let policy = ModulaMotionPolicy.current(systemReduceMotion: reduceMotion)
                let animation = policy.isReduced ? nil
                    : ModulaMotion.animation(.navigation, personality: app.appearance.motion, reduceMotion: reduceMotion)
                withAnimation(animation) { proxy.scrollTo(anchor, anchor: .center) }
                try? await Task.sleep(for: .seconds(3))
                if app.navigation.settingsFocusAnchor == anchor {
                    app.navigation.settingsFocusAnchor = nil
                }
            }
        }
    }
}

extension View {
    func settingsAnchor(_ anchor: String) -> some View {
        modifier(SettingsAnchorHighlight(anchor: anchor))
    }

    @ViewBuilder
    func settingsAnchor(ifPresent anchor: String?) -> some View {
        if let anchor { settingsAnchor(anchor) } else { self }
    }

    func settingsAnchorScrolling() -> some View {
        modifier(SettingsAnchorScrolling())
    }
}

// MARK: - Cover header

struct SettingsCoverHeader: View {
    var coverURL: URL?
    var displayName: String
    var handle: String?
    var initials: String
    var avatarURL: URL?
    var namespace: Namespace.ID
    var progress: CGFloat
    var onIdentityTap: () -> Void
    var onEdit: () -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: CGFloat { ModulaScrollProgress.clamp(progress) }

    var body: some View {
        VStack(spacing: 10) {
            cover
            identity
            Button(action: onEdit) {
                Label("Edit Identity", systemImage: "pencil")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .padding(.horizontal, 18)
            }
            .buttonStyle(.modulaSecondary)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("settings.identity.edit")
        }
        .frame(maxWidth: .infinity)
        .opacity(reduceMotion ? (clamped > 0.55 ? 0 : 1) : Double(max(0, 1 - clamped * 1.15)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.identity.hero")
    }

    private var topBleed: CGFloat { ProfileFullBleedMetrics.windowSafeAreaTop }
    private var coverHeight: CGFloat { SettingsVisualMetrics.coverHeight + topBleed }

    private var cover: some View {
        GeometryReader { proxy in
            let stretch = coverStretch(proxy)
            ZStack(alignment: .bottom) {
                fallback
                if let coverURL {
                    ModulaRemoteImage(url: coverURL, cacheKey: "settings-cover:\(coverURL.path)", maximumPixelSize: 2_000) { phase in
                        if case .success(let image) = phase {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else if case .failure = phase {
                            fallback
                        } else {
                            fallback.overlay(ProgressView().tint(.white.opacity(0.8)))
                        }
                    }
                }
                LinearGradient(
                    colors: [Color.black.opacity(scheme == .dark ? 0.35 : 0.22), .clear],
                    startPoint: .top,
                    endPoint: .center
                )
                .frame(height: topBleed + 56)
                .frame(maxHeight: .infinity, alignment: .top)
                bottomBlur
            }
            .frame(width: proxy.size.width, height: coverHeight + stretch)
            .clipped()
            .offset(y: reduceMotion ? 0 : -stretch)
        }
        .frame(height: coverHeight)
        .padding(.horizontal, -ModulaLayout.contentInset)
        .accessibilityLabel(coverURL == nil ? "Identity cover, library illustration" : "Identity cover photo")
        .accessibilityIdentifier("settings.cover")
    }

    private var bottomBlur: some View {
        ZStack(alignment: .bottom) {
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .white.opacity(0.35), location: 0.35),
                            .init(color: .white.opacity(0.85), location: 0.7),
                            .init(color: .white, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: canvas.opacity(0.2), location: 0.45),
                    .init(color: canvas.opacity(0.82), location: 0.82),
                    .init(color: canvas, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .frame(height: 92)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var identity: some View {
        VStack(spacing: 6) {
            Button(action: onIdentityTap) {
                ModulaAvatar(initials: initials, url: avatarURL, size: SettingsVisualMetrics.avatarSize)
                    .overlay {
                        Circle().stroke(canvas, lineWidth: SettingsVisualMetrics.avatarBorder)
                    }
                    .overlay {
                        ModulaGlowRing(tint: app.appearance.liveAccent, lineWidth: 2.5)
                            .padding(-2)
                    }
                    .matchedGeometryEffect(id: "settings.identity.avatar", in: namespace, isSource: clamped < 0.55)
                    .accessibilityLabel("Account")
            }
            .buttonStyle(ModulaPressStyle(scale: 0.95))
            .offset(y: -SettingsVisualMetrics.avatarOverlap)
            .padding(.bottom, -SettingsVisualMetrics.avatarOverlap)

            Button(action: onIdentityTap) {
                VStack(spacing: 2) {
                    Text(displayName)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let handle {
                        Text(handle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(handle.map { "\(displayName), \($0)" } ?? displayName)
        }
    }

    private var fallback: some View {
        ZStack {
            ModulaAuroraBackground(tint: app.appearance.liveAccent, intensity: 1)
            ShellSceneImage(scene: .library)
                .scaledToFill()
        }
        .accessibilityHidden(true)
    }

    private var legacyFallback: some View {
        ZStack {
            LinearGradient(
                colors: [
                    app.appearance.liveAccent.opacity(scheme == .dark ? 0.85 : 0.95),
                    app.appearance.liveAccent.opacity(scheme == .dark ? 0.35 : 0.45),
                    canvas
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(app.appearance.liveAccent.opacity(0.35))
                .frame(width: 180, height: 180)
                .blur(radius: 8)
                .offset(x: 90, y: -20)
        }
        .accessibilityHidden(true)
    }

    private var canvas: Color {
        ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
    }

    private func coverStretch(_ proxy: GeometryProxy) -> CGFloat {
        guard !reduceMotion else { return 0 }
        let pull = proxy.frame(in: .named("modula.progressive")).minY
        return min(SettingsVisualMetrics.maxCoverStretch, max(0, pull))
    }
}

// MARK: - Intelligence card

struct SettingsIntelligenceCard: View {
    var status: String
    var detail: String
    var action: () -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                SettingsNodusMark()
                    .frame(maxWidth: .infinity)
                    .frame(height: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Intelligence")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("On-device models, knowledge and privacy")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text(status)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(app.appearance.liveAccent)
                    Spacer()
                    Text(detail)
                        .font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsThemeSurface(radius: SettingsVisualMetrics.cardRadius, tint: app.appearance.liveAccent)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Intelligence. \(status). \(detail)")
        .accessibilityIdentifier("settings.intelligence.card")
    }
}

struct SettingsNodusMark: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let accent = app.appearance.liveAccent
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            var ring = Path()
            ring.addEllipse(in: CGRect(x: center.x - 54, y: center.y - 22, width: 108, height: 44))
            context.stroke(ring, with: .color(accent.opacity(scheme == .dark ? 0.7 : 0.55)), lineWidth: 1.5)
            var core = Path()
            core.addEllipse(in: CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20))
            context.fill(core, with: .color(accent))
            for point in [CGPoint(x: center.x - 70, y: center.y), CGPoint(x: center.x + 70, y: center.y), CGPoint(x: center.x, y: center.y - 28)] {
                var node = Path()
                node.addEllipse(in: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8))
                context.fill(node, with: .color(accent.opacity(0.85)))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Domain graphics

struct SettingsGraphicFrame<Content: View>: View {
    var caption: String
    @ViewBuilder var content: () -> Content
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
                .frame(maxWidth: .infinity)
                .frame(minHeight: SettingsVisualMetrics.graphicHeight)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(ModulaPalette.resolve(app.appearance, scheme: scheme).surface, in: RoundedRectangle(cornerRadius: SettingsVisualMetrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SettingsVisualMetrics.cardRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.16 : 0.08), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }
}

struct FocusAdaptationGraphic: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var dimActivity: Bool
    var hideBadges: Bool
    var allowMentions: Bool
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsGraphicFrame(caption: adaptationCaption) {
            HStack(spacing: 18) {
                node("Activity", "bell", dimmed: dimActivity)
                ZStack {
                    Circle().stroke(app.appearance.liveAccent.opacity(0.35), lineWidth: 1).frame(width: 78, height: 78)
                    Circle().stroke(app.appearance.liveAccent.opacity(0.55), lineWidth: 1.5).frame(width: 48, height: 48)
                    Image(systemName: "moon.stars.fill")
                        .font(.title2)
                        .foregroundStyle(.primary)
                }
                VStack(spacing: 16) {
                    node("Feed", "rectangle.stack", dimmed: hideBadges)
                    node("Chats", "bubble.left.and.bubble.right", dimmed: !allowMentions)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var adaptationCaption: String {
        let enabled = [dimActivity, hideBadges, allowMentions].filter { $0 }.count
        return "Focus adaptations · \(enabled) enabled"
    }

    private func node(_ title: String, _ symbol: String, dimmed: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(dimmed ? Color.secondary : app.appearance.liveAccent)
                .frame(width: 36, height: 36)
                .background((dimmed ? Color.secondary : app.appearance.liveAccent).opacity(0.14), in: Circle())
            Text(title).font(.caption2).foregroundStyle(dimmed ? Color.secondary : Color.primary)
            Text(dimmed ? "Adapted" : "Open").font(.caption2).foregroundStyle(.secondary)
        }
        .opacity(dimmed ? 0.55 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86), value: dimmed)
    }
}

struct SharingFlowGraphic: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var preferSheet: Bool
    var copyAsLink: Bool
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsGraphicFrame(caption: copyAsLink ? "Copy link is preferred" : (preferSheet ? "System sheet is preferred" : "Link share is preferred")) {
            VStack(spacing: 12) {
                Label("Post", systemImage: "text.below.photo")
                    .font(.subheadline.weight(.semibold))
                Image(systemName: "arrow.down")
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    tile("Link", "link", emphasized: copyAsLink || !preferSheet)
                    tile("Sheet", "square.and.arrow.up", emphasized: preferSheet && !copyAsLink)
                    tile("Module", "shippingbox", emphasized: false)
                }
            }
        }
    }

    private func tile(_ title: String, _ symbol: String, emphasized: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(emphasized ? app.appearance.liveAccent : Color.secondary)
            Text(title).font(.caption.weight(.semibold))
            Text(emphasized ? "Preferred" : "Available").font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 78)
        .background((emphasized ? app.appearance.liveAccent : Color.primary).opacity(emphasized ? 0.14 : 0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(emphasized ? app.appearance.liveAccent.opacity(0.45) : Color.clear, lineWidth: 1.5)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: emphasized)
    }
}

struct FeedCompositionGraphic: View {
    var mode: String
    @Environment(AppEnvironment.self) private var app

    private var modes: [(String, String)] { [("following", "Following"), ("for-you", "For You"), ("modules", "Modules")] }

    var body: some View {
        SettingsGraphicFrame(caption: "Default Home · \(modes.first { $0.0 == mode }?.1 ?? "Following")") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ForEach(modes, id: \.0) { item in
                        Text(item.1)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(item.0 == mode ? app.appearance.liveAccent : Color.primary.opacity(0.06), in: Capsule())
                            .foregroundStyle(item.0 == mode ? Color.white : Color.primary)
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(app.appearance.liveAccent.opacity(0.35)).frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.18)).frame(width: 120, height: 8)
                        RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.1)).frame(width: 180, height: 8)
                        RoundedRectangle(cornerRadius: 8).fill(app.appearance.liveAccent.opacity(0.2)).frame(height: 36)
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }
}

struct BatteryDataGraphic: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var dataSaver: Bool
    var pauseAutoplay: Bool
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsGraphicFrame(caption: "Illustration of the settings, not live system meters") {
            VStack(alignment: .leading, spacing: 12) {
                meter("Battery", symbol: "battery.75percent", fraction: pauseAutoplay ? 0.72 : 0.48)
                meter("Data", symbol: "antenna.radiowaves.left.and.right", fraction: dataSaver ? 0.34 : 0.7)
            }
            .padding(.horizontal, 6)
        }
    }

    private func meter(_ title: String, symbol: String, fraction: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.caption.weight(.semibold))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(app.appearance.liveAccent)
                        .frame(width: max(12, proxy.size.width * fraction))
                }
            }
            .frame(height: 10)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86), value: fraction)
    }
}

struct MediaQualityGraphic: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var quality: String
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let saver = quality == "saver"
        SettingsGraphicFrame(caption: saver ? "Data saver is selected" : (quality == "high" ? "High quality is selected" : "Auto balances data and quality")) {
            HStack(alignment: .bottom, spacing: 16) {
                bar("Saver", height: 36, selected: quality == "saver")
                bar("Auto", height: 64, selected: quality == "auto")
                bar("High", height: 92, selected: quality == "high")
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func bar(_ title: String, height: CGFloat, selected: Bool) -> some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? app.appearance.liveAccent : app.appearance.liveAccent.opacity(0.2))
                .frame(width: 42, height: height)
            Text(title).font(.caption2.weight(selected ? .semibold : .regular))
            Text(selected ? "Selected" : " ").font(.caption2).foregroundStyle(.secondary)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: selected)
    }
}

struct ChatsPrivacyGraphic: View {
    var receipts: Bool
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsGraphicFrame(caption: receipts ? "Read receipts shown" : "Read receipts hidden") {
            HStack(spacing: 0) {
                bubble("You", leading: true)
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .frame(width: 36)
                bubble(receipts ? "Seen" : "Private", leading: false)
            }
        }
    }

    private func bubble(_ title: String, leading: Bool) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background((leading ? Color.primary : app.appearance.liveAccent).opacity(leading ? 0.08 : 0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .frame(maxWidth: .infinity)
    }
}

struct NotificationStackGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsGraphicFrame(caption: "Example cards. Not your notification history.") {
            VStack(spacing: 8) {
                card("modula", "Someone mentioned you in a post")
                card("modula", "A module you follow published an update")
            }
        }
    }

    private func card(_ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "bell.fill").foregroundStyle(.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.semibold))
                Text(body).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct PrivacyLayersGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsGraphicFrame(caption: "Layers describe settings areas. They are not an encryption claim.") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(["Identity", "Permissions", "Local data", "Network"].enumerated()), id: \.offset) { index, title in
                    HStack(spacing: 10) {
                        Image(systemName: index == 0 ? "person" : (index == 3 ? "network" : "lock"))
                            .foregroundStyle(.primary)
                            .frame(width: 22)
                        Text(title).font(.subheadline.weight(.medium))
                        Spacer()
                    }
                    .padding(.leading, CGFloat(index) * 14)
                }
            }
        }
    }
}

struct ModuleOrbitGraphic: View {
    var installedCount: Int
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsGraphicFrame(caption: "\(installedCount) installed on this account") {
            VStack(spacing: 10) {
                ModulaWordmark(height: 14)
                HStack(spacing: 12) {
                    ForEach(["Notes", "Tasks", "More"], id: \.self) { name in
                        Text(name)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(app.appearance.liveAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
    }
}

struct AccessibilityPreviewGraphic: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var sample: String
    var scale: CGFloat
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsGraphicFrame(caption: "Preview only. Global text size changes when you pick a size.") {
            Text(sample)
                .font(.body)
                .scaleEffect(scale, anchor: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(app.appearance.liveAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.9), value: scale)
        }
    }
}
