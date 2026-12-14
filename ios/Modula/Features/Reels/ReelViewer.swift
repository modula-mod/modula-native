import AVFoundation
import SwiftUI
import UIKit

struct ReelsRouteView: View {
    let route: ReelsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Group {
            switch route {
            case .feed:
                ReelFeedView(focusID: nil)
            case .reel(let id):
                ReelFeedView(focusID: id)
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .modifier(ModulaKeepAwake(key: ModulaKeepAwake.reelsKey))
        .task {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--uitest-reels-fixture") {
                app.reels.ingest(seed: ReelUITestFixture.reels)
                return
            }
            #endif
            await app.reels.loadIfNeeded()
            // Deep link to one reel: make sure it is actually in the feed.
            // GET /v1/reels/:id 404s while the server flag is off, so
            // ensureDetail falls back to the list instead of failing.
            if case .reel(let id) = route {
                _ = await app.reels.ensureDetail(id: id)
            }
        }
    }
}

/// P7: which reel is being Duetted / Stitched / Remixed, and with what.
/// Shared between the feed (template picker) and the page (quick menu) so the
/// editor always opens for the reel on screen.
struct ReelRemixTarget: Identifiable {
    let reel: Reel
    let kind: ReelRemixKind
    let template: ReelTemplate?

    var id: String { reel.id + "|" + kind.rawValue + "|" + (template?.id ?? "") }
}

struct ReelFeedView: View {
    var focusID: ReelID?
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var videoCoordinator = FeedVideoCoordinator()
    @State private var showsComments = false
    @State private var expandedVideo: ModulaAttachment?
    /// Bottom edge of the top bar in screen space, so page controls
    /// (full-screen button) are laid out below it instead of under it.
    @State private var topBarBottom: CGFloat = 0
    /// Width of the top bar, measured live: phones narrower than 388pt get the
    /// compact switcher + tighter margins (see the narrow note below).
    @State private var topBarWidth: CGFloat = .infinity
    @State private var feedTab: ReelFeedTab = .forYou
    @State private var showsLive = false
    @State private var showsLiveNow = false
    /// Server capability probe for the Live menu entries (A-D2): they
    /// follow the server, not a local flag.
    @State private var liveGate: LiveBroadcastGate?
    /// P7: templates picker + remix drafts hub, from the Create menu.
    @State private var showsTemplates = false
    @State private var showsDrafts = false
    /// P7: the reel being Duetted / Stitched / Remixed, with its template.
    @State private var remixTarget: ReelRemixTarget?
    /// P7: template picked while the picker sheet is still up; applied when it closes.
    @State private var pendingTemplatePick: ReelRemixTarget?

