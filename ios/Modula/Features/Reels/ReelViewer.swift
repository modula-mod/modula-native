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

    /// The reels actually paged: a locally hidden or deleted post leaves
    /// the feed at once (hiding used to record the hide and change
    /// nothing on screen). Paging `activeID` is the one activation
    /// owner — no feed coordinator second-guesses it here.
    private var visibleItems: [Reel] {
        app.reels.items.filter { !app.posts.isHidden($0.postID ?? $0.id) }
    }

    /// Anything modal over the feed suspends playback; closing it
    /// resumes only what was playing.
    private var overlayPresented: Bool {
        showsComments || showsLive || showsLiveNow || showsTemplates || showsDrafts
            || remixTarget != nil || expandedVideo != nil || app.navigation.presented != nil
    }

    var body: some View {
        Group {
            switch app.reels.loadState {
            case .loading where visibleItems.isEmpty:
                ReelLoadingShimmer()
            case .failed(let message) where visibleItems.isEmpty:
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
            case _ where visibleItems.isEmpty:
                if feedTab == .following {
                    ModulaEmptyState(
                        title: "No Reels yet",
                        message: app.auth.isSignedIn
                            ? "Reels from people you follow will show up here."
                            : "Sign in to see Reels from people you follow.",
                        symbol: "play.rectangle.on.rectangle",
                        primaryTitle: "See For You",
                        primarySymbol: "play.rectangle.fill",
                        primaryAction: { feedTab = .forYou },
                        secondaryTitle: "Refresh",
                        secondaryAction: { Task { await ModulaToastCenter.shared.runRefresh { await app.reels.refresh(scope: .following) } } }
                    )
                } else {
                    ModulaEmptyState(
                        title: "No Reels yet",
                        message: "When short videos land in your feed, they’ll show up here.",
                        symbol: "play.rectangle.on.rectangle",
                        primaryTitle: app.auth.isSignedIn ? "Post a reel" : "Refresh",
                        primarySymbol: app.auth.isSignedIn ? "video.badge.plus" : "arrow.clockwise",
                        primaryAction: {
                            if app.auth.isSignedIn {
                                app.navigation.composeOrigin = .reels
                                app.navigation.open(.compose(.video))
                            } else {
                                Task { await ModulaToastCenter.shared.runRefresh { await app.reels.refresh(scope: .forYou) } }
                            }
                        },
                        secondaryTitle: app.auth.isSignedIn ? "Refresh" : nil,
                        secondaryAction: app.auth.isSignedIn ? { Task { await ModulaToastCenter.shared.runRefresh { await app.reels.refresh(scope: .forYou) } } } : nil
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
            else if let restored = app.reels.restoredID, visibleItems.contains(where: { $0.id == restored }) { app.reels.activate(restored) }
            else if !visibleItems.contains(where: { $0.id == app.reels.activeID }), let first = visibleItems.first { app.reels.activate(first.id) }
            prefetchNeighbours(of: app.reels.activeID)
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
            Group {
                if let reel = current, reel.postID != nil {
                    PostCommentsSheet(postID: reel.postID ?? reel.id, overVideo: true)
                }
            }
            .modulaSheetStyle()
        }
        .fullScreenCover(isPresented: $showsLive) { LiveHostFlow() }
        .task {
            if liveGate == nil {
                let created = LiveBroadcastGate(client: app.client)
                liveGate = created
                await created.load()
            }
        }
        .sheet(isPresented: $showsLiveNow) {
            Group {
                ModulaSheet(sizing: .full) {
                    LiveNowView()
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsTemplates) {
            Group {
                ModulaSheet(sizing: .form) {
                    ReelTemplatePickerView(selected: nil, kind: nil) { template in
                        guard let template, let reel = current else { return }
                        pendingTemplatePick = ReelRemixTarget(reel: reel, kind: template.kind, template: template)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsDrafts) {
            Group {
                ModulaSheet(sizing: .form) {
                    ReelRemixDraftsView()
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $remixTarget) { target in
            Group {
                ModulaSheet(sizing: .full) {
                    ReelRemixEditorView(source: target.reel, kind: target.kind, template: target.template)
                }
            }
            .modulaSheetStyle()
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
        .onChange(of: app.reels.activeID) { _, id in
            prefetchNeighbours(of: id)
            if ReelPaging.shouldLoadMore(activeID: id, visibleIDs: visibleItems.map(\.id),
                                         hasCursor: app.reels.nextCursor != nil,
                                         isLoading: app.reels.isLoadingMore) {
                Task { await app.reels.loadMore() }
            }
        }
        // A hide, a delete or a refresh can take the active page away:
        // land on the nearest reel still visible, never a blank page.
        .onChange(of: visibleItems.map(\.id)) { _, visibleIDs in
            let landed = ReelPaging.reconciledActiveID(
                current: app.reels.activeID, allIDs: app.reels.items.map(\.id), visibleIDs: visibleIDs)
            if let landed, landed != app.reels.activeID { app.reels.activate(landed) }
            prefetchNeighbours(of: app.reels.activeID)
        }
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
        if let id = app.reels.activeID, let reel = visibleItems.first(where: { $0.id == id }) { return reel }
        return visibleItems.first
    }

    private var paging: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(visibleItems) { reel in
                    ReelPageView(
                        reel: reel,
                        isActive: app.reels.activeID == reel.id,
                        isPlaybackAllowed: !overlayPresented
                            && (scenePhase == .active || ModulaPiP.shared.activePlayer != nil
                                || (scenePhase == .inactive && ModulaPiP.autoStartEnabled)),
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
                    // Chrome, scrims and the poster belong to this page
                    // alone: nothing may paint into the neighbour while
                    // paging (safe-area-ignoring layers did).
                    .clipped()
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

    /// Warm the first page and its neighbours: posters and avatars for
    /// the active reel and the ones around it, and a pre-rolled streaming
    /// item for ±1 when the data policy allows video prefetch.
    private func prefetchNeighbours(of id: ReelID?) {
        let items = visibleItems
        guard let id, let index = items.firstIndex(where: { $0.id == id }) else { return }
        for offset in [0, 1, 2, -1] {
            let i = index + offset
            guard items.indices.contains(i) else { continue }
            let reel = items[i]
            if let url = reel.creator.avatarURL {
                ModulaImagePrefetcher.prefetch(url: url, cacheKey: "avatar:\(url.path)", maximumPixelSize: 160, client: app.client)
            }
            if let attachment = reel.attachment, let poster = attachment.bestPreviewURL {
                ModulaImagePrefetcher.prefetch(url: poster, cacheKey: "media:\(attachment.id):poster",
                                               maximumPixelSize: 1200, client: app.client)
            }
        }
        guard ModulaPreferences.prefetchesVideo() else { return }
        // Speed (#3): pre-roll a streaming item instead of downloading the whole
        // neighbour video. `ModulaPlayerPool.prepare` loads only the asset keys and
        // the player buffers ~2.5 s ahead, the pool caps prepared items at 3, and
        // there is no detached download task left to cancel. Only a reel the
        // server says is playable is ever prepared.
        for offset in [1, -1] {
            let i = index + offset
            guard items.indices.contains(i), items[i].availability == .playable,
                  let url = items[i].attachment?.playableURL else { continue }
            ModulaPlayerPool.shared.prepare(url)
        }
    }

    private func move(_ delta: Int) {
        let items = visibleItems
        guard let id = app.reels.activeID, let index = items.firstIndex(where: { $0.id == id }) else { return }
        let next = index + delta
        guard items.indices.contains(next) else { return }
        app.reels.activate(items[next].id)
    }
}

struct ReelPageView: View {
    let reel: Reel
    var isActive: Bool
    /// False while anything modal is over the feed, or the scene is away.
    var isPlaybackAllowed: Bool = true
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
    /// A retry or processing check is re-reading the server.
    @State private var isRefreshingReel = false
    /// Transient tap feedback ("play.fill"/"pause.fill"), cleared shortly
    /// after the tap so no glyph sits over the video permanently.
    @State private var tapFeedback: String?
    @State private var tapFeedbackTask: Task<Void, Never>?

    private var isPlayable: Bool {
        reel.availability == .playable && app.reels.capabilities.videoPlayback
    }

    /// Sheets and the quick menu on this page suspend playback too.
    private var playbackAllowedHere: Bool {
        isActive && isPlaybackAllowed && !showsQuickMenu
            && seriesReel == nil && insightsReel == nil && seriesDetail == nil
    }

    /// The player's real track size wins; the payload's dimensions are
    /// the first guess, so a reel with neither fits until it loads.
    private var videoLayout: ReelVideoLayout {
        if let size = playback.naturalSize {
            return ReelVideoLayout.resolve(width: Double(size.width), height: Double(size.height))
        }
        let dimensions = reel.attachment?.dimensions
        return ReelVideoLayout.resolve(width: dimensions.map { Double($0.width) },
                                       height: dimensions.map { Double($0.height) })
    }

    private var isOwnReel: Bool {
        reel.creator.id == app.profile.ownProfile?.id
            || (reel.creatorActorID != nil && reel.creatorActorID == app.profile.ownProfile?.actorID)
            || (!reel.creator.handle.isEmpty
                && reel.creator.handle.lowercased() == (app.profile.ownProfile?.handle ?? app.auth.account?.primaryHandle ?? "").lowercased())
    }

    @ViewBuilder
    private var quickMenuOverlay: some View {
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
                onSave: reel.postID == nil ? nil : { Task { await app.postActions.toggleSave(resolved) } },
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
                onMiniPlayer: (playback.player == nil || playback.state == .failed) ? nil : {
                    ModulaVideoDock.shared.dock(from: playback, title: reel.caption ?? "Reel by \(reel.creator.displayName)",
                                                aspect: 9.0 / 16.0, route: .reels(.reel(reel.id)))
                },
                onPictureInPicture: (playback.player == nil || playback.state == .failed || !ModulaPiP.isSupported) ? nil : {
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
                onRemix: isPlayable ? {
                    HapticEngine.shared.play(.navigation)
                    remixTarget.wrappedValue = ReelRemixTarget(reel: reel, kind: .duet, template: nil)
                } : nil,
                onAddToSeries: {
                    HapticEngine.shared.play(.navigation)
                    seriesReel = reel
                },
                onInsights: isOwnReel ? {
                    HapticEngine.shared.play(.navigation)
                    insightsReel = reel
                } : nil,
                onSleepTimer: { minutes in
                    ReelSleepTimer.shared.set(minutes: minutes)
                    app.navigation.flash(minutes == 0 ? "Sleep timer off" : "Reels pause in \(minutes) min", symbol: "moon.zzz")
                },
                sleepMinutesLeft: ReelSleepTimer.shared.minutesLeft,
                onReport: isReportable ? { category in
                    PostMenuExecutor.report(resolved, category: category,
                                            ownership: app.postOwnership(for: resolved), app: app)
                } : nil,
                onDismiss: { showsQuickMenu = false }
            )
            // Grows out of the press point area instead of popping in.
            .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
        }
    }

    /// The page itself, apart from its modifiers: together they grew
    /// past what the type checker will do in one expression.
    private var pageContent: some View {
        ZStack {
            // Video layer only: double-tap like, tap pause and hold live HERE, not on the page.
            // On the page container they sat above the rail/top bar Buttons, so every tap had to
            // wait for the double-tap and long-press recognisers to fail (taps felt like they needed
            // a hard/long press). The overlay controls are siblings now and respond instantly.
            ZStack {
                poster
                // KEEP: module/video permission gate — do not remove or "fix".
                // This page is the one owner of activation, chrome, poster
                // and gestures: the surface draws no second progress bar,
                // mute or tap, and no feed coordinator can release the
                // player into a black page underneath paging.
                if let attachment = reel.attachment, isPlayable {
                    ModulaVideoSurface(attachment: attachment, coordinator: nil, onExpand: onExpand,
                                       height: nil, cornerRadius: 0, allowsPlayback: playbackAllowedHere,
                                       controlsTopInset: controlsTopInset, immersive: true,
                                       externalController: playback,
                                       hostManagedPlayback: true,
                                       videoGravity: videoLayout == .fill ? .resizeAspectFill : .resizeAspect)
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
            if let tapFeedback {
                Image(systemName: tapFeedback)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 68, height: 68)
                    .modulaGlass(in: Circle(), interactive: false, tint: .black.opacity(0.35), specular: true)
                    .environment(\.colorScheme, .dark)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
            }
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
                                .frame(height: 32)
                                .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.3))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(series.title), part \(episode) of \(series.episodeCount)")
                            .accessibilityIdentifier("reels.series.chip")
                        }
                        ReelCaptionBlock(reel: reel, showsCaption: captionsOn, isPlaying: playback.state == .playing && isActive)
                    }
                    .padding(.leading, 14)
                    .padding(.bottom, 64)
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
                                    access: .unavailable("modula could not check who can see this reel, so no link was made."))))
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
            if !clearDisplay, !holdPaused, isPlayable {
                Button {
                    playback.toggleMute()
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .modulaGlass(in: Circle(), tint: .black.opacity(0.45), specular: true)
                        .environment(\.colorScheme, .dark)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playback.isMuted ? "Unmute" : "Mute")
                .accessibilityIdentifier("reels.mute")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, controlsTopInset + 10)
                .padding(.trailing, 14)
            }
            if !clearDisplay, !edgeBoost, abs(savedRate - 1) > 0.01, isPlayable {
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
                        .frame(minWidth: 44, minHeight: 44)
                        .padding(.horizontal, ModulaSpacing.xxs)
                        .modulaGlass(in: Capsule(), tint: .black.opacity(0.25))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Playback speed \(String(format: "%.2g", savedRate)) times. Tap to reset")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, controlsTopInset + 10)
                .padding(.trailing, 66)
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
            quickMenuOverlay
        }
    }

    // The modifier chain is split into three computed views, in the
    // original order, so the type checker never has to solve the whole
    // page (animations + receivers + sheets + accessibility) as one
    // expression — that timed out at the end-of-item receiver.
    private var holdAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.18)
    }

    private var quickMenuAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.82)
    }

    private var pageAnimated: some View {
        pageContent
        .animation(holdAnimation, value: holdPaused)
        .animation(quickMenuAnimation, value: showsQuickMenu)
        .onReceive(NotificationCenter.default.publisher(for: .modulaReelSleep)) { _ in handleReelSleep() }
        .onReceive(NotificationCenter.default.publisher(for: .modulaReelKey)) { handleReelKey($0) }
        .accessibilityAction(named: playback.wantsPlayback ? "Pause" : "Play") { togglePlaybackIfPlayable() }
        .accessibilityAction(named: "Skip forward 10 seconds") { playback.skip(by: 10) }
        .accessibilityAction(named: "Skip back 10 seconds") { playback.skip(by: -10) }
        .overlay(alignment: .bottom) { progressOverlay }
    }

    private var pagePresented: some View {
        pageAnimated
        .onChange(of: isActive) { _, active in activeChanged(active) }
        .onDisappear { finishWatch() }
        .sheet(item: $seriesReel) { target in
            Group {
                ModulaSheet(sizing: .content()) {
                    ReelAddToSeriesSheet(reel: target)
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $insightsReel) { target in
            Group {
                ModulaSheet(sizing: .form) {
                    ReelInsightsView(reel: target)
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $seriesDetail) { series in
            Group {
                ModulaSheet(sizing: .full) {
                    ReelSeriesDetailView(series: series) { reelID in
                        app.reels.activate(reelID)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .onAppear { pageAppeared() }
        .onChange(of: autoScroll) { _, enabled in applyEndBehavior(enabled) }
    }

    var body: some View {
        pagePresented
        // Auto-scroll: end-of-item notification (not `progress`, so this page doesn't
        // re-render four times a second just to watch for the end).
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { handlePlayToEnd($0) }
        // Hold the LEFT edge for 2× speed. This used to be a page-wide DragGesture(minimumDistance: 0),
        // which claimed every touch-down and left every button in Reels dead. Now it is a thin
        // left strip (mid-height only) so the right-hand rail, top bar and caption stay tappable.
        .overlay(alignment: .leading) { edgeBoostOverlay }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAction(named: "Open creator") { openCreator() }
        .accessibilityIdentifier("reels.page.\(reel.id)")
    }

    private func handleReelSleep() {
        guard isActive else { return }
        playback.pause()
        app.navigation.flash("Sleep timer: reels paused", symbol: "moon.zzz")
    }

    private func togglePlaybackIfPlayable() {
        if isPlayable { toggleWithFeedback() }
    }

    private func toggleWithFeedback() {
        playback.toggle()
        tapFeedbackTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
            tapFeedback = playback.wantsPlayback ? "play.fill" : "pause.fill"
        }
        tapFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { tapFeedback = nil }
        }
    }

    private func handlePlayToEnd(_ note: Notification) {
        guard autoScroll, isActive, !showsQuickMenu,
              let item = note.object as? AVPlayerItem, item === playback.player?.currentItem else { return }
        onFinished()
    }

    private func openCreator() {
        app.navigation.push(.profile(reel.creator.routeID, .overview))
    }

    // MARK: - Page handlers (kept out of the modifier chain for the type checker)

    private func applyEndBehavior(_ autoScrollEnabled: Bool) {
        // A reel loops; auto-scroll, when the person turned it on, is
        // the one thing that moves to the next reel at the end.
        let behavior: ModulaVideoPlaybackController.EndBehavior = autoScrollEnabled ? .pause : .loop
        playback.endBehavior = behavior
    }

    private func pageAppeared() {
        // P7 retention: the first page is already active on appear, so the
        // isActive change never fires for it — start its watch session here.
        if isActive, watchStart == nil {
            watchStart = Date()
            ReelRetentionStore.shared.recordStart(reelID: reel.id)
        }
        // Speed chosen in the quick menu sticks across reels and launches.
        if abs(Double(playback.rate) - savedRate) > 0.01 { playback.setRate(Float(savedRate)) }
        applyEndBehavior(autoScroll)
    }

    private func activeChanged(_ active: Bool) {
        if !active {
            reactionAnchor = nil
            finishWatch()
        } else {
            // P7 retention: a view starts when the page becomes active.
            watchStart = Date()
            ReelRetentionStore.shared.recordStart(reelID: reel.id)
        }
    }

    private func handleReelKey(_ note: Notification) {
        guard isActive, isPlayable else { return }
        switch note.object as? String {
        case "m": playback.toggleMute()
        case "l":
            guard reel.postID != nil else { return }
            let post = resolved
            Task { await app.postActions.toggleLike(post) }
            // A paused like gets the explanation, never the burst.
            guard !app.actingActor.isActingAsNonPrimary else { return }
            HapticEngine.shared.play(.reactionSelect)
            if !post.liked { heartBurst += 1 }
        case "s": savedRate = Double(playback.cycleRate())
        case "back": playback.skip(by: -5)
        case "forward": playback.skip(by: 5)
        default: playback.toggle()
        }
    }

    @ViewBuilder
    private var progressOverlay: some View {
        // The one progress bar, and only once a real duration is
        // known — never a 0:00 strip under a loading video.
        if isPlayable, !clearDisplay, playback.duration > 0, playback.state != .failed {
            ReelProgressBar(playback: playback)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
    }

    private var edgeBoostOverlay: some View {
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

    private var resolved: SocialPost {
        app.posts.resolved(reel.asSocialPost())
    }

    /// A reel is reportable only as the post it really is, and only
    /// a stranger's: the same standing and capability every post
    /// menu reads, so a managed reel keeps no report row.
    private var isReportable: Bool {
        reel.postID != nil && !isOwnReel
            && app.postOwnership(for: resolved).menuRows(capabilities: app.postActions.capabilities).report
    }

    /// P7 retention: close the current watch session. Only recorded once the
    /// player knows the reel's duration, so the drop-off quartile is real.
    private func finishWatch() {
        guard watchStart != nil else { return }
        watchStart = nil
        guard playback.duration > 0 else { return }
        // Player time, not wall clock: a paused reel must not overstate watch time.
        let watched = min(playback.currentSeconds, playback.duration)
        guard watched > 0 else { return }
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
            if isPlayable, playback.duration > 0, let side = ReelSeekZone.side(for: event.location.x, width: videoWidth) {
                playback.skip(by: side.seconds)
                seekSide = side
                seekTick += 1
                HapticEngine.shared.play(.selection)
                return
            }
            guard reel.postID != nil, ModulaPreferences.doubleTapToLike else { return }
            let post = resolved
            if !post.liked { Task { await app.postActions.toggleLike(post) } }
            // A paused like gets the explanation, never the burst.
            guard !app.actingActor.isActingAsNonPrimary else { return }
            heartPoint = event.location
            HapticEngine.shared.play(.reactionSelect) // same haptic as picking a reaction
            heartBurst += 1
        }
        .exclusively(before: TapGesture().onEnded {
            guard isPlayable, !showsQuickMenu else { return }
            toggleWithFeedback()
            HapticEngine.shared.play(.selection)
        })
    }

    /// Press-and-hold on the video pauses it while held (the quick menu opens at 0.45 s).
    private func handleHold(_ pressing: Bool) {
        holdTask?.cancel()
        if pressing {
            guard isPlayable, playback.wantsPlayback else { return }
            holdTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                playback.suspend()
                holdPaused = true
            }
        } else if holdPaused {
            holdPaused = false
            if !showsQuickMenu { playback.resumeIfWanted() }
        }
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
                    onMore: nil,
                    paused: app.actingActor.isActingAsNonPrimary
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
        // Paused while acting: no persistent emoji and no burst.
        guard PostEmojiReactionStore.shared.commit(
            emoji == PostEmojiReaction.heart.emoji ? nil : emoji,
            for: post.id,
            isPaused: app.actingActor.isActingAsNonPrimary
        ) else {
            closeReactions()
            app.actingActor.noteEngagementPaused(.reaction)
            return
        }
        heartPoint = nil
        heartBurst += 1
        closeReactions()
        Task { await app.postActions.setReaction(post, reaction: option.reaction) }
    }

    /// One honest status at a time, over the poster: processing,
    /// unavailable, a failed stream with a retry that re-reads the
    /// server first, buffering, loading, or the play glyph for a video
    /// the person paused (or autoplay never started).
    @ViewBuilder private var playbackStatus: some View {
        if !showsQuickMenu {
            switch ReelPlaybackPresentation.resolve(
                isActive: isActive, playbackAllowed: playbackAllowedHere,
                videoPlaybackEnabled: app.reels.capabilities.videoPlayback,
                availability: reel.availability, state: playback.state, holdPaused: holdPaused
            ) {
            case .none:
                EmptyView()
            case .unavailable:
                statusCard(symbol: "video.slash", title: "Video unavailable",
                           message: "This reel has no playable video right now.",
                           actionTitle: "Check again", identifier: "reels.unavailable") {
                    Task { await checkReelAgain() }
                }
            case .processing:
                statusCard(symbol: "hourglass", title: "Processing video",
                           message: "This reel will play here as soon as the server has finished it.",
                           actionTitle: "Check again", identifier: "reels.processing") {
                    Task { await checkReelAgain() }
                }
            case .failed:
                statusCard(symbol: "exclamationmark.triangle", title: "Couldn't play this video",
                           message: playback.failure?.userMessage ?? "This video could not be played on this device.",
                           actionTitle: "Try again", identifier: "reels.retry") {
                    Task { await retryPlayback() }
                }
            case .buffering:
                HStack(spacing: 8) {
                    ProgressView().tint(.white).controlSize(.small)
                    Text("Buffering").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.3))
                .environment(\.colorScheme, .dark)
                .allowsHitTesting(false)
                .accessibilityLabel("Buffering video")
                .accessibilityIdentifier("reels.buffering")
            case .loading:
                ProgressView()
                    .tint(.white)
                    .controlSize(.large)
                    .allowsHitTesting(false)
                    .accessibilityLabel("Loading video")
                    .accessibilityIdentifier("reels.loading")
            case .playGlyph:
                Image(systemName: "play.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 68, height: 68)
                    .modulaGlass(in: Circle(), interactive: false, tint: .black.opacity(0.35), specular: true)
                    .environment(\.colorScheme, .dark)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
            }
        }
    }

    private func statusCard(symbol: String, title: String, message: String,
                            actionTitle: String, identifier: String,
                            action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title2.weight(.semibold))
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.78))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                HapticEngine.shared.play(.selection)
                action()
            } label: {
                if isRefreshingReel {
                    ProgressView().tint(.white).frame(minWidth: 110, minHeight: 44)
                } else {
                    Text(actionTitle).frame(minHeight: 44)
                }
            }
            .buttonStyle(.modulaPrimary)
            .disabled(isRefreshingReel)
            .accessibilityIdentifier(identifier)
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: 320)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous),
                     interactive: false, tint: .black.opacity(0.35), specular: true)
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 28)
        .accessibilityElement(children: .contain)
    }

    /// A retry asks the server what this reel is now, once, before any
    /// player is rebuilt: a fresh URL or a processing status wins, and
    /// only a reel the server no longer returns falls back to the
    /// address already on screen.
    private func retryPlayback() async {
        guard !isRefreshingReel else { return }
        isRefreshingReel = true
        defer { isRefreshingReel = false }
        if let fresh = await app.reels.refreshReel(id: reel.id) {
            guard fresh.availability == .playable, let url = fresh.attachment?.playableURL else { return }
            playback.retry(url: url, durationHint: fresh.media?.duration)
        } else {
            playback.retry()
        }
    }

    private func checkReelAgain() async {
        guard !isRefreshingReel else { return }
        isRefreshingReel = true
        defer { isRefreshingReel = false }
        _ = await app.reels.refreshReel(id: reel.id)
    }

    /// Poster first, always: the real poster when the server sent one
    /// (filled for a portrait reel, fitted over its own blurred backdrop
    /// for an extreme ratio), the reel's colour when it did not. Never a
    /// black page with a camera icon.
    private var poster: some View {
        ZStack {
            // Dimmed hard: the raw glow colour (a bright teal on real
            // reels) read as broken blank content, not a backdrop.
            LinearGradient(colors: [Color(hex: reel.posterColor ?? "#111111"), .black],
                           startPoint: .top, endPoint: .bottom)
                .overlay(Color.black.opacity(0.62))
            if let attachment = reel.attachment, let posterURL = attachment.bestPreviewURL {
                ModulaRemoteImage(url: posterURL, cacheKey: "media:\(attachment.id):poster",
                                  maximumPixelSize: 1200) { phase in
                    if case .success(let image) = phase {
                        if videoLayout == .fill {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            ZStack {
                                Image(uiImage: image).resizable().scaledToFill()
                                    .blur(radius: 36)
                                    .overlay(Color.black.opacity(0.38))
                                Image(uiImage: image).resizable().scaledToFit()
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var accessibilityLabel: String {
        var parts = [reel.creator.displayName]
        if let caption = reel.caption { parts.append(ModulaRichText.plainText(caption)) }
        if let duration = reel.durationLabel { parts.append(duration) }
        switch reel.availability {
        case .processing: parts.append("Video processing")
        case .unavailable: parts.append("Video unavailable")
        case .playable: break
        }
        if reel.postID != nil {
            parts.append(String(localized: "\(resolved.likeCount) likes"))
            parts.append(String(localized: "\(resolved.replyCount) comments"))
        }
        return parts.joined(separator: ", ")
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
                // No scale: shrinking neighbours opened black gaps and
                // floated two pages' rails/captions on screen at once.
                // Paging stays a clean full-bleed snap; only brightness
                // tells the pages apart mid-swipe.
                view.brightness(phase.isIdentity ? 0 : -0.18)
            }
        }
    }
}

struct DiscoverReelsShelf: View {
    let reels: [Reel]
    var onOpen: (Reel) -> Void
    @Environment(\.modulaHeroScope) private var heroScope

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reels")
                .font(.title3.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(reels) { reel in
                        Button {
                            ModulaHeroMorph.arm(ModulaHeroMorph.sourceID(scope: heroScope, kind: "reel", key: reel.id), for: .reels(.reel(reel.id)))
                            onOpen(reel)
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                ModulaMediaPlaceholder(hex: reel.posterColor)
                                    .frame(width: 140, height: 210)
                                if let url = reel.media?.posterURL {
                                    ModulaRemoteImage(url: url, cacheKey: "reel-poster:\(reel.id)", maximumPixelSize: 480) { phase in
                                        if case .success(let image) = phase {
                                            Image(uiImage: image).resizable().scaledToFill()
                                        }
                                    }
                                    .frame(width: 140, height: 210)
                                    .clipped()
                                }
                                // Bottom-only scrim keeps the upper thumbnail crisp and bright.
                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.24), .black.opacity(0.78)],
                                    startPoint: .center,
                                    endPoint: .bottom
                                )
                                .frame(width: 140, height: 210)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(reel.creator.displayName)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    if let caption = reel.caption, !caption.isEmpty {
                                        Text(ModulaRichText.attributed(caption, revealSpoilers: false))
                                            .font(.caption2)
                                            .foregroundStyle(.white.opacity(0.86))
                                            .lineLimit(2)
                                    }
                                }
                                .foregroundStyle(.white)
                                .padding(10)
                            }
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: "play.fill")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 28, height: 28)
                                    .modulaGlass(in: Circle(), interactive: false, tint: .black.opacity(0.22))
                                    .padding(10)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                            )
                            .modulaHeroSource("reel", key: reel.id)
                        }
                        .buttonStyle(.modulaPressTilt)
                        .modulaCarouselReveal()
                        .accessibilityLabel("Reel by \(reel.creator.displayName)")
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .modulaEdgeToEdgeRail()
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
        // A thin bar inside a 44pt scrub target.
        .frame(height: 44)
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
