import SwiftUI
import WebKit

/// Find 384: what the in-context reference drawer may show. Only fields
/// the bundled package or the server detail actually supplied, trimmed,
/// in a fixed order; an absent field is absent, never a placeholder, and
/// there is no slot for hints, walkthroughs or answer keys. Pure, so the
/// filtering is unit-tested.
struct GubicReferenceFact: Equatable, Identifiable {
    let label: String
    let value: String
    var id: String { label }
}

enum GubicReferenceContent {
    static func summary(bundled: String?, server: GubicGame?) -> String? {
        for candidate in [server?.summary, bundled] {
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    static func facts(server: GubicGame?) -> [GubicReferenceFact] {
        guard let game = server else { return [] }
        var facts: [GubicReferenceFact] = []
        func add(_ label: String, _ value: String?) {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { facts.append(GubicReferenceFact(label: label, value: trimmed)) }
        }
        add("Publisher", game.publisher)
        add("Genre", game.genre)
        add("Categories", game.categories.map { $0.capitalized }.joined(separator: ", "))
        add("Version", game.version)
        add("Age guidance", game.ageRating)
        return facts
    }

    /// Closing the drawer resumes only a game the drawer itself paused:
    /// a game the person had already paused, or one whose web process
    /// died, stays exactly as it was.
    static func resumesOnClose(wasPausedBeforeDrawer: Bool, processFailed: Bool) -> Bool {
        !wasPausedBeforeDrawer && !processFailed
    }
}

/// One catalogue read for the reference drawer. Detail and achievements
/// each own one of these, so a successful detail can never cache a failed
/// achievements read as an empty list: failure stays failure (and is
/// retried on reopen or on request), while a loaded empty list is a real
/// answer that is not read again.
enum GubicReferenceRead<Value> {
    case notLoaded
    case loading
    case loaded(Value)
    case failed

    var value: Value? {
        if case .loaded(let value) = self { return value }
        return nil
    }

    /// Not yet read, or failed: the next open (or an explicit retry)
    /// reads again. Loading and loaded — including loaded empty — do not.
    var needsRead: Bool {
        switch self {
        case .notLoaded, .failed: true
        case .loading, .loaded: false
        }
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var hasFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// Full-screen GUBIC player: a sandboxed WKWebView running an HTML5/Phaser package with the
/// `window.gubic` bridge. Sessions and achievements go to Greenfield only for catalogue games.
struct GubicPlayerView: View {
    let source: GubicGameSource
    let store: GubicStore
    var lobbyId: String? = nil
    let close: () -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var paused = false
    @State private var score = 0
    @State private var toast: String?
    @State private var processFailed = false
    @State private var sessionId: String?
    @State private var sessionNote: String?
    @State private var controller = GubicWebController()
    /// Find 384: the reference drawer is an overlay in this ZStack, so the
    /// web surface below it is never dismantled and the session, score and
    /// in-page state survive opening and closing it.
    @State private var showsReference = false
    @State private var wasPausedBeforeReference = false
    @State private var referenceDetail = GubicReferenceRead<GubicGame>.notLoaded
    @State private var referenceAchievements = GubicReferenceRead<[GubicAchievement]>.notLoaded

    private var accent: Color { app.appearance.liveAccent }
    private var referenceGame: GubicGame? { referenceDetail.value }
    private var referenceSubtitle: String {
        let origin = source.serverBacked ? "From the catalogue" : "Bundled sample"
        return "\(origin) · \(processFailed ? "game interrupted" : "session kept")"
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            GubicWebSurface(source: source, reduceMotion: reduceMotion, handle: app.auth.account?.primaryHandle,
                            controller: controller, onMessage: handle, onProcessFailed: { processFailed = true })
                .ignoresSafeArea(edges: .bottom)
                .padding(.top, 60)
                .accessibilityIdentifier("gubic.player.surface")
            // The paused/interrupted overlay and the drawer cover the top
            // bar, so VoiceOver must not offer its blocked controls; each
            // covering surface carries its own reachable controls.
            topBar.accessibilityHidden(paused || processFailed || showsReference)
            if let toast {
                ModulaInlineToast(text: toast, symbol: "trophy.fill", font: .subheadline.weight(.semibold),
                                  tint: accent.opacity(0.35), foreground: .white, minHeight: 44)
                    .padding(.top, 72)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("gubic.player.toast")
            }
            if (paused || processFailed) && !showsReference { overlay }
            if showsReference { referenceDrawer }
        }
        .statusBarHidden()
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: scenePhase) { _, phase in if phase != .active { setPaused(true) } }
        .task { await beginSession() }
        .task(id: sessionId) { await heartbeatLoop() }
        .onDisappear { controller.tearDown(); endSession() }
    }

    private var topBar: some View {
        HStack(spacing: ModulaSpacing.sm) {
            ModulaCloseButton(title: "Exit game", tint: accent.opacity(0.3), identifier: "gubic.player.exit") { close() }
            VStack(alignment: .leading, spacing: 0) {
                Text(source.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(sessionNote ?? "Score \(score)").font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    .accessibilityIdentifier("gubic.player.score")
            }
            Spacer()
            Button { openReference() } label: { Image(systemName: "book").frame(width: 44, height: 44) }
                .accessibilityLabel("Game reference").accessibilityHint("Pauses the game and shows its details without ending the session")
                .accessibilityIdentifier("gubic.player.reference")
                .modulaGlass(in: Circle(), interactive: true, tint: accent.opacity(0.3))
            Button { setPaused(!paused) } label: { Image(systemName: paused ? "play.fill" : "pause.fill").frame(width: 44, height: 44) }
                .accessibilityLabel(paused ? "Resume" : "Pause").accessibilityIdentifier("gubic.player.pause")
                .modulaGlass(in: Circle(), interactive: true, tint: accent.opacity(0.3))
        }
        .foregroundStyle(.white)
        .tint(accent)
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.top, 6)
    }

    private var overlay: some View {
        VStack(spacing: ModulaSpacing.md) {
            Text(processFailed ? "Game interrupted" : "Paused").font(.title2.bold())
            if processFailed {
                Text("The game's web process stopped. Reopen it to continue.").font(.subheadline).multilineTextAlignment(.center)
            }
            ModulaButton(title: processFailed ? "Reopen" : "Resume", symbol: processFailed ? "arrow.clockwise" : "play.fill") {
                if processFailed { processFailed = false; controller.reload() } else { setPaused(false) }
            }
            // Reference stays reachable from here: pausing first, or the
            // web process dying, must not force a resume or a reopen just
            // to read the game's details. Closing the drawer returns to
            // this exact overlay, still paused or still interrupted.
            Button { openReference() } label: {
                Label("Game reference", systemImage: "book").frame(minHeight: 44)
            }
            .font(.headline).foregroundStyle(.white)
            .accessibilityHint(processFailed
                ? "Shows the game details without reopening the game"
                : "Shows the game details without resuming or ending the session")
            .accessibilityIdentifier("gubic.player.reference.overlay")
            Button("Exit game") { close() }
                .font(.headline).foregroundStyle(accent).frame(minHeight: 44)
        }
        .foregroundStyle(.white)
        .padding(ModulaSpacing.xl)
        .frame(maxWidth: 360)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous), interactive: false)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.55).ignoresSafeArea())
    }

    /// Find 384: reference without losing the session. The game pauses
    /// through the same bridge event as the pause button, the drawer reads
    /// the bundled summary and achievements or, for a catalogue game, the
    /// same server detail and achievement rows the detail screen shows,
    /// and closing returns to the exact page that was playing.
    private var referenceDrawer: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 72)
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                HStack(spacing: ModulaSpacing.sm) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(source.title).font(.title3.bold()).lineLimit(2)
                        Text(referenceSubtitle)
                            .font(.caption).foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer()
                    Button { closeReference() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("Close reference and return to the game")
                        .accessibilityIdentifier("gubic.player.reference.close")
                        .modulaGlass(in: Circle(), interactive: true, tint: accent.opacity(0.3))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                        if let summary = GubicReferenceContent.summary(bundled: source.bundledSummary, server: referenceGame) {
                            Text(summary).font(.subheadline)
                        }
                        ForEach(GubicReferenceContent.facts(server: referenceGame)) { fact in
                            HStack(alignment: .top) {
                                Text(fact.label).foregroundStyle(.white.opacity(0.75))
                                Spacer(minLength: ModulaSpacing.md)
                                Text(fact.value).multilineTextAlignment(.trailing)
                            }
                            .font(.subheadline)
                            .accessibilityElement(children: .combine)
                        }
                        if referenceDetail.isLoading {
                            Text("Loading the catalogue details…").font(.subheadline).foregroundStyle(.white.opacity(0.75))
                        } else if referenceDetail.hasFailed {
                            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                                Text("Couldn't load the catalogue details. Close this to go back, or try again.")
                                    .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                                Button("Try again") { loadReference() }
                                    .font(.headline).foregroundStyle(.white).frame(minHeight: 44)
                                    .accessibilityLabel("Try loading catalogue details again")
                                    .accessibilityIdentifier("gubic.player.reference.detail.retry")
                            }
                        }
                        referenceAchievementsSection
                        Text("Score so far: \(score)").font(.caption).foregroundStyle(.white.opacity(0.75))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .foregroundStyle(.white)
            .padding(ModulaSpacing.lg)
            .frame(maxWidth: 560, maxHeight: 520, alignment: .topLeading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous), interactive: false)
            .padding(.horizontal, ModulaSpacing.md)
            .padding(.bottom, ModulaSpacing.md)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.55).ignoresSafeArea())
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        .accessibilityIdentifier("gubic.player.reference.drawer")
    }

    /// Achievements say which of loading, failed, really none, or rows
    /// they are. A failed read is never dressed up as absence, and its
    /// retry reads achievements again without touching a loaded detail.
    @ViewBuilder
    private var referenceAchievementsSection: some View {
        if source.serverBacked {
            Text("Achievements").font(.headline)
            switch referenceAchievements {
            case .notLoaded:
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    Text("Achievements haven't loaded yet.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    Button("Load achievements") { loadReference() }
                        .font(.headline).foregroundStyle(.white).frame(minHeight: 44)
                        .accessibilityIdentifier("gubic.player.reference.achievements.retry")
                }
            case .loading:
                Text("Loading achievements…").font(.subheadline).foregroundStyle(.white.opacity(0.75))
            case .failed:
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    Text("Couldn't load achievements, so this doesn't mean the game has none.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    Button("Try again") { loadReference() }
                        .font(.headline).foregroundStyle(.white).frame(minHeight: 44)
                        .accessibilityLabel("Try loading achievements again")
                        .accessibilityIdentifier("gubic.player.reference.achievements.retry")
                }
            case .loaded(let rows):
                if rows.isEmpty {
                    Text("No achievements are listed for this game.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                } else {
                    achievementRows(rows)
                }
            }
        } else if !source.localAchievements.isEmpty {
            Text("Achievements").font(.headline)
            achievementRows(source.localAchievements)
        }
    }

    private func achievementRows(_ rows: [GubicAchievement]) -> some View {
        ForEach(rows) { item in
            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                Image(systemName: item.unlockedAt == nil ? "trophy" : "trophy.fill")
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.subheadline.weight(.semibold))
                    if !item.description.isEmpty {
                        Text(item.description).font(.caption).foregroundStyle(.white.opacity(0.75))
                    }
                }
                Spacer()
                Text("\(item.points) pts").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func openReference() {
        wasPausedBeforeReference = paused
        if !paused && !processFailed { setPaused(true) }
        loadReference()
        withAnimation(reduceMotion ? nil : .snappy) { showsReference = true }
    }

    /// Catalogue detail and achievements are read on first open, never
    /// prefetched for a drawer nobody asked for, and tracked separately:
    /// each read that has not succeeded is retried on reopen or on an
    /// explicit retry, each loaded read — an empty achievements list
    /// included — is kept, and neither failure is cached as content.
    private func loadReference() {
        guard source.serverBacked else { return }
        if referenceDetail.needsRead {
            referenceDetail = .loading
            Task {
                do {
                    guard let loaded = try await store.game(source.id) else {
                        referenceDetail = .failed
                        return
                    }
                    referenceDetail = .loaded(loaded)
                } catch {
                    referenceDetail = .failed
                }
            }
        }
        if referenceAchievements.needsRead {
            referenceAchievements = .loading
            Task {
                do {
                    referenceAchievements = .loaded(try await store.achievements(for: source.id))
                } catch {
                    referenceAchievements = .failed
                }
            }
        }
    }

    private func closeReference() {
        withAnimation(reduceMotion ? nil : .snappy) { showsReference = false }
        if GubicReferenceContent.resumesOnClose(wasPausedBeforeDrawer: wasPausedBeforeReference,
                                                processFailed: processFailed) {
            setPaused(false)
        }
    }

    private func setPaused(_ value: Bool) {
        paused = value
        controller.dispatch(value ? "gubic:pause" : "gubic:resume", suspendMedia: value)
    }

    private func handle(_ message: GubicBridgeMessage) {
        switch message {
        case .ready: break
        case .score(let value): score = value
        case .gameOver(let value):
            score = value
            HapticEngine.shared.play(.selection)
        case .achievement(let key): unlock(key)
        case .storageSet, .storageRemove, .storageClear, .storageMigrate:
            break // No installed namespace here; the parser only admits these with storage.namespaced, which this player never grants.
        }
    }

    private func unlock(_ key: String) {
        if source.serverBacked {
            guard let sessionId else { return }
            Task {
                if let result = try? await store.unlock(sessionId: sessionId, key: key), result.new {
                    show("\(result.title) · \(result.points) pts")
                }
            }
        } else if let local = source.localAchievements.first(where: { $0.key == key }) {
            // Bundled sample: preview only, never recorded on the server.
            show("\(local.title) · preview, not recorded")
        }
    }

    private func show(_ text: String) {
        withAnimation(reduceMotion ? nil : .snappy) { toast = text }
        HapticEngine.shared.play(.selection)
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { if toast == text { toast = nil } }
        }
    }

    private func beginSession() async {
        guard source.serverBacked else {
            sessionNote = "Bundled sample · progress isn't saved"
            return
        }
        do {
            sessionId = try await store.startSession(gameId: source.id, lobbyId: lobbyId)
        } catch {
            sessionNote = "Playing offline · session not recorded"
        }
    }

    private func heartbeatLoop() async {
        guard let sessionId else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(60))
            if Task.isCancelled { break }
            await store.heartbeat(sessionId: sessionId)
        }
    }

    private func endSession() {
        guard let sessionId else { return }
        let store = store
        Task { await store.endSession(sessionId: sessionId) }
    }
}