    var body: some View {
        Group {
            switch app.reels.loadState {
            case .loading where app.reels.items.isEmpty:
                ReelLoadingShimmer()
            case .failed(let message) where app.reels.items.isEmpty:
                if ReelsModuleGate.isPermissionMessage(message) {
                    ReelsInstallModuleCard {
                        app.navigation.push(.productHub(.featured))
                        HapticEngine.shared.play(.navigation)
                    } onRetry: {
                        Task { await app.reels.refresh() }
                    }
                } else {
                    ModulaErrorState(message: message) {
                        Task { await app.reels.refresh() }
                    }
                }
            case _ where app.reels.items.isEmpty:
                if feedTab == .following {
                    ModulaEmptyState(
                        title: "No Reels yet",
                        message: "Reels from people you follow will show up here.",
                        symbol: "play.rectangle.on.rectangle"
                    )
                } else {
                    ModulaEmptyState(
                        title: "No Reels yet",
                        message: "When short videos land in your feed, they’ll show up here. Pull to refresh anytime.",
                        symbol: "play.rectangle.on.rectangle"
                    )
                }
            default:
                paging
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        // Dark only inside Reels. `.preferredColorScheme` would flip the
        // whole window (and every other tab) to dark while Reels is open.
        .environment(\.colorScheme, .dark)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            if let focusID { app.reels.activate(focusID) }
            else if let restored = app.reels.restoredID { app.reels.activate(restored) }
        }
        .overlay(alignment: .top) {
            if app.reels.loadState == .refreshing {
                ProgressView()
                    .tint(.white)
                    .controlSize(.small)
                    .padding(ModulaSpacing.xs)
                    .modulaGlass(in: Circle(), interactive: false, tint: .black.opacity(0.3))
                    .padding(.top, topBarBottom + 6)
                    .ignoresSafeArea()
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    .accessibilityLabel("Refreshing")
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: app.reels.loadState == .refreshing)
        .safeAreaInset(edge: .top) {
            // Floating glass chrome over a soft scrim instead of a solid band.
            // Narrow phones (<388pt: measured — full-size tabs ~186pt + Create
            // ~106pt leave the "For You" glyphs ~6pt behind Create) use the
            // compact switcher + 4pt margins: the glyphs then clear Create
            // by ~8.6pt. A few points of empty pill edge may still tuck
            // behind Create's glass — cosmetic only, never the label — and
            // no offset is used here: shifting the tabs with .offset broke
            // the Create menu's tap on narrow phones (verified 2026-12-01).
            // Wider phones keep the full-size Drafts match (review, 2026-12-01).
            let narrow = topBarWidth < 388
            ZStack(alignment: .center) {
                // Truly centred: the switcher sits behind the Back/Create row,
                // so Create width cannot push it off-centre (review, 2026-12-01).
                // The row stays on top, so Back and Create keep their taps.
                ReelFeedTabs(tab: $feedTab, compact: narrow)
                HStack(spacing: ModulaSpacing.sm) {
                    // Back only when Reels was pushed (Home / Discover / Composer): on the
                    // Reels tab root there is nowhere to go back to, so the button is dead
                    // chrome there (Andrei, 2026-11-30).
                    if app.navigation.selectedStackHasPushedViews {
                        ModulaGlassIconButton(title: "Back", systemImage: "chevron.left", foreground: .white) {
                            app.navigation.close()
                        }
                        .accessibilityIdentifier("reels.back")
                    }
                    Spacer()
                    Menu {
                        Button("Post a reel", systemImage: "video.badge.plus") {
                            HapticEngine.shared.play(.navigation)
                            app.navigation.composeOrigin = .reels
                            app.navigation.open(.compose(.video))
                        }
                        Button("Reel templates", systemImage: "square.grid.3x3") {
                            HapticEngine.shared.play(.navigation)
                            showsTemplates = true
                        }
                        Button("Remix drafts", systemImage: "tray") {
                            HapticEngine.shared.play(.navigation)
                            showsDrafts = true
                        }
                        if liveGate?.canBroadcast == true {
                            Button("Go Live", systemImage: "dot.radiowaves.left.and.right") {
                                HapticEngine.shared.play(.navigation)
                                showsLive = true
                            }
                            Button("Watch live", systemImage: "play.tv") {
                                HapticEngine.shared.play(.navigation)
                                showsLiveNow = true
                            }
                        }
                    } label: {
                        Label("Create", systemImage: "video.badge.plus")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(height: 44)
                            .contentShape(Capsule())
                    }
                    .modulaGlass(in: Capsule(), tint: nil, specular: true)
                    .accessibilityLabel("Create")
                    .accessibilityIdentifier("reels.create")
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, narrow ? 4 : ModulaSpacing.sm)
            .padding(.top, 6)
            .padding(.bottom, 6)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { topBarWidth = $0 }
            .background {
                LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.12), .clear], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { topBarBottom = $0 }
        }
        // The navigation bar is hidden, which also removes the system
        // swipe-back. Restore it with a leading-edge drag (VoiceOver users
        // keep the escape gesture; the visible Back button only appears
        // when Reels was pushed, i.e. when there is somewhere to go back to).
        .overlay(alignment: .leading) {
            Color.clear
                .frame(width: 22)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onEnded { value in
                            if value.translation.width > 80, abs(value.translation.height) < 120 {
                                HapticEngine.shared.play(.navigation)
                                app.navigation.close()
                            }
                        }
                )
                .accessibilityHidden(true)
        }
        .accessibilityAction(.escape) { app.navigation.close() }
        .sheet(isPresented: $showsComments) {
            if let reel = current, reel.postID != nil {
                PostCommentsSheet(postID: reel.postID ?? reel.id)
            }
        }
        .fullScreenCover(isPresented: $showsLive) { LiveHostFlow() }
        .task {
            if liveGate == nil {
                let created = LiveBroadcastGate(client: app.client)
                liveGate = created
                await created.load()
            }
        }
        .sheet(isPresented: $showsLiveNow) { LiveNowView() }
        .sheet(isPresented: $showsTemplates) {
            ReelTemplatePickerView(selected: nil, kind: nil) { template in
                guard let template, let reel = current else { return }
                pendingTemplatePick = ReelRemixTarget(reel: reel, kind: template.kind, template: template)
            }
        }
        .sheet(isPresented: $showsDrafts) {
            ReelRemixDraftsView()
        }
        .sheet(item: $remixTarget) { target in
            ReelRemixEditorView(source: target.reel, kind: target.kind, template: target.template)
        }
        .onChange(of: showsTemplates) { _, shown in
            if !shown, let pick = pendingTemplatePick {
                pendingTemplatePick = nil
                remixTarget = pick
            }
        }
        .fullScreenCover(item: $expandedVideo) { attachment in
            AttachmentViewerRouter(attachment: attachment, shareGate: current?.postID.map(ShareGate.post) ?? .blocked, onDismiss: { expandedVideo = nil })
        }
        // The segmented control used to write `feedTab` and nothing read
        // it; the store now reloads the feed with the selected scope.
        .onChange(of: feedTab) { _, newTab in
            Task { await app.reels.refresh(scope: newTab) }
        }
        .onChange(of: app.reels.activeID) { _, id in prefetchNeighbours(of: id) }
        // Hardware keyboard: ↑/↓ previous/next reel; space and M go to the active page.
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.space) { NotificationCenter.default.post(name: .modulaReelKey, object: "space"); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "mM"), phases: .down) { _ in
            NotificationCenter.default.post(name: .modulaReelKey, object: "m"); return .handled
        }
        // L like, S speed, ←/→ ±5 s.
        .onKeyPress(characters: CharacterSet(charactersIn: "lL"), phases: .down) { _ in
            NotificationCenter.default.post(name: .modulaReelKey, object: "l"); return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "sS"), phases: .down) { _ in
            NotificationCenter.default.post(name: .modulaReelKey, object: "s"); return .handled
        }
        .onKeyPress(.leftArrow) { NotificationCenter.default.post(name: .modulaReelKey, object: "back"); return .handled }
        .onKeyPress(.rightArrow) { NotificationCenter.default.post(name: .modulaReelKey, object: "forward"); return .handled }
        #if DEBUG
        .task {
            // `--debug-open-comments`: open the comments sheet on the first reel for screenshots.
            guard ProcessInfo.processInfo.arguments.contains("--debug-open-comments") else { return }
            try? await Task.sleep(for: .milliseconds(1500))
            if current?.postID != nil { showsComments = true }
        }
        #endif
        .accessibilityIdentifier("reels.feed")
        .accessibilityValue(RouteSerializer.serialize(focusID.map { .reels(.reel($0)) } ?? .reels(.feed)))
    }

    private var current: Reel? {
        if let id = app.reels.activeID { return app.reels.reel(id: id) }
        return app.reels.items.first
    }

    private var paging: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(app.reels.items) { reel in
                    ReelPageView(
                        reel: reel,
                        isActive: app.reels.activeID == reel.id && expandedVideo == nil && (scenePhase == .active || ModulaPiP.shared.activePlayer != nil || (scenePhase == .inactive && ModulaPiP.autoStartEnabled)),
                        coordinator: videoCoordinator,
                        reduceMotion: reduceMotion,
                        controlsTopInset: topBarBottom,
                        remixTarget: $remixTarget,
                        onComment: {
                            guard reel.postID != nil else { return }
                            showsComments = true
                        },
                        onExpand: { expandedVideo = reel.attachment },
                        onFinished: {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { move(1) }
                        }
                    )
                    .containerRelativeFrame(.vertical)
                    .modifier(ReelPageTransition(reduceMotion: reduceMotion))
                    .id(reel.id)
                }
            }
            .scrollTargetLayout()
        }
        .modulaSoftScrollEdge()
        // Pull past the top of the first reel to refresh; feedback is a small spinner, no text.
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y < -90 } action: { _, pulled in
            if pulled, app.reels.loadState != .refreshing { Task { await app.reels.refresh() } }
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: Binding(
            get: { app.reels.activeID },
            set: { if let id = $0 { app.reels.activate(id) } }
        ))
        .ignoresSafeArea()
        .background(Color.black)
        .accessibilityAction(named: "Next Reel") { move(1) }
        .accessibilityAction(named: "Previous Reel") { move(-1) }
    }

    /// Warm the cache for the previous/next two reels so paging never lands on a spinner.
    private func prefetchNeighbours(of id: ReelID?) {
        guard let id, let index = app.reels.index(of: id) else { return }
        // Speed: creator avatars for the next reels are tiny; warm them even when video
        // prefetch is off, so the rail never pops its avatar in after a swipe.
        for offset in [1, 2, -1] {
            let i = index + offset
            guard app.reels.items.indices.contains(i), let url = app.reels.items[i].creator.avatarURL else { continue }
            ModulaImagePrefetcher.prefetch(url: url, cacheKey: "avatar:\(url.path)", maximumPixelSize: 160, client: app.client)
        }
        guard ModulaPreferences.prefetchesVideo() else { return }
        // Speed (#3): pre-roll a streaming item instead of downloading the whole
        // neighbour video. `ModulaPlayerPool.prepare` loads only the asset keys and
        // the player buffers ~2.5 s ahead, the pool caps prepared items at 3, and
        // there is no detached download task left to cancel — swiping on just
        // drops the pre-rolled item. ±1 neighbours only (was +1/-1/+2 whole files,
        // uncancellable, even on cellular).
        for offset in [1, -1] {
            let i = index + offset
            guard app.reels.items.indices.contains(i),
                  let url = app.reels.items[i].attachment?.playableURL else { continue }
            ModulaPlayerPool.shared.prepare(url)
        }
    }

    private func move(_ delta: Int) {
        guard let id = app.reels.activeID, let index = app.reels.index(of: id) else { return }
        let next = index + delta
        guard app.reels.items.indices.contains(next) else { return }
        app.reels.activate(app.reels.items[next].id)
    }
}

