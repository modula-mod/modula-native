import CryptoKit
import SwiftUI
import WebKit

/// Shared serve contract for the native html5 hosts, mirroring GUBIC platform
/// spec §4.2 (modula-latest PR #204). Origins stay native and stricter:
/// `modula-game://<sha256(account/module/digest)>/` on WebGameHost and
/// `gubic://<random per play>/` on the GUBIC player, not `modula-pkg://<packageId>/`.
enum WebGamePackageServe {
    /// Exact header CSP from docs/gubic/GUBIC-PLATFORM-SPEC.md §4.2.
    /// Applied to every handler response (200, 206, 404 and 416).
    static let headerContentSecurityPolicy = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; media-src 'self' blob:; connect-src 'self'; object-src 'none'; worker-src 'none'; child-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

    static let permissionsPolicy = "camera=(), microphone=(), geolocation=(), accelerometer=(), gyroscope=(), magnetometer=()"

    /// Percent-decoded once, then matched exactly to a manifest path.
    /// An encoded `/` (`%2F`) is never a separator and yields nil (404).
    /// Spaces and non-ASCII names decode and match the listed member.
    static func memberPath(of url: URL, scheme: String, origin: String) -> String? {
        guard url.scheme == scheme, url.host == origin else { return nil }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if components.percentEncodedQuery != nil || components.percentEncodedFragment != nil { return nil }
        let encoded = components.percentEncodedPath
        if encoded.lowercased().contains("%2f") || encoded.contains("\\") { return nil }
        guard encoded.hasPrefix("/") else { return nil }
        let body = String(encoded.dropFirst())
        if body.isEmpty { return nil }
        var segments: [String] = []
        for raw in body.split(separator: "/", omittingEmptySubsequences: false) {
            if raw.isEmpty { return nil }
            guard let decoded = raw.removingPercentEncoding, !decoded.contains("/") , !decoded.contains("\\") else { return nil }
            if decoded == "." || decoded == ".." { return nil }
            segments.append(decoded)
        }
        let path = segments.joined(separator: "/")
        if path == "game.files.json" { return nil }
        return path
    }

    static func mimeType(forMemberPath path: String) -> String {
        switch URL(fileURLWithPath: path).pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json"
        case "xml": return "application/xml"
        case "txt": return "text/plain; charset=utf-8"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "mp3": return "audio/mpeg"
        case "ogg": return "audio/ogg"
        case "m4a": return "audio/mp4"
        case "wav": return "audio/wav"
        case "mp4": return "video/mp4"
        case "webm": return "video/webm"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        default: return "application/octet-stream"
        }
    }

    static func isHTML(_ mime: String?) -> Bool {
        guard let mime else { return false }
        return mime.lowercased().split(separator: ";").first?.trimmingCharacters(in: .whitespaces) == "text/html"
    }

    enum BytesReply: Equatable {
        case complete
        case partial(Range<Int>)
        case unsatisfiable
    }

    /// ASCII digits only (`^[0-9]+$`). A leading `+` or any other sign is rejected.
    static func asciiDigitInt(_ raw: some StringProtocol) -> Int? {
        guard !raw.isEmpty, raw.unicodeScalars.allSatisfy({ 48...57 ~= $0.value }) else { return nil }
        return Int(raw)
    }

    /// A single `bytes=` range may be 206. Multi-range or malformed Range
    /// headers are ignored and the full file is returned with 200 (§4.2).
    /// An unsatisfiable single range is 416 with `Content-Range: bytes */N`.
    static func byteRange(header: String?, size: Int) -> BytesReply {
        guard let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .complete
        }
        guard raw.lowercased().hasPrefix("bytes=") else { return .complete }
        let spec = String(raw.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
        if spec.isEmpty || spec.contains(",") { return .complete }
        if spec.hasPrefix("-") {
            guard let suffix = asciiDigitInt(spec.dropFirst()), suffix > 0 else { return .complete }
            guard size > 0 else { return .unsatisfiable }
            let length = min(suffix, size)
            return .partial((size - length)..<size)
        }
        let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let start = asciiDigitInt(parts[0]) else { return .complete }
        if parts[1].isEmpty {
            guard start < size else { return .unsatisfiable }
            return .partial(start..<size)
        }
        guard let end = asciiDigitInt(parts[1]), end >= start else { return .complete }
        guard start < size else { return .unsatisfiable }
        return .partial(start..<(min(end, size - 1) + 1))
    }

    /// Cookie and Authorization are ignored and never influence the response.
    /// GET only: every other method, and every path that is not a listed
    /// inventory member, is 404 with no Allow header.
    static func serve(_ task: WKURLSchemeTask, scheme: String, origin: String, files: [String: Data], isOpen: Bool) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let method = (task.request.httpMethod ?? "GET").uppercased()
        guard isOpen, method == "GET" else {
            finish(task, url: url, status: 404, mime: "text/plain; charset=utf-8", bytes: Data())
            return
        }
        guard let path = memberPath(of: url, scheme: scheme, origin: origin), let bytes = files[path] else {
            finish(task, url: url, status: 404, mime: "text/plain; charset=utf-8", bytes: Data())
            return
        }
        let mime = mimeType(forMemberPath: path)
        switch byteRange(header: task.request.value(forHTTPHeaderField: "Range"), size: bytes.count) {
        case .complete:
            finish(task, url: url, status: 200, mime: mime, bytes: bytes)
        case .partial(let range):
            let slice = bytes.subdata(in: range)
            finish(task, url: url, status: 206, mime: mime, bytes: slice, extra: [
                "Content-Range": "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(bytes.count)",
            ])
        case .unsatisfiable:
            finish(task, url: url, status: 416, mime: "text/plain; charset=utf-8", bytes: Data(), extra: [
                "Content-Range": "bytes */\(bytes.count)",
            ])
        }
    }

    static func finish(_ task: WKURLSchemeTask, url: URL, status: Int, mime: String, bytes: Data,
                       extra: [String: String] = [:]) {
        var headers = [
            "Content-Type": mime,
            "X-Content-Type-Options": "nosniff",
            "Referrer-Policy": "no-referrer",
            "Cache-Control": "no-store",
            "Cross-Origin-Resource-Policy": "same-origin",
            "Permissions-Policy": permissionsPolicy,
            "Content-Security-Policy": headerContentSecurityPolicy,
        ]
        for (name, value) in extra { headers[name] = value }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                             headerFields: headers) else {
            task.didFailWithError(URLError(.badServerResponse))
            return
        }
        task.didReceive(response)
        task.didReceive(bytes)
        task.didFinish()
    }
}