/// Owns the live web view so SwiftUI state changes never rebuild the game.
@MainActor
final class GubicWebController {
    fileprivate weak var webView: WKWebView?
    fileprivate var handler: GubicSchemeHandler?

    func dispatch(_ event: String, suspendMedia: Bool) {
        webView?.setAllMediaPlaybackSuspended(suspendMedia, completionHandler: nil)
        webView?.evaluateJavaScript("window.dispatchEvent(new Event('\(event)'))")
    }

    func reload() { webView?.reload() }

    func tearDown() {
        handler?.close()
        webView?.stopLoading()
        webView?.configuration.userContentController.removeAllScriptMessageHandlers()
        webView?.loadHTMLString("", baseURL: nil)
    }
}

private struct GubicWebSurface: UIViewRepresentable {
    let source: GubicGameSource
    let reduceMotion: Bool
    let handle: String?
    let controller: GubicWebController
    let onMessage: (GubicBridgeMessage) -> Void
    let onProcessFailed: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let handler = GubicSchemeHandler(files: source.files)
        context.coordinator.handler = handler
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.setURLSchemeHandler(handler.makeWebKitHandler(), forURLScheme: GubicSchemeHandler.scheme)
        var hello: [String: Any] = [
            "bridgeVersion": 1, "reduceMotion": reduceMotion,
            "locale": Locale.current.identifier, "capabilities": source.capabilities.sorted(),
        ]
        hello["player"] = source.capabilities.contains("player.profile") ? (handle.map { ["handle": $0] } ?? NSNull()) : NSNull()
        let content = configuration.userContentController
        content.addUserScript(WKUserScript(source: GubicBridgeMessage.bootstrapScript(hello: hello), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.addUserScript(WKUserScript(source: Self.denyDeviceAPIs, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        content.add(WeakMessageHandler(context.coordinator), name: "gubic")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.isInspectable = false
        controller.webView = view
        controller.handler = handler
        view.load(URLRequest(url: handler.entryURL))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.parent = self }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.handler?.close()
        view.stopLoading()
        view.configuration.userContentController.removeAllScriptMessageHandlers()
        view.navigationDelegate = nil
        view.uiDelegate = nil
    }

    static let denyDeviceAPIs = #"""
    (() => {
      const denied = () => Promise.reject(new DOMException('Permission denied', 'NotAllowedError'));
      const block = (t, n, v) => { if (!t) return; try { Object.defineProperty(t, n, {value: v, writable: false, configurable: false}); } catch (_) {} };
      const media = navigator.mediaDevices;
      for (const target of [media, media && Object.getPrototypeOf(media)]) {
        block(target, 'getUserMedia', denied); block(target, 'getDisplayMedia', denied);
        block(target, 'enumerateDevices', () => Promise.resolve([]));
      }
      const geo = navigator.geolocation;
      const deny = (_, err) => { if (typeof err === 'function') queueMicrotask(() => err({code: 1, message: 'Permission denied'})); };
      for (const target of [geo, geo && Object.getPrototypeOf(geo)]) { block(target, 'getCurrentPosition', deny); block(target, 'watchPosition', (...a) => { deny(...a); return 0; }); }
      block(globalThis.DeviceMotionEvent, 'requestPermission', denied);
      block(globalThis.DeviceOrientationEvent, 'requestPermission', denied);
    })();
    """#

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: GubicWebSurface
        var handler: GubicSchemeHandler?
        private var limiter = GubicBridgeRateLimiter()

        init(_ parent: GubicWebSurface) { self.parent = parent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame,
                  message.frameInfo.securityOrigin.protocol == GubicSchemeHandler.scheme,
                  message.frameInfo.securityOrigin.host == handler?.origin,
                  let parsed = GubicBridgeMessage.parse(message.body, capabilities: parent.source.capabilities) else { return }
            let type: String = switch parsed {
            case .ready: "ready"
            case .score: "score"
            case .achievement: "achievement"
            case .gameOver: "gameOver"
            case .storageSet, .storageRemove, .storageClear, .storageMigrate: "storage"
            }
            guard limiter.allow(type) else { return }
            parent.onMessage(parsed)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url,
                  handler?.allowsNavigation(to: url, isMainFrame: action.targetFrame?.isMainFrame == true) == true else {
                return decisionHandler(.cancel)
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
            decisionHandler(.deny)
        }

        func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
            decisionHandler(.deny)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { parent.onProcessFailed() }
    }
}

/// WKUserContentController retains its handlers strongly; this breaks the cycle.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