struct ReelPageView: View {
    let reel: Reel
    var isActive: Bool
    var coordinator: FeedVideoCoordinator
    var reduceMotion: Bool
    var controlsTopInset: CGFloat = 0
    var remixTarget: Binding<ReelRemixTarget?>
    var onComment: () -> Void
    var onExpand: () -> Void
    var onFinished: () -> Void = {}
    @Environment(AppEnvironment.self) private var app
    @AppStorage("reels.autoScroll") private var autoScroll = false
    @AppStorage("reels.playbackRate") private var savedRate = 1.0
    /// P7: add-to-series sheet, own-reel insights sheet, series hub sheet.
    @State private var seriesReel: Reel?
    @State private var insightsReel: Reel?
    @State private var seriesDetail: ReelSeries?
    /// P7: retention — when this page became the active one.
    @State private var watchStart: Date?
    @State private var heartBurst = 0
    @State private var heartPoint: CGPoint? = nil
    /// Global frame of the Like button while the reaction strip is open.
    @State private var reactionAnchor: CGRect?
    @State private var clearDisplay = false
    @State private var showsQuickMenu = false
    /// Quick menu "Captions": was toggled but never read. Persisted and drives the caption text.
    @AppStorage("reels.captionsOn") private var captionsOn = true
    @State private var edgeBoost = false
    /// Hold-to-pause: pressing pauses after a short delay (so swipes don't flicker) and hides the
    /// overlays; lifting the finger resumes.
    @State private var holdTask: Task<Void, Never>?
    @State private var holdPaused = false
    @State private var playback = ModulaVideoPlaybackController()
    /// Round 24: edge double-tap seek.
    @State private var videoWidth: CGFloat = 0
    @State private var seekSide: ReelSeekSide = .forward
    @State private var seekTick = 0