/// Bridge v1 surface for catalogue games served by WebGameHost: the same
/// validated message set the GUBIC player offers, and nothing else. The
/// server re-validates every achievement and session transition; the bridge
/// only gates and forwards. No tokens, account data or native capability
/// beyond the granted set is callable from game code.
enum WebGameHostBridge {
    /// Every capability Bridge v1 knows. A server row naming anything else
    /// has that name stripped at decode, never forwarded to the page.
    static let knownCapabilities: Set<String> = ["lifecycle", "score", "achievements", "player.profile", GubicBridgeMessage.storageCapability]

    /// The hello payload. Capabilities default to lifecycle-only with no
    /// player; the host passes the server-granted set (plus the account
    /// handle only when player.profile was granted), so the game is never
    /// told it has a capability the server did not grant.
    static func hello(reduceMotion: Bool, locale: String = Locale.current.identifier, capabilities: Set<String> = ["lifecycle"], playerHandle: String? = nil) -> [String: Any] {
        [
            "bridgeVersion": 1,
            "reduceMotion": reduceMotion,
            "locale": locale,
            "capabilities": capabilities.sorted(),
            "player": capabilities.contains("player.profile") ? (playerHandle.map { ["handle": $0] } ?? NSNull()) : NSNull(),
        ]
    }

    /// Namespaced local saves are a host baseline for a verified, installed
    /// game, not a server grant: the entries never leave the device, name no
    /// account, and are bounded and keyed by the install itself, so an
    /// offline game saves exactly like an online one and a game with no
    /// catalogue row is not silently save-less. Server capabilities
    /// (score, achievements, player.profile) still come only from the server.
    static func withLocalStorage(_ capabilities: Set<String>) -> Set<String> {
        capabilities.union([GubicBridgeMessage.storageCapability])
    }

    /// Both pause event names, so Bridge v1 games (gubic:) and older content
    /// (modula:) both pause and resume.
    static func pauseEvents(resumed: Bool) -> [String] {
        resumed ? ["gubic:resume", "modula:resume"] : ["gubic:pause", "modula:pause"]
    }
}