    var body: some View {
        ZStack {
            // Video layer only: double-tap like, tap pause and hold live HERE, not on the page.
            // On the page container they sat above the rail/top bar Buttons, so every tap had to
            // wait for the double-tap and long-press recognisers to fail (taps felt like they needed
            // a hard/long press). The overlay controls are siblings now and respond instantly.
            ZStack {
                poster
                // KEEP: module/video permission gate — do not remove or "fix".
                if let attachment = reel.attachment, app.reels.capabilities.videoPlayback {
                    ModulaVideoSurface(attachment: attachment, coordinator: coordinator, onExpand: onExpand,
                                       height: nil, cornerRadius: 0, allowsPlayback: isActive,
                                       controlsTopInset: controlsTopInset, immersive: true,
                                       externalController: playback)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { videoWidth = $0 }
            .gesture(videoTapGesture)
            .onLongPressGesture(minimumDuration: 0.45, perform: {
                HapticEngine.shared.play(.contextOpen)
                showsQuickMenu = true
            }, onPressingChanged: handleHold)
            if !clearDisplay, !holdPaused {
                // Legibility scrims: top (tabs/Create), right edge (rail) and bottom (caption),
                // so overlays stay readable over busy video such as screen recordings.
                // Round 24 speed: the three scrims are flattened into one layer (one blend over the video).
                ZStack {
                LinearGradient(colors: [.black.opacity(0.32), .black.opacity(0.1), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: controlsTopInset + 40)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                LinearGradient(colors: [.clear, .black.opacity(0.18)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 90)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .allowsHitTesting(false)
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .clear, location: 0.74),
                        .init(color: .black.opacity(0.18), location: 0.84),
                        .init(color: .black.opacity(0.55), location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                .allowsHitTesting(false)
                }
                .compositingGroup()
                .allowsHitTesting(false)
            }
            DoubleTapHeartBurst(trigger: heartBurst, point: heartPoint)
                .allowsHitTesting(false)
            ReelSeekRipple(side: seekSide, trigger: seekTick)
            ReelScrubTimeBubble(controller: playback)
            playbackStatus
            if let anchor = reactionAnchor {
                reactionLayer(anchor: anchor)
            }
            if !clearDisplay, !holdPaused {
                HStack(alignment: .bottom, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        // P7: Series chip — "Series name · Part 2 of 5", opens the hub.
                        if let series = ReelSeriesStore.shared.series(containing: reel.id),
                           let episode = series.episodeNumber(of: reel.id) {
                            Button {
                                HapticEngine.shared.play(.navigation)
                                seriesDetail = series
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "rectangle.stack.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("\(series.title) · Part \(episode) of \(series.episodeCount)")
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .frame(height: 30)
                                .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.3))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(series.title), part \(episode) of \(series.episodeCount)")
                            .accessibilityIdentifier("reels.series.chip")
                        }
                        ReelCaptionBlock(reel: reel, showsCaption: captionsOn, isPlaying: playback.state == .playing && isActive)
                    }
                    .padding(.leading, 14)
                    .padding(.bottom, 56)
                    Spacer(minLength: 8)
                    ReelTikTokRail(
                        reel: reel,
                        post: resolved,
                        isPlaying: playback.state == .playing && isActive,
                        onComment: onComment,
                        onShare: {
                            // A reel with no post has no audience to
                            // re-check, so it mints no link.
                            if reel.postID != nil {
                                app.navigation.presented = .universalShare(.post(
                                    id: resolved.id,
                                    authorName: resolved.author?.displayName,
                                    excerpt: resolved.text,
                                    hasMedia: true
                                ))
                            } else {
                                app.navigation.presented = .universalShare(.content(.init(
                                    kind: .reel, title: "Reel", url: ModulaShareLink.reel(reel.id),
                                    access: .unavailable("Modula could not check who can see this reel, so no link was made."))))
                            }
                        },
                        onReactionsRequested: { frame in
                            withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .spring(response: 0.3, dampingFraction: 0.75)) {
                                reactionAnchor = frame
                            }
                        }
                    )
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .transition(.opacity)
            }
            if !clearDisplay, !holdPaused, reel.attachment != nil {
                Button {
                    playback.toggleMute()
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .modulaGlass(in: Circle(), tint: .black.opacity(0.25))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playback.isMuted ? "Unmute" : "Mute")
                .accessibilityIdentifier("reels.mute")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, controlsTopInset + 10)
                .padding(.trailing, 14)
            }
            if !clearDisplay, !edgeBoost, abs(savedRate - 1) > 0.01, reel.attachment != nil {
                Button {
                    playback.setRate(1)
                    savedRate = 1
                    HapticEngine.shared.play(.selection)
                    app.navigation.flash("Speed 1×", symbol: "gauge.with.needle")
                } label: {
                    Text(String(format: "%g×", savedRate))
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(minWidth: 36, minHeight: 36)
                        .padding(.horizontal, ModulaSpacing.xxs)
                        .modulaGlass(in: Capsule(), tint: .black.opacity(0.25))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Playback speed \(String(format: "%.2g", savedRate)) times. Tap to reset")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, controlsTopInset + 10)
                .padding(.trailing, 58)
            }
            if edgeBoost {
                Text("2×")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, ModulaSpacing.xs)
                    .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.35))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, controlsTopInset + 12)
                    .allowsHitTesting(false)
            }
            if showsQuickMenu {
                Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { showsQuickMenu = false }
                    .transition(.opacity)
                ReelQuickMenu(
                    rate: playback.rate,
                    captionsOn: captionsOn,
                    clearDisplay: clearDisplay,
                    onRate: { rate in
                        playback.setRate(rate)
                        savedRate = Double(rate)
                        app.navigation.flash(String(format: "Speed %.2g×", rate), symbol: "gauge.with.needle")
                    },
                    onHide: {
                        app.postActions.hideLocally(resolved)
                        app.navigation.flash(PostFeedbackTruth.reelHiddenForNow, symbol: "eye.slash", actionTitle: "Undo") {
                            app.postActions.unhideLocally(resolved)
                        }
                    },
                    onSave: { Task { await app.postActions.toggleSave(resolved) } },
                    onToggleCaptions: { captionsOn.toggle() },
                    onToggleClear: { clearDisplay.toggle() },
                    autoScroll: autoScroll,
                    onToggleAutoScroll: {
                        autoScroll.toggle()
                        app.navigation.flash(autoScroll ? "Auto-scroll on" : "Auto-scroll off", symbol: "arrow.down.to.line.circle")
                    },
                    onCopyLink: reel.postID == nil ? nil : {
                        PostSharing.copyLink(resolved, app: app)
                    },
                    onMiniPlayer: playback.player == nil ? nil : {
                        ModulaVideoDock.shared.dock(from: playback, title: reel.caption ?? "Reel by \(reel.creator.displayName)",
                                                    aspect: 9.0 / 16.0, route: .reels(.reel(reel.id)))
                    },
                    onPictureInPicture: (playback.player == nil || !ModulaPiP.isSupported) ? nil : {
                        ModulaPiP.shared.start(playback.player)
                    },
                    // Caption and rendered card are content exports: a
                    // reel with no post to re-check offers neither, and a
                    // post reel exports only when the server copy is public.
                    onCopyCaption: (reel.postID == nil || (reel.caption?.isEmpty ?? true)) ? nil : {
                        PostSharing.ifPublic(resolved, app: app) { server in
                            UIPasteboard.general.string = server.text ?? reel.caption
                            HapticEngine.shared.play(.success)
                            app.navigation.flash("Caption copied", symbol: "text.quote")
                        }
                    },
                    onShareCard: reel.postID == nil ? nil : {
                        PostSharing.ifPublic(resolved, app: app) { server in
                            guard let image = ReelShareCard.render(reel) else { return }
                            HapticEngine.shared.play(.success)
                            PostSharing.presentSystemSheet(items: [image, server.shareURL])
                        }
                    },
                    onRemix: {
                        HapticEngine.shared.play(.navigation)
                        remixTarget.wrappedValue = ReelRemixTarget(reel: reel, kind: .duet, template: nil)
                    },
                    onAddToSeries: {
                        HapticEngine.shared.play(.navigation)
                        seriesReel = reel
                    },
                    onInsights: reel.creator.id == app.profile.ownProfile?.id ? {
                        HapticEngine.shared.play(.navigation)
                        insightsReel = reel
                    } : nil,
                    onSleepTimer: { minutes in
                        ReelSleepTimer.shared.set(minutes: minutes)
                        app.navigation.flash(minutes == 0 ? "Sleep timer off" : "Reels pause in \(minutes) min", symbol: "moon.zzz")
                    },
                    sleepMinutesLeft: ReelSleepTimer.shared.minutesLeft,
                    onDismiss: { showsQuickMenu = false }
                )
                // Grows out of the press point area instead of popping in.
                .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: holdPaused)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.82), value: showsQuickMenu)
        .onReceive(NotificationCenter.default.publisher(for: .modulaReelSleep)) { _ in
            guard isActive else { return }
            playback.pause()
            app.navigation.flash("Sleep timer: reels paused", symbol: "moon.zzz")
        }
        .onReceive(NotificationCenter.default.publisher(for: .modulaReelKey)) { note in
            guard isActive, reel.attachment != nil else { return }
            switch note.object as? String {
            case "m": playback.toggleMute()
            case "l":
                let post = resolved
                Task { await app.postActions.toggleLike(post) }
                HapticEngine.shared.play(.reactionSelect)
                if !post.liked { heartBurst += 1 }
            case "s": savedRate = Double(playback.cycleRate())
            case "back": playback.skip(by: -5)
            case "forward": playback.skip(by: 5)
            default: playback.toggle()
            }
        }
        .accessibilityAction(named: "Skip forward 10 seconds") { playback.skip(by: 10) }
        .accessibilityAction(named: "Skip back 10 seconds") { playback.skip(by: -10) }
        // Auto-scroll: end-of-item notification (not `progress`, so this page doesn't
        // re-render four times a second just to watch for the end).
        .overlay(alignment: .bottom) {
            if reel.attachment != nil, !clearDisplay {
                ReelProgressBar(playback: playback)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 30)
            }
        }
        .onChange(of: isActive) { _, active in
            if !active {
                reactionAnchor = nil
                finishWatch()
            } else {
                // P7 retention: a view starts when the page becomes active.
                watchStart = Date()
                ReelRetentionStore.shared.recordStart(reelID: reel.id)
            }
        }
        .onDisappear { finishWatch() }
        .sheet(item: $seriesReel) { target in
            ReelAddToSeriesSheet(reel: target)
        }
        .sheet(item: $insightsReel) { target in
            ReelInsightsView(reel: target)
        }
        .sheet(item: $seriesDetail) { series in
            ReelSeriesDetailView(series: series) { reelID in
                app.reels.activate(reelID)
            }
        }
        .onAppear {
            // P7 retention: the first page is already active on appear, so the
            // isActive change never fires for it — start its watch session here.
            if isActive, watchStart == nil {
                watchStart = Date()
                ReelRetentionStore.shared.recordStart(reelID: reel.id)
            }
            // Speed chosen in the quick menu sticks across reels and launches.
            if abs(Double(playback.rate) - savedRate) > 0.01 { playback.setRate(Float(savedRate)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            guard autoScroll, isActive, !showsQuickMenu,
                  let item = note.object as? AVPlayerItem, item === playback.player?.currentItem else { return }
            onFinished()
        }
        // Hold the LEFT edge for 2× speed. This used to be a page-wide DragGesture(minimumDistance: 0),
        // which claimed every touch-down and left every button in Reels dead. Now it is a thin
        // left strip (mid-height only) so the right-hand rail, top bar and caption stay tappable.
        .overlay(alignment: .leading) {
            Color.clear
                .frame(width: 24)
                .padding(.vertical, 160)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 0.25, perform: {}, onPressingChanged: { pressing in
                    if pressing, !edgeBoost {
                        edgeBoost = true
                        playback.setRate(2)
                        HapticEngine.shared.play(.selection)
                    } else if !pressing, edgeBoost {
                        playback.setRate(Float(savedRate))
                        edgeBoost = false
                    }
                })
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAction(named: "Open creator") {
            app.navigation.push(.profile(reel.creator.routeID, .overview))
        }
        .accessibilityIdentifier("reels.page.\(reel.id)")
    }

    private var resolved: SocialPost {
        app.posts.resolved(reel.asSocialPost())
    }

    /// P7 retention: close the current watch session. Only recorded once the
    /// player knows the reel's duration, so the drop-off quartile is real.
    private func finishWatch() {
        guard watchStart != nil else { return }
        watchStart = nil
        guard playback.duration > 0 else { return }
        // Player time, not wall clock: a paused reel must not overstate watch time.
        let watched = min(playback.currentSeconds, playback.duration)
        let fraction = min(max(playback.progress, 0), 1)
        ReelRetentionStore.shared.recordWatch(reelID: reel.id, watchedSeconds: watched, fractionWatched: fraction)
        Task {
            await app.reels.recordServerView(
                reelID: reel.id,
                watchMs: Int((watched * 1000).rounded()),
                durationMs: Int((playback.duration * 1000).rounded())
            )
        }
    }

    /// Double tap = like with a heart at the finger; single tap = pause/resume. Video layer only.
    private var videoTapGesture: some Gesture {
        SpatialTapGesture(count: 2).onEnded { event in
            // Round 24: the outer edges seek ±5 s; the middle keeps double-tap to like.
            if reel.attachment != nil, let side = ReelSeekZone.side(for: event.location.x, width: videoWidth) {
                playback.skip(by: side.seconds)
                seekSide = side
                seekTick += 1
                HapticEngine.shared.play(.selection)
                return
            }
            guard ModulaPreferences.doubleTapToLike else { return }
            heartPoint = event.location
            let post = resolved
            if !post.liked { Task { await app.postActions.toggleLike(post) } }
            HapticEngine.shared.play(.reactionSelect) // same haptic as picking a reaction
            heartBurst += 1
        }
        .exclusively(before: TapGesture().onEnded {
            guard reel.attachment != nil, !showsQuickMenu else { return }
            playback.toggle()
            HapticEngine.shared.play(.selection)
        })
    }

    /// Press-and-hold on the video pauses it while held (the quick menu opens at 0.45 s).
    private func handleHold(_ pressing: Bool) {
        holdTask?.cancel()
        if pressing {
            guard reel.attachment != nil, playback.state == .playing else { return }
            holdTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                playback.pause()
                holdPaused = true
            }
        } else if holdPaused {
            holdPaused = false
            if !showsQuickMenu { playback.play() }
        }
    }

    /// Share the backing post when there is one; otherwise the reel itself
    /// (a reel id is not a post id).
    private var shareRoute: AppRoute {
        if let postID = reel.postID { return .post(postID, .root) }
        return .reels(.reel(reel.id))
    }

    /// Shared reaction strip (same component as posts/comments), opened by long-pressing Like.
    /// Sits to the left of the button; tapping anywhere else closes it.
    private func reactionLayer(anchor: CGRect) -> some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            let width = CGFloat(PostEmojiReaction.quick.count) * 42 + 12
            let x = min(max(anchor.minX - origin.x - 8 - width / 2, width / 2 + 8), geo.size.width - width / 2 - 8)
            ZStack {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { closeReactions() }
                    .accessibilityHidden(true)
                ModulaReactionPicker(
                    options: PostEmojiReaction.quick.map { ModulaEmojiReactionOption(id: $0.emoji, emoji: $0.emoji, title: $0.title) },
                    selectedID: resolved.liked ? (PostEmojiReactionStore.shared.emoji(for: resolved.id) ?? PostEmojiReaction.heart.emoji) : nil,
                    onPick: { option in react(option.emoji) },
                    onMore: nil
                )
                .environment(\.colorScheme, .dark)
                .position(x: x, y: anchor.midY - origin.y)
                .transition(.scale(scale: 0.3, anchor: .trailing).combined(with: .opacity))
                .accessibilityIdentifier("reels.reaction.strip")
            }
        }
        .ignoresSafeArea()
        .accessibilityAction(.escape) { closeReactions() }
    }

    private func closeReactions() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { reactionAnchor = nil }
    }

    private func react(_ emoji: String) {
        let option = PostEmojiReaction.custom(emoji)
        let post = resolved
        PostEmojiReactionStore.shared.set(emoji == PostEmojiReaction.heart.emoji ? nil : emoji, for: post.id)
        heartPoint = nil
        heartBurst += 1
        closeReactions()
        Task { await app.postActions.setReaction(post, reaction: option.reaction) }
    }

    /// Loading spinner while the first frame is coming, an error card with Retry when the item
    /// fails, and a quiet note when this reel has no playable video (instead of a blank 0:00 page).
    @ViewBuilder private var playbackStatus: some View {
        if reel.attachment == nil || !app.reels.capabilities.videoPlayback {
            if isActive {
                Label("Video isn't available", systemImage: "video.slash")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.3))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, controlsTopInset + 60)
                    .allowsHitTesting(false)
            }
        } else if isActive, playback.state == .failed {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.title2)
                Text("Couldn't play this video").font(.subheadline.weight(.semibold))
                Button("Try again") {
                    playback.retry()
                    HapticEngine.shared.play(.selection)
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("reels.retry")
            }
            .foregroundStyle(.white)
            .padding(20)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false, tint: .black.opacity(0.35))
        } else if isActive, playback.state == .playing, playback.duration == 0 {
            ProgressView()
                .tint(.white)
                .controlSize(.large)
                .allowsHitTesting(false)
                .accessibilityLabel("Loading video")
        }
    }

    private var poster: some View {
        ZStack {
            Color(hex: reel.posterColor ?? "#111111")
            if let caption = reel.caption {
                Text(ModulaRichText.attributed(caption, revealSpoilers: false))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(28)
                    .opacity(reel.media?.url == nil ? 1 : 0)
            }
        }
        .ignoresSafeArea()
    }

    private var accessibilityLabel: String {
        var parts = [reel.creator.displayName]
        if let caption = reel.caption { parts.append(ModulaRichText.plainText(caption)) }
        if let duration = reel.durationLabel { parts.append(duration) }
        parts.append(String(localized: "\(resolved.likeCount) likes"))
        parts.append(String(localized: "\(resolved.replyCount) comments"))
        return parts.joined(separator: ", ")
    }
}

struct ReelOverlay: View {
    let reel: SocialPost
    var shareRoute: AppRoute
    var onComment: () -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var captionExpanded = false

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                creatorRow
                if let caption = reel.text, !caption.isEmpty {
                    captionView(caption)
                }
                commentPill
            }
            .padding(.leading, ModulaSpacing.md)
            .padding(.bottom, 28)
            Spacer(minLength: 8)
            PostActionRail(
                post: reel,
                onLike: { Task { await app.postActions.toggleLike(reel) } },
                onComment: onComment,
                onSave: { Task { await app.postActions.toggleSave(reel) } },
                onShare: {
                    app.navigation.presented = .share(shareRoute)
                },
                glass: true
            )
            .padding(.trailing, 10)
            .padding(.bottom, 36)
        }
    }

    private var creatorRow: some View {
        Button {
            if let route = reel.author?.routeID {
                app.navigation.push(.profile(route, .overview))
                HapticEngine.shared.play(.navigation)
            }
        } label: {
            HStack(spacing: 10) {
                ModulaAvatar(initials: reel.author?.initials ?? "?", url: reel.author?.avatarURL, size: 38)
                    .padding(ModulaSpacing.hairline)
                    .background(
                        Circle().stroke(
                            AngularGradient(colors: [app.appearance.liveAccent, .white.opacity(0.9), app.appearance.liveAccent], center: .center),
                            lineWidth: 2
                        )
                    )
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: ModulaSpacing.xxs) {
                        Text(reel.author?.displayName ?? "Creator")
                            .font(.headline)
                            .lineLimit(1)
                        if let author = reel.author, author.effectiveBadge.isVerified {
                            VerificationBadgeView(badge: author.effectiveBadge, size: 12)
                        }
                        if let author = reel.author {
                            ProfileBadgeBylineIcon(badges: author.badges, size: 12)
                        }
                    }
                    if let handle = reel.author?.handle, !handle.isEmpty {
                        Text("@\(handle)")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
            }
            .padding(.trailing, ModulaSpacing.sm)
            .padding(ModulaSpacing.xxs)
            .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.18))
        }
        .buttonStyle(.modulaPress)
    }

    private func captionView(_ caption: String) -> some View {
        Button {
            withAnimation(ModulaEffectGate.reduceMotion(systemReduceMotion) ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                captionExpanded.toggle()
            }
        } label: {
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text(ModulaRichText.attributed(caption, revealSpoilers: false))
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .lineLimit(captionExpanded ? 10 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                if caption.count > 90 {
                    Text(captionExpanded ? "less" : "more")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
            .frame(maxWidth: 300, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ModulaRichText.plainText(caption))
        .accessibilityHint(captionExpanded ? "Collapses the caption" : "Expands the caption")
    }

    /// Slim "Add a comment…" strip, matching media post cards.
    private var commentPill: some View {
        Button(action: onComment) {
            HStack(spacing: ModulaSpacing.xs) {
                Image(systemName: "bubble.left")
                    .font(.system(size: 12, weight: .semibold))
                Text(reel.replyCount > 0 ? "View \(ModulaCountFormat.compact(reel.replyCount) ?? "\(reel.replyCount)") comments" : "Add a comment…")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.88))
            .padding(.horizontal, ModulaSpacing.sm)
            .frame(height: 32)
            .background(.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.modulaPress)
        .accessibilityIdentifier("reels.comment.prompt")
    }
}

/// Neighbouring reels recede slightly while paging (static under Reduce Motion).
private struct ReelPageTransition: ViewModifier {
    var reduceMotion: Bool

    func body(content: Content) -> some View {
        if ModulaEffectGate.reduceMotion(reduceMotion) {
            content
        } else {
            content.scrollTransition(.interactive, axis: .vertical) { view, phase in
                view
                    .scaleEffect(phase.isIdentity ? 1 : 0.94)
                    .brightness(phase.isIdentity ? 0 : -0.18)
            }
        }
    }
}

struct DiscoverReelsShelf: View {
    let reels: [Reel]
    var onOpen: (Reel) -> Void
    @Environment(\.modulaHeroScope) private var heroScope

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Reels")
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: ModulaSpacing.sm) {
                    ForEach(reels) { reel in
                        Button {
                            ModulaHeroMorph.arm(ModulaHeroMorph.sourceID(scope: heroScope, kind: "reel", key: reel.id), for: .reels(.reel(reel.id)))
                            onOpen(reel)
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                ModulaMediaPlaceholder(hex: reel.posterColor)
                                    .frame(width: 132, height: 196)
                                    .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
                                if let url = reel.media?.posterURL {
                                    ModulaRemoteImage(url: url, cacheKey: "reel-poster:\(reel.id)", maximumPixelSize: 480) { phase in
                                        if case .success(let image) = phase {
                                            Image(uiImage: image).resizable().scaledToFill()
                                        }
                                    }
                                    .frame(width: 132, height: 196).clipped()
                                }
                                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                                    .frame(width: 132, height: 196)
                                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                                    Image(systemName: "play.fill")
                                        .font(.title3)
                                        .frame(width: 38, height: 38)
                                        .modulaGlass(in: Circle(), interactive: false, tint: .black.opacity(0.15))
                                        .padding(.bottom, ModulaSpacing.xs)
                                    Text(reel.creator.displayName)
                                        .font(.caption.weight(.semibold))
                                    if let caption = reel.caption {
                                        Text(ModulaRichText.attributed(caption, revealSpoilers: false)).font(.caption2).lineLimit(2)
                                    }
                                }
                                .foregroundStyle(.white)
                                .padding(10)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                                    .stroke(LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
                            )
                            .modulaHeroSource("reel", key: reel.id)
                        }
                        .buttonStyle(.modulaPressTilt)
                        .modulaCarouselReveal()
                        .accessibilityLabel("Reel by \(reel.creator.displayName)")
                    }
                }
            }
            .modulaHorizontalRail()
        }
        .accessibilityIdentifier("discover.reels.shelf")
    }
}