/// WKUserContentController retains its handlers strongly; this breaks the cycle.
/// Twin of the private helper in GubicPlayerView.swift.
/// Deliberately private: a non-private NSObject subclass lands in the
/// generated Modula-Swift.h, where the WKScriptMessageHandler protocol is not
/// declared, and the ObjC++ bridge (ModulaHostBridge.mm) then fails to compile.
/// File-private types stay out of that header.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// One host for every verified HTML5 game. Nothing in this view depends on a
/// particular JavaScript engine or game identity.
struct WebGameHost: View {
    /// The catalogue game id (product id). Catalogue games are always
    /// server-backed: sessions and achievements go to Greenfield.
    let gameID: String
    let name: String
    let entry: URL
    let close: () -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var store: GubicStore
    @State private var paused = false
    @State private var processFailed = false
    @State private var webView: WKWebView?
    @State private var packageVerified = false
    @State private var documentReady = false
    @State private var loadingProgress = 0.0
    @State private var score = 0
    @State private var toast: String?
    @State private var sessionId: String?
    @State private var sessionNote: String?
    /// Nil until the catalogue detail loads; then the granted capabilities
    /// (lifecycle-only when the server cannot be reached).
    @State private var capabilities: Set<String>?
    /// True only once the server confirmed a catalogue row for this game;
    /// no session is ever started against an unconfirmed game, Play again
    /// included.
    @State private var catalogueConfirmed = false
    @State private var achievements: [GubicAchievement] = []
    @State private var gameOverScore: Int?