#if DEBUG
/// Local fixture for UI tests (`--uitest-reels-fixture`); never used in release.
enum ReelUITestFixture {
    static var reels: [Reel] {
        (0..<3).map { i in
            Reel(
                id: "uitest-reel-\(i)",
                postID: "uitest-post-\(i)",
                creator: SocialAuthor(id: "uitest-creator-\(i)", handle: "creator\(i)", displayName: "Creator \(i)", avatarURL: nil),
                media: nil,
                caption: "Fixture reel \(i)",
                audio: nil,
                posterColor: ["#1B2A4A", "#3A1B4A", "#1B4A2E"][i],
                engagement: PostEngagement(liked: false, saved: false, reposted: false, viewerReaction: nil, likeCount: 10 + i, replyCount: 2, repostCount: 0, quoteCount: 0, reactionCount: 10 + i),
                createdAt: Date()
            )
        }
    }
}
#endif


enum ReelsModuleGate {
    static func isPermissionMessage(_ message: String) -> Bool {
        let m = message.lowercased()
        return m.contains("permission") || m.contains("install and enable") || m.contains("enable this module")
    }
}

/// Shown when Reels needs a module the viewer hasn't installed/enabled — never a raw error over a blank player.
struct ReelsInstallModuleCard: View {
    var onInstall: () -> Void
    var onRetry: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 76, height: 76)
                .modulaGlass(in: Circle(), interactive: false)
            Text("Install a module to watch")
                .font(.title3.weight(.semibold))
            Text("This content comes from a module you haven’t installed or enabled yet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: onInstall) {
                Label("Install module", systemImage: "arrow.down.circle.fill")
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 20).frame(height: 44)
            }
            .buttonStyle(.plain)
            .modulaGlass(in: Capsule(), tint: nil)
            Button("Try again", action: onRetry)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(maxWidth: 360)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: false)
        .padding(ModulaSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reels.install-module")
    }
}


/// Thin played / buffered bar. Its own view so 4 Hz progress updates re-render only
/// this strip, not the reel page. Drag along it to scrub.
struct ReelProgressBar: View {
    let playback: ModulaVideoPlaybackController
    @State private var scrubbing: Double?
    @State private var lastTick = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let played = scrubbing ?? playback.progress
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule().fill(.white.opacity(0.36)).frame(width: width * max(playback.buffered, played))
                Capsule().fill(.white.opacity(0.95)).frame(width: width * played)
                    // Glide between the 0.25 s time-observer ticks instead of stepping (GPU-cheap).
                    .animation(scrubbing == nil && !reduceMotion && playback.state == .playing ? .linear(duration: 0.25) : nil, value: played)
                if scrubbing != nil {
                    Circle().fill(.white)
                        .frame(width: 12, height: 12)
                        .offset(x: width * played - 6)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(height: scrubbing == nil ? 2.5 : 5)
            .frame(maxHeight: .infinity, alignment: .center)
            .overlay(alignment: .topLeading) {
                if let scrubbing, playback.duration > 0 {
                    // Time bubble above the finger while scrubbing.
                    Text("\(Self.clock(scrubbing * playback.duration)) / \(Self.clock(playback.duration))")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        // Round 42: Liquid Glass time bubble (was a flat black capsule), kept dark over video.
                        .modulaGlass(in: Capsule(), interactive: false)
                        .environment(\.colorScheme, .dark)
                        .fixedSize()
                        .offset(x: min(max(width * scrubbing - 46, 0), max(width - 92, 0)), y: -30)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = min(max(value.location.x / max(width, 1), 0), 1)
                        scrubbing = fraction
                        playback.scrub(to: fraction)
                        // Light tick every 10%.
                        let tick = Int(fraction * 10)
                        if tick != lastTick { lastTick = tick; HapticEngine.shared.play(.selection) }
                    }
                    .onEnded { value in
                        playback.seek(to: min(max(value.location.x / max(width, 1), 0), 1))
                        scrubbing = nil
                        lastTick = -1
                        HapticEngine.shared.play(.selection)
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: scrubbing == nil)
        }
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(Int((playback.progress * 100).rounded())) percent, \(Int((playback.buffered * 100).rounded())) percent loaded")
        .accessibilityAdjustableAction { direction in
            let step = 0.1
            switch direction {
            case .increment: playback.seek(to: min(playback.progress + step, 1))
            case .decrement: playback.seek(to: max(playback.progress - step, 0))
            @unknown default: break
            }
        }
    }
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds.rounded() : 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}