    init(gameID: String, name: String, entry: URL, client: GreenfieldClient, close: @escaping () -> Void) {
        self.gameID = gameID
        self.name = name
        self.entry = entry
        self.close = close
        _store = State(initialValue: GubicStore(client: client))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button(action: close) { Label("Exit game", systemImage: "xmark") }
                        .accessibilityIdentifier("game.host.exit")
                    Spacer()
                    VStack(spacing: 1) {
                        Text(name).lineLimit(1).font(.caption.weight(.semibold))
                        if let sessionNote {
                            Text(sessionNote).lineLimit(1).font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                        } else if score > 0 {
                            Text("Score \(score)").lineLimit(1).font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                                .accessibilityIdentifier("game.host.score")
                        }
                    }
                    Spacer()
                    Button(action: { setPaused(!paused) }) {
                        Label(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill")
                    }
                    .accessibilityIdentifier("game.host.pause")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.black)
                if let capabilities {
                    WebGameSurface(entry: entry, capabilities: capabilities, reduceMotion: reduceMotion,
                                   handle: app.auth.account?.primaryHandle, onMessage: handle,
                                   processFailed: $processFailed, webView: $webView,
                                   packageVerified: $packageVerified, documentReady: $documentReady,
                                   loadingProgress: $loadingProgress)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if let toast {
                ModulaInlineToast(text: toast, symbol: "trophy.fill", font: .subheadline.weight(.semibold),
                                  tint: .white.opacity(0.25), foreground: .white, minHeight: 44)
                    .padding(.top, 72)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("game.host.toast")
            }
            if !documentReady && !processFailed {
                Color.black.ignoresSafeArea()
                VStack(spacing: 18) {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 48))
                        .accessibilityHidden(true)
                    Text(name).font(.title2.bold()).multilineTextAlignment(.center)
                    Text(packageVerified ? "Verified game package" : "Verifying game package")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    AppearanceProgressView(value: loadingProgress, style: app.appearance.progressStyle,
                                           tint: .white, label: "Loading progress")
                        .frame(maxWidth: 240)
                    Text(packageVerified ? "Loading game…" : "Checking installation…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Exit game", action: close)
                        .buttonStyle(.modulaSecondary)
                }
                .foregroundStyle(.white)
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("game.host.loading")
            }
            if processFailed {
                ContentUnavailableView {
                    Label("Game interrupted", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("The web rendering process stopped. Reopen the verified game package to continue.")
                } actions: {
                    Button("Reopen") {
                        // reload() targets the current URL, which the entry-only
                        // navigation policy cancels once the game has changed its
                        // path. Load the entry URL through the same fail-closed
                        // path used on first open.
                        guard let webView,
                              let coordinator = webView.navigationDelegate as? WebGameSurface.Coordinator,
                              let entryURL = coordinator.handler?.entryURL else { return }
                        coordinator.prepareReload(webView)
                        processFailed = false
                        documentReady = false
                        WebGameSurface.loadGame(entryURL, in: webView) { success in
                            if !success { processFailed = true }
                        }
                    }
                    Button("Exit") { close() }
                }
                .foregroundStyle(.white)
                .background(.black)
            } else if let finalScore = gameOverScore {
                Color.black.opacity(0.72).ignoresSafeArea()
                VStack(spacing: 22) {
                    Text("Game over").font(.title.bold())
                        .accessibilityIdentifier("game.host.gameover")
                    Text("Score \(finalScore)").font(.title2.weight(.semibold))
                        .accessibilityIdentifier("game.host.finalScore")
                    Button("Play again") { playAgain() }
                        .buttonStyle(.modulaPrimary)
                        .accessibilityIdentifier("game.host.playAgain")
                    Button("Exit game") { close() }.buttonStyle(.modulaSecondary)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if paused {
                Color.black.opacity(0.72).ignoresSafeArea()
                VStack(spacing: 22) {
                    Text("Paused").font(.title.bold())
                        .accessibilityIdentifier("game.host.paused")
                    Button("Resume") { setPaused(false) }
                        .buttonStyle(.modulaPrimary)
                        .accessibilityIdentifier("game.host.resume")
                    Button("Exit game") { close() }.buttonStyle(.modulaSecondary)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.hidden, for: .navigationBar)
        .task { await loadBridge() }
        .task(id: sessionId) { await heartbeatLoop() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { setPaused(true) }
        }
        .onDisappear {
            endSession()
            webView?.stopLoading()
            webView?.setAllMediaPlaybackSuspended(true, completionHandler: nil)
            (webView?.navigationDelegate as? WebGameSurface.Coordinator)?.storage?.flush()
            (webView?.navigationDelegate as? WebGameSurface.Coordinator)?.handler?.closeSession()
            webView?.configuration.userContentController.removeAllScriptMessageHandlers()
            webView?.loadHTMLString("", baseURL: nil)
            webView = nil
        }
    }

    private func setPaused(_ value: Bool) {
        paused = value
        // One-way lifecycle notification, on both event names: the Bridge v1
        // shim listens to gubic:pause/resume, older content to modula:pause/resume.
        // No native capability or account data is made callable from the page.
        webView?.setAllMediaPlaybackSuspended(value, completionHandler: nil)
        for event in WebGameHostBridge.pauseEvents(resumed: !value) {
            webView?.evaluateJavaScript("window.dispatchEvent(new Event('\(event)'))")
        }
    }

    /// Fetches the granted bridge capabilities before the web view is created
    /// (the bootstrap must be injected at document start). Any failure falls
    /// back to lifecycle-only: the game still plays, it just cannot report
    /// scores or achievements until the server is reachable again.
    private func loadBridge() async {
        do {
            guard let game = try await store.game(gameID) else {
                // No catalogue row we can read: play the verified package
                // lifecycle-only and start no session against a game the
                // server did not confirm.
                capabilities = WebGameHostBridge.withLocalStorage(["lifecycle"])
                sessionNote = "Playing offline · session not recorded"
                return
            }
            catalogueConfirmed = true
            capabilities = WebGameHostBridge.withLocalStorage(game.bridgeCapabilities)
            achievements = (try? await store.achievements(for: gameID)) ?? []
            await beginSession()
        } catch {
            capabilities = WebGameHostBridge.withLocalStorage(["lifecycle"])
            sessionNote = "Playing offline · session not recorded"
        }
    }

    private func handle(_ message: GubicBridgeMessage) {
        switch message {
        case .ready: break
        case .score(let value): score = value
        case .gameOver(let value):
            score = value
            endSession()
            HapticEngine.shared.play(.selection)
            gameOverScore = value
        case .achievement(let key): unlock(key)
        case .storageSet, .storageRemove, .storageClear, .storageMigrate:
            break // Applied by the surface coordinator, which owns the namespace.
        }
    }

    private func unlock(_ key: String) {
        if let sessionId {
            Task {
                if let result = try? await store.unlock(sessionId: sessionId, key: key), result.new {
                    show("\(result.title) · \(result.points) pts")
                }
            }
        } else if let local = achievements.first(where: { $0.key == key }) {
            // No server session (offline): the unlock is real in this play,
            // but nothing was recorded — say so, never pretend otherwise.
            show("\(local.title) · not recorded")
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
        guard catalogueConfirmed else {
            sessionNote = "Playing offline · session not recorded"
            return
        }
        guard sessionId == nil else { return }
        do {
            sessionId = try await store.startSession(gameId: gameID)
            if sessionId == nil { sessionNote = "Playing offline · session not recorded" }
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
        self.sessionId = nil
        let store = store
        Task { await store.endSession(sessionId: sessionId) }
    }

    private func playAgain() {
        gameOverScore = nil
        score = 0
        sessionNote = nil
        guard let webView,
              let coordinator = webView.navigationDelegate as? WebGameSurface.Coordinator,
              let entryURL = coordinator.handler?.entryURL else { return }
        coordinator.prepareReload(webView)
        WebGameSurface.loadGame(entryURL, in: webView) { success in
            if !success { processFailed = true }
        }
        Task { await beginSession() }
    }
}

private struct WebGameSurface: UIViewRepresentable {
    let entry: URL
    /// Capabilities the server granted this game (from the latest APPROVED
    /// submission). Bridge messages outside this set are dropped by the parser.
    let capabilities: Set<String>
    let reduceMotion: Bool
    let handle: String?
    let onMessage: (GubicBridgeMessage) -> Void
    @Binding var processFailed: Bool
    @Binding var webView: WKWebView?
    @Binding var packageVerified: Bool
    @Binding var documentReady: Bool
    @Binding var loadingProgress: Double

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let gameURL: URL?
        let configuration: WKWebViewConfiguration
        do {
            let handler = try VerifiedGameSchemeHandler(entry: entry)
            // Only a reverified package gets a namespace, and it is the
            // install's own directory: account and game, never slot or digest.
            let storage = GubicGameStorage(moduleDirectory: handler.moduleDirectory)
            context.coordinator.storage = storage
            configuration = Self.configuration(handler: handler, reduceMotion: reduceMotion, capabilities: capabilities, handle: handle, storage: storage)
            context.coordinator.handler = handler
            gameURL = handler.entryURL
            // The message handler is registered on the same configuration so
            // no page script can reach the bridge before the host is listening.
            configuration.userContentController.add(WeakMessageHandler(context.coordinator), name: "gubic")
            DispatchQueue.main.async { packageVerified = true }
        } catch {
            configuration = WKWebViewConfiguration()
            gameURL = nil
            DispatchQueue.main.async { processFailed = true }
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        let coordinator = context.coordinator
        coordinator.progressObservation = view.observe(\.estimatedProgress, options: [.initial, .new]) { [weak coordinator] _, change in
            guard let progress = change.newValue else { return }
            DispatchQueue.main.async { coordinator?.parent.loadingProgress = progress }
        }
        if let gameURL {
            // Fail closed: the game document loads only after the local-only
            // network rule list is installed on this view's content controller.
            Self.loadGame(gameURL, in: view) { loaded in
                if !loaded { DispatchQueue.main.async { processFailed = true } }
            }
        }
        DispatchQueue.main.async { webView = view }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.parent = self }

    static func configuration(handler: VerifiedGameSchemeHandler, reduceMotion: Bool, capabilities: Set<String>, handle: String?,
                              storage: GubicGameStorage? = nil) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        // Still non-persistent: cookies, cache and WebKit's own storage die
        // with the session. Saves survive only as the bounded namespaced
        // entries native seeds and persists over the bridge.
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.allowsInlineMediaPlayback = true
        addUserScripts(to: configuration.userContentController, reduceMotion: reduceMotion,
                       capabilities: capabilities, handle: handle, storage: storage)
        configuration.setURLSchemeHandler(handler, forURLScheme: VerifiedGameSchemeHandler.scheme)
        return configuration
    }

    /// The document-start scripts, rebuilt before every reload so the seeded
    /// save is the current one: a WKUserScript is a fixed string, and
    /// reloading with the first snapshot would hand the game its old save
    /// and let it overwrite the new one.
    static func addUserScripts(to controller: WKUserContentController, reduceMotion: Bool,
                               capabilities: Set<String>, handle: String?, storage: GubicGameStorage?) {
        // Bridge v1: frozen window.gubic in the main frame only. Server
        // capabilities in the hello are only what the server granted, plus
        // the host-local storage baseline when this install has a usable
        // namespace; an unusable save file offers no shim and says so by
        // omission rather than starting over the top of it.
        let usable = storage?.isUsable == true ? storage : nil
        let capabilities = usable == nil ? capabilities.subtracting([GubicBridgeMessage.storageCapability]) : capabilities
        controller.addUserScript(
            WKUserScript(source: GubicBridgeMessage.bootstrapScript(
                            hello: WebGameHostBridge.hello(reduceMotion: reduceMotion, capabilities: capabilities, playerHandle: handle),
                            storage: usable?.snapshot, migrateLegacyStorage: usable?.canMigrateLegacy ?? false),
                         injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // WebKit can leave denied device requests unresolved on custom schemes.
        // Resolve them as denied in every game frame; the native delegates below
        // remain the authority even if game JavaScript changes these functions.
        let denyDeviceAPIs = #"""
        (() => {
          const denied = () => Promise.reject(new DOMException('Permission denied', 'NotAllowedError'));
          const block = (target, name, value) => {
            if (!target) return;
            try { Object.defineProperty(target, name, {value, writable: false, configurable: false}); } catch (_) {}
          };
          const media = navigator.mediaDevices;
          block(media && Object.getPrototypeOf(media), 'getUserMedia', denied);
          block(media && Object.getPrototypeOf(media), 'getDisplayMedia', denied);
          block(media && Object.getPrototypeOf(media), 'enumerateDevices', () => Promise.resolve([]));
          block(media, 'getUserMedia', denied);
          block(media, 'getDisplayMedia', denied);
          block(media, 'enumerateDevices', () => Promise.resolve([]));
          const denyLocation = (_, error) => {
            if (typeof error === 'function') queueMicrotask(() => error({code: 1, PERMISSION_DENIED: 1, message: 'Permission denied'}));
          };
          const location = navigator.geolocation;
          const denyWatch = (...args) => { denyLocation(...args); return 0; };
          block(location && Object.getPrototypeOf(location), 'getCurrentPosition', denyLocation);
          block(location && Object.getPrototypeOf(location), 'watchPosition', denyWatch);
          block(location, 'getCurrentPosition', denyLocation);
          block(location, 'watchPosition', denyWatch);
          block(globalThis.DeviceMotionEvent, 'requestPermission', denied);
          block(globalThis.DeviceOrientationEvent, 'requestPermission', denied);
        })();
        """#
        controller.addUserScript(
            WKUserScript(source: denyDeviceAPIs, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    }

    /// Blocks every load that is not on the game's own custom scheme, beneath
    /// CSP. Compiled at runtime by WebKit; no third-party code.
    static let networkRuleListIdentifier = "digital.modula.web-game.local-only.v1"
    static let networkRules = #"""
    [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
     {"trigger":{"url-filter":"^modula-game://"},"action":{"type":"ignore-previous-rules"}},
     {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}},
     {"trigger":{"url-filter":"^blob:"},"action":{"type":"ignore-previous-rules"}}]
    """#
    @MainActor private static var compiledNetworkRules: WKContentRuleList?

    /// Installs the local-only rule list on `controller`. Reports false, and
    /// installs nothing, when WebKit cannot compile it.
    @MainActor
    static func installNetworkRules(on controller: WKUserContentController,
                                    completion: @escaping @MainActor (Bool) -> Void) {
        if let compiledNetworkRules {
            controller.add(compiledNetworkRules)
            completion(true)
            return
        }
        Task { @MainActor in
            let list = try? await WKContentRuleListStore.default()?.compileContentRuleList(
                forIdentifier: networkRuleListIdentifier, encodedContentRuleList: networkRules)
            guard let list else { completion(false); return }
            compiledNetworkRules = list
            controller.add(list)
            completion(true)
        }
    }

    /// The only way a game document is loaded: never before the rule list is
    /// in place, and not at all if it could not be compiled.
    @MainActor
    static func loadGame(_ url: URL, in view: WKWebView, completion: @escaping @MainActor (Bool) -> Void) {
        installNetworkRules(on: view.configuration.userContentController) { [weak view] installed in
            guard installed, let view else { completion(false); return }
            view.load(URLRequest(url: url))
            completion(true)
        }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.progressObservation = nil
        view.stopLoading()
        coordinator.storage?.flush()
        coordinator.handler?.closeSession()
        view.configuration.userContentController.removeAllScriptMessageHandlers()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.loadHTMLString("", baseURL: nil)
        view.removeFromSuperview()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: WebGameSurface
        var handler: VerifiedGameSchemeHandler?
        var storage: GubicGameStorage?
        var progressObservation: NSKeyValueObservation?
        private var limiter = GubicBridgeRateLimiter()
        var onNavigationComplete: ((Error?) -> Void)?
        /// The main-frame document committed (the WebContent process is up and parsing it).
        var onNavigationCommitted: (() -> Void)?
        init(_ parent: WebGameSurface) { self.parent = parent }

        /// Flush the save and re-seed the document-start scripts from it
        /// before the entry document is loaded again (Play again, Reopen).
        func prepareReload(_ view: WKWebView) {
            storage?.flush()
            let controller = view.configuration.userContentController
            controller.removeAllUserScripts()
            WebGameSurface.addUserScripts(to: controller, reduceMotion: parent.reduceMotion,
                                          capabilities: parent.capabilities, handle: parent.handle,
                                          storage: storage)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            // Bridge v1 messages arrive only from the entry document in the main
            // frame, on this play's own origin. Anything else — subframes, other
            // origins, undeclared capabilities, malformed or over-rate messages —
            // is dropped before it can touch host state.
            guard message.frameInfo.isMainFrame,
                  message.frameInfo.securityOrigin.protocol == VerifiedGameSchemeHandler.scheme,
                  message.frameInfo.securityOrigin.host == handler?.origin,
                  let parsed = GubicBridgeMessage.parse(message.body, capabilities: parent.capabilities) else { return }
            switch parsed {
            case .storageSet, .storageRemove, .storageClear, .storageMigrate:
                // Saves are not rate-limited like scores: dropping the last
                // write would lose progress. The quota bounds the file and
                // native coalesces the disk writes instead.
                storage?.apply(parsed)
                return
            case .ready, .score, .achievement, .gameOver:
                break
            }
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

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            onNavigationCommitted?()
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async { self.parent.documentReady = false }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onNavigationComplete?(nil)
            DispatchQueue.main.async {
                withAnimation(.easeOut(duration: 0.2)) { self.parent.documentReady = true }
            }
        }

        /// Only the verified entry document may occupy the main frame. Any other
        /// main-frame navigation (including to listed archive files such as SVG),
        /// every subframe navigation, and every new-window target is cancelled.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, let handler,
                  action.targetFrame?.isMainFrame == true,
                  url.absoluteString == handler.entryURL.absoluteString,
                  handler.contains(url) else { return .cancel }
            return .allow
        }

        /// The main frame may only display the entry document as HTML. Anything
        /// WebKit cannot show inline (a download) or any other type is cancelled.
        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            guard let handler, navigationResponse.isForMainFrame, navigationResponse.canShowMIMEType,
                  WebGamePackageServe.isHTML(navigationResponse.response.mimeType),
                  let url = navigationResponse.response.url,
                  url.absoluteString == handler.entryURL.absoluteString else { return .cancel }
            return .allow
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }

        // Downloaded games receive no device-data capability from the host.
        // WebKit otherwise prompts for these APIs when the delegate is absent.
        // Handler types must match the SDK's `@MainActor @Sendable` exactly, or these were
        // only "near matches" that WebKit never called (so games could still prompt).
        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
            decisionHandler(.deny)
        }

        func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo,
                     decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
            decisionHandler(.deny)
        }

        @available(iOS 27.0, *)
        func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo,
                     decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
            decisionHandler(.deny)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            // Report it instead of leaving a waiter hanging: the load will never finish.
            onNavigationComplete?(WebGameContentProcessError.terminated)
            DispatchQueue.main.async { self.parent.processFailed = true }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            onNavigationComplete?(error)
            DispatchQueue.main.async { self.parent.processFailed = true }
        }

        /// A failure after commit (previously unhandled: the load just never completed).
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            // A cancelled load (stopLoading, a superseding navigation) is not a failure.
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled { return }
            if ns.domain == WKError.errorDomain, ns.code == 102 { return } // frame load interrupted by policy change
            onNavigationComplete?(error)
            DispatchQueue.main.async { self.parent.processFailed = true }
        }
    }
}

/// The game's WebContent process exited (crash, jetsam, or it never launched).
enum WebGameContentProcessError: Error, Equatable {
    case terminated
}

/// Serves only bytes from one reverified content-addressed archive. A custom
/// origin makes CSP 'self' work for ES modules and styles without file:// origin
/// ambiguity. WebKit receives no local-file read grant; the only native
/// message path is the validated Bridge v1 handler on the coordinator.
private final class VerifiedGameSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "modula-game"
    // Applied by the host on every HTML response, independent of any policy
    // declared by a downloadable package. This header (with the local-only
    // rule list) is the security boundary: it is never derived from, or
    // relaxed by, the document. A document meta CSP can only add restrictions,
    // because browsers enforce every policy present.
    // Exact §4.2 header CSP, including connect-src 'self' and font-src 'self'.
    // 'self' is this handler's per-package modula-game:// origin only.
    static let contentSecurityPolicy = WebGamePackageServe.headerContentSecurityPolicy
    static let resourceContentSecurityPolicy = WebGamePackageServe.headerContentSecurityPolicy
    let digest: String
    /// The per-account, per-module install directory, above every slot.
    /// Saves live here so updates and rollbacks keep them.
    let moduleDirectory: URL
    let origin: String
    let entryURL: URL
    private let files: [String: Data]
    private var runtimePin: WebRuntimeSessionPin?
    private var gamePin: WebGameSessionPin?
    private let sessionLock = NSLock()
    private var closed = false

    init(entry: URL) throws {
        let directory = entry.deletingLastPathComponent()
        digest = directory.lastPathComponent
        guard entry.lastPathComponent == "index.html", InstallDescriptorVerifier.isHex64(digest) else {
            throw WebGamePackageError.invalid("entry origin")
        }
        let slot = directory.deletingLastPathComponent().deletingLastPathComponent()
        let module = slot.deletingLastPathComponent()
        let account = module.deletingLastPathComponent()
        moduleDirectory = module
        // An identical immutable archive may be owned by two different games.
        // Keep their browser origins distinct even when storage deduplicates it.
        let originIdentity = "\(account.lastPathComponent)/\(module.lastPathComponent)/\(digest)"
        origin = SHA256.hash(data: Data(originIdentity.utf8)).map { String(format: "%02x", $0) }.joined()
        let archive = try Data(contentsOf: slot.appendingPathComponent("game.tgz"))
        let package = try WebGamePackage(archive: archive, expectedSha256: digest)
        _ = try WebGamePackage.verifyInstalled(at: directory, expectedSha256: digest, trustedFiles: package.files)
        gamePin = WebGameSessionPin(module)
        var verifiedFiles = package.files
        var pin: WebRuntimeSessionPin?
        let metadata = try Data(contentsOf: slot.appendingPathComponent("release.json"))
        let json = try JSONDecoder().decode(JSONValue.self, from: metadata)
        if let runtimeDigest = json["runtimeSha256"]?.string {
            guard InstallDescriptorVerifier.isHex64(runtimeDigest) else {
                throw WebGamePackageError.invalid("runtime metadata")
            }
            pin = WebRuntimeSessionPin(runtimeDigest)
            let cacheRoot = account.deletingLastPathComponent()
            verifiedFiles["__runtime/engine.mjs"] = try SharedWebRuntimeStore(moduleCacheRoot: cacheRoot)
                .verifiedEngine(sha256: runtimeDigest)
        }
        files = verifiedFiles
        runtimePin = pin
        entryURL = URL(string: "\(Self.scheme)://\(origin)/index.html")!
    }

    func contains(_ url: URL) -> Bool {
        sessionLock.lock()
        let active = !closed
        sessionLock.unlock()
        guard active, let path = WebGamePackageServe.memberPath(of: url, scheme: Self.scheme, origin: origin) else {
            return false
        }
        return files[path] != nil
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        serve(task)
    }

    fileprivate func serve(_ task: WKURLSchemeTask) {
        sessionLock.lock()
        let open = !closed
        sessionLock.unlock()
        WebGamePackageServe.serve(task, scheme: Self.scheme, origin: origin, files: files, isOpen: open)
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    /// The view has stopped loading and left the screen. Release session pins
    /// immediately, and refuse any late WebKit resource request.
    func closeSession() {
        sessionLock.lock()
        closed = true
        runtimePin = nil
        gamePin = nil
        sessionLock.unlock()
    }
}

#if DEBUG
struct WebGameBrowserProbe {
    let browser: WKWebView
    // WKWebView's delegates are weak. Keep the exact production delegate alive.
    fileprivate let delegate: NSObject
    fileprivate let handler: VerifiedGameSchemeHandler

    @MainActor func close() {
        browser.stopLoading()
        handler.closeSession()
    }

    /// Loads through the production path: rule list first, then the document.
    @MainActor func load(_ url: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            WebGameSurface.loadGame(url, in: browser) { continuation.resume(returning: $0) }
        }
    }
}

@MainActor
enum WebGameResourceProbe {
    static func entryURL(entry: URL) throws -> URL {
        try VerifiedGameSchemeHandler(entry: entry).entryURL
    }
    static func allows(entry: URL, request: URL) throws -> Bool {
        try VerifiedGameSchemeHandler(entry: entry).contains(request)
    }

    static func serve(entry: URL, task: WKURLSchemeTask) throws {
        try VerifiedGameSchemeHandler(entry: entry).serve(task)
    }

    /// Installs the production local-only rule list on any content controller.
    static func installNetworkRules(on controller: WKUserContentController) async -> Bool {
        await withCheckedContinuation { continuation in
            WebGameSurface.installNetworkRules(on: controller) { continuation.resume(returning: $0) }
        }
    }

    static var resourceContentSecurityPolicy: String { VerifiedGameSchemeHandler.resourceContentSecurityPolicy }
    static var htmlContentSecurityPolicy: String { VerifiedGameSchemeHandler.contentSecurityPolicy }

    static func browser(entry: URL, onNavigationComplete: @escaping (Error?) -> Void,
                        onNavigationCommitted: (() -> Void)? = nil) throws -> WebGameBrowserProbe {
        let handler = try VerifiedGameSchemeHandler(entry: entry)
        let surface = WebGameSurface(entry: entry, capabilities: ["lifecycle"], reduceMotion: false, handle: nil,
                                     onMessage: { _ in }, processFailed: .constant(false),
                                     webView: .constant(nil), packageVerified: .constant(false),
                                     documentReady: .constant(false), loadingProgress: .constant(0))
        let delegate = WebGameSurface.Coordinator(surface)
        delegate.handler = handler
        delegate.onNavigationComplete = onNavigationComplete
        delegate.onNavigationCommitted = onNavigationCommitted
        let browser = WKWebView(frame: .zero, configuration: WebGameSurface.configuration(handler: handler, reduceMotion: false, capabilities: ["lifecycle"], handle: nil))
        browser.navigationDelegate = delegate
        browser.uiDelegate = delegate
        return WebGameBrowserProbe(browser: browser, delegate: delegate, handler: handler)
    }
}
#endif