extension Notification.Name {
    /// Hardware-keyboard command for the active reel page ("space" / "m").
    static let modulaReelKey = Notification.Name("modula.reels.key")
    /// Reels sleep timer fired: the active page pauses.
    static let modulaReelSleep = Notification.Name("modula.reels.sleep")
}

/// Quick menu › Sleep timer: pauses Reels after N minutes (this session only).
@MainActor @Observable
final class ReelSleepTimer {
    static let shared = ReelSleepTimer()
    private(set) var endsAt: Date?
    @ObservationIgnored private var task: Task<Void, Never>?

    var minutesLeft: Int? {
        guard let endsAt else { return nil }
        return max(1, Int((endsAt.timeIntervalSinceNow / 60).rounded(.up)))
    }

    func set(minutes: Int) {
        task?.cancel()
        guard minutes > 0 else { endsAt = nil; return }
        let end = Date().addingTimeInterval(TimeInterval(minutes * 60))
        endsAt = end
        task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow))
            guard !Task.isCancelled, let self, self.endsAt == end else { return }
            self.endsAt = nil
            NotificationCenter.default.post(name: .modulaReelSleep, object: nil)
            HapticEngine.shared.play(.warning)
        }
    }
}


/// Settings › Gestures › Keep screen on: stops auto-lock while a screen that opts in is visible and the app is
/// active. Reference-counted so overlapping screens don't re-enable auto-lock early.
struct ModulaKeepAwake: ViewModifier {
    static let reelsKey = "display.keepAwake.reels"
    static let readerKey = "display.keepAwake.reader"
    let key: String
    @AppStorage private var enabled: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var holding = false
    @MainActor private static var holds = 0

    init(key: String) {
        self.key = key
        _enabled = AppStorage(wrappedValue: false, key)
    }

    func body(content: Content) -> some View {
        content
            .onAppear { update(visible: true) }
            .onDisappear { update(visible: false) }
            .onChange(of: enabled) { _, _ in update(visible: true) }
            .onChange(of: scenePhase) { _, _ in update(visible: true) }
    }

    @MainActor private func update(visible: Bool) {
        let want = visible && enabled && scenePhase == .active
        guard want != holding else { return }
        holding = want
        Self.holds = max(0, Self.holds + (want ? 1 : -1))
        UIApplication.shared.isIdleTimerDisabled = Self.holds > 0
    }
}
