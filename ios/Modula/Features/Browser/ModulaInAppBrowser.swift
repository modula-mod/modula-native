import AVFoundation
import SafariServices
import SwiftUI
import Translation
import UIKit
import WebKit

// MARK: - Link routing

/// The post a link came from, so the browser can keep it in a bottom sheet with its actions.
struct ModulaBrowserSource {
    var post: SocialPost
    var onLike: () -> Void
    var onComment: () -> Void
    var onRepost: () -> Void
    var onSave: () -> Void
    var onShare: (() -> Void)?
    /// Global frame of the post that was tapped; the browser drawer starts exactly there.
    var originFrame: CGRect? = nil
    /// The tapped link's rect, resolved at tap time from the finger's touch-down
    /// point; the browser card grows out of it (and shrinks back into it on
    /// close). Falls back to `originFrame` when absent.
    var linkFrame: CGRect? = nil
    /// Internal: the post card's frame holder, so the body can resolve the tapped
    /// link's rect at tap time — the environment source is built at render, before
    /// the tap, so the rect must be resolved when the link is actually tapped.
    var frameBox: ModulaFrameBox? = nil
}

private struct ModulaLinkSourceKey: EnvironmentKey {
    static var defaultValue: ModulaBrowserSource? { nil }
}

extension EnvironmentValues {
    var modulaLinkSource: ModulaBrowserSource? {
        get { self[ModulaLinkSourceKey.self] }
        set { self[ModulaLinkSourceKey.self] = newValue }
    }
}

/// Where a link was tapped in a chat: the browser shows this instead of a post card.
struct ModulaChatLinkContext: Hashable, Sendable {
    var senderName: String?
    var chatTitle: String?
    var conversationID: String?

    /// Set by the bubble's openURL wrapper just before the chat's link inspector runs, so the
    /// inspector (attached above the bubbles) knows who sent the link.
    @MainActor static var lastSender: String?
}

private struct ModulaChatLinkContextKey: EnvironmentKey {
    static var defaultValue: ModulaChatLinkContext? { nil }
}

extension EnvironmentValues {
    var modulaChatLinkContext: ModulaChatLinkContext? {
        get { self[ModulaChatLinkContextKey.self] }
        set { self[ModulaChatLinkContextKey.self] = newValue }
    }
}

/// Bubble-level wrapper: records the sender, then hands the URL to the chat's handler.
struct ModulaChatLinkSenderModifier: ViewModifier {
    let sender: String?
    @Environment(\.openURL) private var parent

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            ModulaChatLinkContext.lastSender = sender
            parent(url)
            return .handled
        })
    }
}

@MainActor
enum ModulaLinkRouter {
    /// OpenURLAction body: web links open in the Modula browser (or hand off to their app).
    static func handle(_ url: URL, source: ModulaBrowserSource?, chat: ModulaChatLinkContext? = nil) -> OpenURLAction.Result {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" || scheme == "modula" else { return .systemAction }
        open(url, source: source, chat: chat)
        return .handled
    }

    /// The one entry point for web links (posts, chats, bios, comments, notifications, Discover).
    static func open(_ url: URL, source: ModulaBrowserSource?, chat: ModulaChatLinkContext? = nil) {
        // Links to modula itself never reach a browser, whatever surface
        // they were tapped on and whatever the Links setting says. A real
        // screen opens through the gate (signed out or locked, the
        // destination is remembered and opened after sign-in); a modula
        // address with no screen says so in-app. Reserved flows (reset,
        // verification, OAuth) keep their existing handling below.
        switch ModulaIncomingLink.classify(url) {
        case .route(let route):
            ModulaBrowserPresenter.shared.dismissBrowser {
                ModulaBrowserPresenter.shared.environment?.openRouted(route)
                HapticEngine.shared.play(.navigation)
            }
            return
        case .unavailable:
            ModulaBrowserPresenter.shared.dismissBrowser {
                ModulaBrowserPresenter.shared.presentUnavailableLink()
            }
            return
        case .reserved where url.scheme?.lowercased() == "modula":
            return
        case .reserved, .external:
            break
        }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            UIApplication.shared.open(url)
            return
        }
        // Settings → Links → "Open links in Modula" (default on).
        guard ModulaPreferences.openLinksInApp else {
            UIApplication.shared.open(url)
            return
        }
        // Speed (telemetry): the tap time for this open. Noted before the
        // universal-links IPC hop — the hop is on the critical path, so the
        // tap→present phase must include it. If the check hands off to an
        // external app, the note simply sits unclaimed (exact-URL match,
        // 10 s window) until the next open.
        ModulaBrowserTiming.noteTap(url)
        // Universal links (YouTube, Spotify, Maps…) hand off to their installed app;
        // everything else stays in the Modula browser.
        UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { opened in
            guard !opened else { return }
            Task { @MainActor in ModulaBrowserPresenter.shared.present(url, source: source, chat: chat) }
        }
    }
}

@MainActor
final class ModulaBrowserPresenter {
    static let shared = ModulaBrowserPresenter()
    weak var environment: AppEnvironment?
    private weak var browserController: UIViewController?

    /// A modula link tapped inside the web view must not open behind it.
    func dismissBrowser(then action: @escaping @MainActor () -> Void) {
        guard let browserController, browserController.presentingViewController != nil else {
            self.browserController = nil
            action()
            return
        }
        self.browserController = nil
        browserController.dismiss(animated: false) { Task { @MainActor in action() } }
    }

    /// Honest state for a modula address with no native screen. The URL is
    /// deliberately not shown or logged: it may carry material that is
    /// nobody's business on a shared screen.
    func presentUnavailableLink() {
        guard let top = Self.topViewController() else { return }
        var host: UIViewController?
        let root = ModulaUnavailableLinkView { host?.dismiss(animated: true) }
        let controller = UIHostingController(rootView: environment.map { AnyView(root.environment($0)) } ?? AnyView(root))
        controller.modalPresentationStyle = .pageSheet
        host = controller
        top.present(controller, animated: true)
    }

    func present(_ url: URL, source: ModulaBrowserSource?, chat: ModulaChatLinkContext? = nil) {
        guard let environment, let top = Self.topViewController() else {
            UIApplication.shared.open(url)
            return
        }
        // Speed (preload): adopt the preloaded view for this URL when one is
        // ready or still loading; anything else held is discarded by take(for:),
        // so a background load never competes with the foreground page.
        let preloaded = ModulaBrowserPreload.take(for: url)
        // Speed (preconnect): a tap must never leave a handshake competing
        // with the foreground page load either.
        ModulaBrowserPreconnect.cancelAll()
        var host: UIViewController?
        let root = ModulaInAppBrowserView(initialURL: url, source: source, chat: chat, preloadedWebView: preloaded) {
            // The view animates its own post→drawer transition; UIKit just hosts it.
            host?.dismiss(animated: false)
        }
        .environment(environment)
        .tint(.primary)
        // A fresh hosting root: the live canvases, contrast choice and
        // preferred scheme, live rather than snapshotted at present time.
        .modulaAppearanceEnvironment(environment.appearance, appliesPreferredColorScheme: true)
        let controller = UIHostingController(rootView: root)
        controller.modalPresentationStyle = .overFullScreen
        controller.view.backgroundColor = .clear
        // Menus are UIKit: without this they pick up the coral AccentColor (black/white rule).
        controller.view.tintColor = .label
        host = controller
        browserController = controller
        top.present(controller, animated: false)
        HapticEngine.shared.play(.navigation)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}

struct ModulaUnavailableLinkView: View {
    let onBack: () -> Void
    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("This modula link doesn't open a screen yet")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("It may point at something that has moved, something only on the web, or something this version of modula doesn't know. Nothing was opened in a browser.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Back", action: onBack)
                    .font(.headline)
                    .padding(.top, 6)
                    .accessibilityIdentifier("links.unavailable.back")
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Link")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("links.unavailable")
        }
    }
}

// MARK: - Web page model

@MainActor @Observable
fileprivate final class ModulaWebPage: NSObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    var progress: Double = 0
    var isLoading = false
    var title: String?
    var url: URL
    var canGoBack = false
    var canGoForward = false
    var failure: String?
    var zoom: CGFloat = 1
    var desktopSite = false
    /// Scrolling down hides the bottom controls; scrolling up (or reaching the top) shows them.
    var barsHidden = false
    /// Where the reader stopped last time on this page; drives the "Resume reading" pill.
    var resumeEntry: ModulaBrowserReadingPosition.Entry?
    @ObservationIgnored private var resumeChecked = false
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var lastOffsetY: CGFloat = 0
    /// Set once torn down; teardown is idempotent (close + disappear both call it).
    @ObservationIgnored private var tornDown = false
    /// Speed (telemetry): tap → present → first paint for this open, as one
    /// `os_log` line (see `ModulaBrowserTiming`). Ignored by observation:
    /// phase marks must not re-render the browser view.
    @ObservationIgnored private(set) var timing: ModulaBrowserTiming
    /// The `WKScriptMessageHandler` name the paint observer posts to.
    /// Nonisolated: the message-handler callback is nonisolated, and a
    /// plain string constant is safe to read from anywhere.
    nonisolated static let timingMessageHandler = "modulaBrowserTiming"
    /// Wall-clock anchor for the paint observer: the wall time and
    /// `performance.now()` of the `evaluateJavaScript` call that installed
    /// it, so a paint entry's `startTime` converts to a wall-clock date.
    @ObservationIgnored private var paintAnchor: (wall: Date, performanceNow: Double)?
    /// Paint entries that arrived before the anchor landed (the observer
    /// can post before the installing `evaluateJavaScript` returns).
    /// Drained when the anchor is set, so no entry is lost to that race.
    @ObservationIgnored private var pendingPaintEntries: [(kind: String, startTime: Double)] = []
    /// The observer install is attempted once per open (at commit, retried
    /// at finish); the in-page `__modulaTimingInstalled` flag is the second
    /// guard, for the adopted-preload path.
    @ObservationIgnored private var paintInstallRequested = false

    /// Speed: a dismissed browser used to keep its web content process, JS and
    /// media running until the navigation stack discarded the view. Mirrors the
    /// WebGameHost teardown (stop, suspend media, blank, nil delegates). Called
    /// on disappear — not on close — so the dismiss morph still shows the live
    /// page while it runs (the morph has no snapshot to fall back on).
    func tearDown() {
        guard !tornDown else { return }
        tornDown = true
        webView.stopLoading()
        webView.setAllMediaPlaybackSuspended(true, completionHandler: nil)
        webView.loadHTMLString("", baseURL: nil)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Self.timingMessageHandler)
        observations.removeAll()
    }

    func adjustZoom(_ delta: CGFloat?) {
        zoom = delta.map { min(max(zoom + $0, 0.5), 2.0) } ?? 1
        webView.pageZoom = zoom
        ModulaBrowserSiteZoom.set(zoom, for: url.host)
        HapticEngine.shared.play(.selection)
    }

    func setTrackerBlocking(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "settings.links.blockTrackers")
        applyContentPolicies(for: url, force: true)
        reload()
    }

    /// Installed extensions that match this site but haven't been allowed or declined here yet.
    var extensionPrompt: [BrowserExtensionManifest] = []
    @ObservationIgnored private var policyKey = ""

    /// One place that owns the content controller: tracker rules + the extensions allowed on this
    /// site (rule lists and CSS). Rebuilt only when the host or the active set changes.
    func applyContentPolicies(for target: URL, force: Bool = false) {
        let extensions = ModulaBrowserExtensions.shared
        let trackers = ModulaPreferences.bool("settings.links.blockTrackers", true)
        let active = extensions.active(for: target).map { $0.id + "@" + $0.version }
        let key = (target.host ?? "") + "|" + active.joined(separator: ",") + "|" + (trackers ? "t" : "")
        extensionPrompt = extensions.needsPrompt(for: target)
        guard force || key != policyKey else { return }
        policyKey = key
        let controller = webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        controller.removeAllUserScripts()
        if trackers, let rules = ModulaBrowserWarmup.trackerRules { controller.add(rules) }
        extensions.apply(to: controller, url: target)
    }

    /// Answer to the per-site permission card.
    func decideExtension(_ manifest: BrowserExtensionManifest, allow: Bool) {
        guard let host = url.host else { return }
        ModulaBrowserExtensions.shared.setDecision(manifest.id, host: host, allow ? .allowed : .denied)
        applyContentPolicies(for: url, force: true)
        if allow { reload() }
    }

    /// Saves where the reader is on the current page (or forgets it when back near the top).
    func saveReadingPosition() {
        let scroll = webView.scrollView
        let y = scroll.contentOffset.y + scroll.adjustedContentInset.top
        ModulaBrowserReadingPosition.save(url, offset: Double(y), contentHeight: Double(scroll.contentSize.height))
    }

    /// First finished load of a page: offer to jump back to where the reader stopped.
    fileprivate func offerResumeIfNeeded() {
        guard !resumeChecked else { return }
        resumeChecked = true
        guard let entry = ModulaBrowserReadingPosition.entry(for: url) else { return }
        let scroll = webView.scrollView
        // Only when the page opened at the top (the site didn't restore a position itself).
        guard scroll.contentOffset.y + scroll.adjustedContentInset.top < 200 else { return }
        resumeEntry = entry
    }

    func resumeReading(animated: Bool) {
        guard let entry = resumeEntry else { return }
        resumeEntry = nil
        let scroll = webView.scrollView
        let height = scroll.contentSize.height
        // The page may have reflowed (fonts, ads, text size): use the fraction when the height moved.
        let target = entry.offset < height * 0.9 ? entry.offset : entry.fraction * height
        let maxY = max(height - scroll.bounds.height + scroll.adjustedContentInset.bottom, 0)
        let y = min(CGFloat(target), maxY) - scroll.adjustedContentInset.top
        scroll.setContentOffset(CGPoint(x: 0, y: y), animated: animated)
        HapticEngine.shared.play(.selection)
    }

    func scrollToTop() {
        let scroll = webView.scrollView
        scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: true)
        barsHidden = false
    }

    /// Text size is remembered per domain.
    private func applySiteZoom() {
        let stored = ModulaBrowserSiteZoom.zoom(for: url.host)
        if abs(stored - zoom) > 0.01 || abs(webView.pageZoom - stored) > 0.01 {
            zoom = stored
            webView.pageZoom = stored
        }
    }

    @objc private func pullToRefresh(_ control: UIRefreshControl) {
        HapticEngine.shared.play(.lightImpact)
        failure = nil
        if webView.url == nil { webView.load(URLRequest(url: url)) } else { webView.reload() }
        control.endRefreshing()
    }

    private func trackScroll(_ y: CGFloat, atTop: Bool) {
        let delta = y - lastOffsetY
        lastOffsetY = y
        if resumeEntry != nil, y > 400 { resumeEntry = nil }
        if atTop { if barsHidden { barsHidden = false }; return }
        if delta > 12, !barsHidden { barsHidden = true } else if delta < -12, barsHidden { barsHidden = false }
    }

    func setDesktopSite(_ enabled: Bool) {
        desktopSite = enabled
        webView.customUserAgent = enabled ? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15" : nil
        webView.reload()
    }

    func presentFind() {
        webView.isFindInteractionEnabled = true
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    func setBottomInset(_ inset: CGFloat) {
        guard abs(webView.scrollView.contentInset.bottom - inset) > 1 else { return }
        webView.scrollView.contentInset.bottom = inset
        webView.scrollView.verticalScrollIndicatorInsets.bottom = inset
    }

    /// Lightweight readability pass in the page; content renders natively (no page scripts run in reader).
    func extractReader() async -> ModulaReaderArticle? {
        guard let raw = try? await webView.evaluateJavaScript(Self.readerScript) as? String,
              let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["blocks"] as? [[String: String]] else { return nil }
        let blocks: [ModulaReaderArticle.Block] = items.compactMap { item in
            guard let kind = item["k"], let value = item["v"] else { return nil }
            switch kind {
            case "h": return .heading(value)
            case "q": return .quote(value)
            case "li": return .listItem(value)
            case "img": return URL(string: value).map { .image($0) }
            default: return .paragraph(value)
            }
        }
        guard blocks.filter({ if case .paragraph = $0 { true } else { false } }).count >= 2 else { return nil }
        return ModulaReaderArticle(title: (json["title"] as? String) ?? title ?? domain, byline: json["byline"] as? String, siteName: json["site"] as? String, blocks: blocks)
    }

    private static let readerScript = #"""
    (() => {
      const pick = () => {
        const c = document.querySelector('article') || document.querySelector('main') || document.querySelector('[role=main]');
        if (c) return c;
        let best = document.body, score = 0;
        document.querySelectorAll('div,section').forEach(el => {
          const s = Array.from(el.children).filter(x => x.tagName === 'P').reduce((a, p) => a + p.innerText.length, 0);
          if (s > score) { score = s; best = el; }
        });
        return best;
      };
      const root = pick(); const out = [];
      root.querySelectorAll('h1,h2,h3,p,blockquote,li,img').forEach(el => {
        if (el.closest('nav,footer,aside,form,script,style,button')) return;
        if (el.tagName === 'IMG') {
          const s = el.currentSrc || el.src;
          if (s && s.startsWith('http') && (el.naturalWidth || 0) >= 240) out.push({k: 'img', v: s});
          return;
        }
        if (el.parentElement && el.parentElement.closest('blockquote,li') && el.tagName === 'P') return;
        const t = (el.innerText || '').trim();
        if (!t) return;
        if (/^H[1-3]$/.test(el.tagName)) out.push({k: 'h', v: t});
        else if (el.tagName === 'BLOCKQUOTE') out.push({k: 'q', v: t});
        else if (el.tagName === 'LI') { if (t.length > 2 && t.length < 600) out.push({k: 'li', v: t}); }
        else if (t.length > 40 || out.length) out.push({k: 'p', v: t});
      });
      const meta = n => { const m = document.querySelector(`meta[property="${n}"],meta[name="${n}"]`); return m ? m.content : null; };
      return JSON.stringify({title: meta('og:title') || document.title, byline: meta('author'), site: meta('og:site_name'), blocks: out.slice(0, 500)});
    })()
    """#

    init(url: URL, preloadedWebView: WKWebView? = nil) {
        self.url = url
        // Speed (telemetry): the tap (if `ModulaLinkRouter.open` noted one
        // for this exact URL) and the cache mode are captured here, so the
        // line can be emitted even if the open fails before presenting.
        self.timing = ModulaBrowserTiming(url: url, preloaded: preloadedWebView != nil, cachePersistent: ModulaBrowserWarmup.persistentCacheEnabled)
        // Speed: the shared process pool + shared non-persistent store (see
        // ModulaBrowserWarmup.makeConfiguration) — this page runs in the same
        // WebContent process the warm-up view already spun up, so opening the
        // browser doesn't pay for a cold process spawn. Reader-safe defaults:
        // private store (no cookies or site data shared with the app or kept
        // after closing), no script-opened windows, mobile content,
        // fraudulent-site warnings on.
        // Speed (preload): a preloaded view was built with the same configuration
        // defaults (see ModulaBrowserPreload.preloadConfiguration) and is already
        // loading — or has loaded — this URL, so adopt it instead of starting a
        // cold load. The view-level settings below are (re)applied here so both
        // paths end up identical.
        if let preloadedWebView {
            webView = preloadedWebView
        } else {
            let configuration = ModulaBrowserWarmup.makeConfiguration()
            if let rules = ModulaBrowserWarmup.trackerRules, ModulaPreferences.bool("settings.links.blockTrackers", true) {
                configuration.userContentController.add(rules)
            }
            configuration.allowsPictureInPictureMediaPlayback = true
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            configuration.preferences.isFraudulentWebsiteWarningEnabled = true
            configuration.defaultWebpagePreferences.preferredContentMode = .mobile
            configuration.allowsInlineMediaPlayback = true
            configuration.mediaTypesRequiringUserActionForPlayback = .all
            configuration.dataDetectorTypes = []
            webView = WKWebView(frame: .zero, configuration: configuration)
        }
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = true
        webView.isFindInteractionEnabled = true
        webView.scrollView.contentInsetAdjustmentBehavior = .always
        webView.isOpaque = false
        super.init()
        webView.navigationDelegate = self
        applyContentPolicies(for: url)
        webView.uiDelegate = self
        // Speed (telemetry): the page reports its own first-paint entries
        // through this handler (see `installPaintObserver`). Not a user
        // script, so `applyContentPolicies`' `removeAllUserScripts()` never
        // removes it; removed again in `tearDown()`.
        webView.configuration.userContentController.add(self, name: Self.timingMessageHandler)
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pullToRefresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        observations = [
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                // Round 30 speed: republish in 2% steps only.
                Task { @MainActor in
                    let value = view.estimatedProgress
                    guard let self, ModulaBrowserProgressStep.shouldPublish(old: self.progress, new: value) else { return }
                    self.progress = value
                }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.isLoading = view.isLoading }
            },
            webView.observe(\.title, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.title = view.title }
            },
            webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in
                    guard let self, let url = view.url else { return }
                    let hostChanged = url.host != self.url.host
                    self.url = url
                    if hostChanged { self.applySiteZoom() }
                }
            },
            // Scroll KVO fires on the main thread; read it synchronously (no Task per frame).
            webView.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scroll, _ in
                MainActor.assumeIsolated {
                    let y = scroll.contentOffset.y
                    self?.trackScroll(y, atTop: y <= -scroll.adjustedContentInset.top + 4)
                }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.canGoBack = view.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
                Task { @MainActor in self?.canGoForward = view.canGoForward }
            }
        ]
        applySiteZoom()
        // A fresh view starts its load here; an adopted view is already loading
        // (or loaded) — only load if it somehow has nothing in flight.
        if preloadedWebView == nil {
            webView.load(URLRequest(url: url))
        } else if webView.url == nil, !webView.isLoading {
            webView.load(URLRequest(url: url))
        }
        // An adopted view may already have committed (or painted) before
        // this page existed, so its `didCommit` will never fire — install
        // the paint observer now. The observer is `buffered`, so paint
        // entries from before the install are still delivered.
        if preloadedWebView != nil { installPaintObserver() }
    }

    var domain: String { (url.host ?? url.absoluteString).replacingOccurrences(of: "www.", with: "") }
    var isSecure: Bool { url.scheme?.lowercased() == "https" }

    func reload() {
        failure = nil
        if isLoading { webView.stopLoading() } else if webView.url == nil { webView.load(URLRequest(url: url)) } else { webView.reload() }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard let target = navigationAction.request.url, let scheme = target.scheme?.lowercased() else {
            decisionHandler(.cancel)
            return
        }
        // A page linking (or redirecting) to modula leaves the web view:
        // the router dismisses this browser and opens the real screen, or
        // the honest unavailable state. Reserved flows load as before.
        if navigationAction.targetFrame?.isMainFrame == true {
            switch ModulaIncomingLink.classify(target) {
            case .route, .unavailable:
                decisionHandler(.cancel)
                ModulaLinkRouter.open(target, source: nil)
                return
            case .reserved, .external:
                break
            }
        }
        if ["http", "https", "about", "blob", "data"].contains(scheme) {
            // Extensions are per site: rebuild rules/CSS before a main-frame load to a new host.
            if navigationAction.targetFrame?.isMainFrame == true, ["http", "https"].contains(scheme) {
                applyContentPolicies(for: target)
            }
            decisionHandler(.allow)
            return
        }
        // tel:, mailto:, maps:, app schemes: only on an explicit tap, handed to the system.
        let userInitiated = navigationAction.navigationType == .linkActivated
        decisionHandler(.cancel)
        if userInitiated { UIApplication.shared.open(target) }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.record(error) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.record(error) }
    }

    nonisolated func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        Task { @MainActor in
            // Speed (telemetry): the navigation committed — first bytes in,
            // the closest in-app signal before paint.
            self.timing.mark(.committed)
            self.installPaintObserver()
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.failure = nil
            if let url = webView.url { ModulaBrowserHistory.record(url, title: webView.title) }
            // Speed (telemetry): the main-frame load finished — the closest
            // in-app proxy for "fully rendered". Install the paint observer
            // as a backstop (buffered entries still arrive if the commit
            // install failed). Skipped when torn down: the blank load
            // `tearDown()` triggers fires `didFinish` too, and it is not a
            // real finish.
            if !self.tornDown {
                self.timing.mark(.finished)
                self.installPaintObserver()
            }
            // Give the layout a beat to settle before reading the offset.
            try? await Task.sleep(for: .milliseconds(350))
            self.offerResumeIfNeeded()
            // Emit only for a real finish (see the guard above): the
            // teardown blank load's Task never marked one, so it stays
            // silent, while a finish that landed just before teardown
            // still gets its line.
            if self.timing.finishedAt != nil { self.timing.emit() }
        }
    }

    /// target=_blank links open in the same view instead of a hidden window.
    nonisolated func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let request = Optional(navigationAction.request) {
            Task { @MainActor in webView.load(request) }
        }
        return nil
    }

    private func record(_ error: Error) {
        let ns = error as NSError
        guard ns.code != NSURLErrorCancelled else { return }
        failure = ns.localizedDescription
        // Speed (telemetry): a failed load still gets its line, with the
        // phases recorded so far and `finish=failed`.
        timing.mark(.failed)
        timing.emit()
    }

    /// The sheet is on screen (view `.onAppear`): the `presented` phase.
    /// The tap→present time is only real when a tap was noted; the DEBUG
    /// harness presents with no tap and the line omits that phase.
    func notePresented() {
        timing.mark(.presented)
    }

    /// Installs the page's first-paint observer: a `PerformanceObserver`
    /// for `paint` entries, `buffered` so entries from before the install
    /// (an adopted preload that already painted, a late install at finish)
    /// are still delivered. The `evaluateJavaScript` result is the
    /// `performance.now()` anchor that converts an entry's `startTime`
    /// to a wall-clock date. Attempted once per open; the in-page
    /// `__modulaTimingInstalled` flag guards the re-install at finish.
    /// If the page never reports paint (non-HTML content, script blocked)
    /// the line simply omits the paint phases.
    private func installPaintObserver() {
        guard !paintInstallRequested else { return }
        paintInstallRequested = true
        Task { @MainActor in
            let script = """
            (() => {
              if (window.__modulaTimingInstalled) return -1;
              window.__modulaTimingInstalled = true;
              try {
                const observer = new PerformanceObserver((list) => {
                  for (const entry of list.getEntries()) {
                    window.webkit.messageHandlers.modulaBrowserTiming.postMessage({ kind: entry.name, startTime: entry.startTime });
                  }
                });
                observer.observe({ type: 'paint', buffered: true });
              } catch (e) {}
              return performance.now();
            })()
            """
            guard let now = try? await webView.evaluateJavaScript(script) as? Double, now >= 0 else { return }
            self.paintAnchor = (wall: Date(), performanceNow: now)
            // Drain any paint entries that arrived before the anchor
            // landed (see `recordPaint`): they are real paints, not late.
            let pending = self.pendingPaintEntries
            self.pendingPaintEntries.removeAll()
            for entry in pending { self.recordPaint(kind: entry.kind, startTime: entry.startTime) }
        }
    }

    /// A paint entry arrived from the observer. Records the phase, and —
    /// if the load never finishes — schedules the line 10 s after first
    /// paint so a never-finishing page still produces its telemetry
    /// instead of going silent.
    private func recordPaint(kind: String, startTime: Double) {
        // The observer can post before the installing `evaluateJavaScript`
        // returns and sets the anchor — buffer the entry and drain it when
        // the anchor lands, rather than dropping a real paint.
        guard let anchor = paintAnchor else {
            pendingPaintEntries.append((kind: kind, startTime: startTime))
            return
        }
        let date = ModulaBrowserTiming.paintDate(anchorWall: anchor.wall, anchorPerformanceNow: anchor.performanceNow, entryStartTime: startTime)
        switch kind {
        case "first-paint":
            timing.mark(.firstPaint, at: date)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(10))
                self.timing.emitIfPendingFinish()
            }
        case "first-contentful-paint":
            timing.mark(.firstContentfulPaint, at: date)
        default:
            return
        }
    }
}

extension ModulaWebPage: WKScriptMessageHandler {
    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.timingMessageHandler,
              let body = message.body as? [String: Any],
              let kind = body["kind"] as? String,
              let startTime = body["startTime"] as? Double else { return }
        Task { @MainActor in self.recordPaint(kind: kind, startTime: startTime) }
    }
}

private struct ModulaWebViewRepresentable: UIViewRepresentable {
    let page: ModulaWebPage
    func makeUIView(context: Context) -> WKWebView { page.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - Browser UI

/// Layout for the post→drawer transition. progress 0 = the post where it was tapped, 1 = page open.
private struct BrowserDrawerLayout {
    var height: CGFloat
    var startY: CGFloat
    var compactTop: CGFloat
    func top(_ progress: CGFloat) -> CGFloat { startY + (compactTop - startY) * progress }
    var span: CGFloat { max(compactTop - startY, 1) }
}

struct ModulaInAppBrowserView: View {
    let initialURL: URL
    var source: ModulaBrowserSource?
    /// Opened from a chat: a slim context card instead of the post card.
    var chat: ModulaChatLinkContext? = nil
    var onClose: () -> Void

    @State private var page: ModulaWebPage
    @State private var post: SocialPost?
    @State private var progress: CGFloat = 0
    @State private var dragStart: CGFloat?
    @State private var openSide = false
    @State private var morphActive = false
    @State private var drawerHeight: CGFloat = 0
    @State private var mediaHeight: CGFloat = 0
    @State private var reader: ModulaReaderArticle?
    @State private var readerLoading = false
    @State private var showHistory = false
    @State private var showModulaShare = false
    @State private var showReport = false
    @State private var safety: ModulaLinkSafety?
    @State private var safetyBypassed = false
    @State private var toast: String?
    @State private var fade: Double = 0
    @State private var opened = false
    /// Swipe-down-to-dismiss follows the finger.
    @State private var pullOffset: CGFloat = 0
    @State private var showAddress = false
    @State private var showQR = false
    @State private var showExtensions = false
    /// Post card minimised to a slim bar (swipe down on its handle / tap the chevron).
    @State private var drawerCollapsed = false
    /// Round 30: live sideways drag of the address pill (raw translation; drawn rubber-banded).
    @State private var pillDrag: CGFloat = 0
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ModulaLivePalette private var palette

    init(initialURL: URL, source: ModulaBrowserSource?, chat: ModulaChatLinkContext? = nil, preloadedWebView: WKWebView? = nil, onClose: @escaping () -> Void) {
        self.initialURL = initialURL
        self.source = source
        self.chat = chat
        self.onClose = onClose
        _page = State(initialValue: ModulaWebPage(url: initialURL, preloadedWebView: preloadedWebView))
        _post = State(initialValue: source?.post)
    }

    private var hasDrawer: Bool { post != nil && source != nil }

    var body: some View {
        GeometryReader { proxy in
            let safe = proxy.safeAreaInsets
            let height = proxy.size.height + safe.top + safe.bottom
            let layout = layout(height: height)
            let clamped = min(max(progress, 0), 1)
            let top = layout.top(progress)
            // Link morph: the card grows out of the tapped link (or the post frame,
            // or — with no origin — starts at its open rect and only fades in).
            let endRect = CGRect(x: 0, y: 0, width: proxy.size.width, height: min(layout.top(1) + 30, height))
            let cardRect = ModulaBrowserMorph.cardRect(progress: clamped, from: morphStartRect(endRect: endRect), to: endRect)
            ZStack(alignment: .top) {
                // The app underneath (nav bar, tab bar) dims as the drawer travels down.
                Color.black.opacity(0.55 * clamped)
                    .allowsHitTesting(false)
                // Live page card: the live web view clipped to the morph rect above the
                // drawer. Never covered by anything opaque — the glass morph veil below
                // is a translucent sibling over this live view, so first paint shows
                // through it. During the morph the card sits above the drawer (zIndex)
                // so it grows out of the tapped link instead of from behind the post.
                pageCard(rect: cardRect, fullSize: CGSize(width: proxy.size.width, height: height), top: top, progress: clamped, safeTop: safe.top) {
                    ModulaWebViewRepresentable(page: page)
                }
                .zIndex(morphActive ? 1 : 0)
                // Glass morph veil: real iOS 26 glass over the LIVE page (glass samples the
                // live web view as its backdrop). Peaks mid-morph, gone at rest. No snapshot.
                if morphActive, !reduceMotion {
                    morphVeil(rect: cardRect, fullSize: CGSize(width: proxy.size.width, height: height), progress: clamped)
                        .allowsHitTesting(false)
                        .zIndex(1)
                }
                if let post, let source {
                    drawer(post: post, source: source, layout: layout, top: top, progress: clamped, safeBottom: safe.bottom)
                }
                // Opened from a chat: who shared it, and a way back. No post card.
                if !hasDrawer, let chat, clamped > 0.5, !page.barsHidden {
                    chatContextCard(chat)
                        .padding(.horizontal, 12)
                        .offset(y: height - safe.bottom - 62 - 52)
                        .transition(.opacity)
                        .zIndex(2)
                }
                bottomBar
                    .padding(.horizontal, 12)
                    .offset(y: (hasDrawer ? top - 60 : height - safe.bottom - 62) + (page.barsHidden && !hasDrawer ? 120 : 0))
                    .opacity(hasDrawer ? ModulaBrowserMorph.bottomBarOpacity(progress: clamped) : Double(clamped))
                    .allowsHitTesting(clamped > 0.9)
                    .zIndex(2)
                    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: page.barsHidden)
                if let entry = page.resumeEntry, clamped > 0.9, reader == nil, page.failure == nil {
                    resumePill(entry)
                        .frame(maxWidth: .infinity)
                        .offset(y: (hasDrawer ? top - 60 : height - safe.bottom - 62) - 52)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
                if let manifest = page.extensionPrompt.first, clamped > 0.9, reader == nil {
                    extensionPromptCard(manifest)
                        .padding(.horizontal, 12)
                        .padding(.top, safe.top + 56)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let toast {
                    ModulaInlineToast(text: toast)
                        .padding(.top, safe.top + 12)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .frame(width: proxy.size.width, height: height, alignment: .top)
            // Pull-down-to-dismiss tracks the finger: the whole browser slides and shrinks a little.
            .offset(y: pullOffset)
            .scaleEffect(1 - min(pullOffset / 3000, 0.06), anchor: .top)
            .ignoresSafeArea()
            .onAppear { open(); page.notePresented(); ModulaBrowserWarmup.warm() }
            .task {
                // Hidden unless the server advertises browser extensions.
                await ModulaBrowserExtensions.shared.probeIfNeeded(client: app.client)
                page.applyContentPolicies(for: page.url)
            }
            .onChange(of: Int(layout.compactTop)) { _, value in
                page.setBottomInset(hasDrawer ? max(0, height - CGFloat(value) - safe.bottom + 8) : 64)
            }
        }
        .opacity(reduceMotion ? fade : 1)
        .task {
            await checkSafety()
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--debug-browser-reader") {
                try? await Task.sleep(for: .seconds(4))
                await toggleReader()
            }
            #endif
        }
        .background { browserShortcuts }
        // "Always use Reader on <site>": open Reader once a page from that site finishes loading.
        .onChange(of: page.isLoading) { _, loading in
            guard !loading, reader == nil, !readerLoading, page.failure == nil,
                  ModulaReaderAutoDomains.contains(page.domain) else { return }
            Task { await toggleReader() }
        }

        .sheet(isPresented: $showExtensions, onDismiss: { page.applyContentPolicies(for: page.url, force: true) }) {
            Group {
                // Shared-sheet step 4a: the Extensions list is scrollable,
                // so .form ([.medium, .large]) is the honest sizing — the
                // same detents, now owned by ModulaSheet.
                ModulaSheet(sizing: .form, contentScrolls: true) {
                    ModulaBrowserExtensionsView(currentHost: page.url.host)
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showQR) {
            Group {
                // Shared-sheet step 4a: the QR code + title + URL + Share
                // button measure ~470 pt — over half height — so .card
                // (capped at .medium) would clip the Share button.
                // .content() hugs the measured height instead.
                ModulaSheet(sizing: .content()) {
                    ModulaBrowserQRSheet(url: page.url, title: page.title)
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showAddress) {
            Group {
                // Shared-sheet step 4a: the address field + history matches
                // hug their content. The sheet's own NavigationStack made it
                // greedy (measured height == given height), so the stack is
                // gone: ModulaSheet owns the header + close button now.
                ModulaSheet(sizing: .content(), title: "Address") {
                    ModulaBrowserAddressSheet(url: page.url, title: page.title) { url in
                        reader = nil
                        page.webView.load(URLRequest(url: url))
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showHistory) {
            Group {
                // Shared-sheet step 4a: the History list is scrollable, so
                // .form ([.medium, .large]) is the honest sizing — the same
                // detents, now owned by ModulaSheet.
                ModulaSheet(sizing: .form, contentScrolls: true) {
                    ModulaBrowserHistoryView { url in
                        showHistory = false
                        reader = nil
                        page.webView.load(URLRequest(url: url))
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showModulaShare) {
            Group {
                // Shared-sheet step 3 (F1): ModulaShareSheet no longer sets its
                // own detents, so this non-central host owns the sizing —
                // Measured content, like the central path.
                ModulaSheet(sizing: .content()) {
                    ModulaShareSheet(payload: .webLink(page.url, title: page.title))
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog("Report this link", isPresented: $showReport, titleVisibility: .visible) {
            Button("Spam") { Task { await report("spam", details: nil) } }
            Button("Scam or phishing") { Task { await report("other", details: "Scam or phishing") } }
            Button("Malware") { Task { await report("other", details: "Malware") } }
            Button("Harmful or illegal") { Task { await report("illegal-content", details: nil) } }
            Button("Privacy violation") { Task { await report("privacy", details: nil) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(page.domain)
        }
        .accessibilityIdentifier("browser")
        .accessibilityAction(.escape) { close() }
        .onDisappear { page.tearDown() }
    }

    // MARK: Layout & transition

    private func layout(height: CGFloat) -> BrowserDrawerLayout {
        guard hasDrawer else { return BrowserDrawerLayout(height: height, startY: height * 0.35, compactTop: height) }
        let clamped = min(max(progress, 0), 1)
        let compact = max(drawerHeight - mediaHeight * (1 - clamped), 150)
        let origin = source?.originFrame?.minY ?? height * 0.5
        return BrowserDrawerLayout(height: height, startY: min(max(origin, 60), height - compact), compactTop: height - compact)
    }

    private func open() {
        guard !opened else { return }
        opened = true
        if !morphEnabled {
            progress = 1
            withAnimation(.easeOut(duration: 0.25)) { fade = 1 }
            return
        }
        // Let the drawer measure itself for one frame so it starts exactly over the post.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            settle(to: 1)
        }
    }

    /// "Resume reading · 40%": glass pill; tap to jump back, ✕ (or scrolling) to dismiss.
    private func resumePill(_ entry: ModulaBrowserReadingPosition.Entry) -> some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { page.resumeReading(animated: !reduceMotion) }
            } label: {
                Label("Resume reading · \(Int((entry.fraction * 100).rounded()))%", systemImage: "arrow.down.to.line")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("browser.resume")
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { page.resumeEntry = nil }
            } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss resume reading")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .modulaGlass(in: Capsule(), interactive: true)
        .task(id: entry.page) {
            // Not a nag: it goes away on its own.
            try? await Task.sleep(for: .seconds(8))
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { page.resumeEntry = nil }
        }
    }

    private func close() {
        page.saveReadingPosition()
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.2)) { fade = 0 } completion: { onClose() }
        } else {
            page.webView.stopLoading()
            settle(to: 0)
        }
    }

    /// Interruptible spring: a new drag simply takes over `progress` mid-flight.
    private func settle(to target: CGFloat, velocity: CGFloat = 0) {
        beginMorph {
            withAnimation(.spring(response: 0.46, dampingFraction: 0.84)) {
                progress = target
            } completion: {
                guard dragStart == nil else { return }
                morphActive = false
                if target == 0 {
                    onClose()
                } else {
                    HapticEngine.shared.play(.lightImpact)
                }
            }
        }
    }

    /// Glass morph: no snapshot, no cover — the morph runs over the live WKWebView
    /// (see the veil in `body`), so first paint shows through it. Synchronous:
    /// the old warp waited for `takeSnapshot` before starting the spring, which
    /// put a snapshot round-trip on the entrance path.
    private func beginMorph(_ then: @escaping () -> Void) {
        guard morphEnabled else { then(); return }
        morphActive = true
        then()
    }

    private func rubberBand(_ distance: CGFloat, limit: CGFloat) -> CGFloat {
        limit * (1 - 1 / (distance / limit * 0.55 + 1))
    }

    private func drawerDrag(_ layout: BrowserDrawerLayout) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                if dragStart == nil {
                    dragStart = progress
                    if !morphActive { beginMorph {} }
                }
                var next = (dragStart ?? 1) + value.translation.height / layout.span
                if next > 1 { next = 1 + rubberBand((next - 1) * layout.span, limit: 80) / layout.span }
                if next < 0 { next = -rubberBand(-next * layout.span, limit: 60) / layout.span }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    progress = next
                }
                // Detent haptic when crossing between "post" and "page".
                let side = next > 0.5
                if side != openSide {
                    openSide = side
                    HapticEngine.shared.play(.dragThreshold)
                }
            }
            .onEnded { value in
                let projected = (dragStart ?? 1) + value.predictedEndTranslation.height / layout.span
                dragStart = nil
                settle(to: projected < 0.42 ? 0 : 1, velocity: value.velocity.height)
            }
    }

    // MARK: Page card

    private func pageCard<Content: View>(rect: CGRect, fullSize: CGSize, top: CGFloat, progress p: CGFloat, safeTop: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        cardFrame(rect: rect, fullSize: fullSize, progress: p) {
            ZStack(alignment: .top) {
                Color(uiColor: .systemBackground)
                content()
                if let reader {
                    ModulaReaderView(article: reader, scale: page.zoom, bottomInset: fullSize.height - top, domain: page.domain, pageURL: page.url,
                                     tweaks: ModulaBrowserExtensions.shared.readerTweaks(for: page.url)) { self.reader = nil }
                        .modifier(ModulaKeepAwake(key: ModulaKeepAwake.readerKey))
                        .transition(.opacity)
                }
                if let failure = page.failure {
                    ContentUnavailableView {
                        Label("Couldn’t open this page", systemImage: "exclamationmark.triangle")
                    } description: { Text(failure) } actions: {
                        Button("Try again") { page.reload() }
                    }
                    .background(Color(uiColor: .systemBackground))
                }
                if let safety, safety.level == .blocked, !safetyBypassed {
                    blockedInterstitial(safety)
                }
                VStack(spacing: 0) {
                    progressBar
                    pullHandle
                }
                .padding(.top, safeTop)
            }
        }
    }

    /// The card frame the live page and the morph veil share, so the veil tracks
    /// the page exactly through the morph (same clip, opacity). The content is
    /// laid out full-size and clipped to the morph rect, so the page grows out
    /// of the tapped link instead of unrolling from the post's top edge.
    private func cardFrame<Content: View>(rect: CGRect, fullSize: CGSize, progress p: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        ZStack(alignment: .topLeading) {
            content()
                .frame(width: fullSize.width, height: fullSize.height)
        }
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
        .position(x: rect.midX, y: rect.midY)
        .opacity(Double(min(1, 0.25 + p * 1.6)))
    }

    /// The card grows out of the tapped link; no link (debug hook, notification)
    /// falls back to the post frame, and no origin at all means no morph — the
    /// card starts at its open rect and only fades in.
    private func morphStartRect(endRect: CGRect) -> CGRect {
        #if DEBUG
        if let debug = DebugSettingsHarness.browserLinkFrame { return debug }
        #endif
        if let link = source?.linkFrame, link.width > 0, link.height > 0 { return link }
        if let origin = source?.originFrame, origin.width > 0, origin.height > 0 { return origin }
        return endRect
    }

    /// Translucent glass over the live page during the morph. Direct `Glass.clear`
    /// — NOT `modulaGlass`: its opaque fallbacks (Reduce Transparency, Low Power /
    /// thermal "lighter") would re-introduce the blank cover this morph removes.
    /// On iOS < 26 there is no glass to show; the rect morph still runs.
    private func morphVeil(rect: CGRect, fullSize: CGSize, progress p: CGFloat) -> some View {
        cardFrame(rect: rect, fullSize: fullSize, progress: p) {
            if #available(iOS 26.0, *) {
                Color.clear
                    .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
                    .opacity(ModulaBrowserMorph.veilOpacity(progress: p))
            } else {
                Color.clear
            }
        }
    }

    /// The morph runs only when the effect gate allows motion, transparency is
    /// on, and glass isn't thinned to opaque. DEBUG `--debug-browser-no-morph`
    /// forces the plain entrance (same-binary no-animation baseline for timing).
    private var morphEnabled: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--debug-browser-no-morph") { return false }
        #endif
        return ModulaBrowserMorph.shouldMorph(
            calm: ModulaEffectGate.reduceMotion(reduceMotion),
            reduceTransparency: reduceTransparency,
            lighterGlass: ModulaGlassSettings.shared.lighter
        )
    }

    private var progressBar: some View {
        ModulaBrowserProgressBar(progress: page.progress, isLoading: page.isLoading)
    }

    /// Pull down from the top edge to dismiss (the page keeps its own scroll).
    private var pullHandle: some View {
        Color.clear
            .frame(height: 28)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        guard !reduceMotion else { return }
                        var t = Transaction(); t.disablesAnimations = true
                        withTransaction(t) { pullOffset = max(0, value.translation.height) }
                    }
                    .onEnded { value in
                        if value.translation.height > 120 || value.predictedEndTranslation.height > 300 {
                            HapticEngine.shared.play(.navigation)
                            if reduceMotion {
                                close()
                            } else {
                                withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) { pullOffset = 1400 } completion: { onClose() }
                            }
                        } else {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { pullOffset = 0 }
                        }
                    }
            )
            .accessibilityHidden(true)
    }

    private func blockedInterstitial(_ verdict: ModulaLinkSafety) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 52))
                .foregroundStyle(.red)
                .symbolEffect(.pulse, isActive: !ModulaEffectGate.reduceMotion(reduceMotion))
            Text("This site has been flagged").font(.title3.bold())
            Text("modula marked \(verdict.domain) as unsafe (\(verdict.reasons.first ?? "unsafe")). It may try to steal your information.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Go back") { close() }.buttonStyle(.modulaPrimary).tint(.red)
            Button("Continue anyway") {
                safetyBypassed = true
                page.webView.load(URLRequest(url: page.url))
            }
            .font(.footnote)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
        .accessibilityElement(children: .contain)
    }

    // MARK: Drawer (the source post)

    private func drawer(post: SocialPost, source: ModulaBrowserSource, layout: BrowserDrawerLayout, top: CGFloat, progress p: CGFloat, safeBottom: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSheetHandle(topPadding: 0, bottomPadding: 0)
                .frame(maxWidth: .infinity)
                .opacity(Double(p))
                // Once docked under the page: swipe down to a slim bar, up to expand.
                .highPriorityGesture(
                    DragGesture(minimumDistance: 10).onEnded { value in
                        guard p > 0.9 else { return }
                        let collapse = value.translation.height > 24
                        let expand = value.translation.height < -24
                        guard collapse != drawerCollapsed, collapse || expand else { return }
                        HapticEngine.shared.play(.selection)
                        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)) { drawerCollapsed = collapse }
                    },
                    including: p > 0.9 ? .all : .none
                )
            HStack(spacing: 10) {
                ModulaAvatar(initials: post.author?.initials ?? "?", url: post.author?.avatarURL, size: 38)
                VStack(alignment: .leading, spacing: 0) {
                    Text(post.author?.displayName ?? "Post").font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    if let handle = post.author?.handle {
                        Text("@\(handle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if p > 0.9 {
                    Button {
                        HapticEngine.shared.play(.selection)
                        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)) { drawerCollapsed.toggle() }
                    } label: {
                        Image(systemName: drawerCollapsed ? "chevron.up" : "chevron.down")
                            .font(.footnote.weight(.semibold))
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(drawerCollapsed ? "Expand post" : "Minimise post")
                } else {
                    ModulaWordmark(height: 16).accessibilityHidden(true)
                }
            }
            if !(drawerCollapsed && p > 0.9) {
            if let text = post.text, !text.isEmpty {
                Text(ModulaRichText.attributed(text, revealSpoilers: false)).font(.subheadline).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
            }
            // The link card folds away as the post turns into the compact sheet.
            ModulaRichLinkCard(url: initialURL, shareGate: .post(post.id))
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { mediaHeight = $0 }
                .frame(height: mediaHeight * (1 - p), alignment: .top)
                .clipped()
                .opacity(Double(1 - p))
                .allowsHitTesting(false)
                .accessibilityHidden(p > 0.5)
            PostActions(
                post: post,
                onLike: {
                    self.post?.liked.toggle()
                    self.post?.likeCount += (self.post?.liked == true) ? 1 : -1
                    source.onLike()
                },
                onComment: {
                    close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { source.onComment() }
                },
                onRepost: {
                    self.post?.reposted.toggle()
                    source.onRepost()
                },
                onSave: {
                    self.post?.saved.toggle()
                    source.onSave()
                },
                onShare: source.onShare
            )
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, safeBottom + 4)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { drawerHeight = $0 }
        .background(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 24 * p, topTrailingRadius: 24 * p, style: .continuous)
                // Glass like the app's sheets once docked; solid with Reduce Transparency.
                .fill(reduceTransparency || p < 0.5 ? AnyShapeStyle(palette.canvas) : AnyShapeStyle(.regularMaterial))
                .shadow(color: .black.opacity(0.2 * Double(p)), radius: 18, y: -4)
                // Below the post the drawer fills to the bottom edge as it opens (plus rubber-band room).
                .frame(height: drawerHeight + max(0, layout.height - top - drawerHeight + 120) * p)
        }
        .contentShape(Rectangle())
        .offset(y: top)
        .gesture(drawerDrag(layout))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("browser.post")
        .accessibilityAction(named: "Back to post") { close() }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        ModulaGlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                ModulaCloseButton(size: 46, identifier: "browser.close") { close() }
                domainPill
                ModulaGlassIconButton(
                    title: page.isLoading ? "Stop loading" : "Reload",
                    systemImage: page.isLoading ? "xmark.circle" : "arrow.clockwise",
                    size: 46
                ) {
                    page.reload()
                    HapticEngine.shared.play(.lightImpact)
                }
                .symbolEffect(.rotate, value: page.isLoading)
                // Round 30: load progress ring.
                .overlay { ModulaBrowserReloadRing(progress: page.progress, isLoading: page.isLoading) }
                // Long-press: scroll to top, or reload bypassing the cache.
                .contextMenu {
                    Button { page.scrollToTop() } label: { Label("Scroll to top", systemImage: "arrow.up.to.line") }
                    Button { page.webView.reloadFromOrigin(); HapticEngine.shared.play(.lightImpact) } label: {
                        Label("Reload from server", systemImage: "arrow.clockwise.circle")
                    }
                }
                .accessibilityIdentifier("browser.reload")
            }
        }
    }

    /// The pill's headline text: the domain, prefixed while Reader is active.
    /// Extracted from `domainPill`: inline, this ternary timed out the type-checker.
    private var domainHeadline: String {
        reader != nil ? "Reader · \(page.domain)" : page.domain
    }

    /// Back button with its long-press history list. Extracted from
    /// `domainPill`: the assembled pill timed out the type-checker.
    @ViewBuilder
    private var backNavButton: some View {
        if page.canGoBack {
            Button { page.webView.goBack() } label: {
                Image(systemName: "chevron.backward").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            // Long-press: the back list.
            .contextMenu {
                ForEach(Array(page.webView.backForwardList.backList.reversed().enumerated()), id: \.offset) { _, item in
                    Button(item.title?.isEmpty == false ? item.title! : (item.url.host ?? item.url.absoluteString)) { page.webView.go(to: item) }
                }
            }
        }
    }

    /// The address button: domain headline plus page title. Extracted
    /// from `domainPill` for the type-checker.
    @ViewBuilder
    /// The address button's label: headline over the page title. Extracted
    /// from `addressButton` for the type-checker.
    private var addressLabel: some View {
        VStack(spacing: 0) {
            Text(domainHeadline)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            if let title = page.title, !title.isEmpty, reader == nil {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .contentTransition(.opacity)
    }

    /// The address button with its accessibility actions. The label lives in
    /// `addressLabel`: the combined chain timed out the type-checker.
    @ViewBuilder
    private var addressButton: some View {
        Button {
            HapticEngine.shared.play(.selection)
            showAddress = true
        } label: {
            addressLabel
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Address, \(page.domain)")
        .accessibilityHint("Shows the full address")
        // VoiceOver rotor actions on the address element.
        .accessibilityAction(named: "Back") { if page.canGoBack { page.webView.goBack() } }
        .accessibilityAction(named: "Forward") { if page.canGoForward { page.webView.goForward() } }
        .accessibilityAction(named: "Reload") { page.reload() }
    }

    /// Forward button with its long-press history list. Extracted
    /// from `domainPill` for the type-checker.
    @ViewBuilder
    private var forwardNavButton: some View {
        if page.canGoForward {
            Button { page.webView.goForward() } label: {
                Image(systemName: "chevron.forward").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Forward")
            .contextMenu {
                ForEach(Array(page.webView.backForwardList.forwardList.enumerated()), id: \.offset) { _, item in
                    Button(item.title?.isEmpty == false ? item.title! : (item.url.host ?? item.url.absoluteString)) { page.webView.go(to: item) }
                }
            }
        }
    }

    private var domainPill: some View {
        HStack(spacing: 4) {
            backNavButton
            Image(systemName: lockSymbol)
                .font(.caption2)
                .foregroundStyle(lockColor)
                .accessibilityLabel(page.isSecure ? "Secure connection" : "Not secure")
            addressButton
            forwardNavButton
            moreMenu
        }
        .foregroundStyle(.primary)
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(height: 46)
        .modulaGlass(in: Capsule())
        // Round 30: the pill follows the swipe and a chevron shows where it will go.
        .offset(x: ModulaBrowserSwipe.rubber(pillDrag))
        .overlay(alignment: pillDrag > 0 ? .leading : .trailing) {
            if (pillDrag > 0 && page.canGoBack) || (pillDrag < 0 && page.canGoForward) {
                ModulaBrowserSwipeHint(translation: pillDrag)
                    .offset(x: pillDrag > 0 ? -22 : 22)
            }
        }
        // Swipe the address pill sideways: back / forward.
        .simultaneousGesture(
            DragGesture(minimumDistance: 24).onChanged { value in
                guard abs(value.translation.height) < 40 else { return }
                pillDrag = value.translation.width
            }
            .onEnded { value in
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { pillDrag = 0 }
                guard abs(value.translation.width) > 70, abs(value.translation.height) < 40 else { return }
                if value.translation.width > 0, page.canGoBack { page.webView.goBack() }
                else if value.translation.width < 0, page.canGoForward { page.webView.goForward() }
                else { return }
                HapticEngine.shared.play(.selection)
            }
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("browser.domain")
    }

    private var lockSymbol: String {
        if safety?.level == .blocked { return "exclamationmark.shield.fill" }
        return page.isSecure ? "lock.fill" : "exclamationmark.triangle.fill"
    }

    private var lockColor: Color {
        if safety?.level == .blocked { return .red }
        return page.isSecure ? .secondary : .orange
    }

    /// Per-site permission: "Allow <extension> on <site>?" Asked once per site; changeable in Extensions.
    private func extensionPromptCard(_ manifest: BrowserExtensionManifest) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension").font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("Allow \(manifest.name) on \(page.domain)?").font(.subheadline.weight(.semibold)).lineLimit(2)
                Text("It can change how this site looks and what it loads.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button("Not now") { page.decideExtension(manifest, allow: false); HapticEngine.shared.play(.selection) }
                .buttonStyle(.modulaSecondary)
            Button("Allow") { page.decideExtension(manifest, allow: true); HapticEngine.shared.play(.success) }
                .buttonStyle(.modulaPrimary)
        }
        .padding(12)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("browser.extension.prompt")
    }

    private func runPageAction(_ action: BrowserExtensionManifest.PageAction) {
        switch action.kind {
        case .shareToModula:
            showModulaShare = true
        case .openURL:
            guard let template = action.urlTemplate,
                  let target = ModulaBrowserExtensions.fill(template, page: page.url, title: page.title) else {
                HapticEngine.shared.play(.failure); return
            }
            reader = nil
            page.webView.load(URLRequest(url: target))
        }
        HapticEngine.shared.play(.selection)
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button { copyLink() } label: { Label("Copy link", systemImage: "link") }
                Button { showModulaShare = true } label: { Label("Share", systemImage: "square.and.arrow.up") }
                if ModulaIncomingLink.isExternalWeb(page.url) {
                    Button { UIApplication.shared.open(page.url) } label: { Label("Open in Safari", systemImage: "safari") }
                }
                Button { copyMarkdownLink() } label: { Label("Copy as Markdown", systemImage: "text.badge.plus") }
                Button { addToReadingList() } label: { Label("Add to Reading List", systemImage: "eyeglasses") }
                Button { printPage() } label: { Label("Print…", systemImage: "printer") }
                Button { savePDF() } label: { Label("Save as PDF…", systemImage: "doc.richtext") }
                Button { showQR = true } label: { Label("QR code", systemImage: "qrcode") }
                if let app = ModulaKnownApps.appName(for: page.url) {
                    Button {
                        UIApplication.shared.open(page.url, options: [.universalLinksOnly: true]) { opened in
                            if !opened { Task { @MainActor in HapticEngine.shared.play(.failure) } }
                        }
                    } label: { Label("Open in \(app)", systemImage: "arrow.up.forward.app") }
                }
            }
            Section {
                Button { Task { await toggleReader() } } label: {
                    Label(reader == nil ? "Reader" : "Exit reader", systemImage: reader == nil ? "doc.plaintext" : "doc.richtext")
                }
                Button { page.presentFind() } label: { Label("Find on page", systemImage: "text.magnifyingglass") }
                Menu {
                    Button { page.adjustZoom(+0.1) } label: { Label("Larger", systemImage: "textformat.size.larger") }
                    Button { page.adjustZoom(-0.1) } label: { Label("Smaller", systemImage: "textformat.size.smaller") }
                    Button { page.adjustZoom(nil) } label: { Label("Reset (\(Int((page.zoom * 100).rounded()))%)", systemImage: "arrow.counterclockwise") }
                } label: { Label("Text size", systemImage: "textformat.size") }
                Toggle(isOn: Binding(get: { page.desktopSite }, set: { page.setDesktopSite($0) })) {
                    Label("Desktop site", systemImage: "desktopcomputer")
                }
                Toggle(isOn: Binding(
                    get: { ModulaPreferences.bool("settings.links.blockTrackers", true) },
                    set: { page.setTrackerBlocking($0); HapticEngine.shared.play(.selection) }
                )) {
                    Label("Block trackers", systemImage: "hand.raised")
                }
            }
            if ModulaBrowserExtensions.shared.enabled {
                Section("Extensions") {
                    ForEach(ModulaBrowserExtensions.shared.pageActions(for: page.url)) { action in
                        Button { runPageAction(action) } label: {
                            Label(action.title, systemImage: ModulaSystemSymbol.validated(action.symbol, fallback: "puzzlepiece.extension"))
                        }
                    }
                    Button { showExtensions = true } label: { Label("Extensions…", systemImage: "puzzlepiece.extension") }
                }
            }
            Section {
                if source != nil {
                    Button { toggleSavePost() } label: {
                        Label(post?.saved == true ? "Remove from saved" : "Save post", systemImage: post?.saved == true ? "bookmark.slash" : "bookmark")
                    }
                }
                Button { showHistory = true } label: { Label("History", systemImage: "clock.arrow.circlepath") }
                // External only: reporting modula's own reserved flow
                // would send its full address, token query included.
                if ModulaIncomingLink.isExternalWeb(page.url) {
                    Button(role: .destructive) { showReport = true } label: { Label("Report link", systemImage: "exclamationmark.bubble") }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .frame(width: 36, height: 46)
                .contentShape(Rectangle())
        }
        // Neutral icons (black/white); only "Report link" keeps the destructive red.
        .tint(.primary)
        .accessibilityLabel("More")
        .accessibilityIdentifier("browser.menu")
    }

    /// Chat-opened links: who shared it and in which chat. Tap closes back to the chat.
    private func chatContextCard(_ chat: ModulaChatLinkContext) -> some View {
        Button {
            HapticEngine.shared.play(.navigation)
            close()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(chat.senderName.map { "Shared by \($0)" } ?? "Shared in a chat")
                        .font(.footnote.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let title = chat.chatTitle, !title.isEmpty, title != chat.senderName {
                        Text(title).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Text("Back to chat").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .modulaGlass(in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityIdentifier("browser.chatContext")
    }

    // MARK: Actions

    private func show(_ message: String) {
        ModulaToastCenter.shared.show(message, symbol: "checkmark.circle")
    }

    private func copyMarkdownLink() {
        let title = (page.title?.isEmpty == false ? page.title! : page.domain).replacingOccurrences(of: "]", with: "\\]")
        UIPasteboard.general.string = "[\(title)](\(page.url.absoluteString))"
        HapticEngine.shared.play(.success)
        show("Markdown link copied")
    }

    /// Safari Reading List (on-device; no Modula server involved).
    private func addToReadingList() {
        guard SSReadingList.supportsURL(page.url), let list = SSReadingList.default() else {
            show("Can't add this page to Reading List")
            return
        }
        do {
            try list.addItem(with: page.url, title: page.title, previewText: nil)
            HapticEngine.shared.play(.success)
            show("Added to Reading List")
        } catch {
            HapticEngine.shared.play(.failure)
            show("Couldn't add to Reading List")
        }
    }

    /// Renders the whole page (not just the visible part) to a PDF in tmp and opens the share sheet
    /// (Save to Files, AirDrop, Mail…). Nothing is uploaded.
    private func savePDF() {
        show("Making PDF…")
        let name = (page.title?.isEmpty == false ? page.title! : page.domain)
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            .prefix(80)
        page.webView.createPDF { result in
            Task { @MainActor in
                switch result {
                case .success(let data):
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name.isEmpty ? "Page" : String(name)).pdf")
                    do {
                        try data.write(to: url, options: .atomic)
                        HapticEngine.shared.play(.success)
                        PostSharing.presentSystemSheet(items: [url])
                    } catch {
                        show("Couldn’t save PDF")
                    }
                case .failure:
                    HapticEngine.shared.play(.failure)
                    show("Couldn’t make a PDF of this page")
                }
            }
        }
    }

    private func printPage() {
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = page.title ?? page.domain
        let printer = UIPrintInteractionController.shared
        printer.printInfo = info
        printer.printFormatter = page.webView.viewPrintFormatter()
        _ = printer.present(animated: true, completionHandler: nil)
    }

    /// Hardware keyboard, from the one registry (find 247): ⌘W close,
    /// ⌘R reload, ⌘[ / ⌘] back/forward, ⌘L address, ⌘F find, ⇧⌘R
    /// reader. This view's onAppear registers the browser claim on
    /// ⌘F and its onDisappear removes it; modal presentation over a
    /// chat is a hardware-keyboard check, not proven here.
    private var browserShortcuts: some View {
        Group {
            Button(ModulaShortcutRegistry.browserClose.title) { close() }.modulaShortcut(ModulaShortcutRegistry.browserClose)
            Button(ModulaShortcutRegistry.browserReload.title) { page.reload() }.modulaShortcut(ModulaShortcutRegistry.browserReload)
            Button(ModulaShortcutRegistry.browserBack.title) { if page.canGoBack { page.webView.goBack() } }.modulaShortcut(ModulaShortcutRegistry.browserBack)
            Button(ModulaShortcutRegistry.browserForward.title) { if page.canGoForward { page.webView.goForward() } }.modulaShortcut(ModulaShortcutRegistry.browserForward)
            Button(ModulaShortcutRegistry.browserAddress.title) { showAddress = true }.modulaShortcut(ModulaShortcutRegistry.browserAddress)
            Button(ModulaShortcutRegistry.browserFind.title) { page.presentFind() }.modulaShortcut(ModulaShortcutRegistry.browserFind)
            Button(ModulaShortcutRegistry.browserReader.title) { Task { await toggleReader() } }.modulaShortcut(ModulaShortcutRegistry.browserReader)
        }
        .modulaKeyboardContext(.browser)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func copyLink() {
        UIPasteboard.general.url = page.url
        HapticEngine.shared.play(.success)
        show("Link copied")
    }

    private func toggleSavePost() {
        guard let source else { return }
        post?.saved.toggle()
        source.onSave()
        HapticEngine.shared.play(.success)
        show(post?.saved == true ? "Saved to your modula saved items" : "Removed from saved")
    }

    private func toggleReader() async {
        if reader != nil {
            withAnimation(.easeInOut(duration: 0.2)) { reader = nil }
            return
        }
        readerLoading = true
        defer { readerLoading = false }
        if let article = await page.extractReader() {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { reader = article }
            HapticEngine.shared.play(.selection)
        } else {
            show("Reader isn’t available for this page")
        }
    }

    private func checkSafety() async {
        // External web pages only (see ModulaLinkSafety.verdict): a
        // reserved flow this browser still loads -- a reset or
        // verification page -- is never duplicated into a link-safety
        // request URL, token query and all. The not-secure note below
        // still applies to any plain-http page.
        if let verdict = await ModulaLinkSafety.verdict(for: initialURL, fallbackDomain: page.domain, fetch: { path in
            try? await app.client.authenticatedJSON("GET", path: path)
        }) {
            safety = verdict
            if verdict.level == .blocked {
                page.webView.stopLoading()
                HapticEngine.shared.play(.failure)
            }
        }
        if initialURL.scheme?.lowercased() == "http", safety?.level != .blocked {
            show("Not secure: this site doesn’t use encryption")
        }
    }

    private func report(_ category: String, details: String?) async {
        guard ModulaIncomingLink.isExternalWeb(page.url) else { return }
        var body: [String: JSONValue] = [
            "targetType": .string("other"),
            "targetId": .string(String(page.url.absoluteString.prefix(500))),
            "category": .string(category)
        ]
        body["details"] = .string([details, "Link: \(page.url.absoluteString)"].compactMap { $0 }.joined(separator: " — "))
        do {
            let _: JSONValue = try await app.client.authenticatedJSON("POST", path: "/v1/reports", body: .object(body))
            HapticEngine.shared.play(.success)
            show("Thanks, we’ll review this link")
        } catch {
            HapticEngine.shared.play(.failure)
            show("Couldn’t send report. Sign in and try again.")
        }
    }
}


// MARK: - Safety, reader, history

struct ModulaLinkSafety: Equatable {
    enum Level: String { case ok, warning, blocked }
    var level: Level
    var reasons: [String]
    var domain: String

    /// Central guard, and the test seam, for every link-safety check
    /// (the browser on open and the speculative preload): only an
    /// external web link is ever checked. A modula route, an
    /// unavailable modula address or a reserved flow never reaches
    /// the fetcher, so a reset, verification or OAuth token is never
    /// duplicated into a GET /v1/link-safety request URL, with its
    /// log exposure -- whatever the call site did. The request path
    /// is built here, after the guard, for the same reason.
    @MainActor
    static func verdict(for url: URL, fallbackDomain: String,
                        fetch: @MainActor (String) async -> JSONValue?) async -> ModulaLinkSafety? {
        guard ModulaIncomingLink.isExternalWeb(url) else { return nil }
        let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        guard let value = await fetch("/v1/link-safety?url=\(encoded)") else { return nil }
        return ModulaLinkSafety(
            level: Level(rawValue: value["level"]?.string ?? "ok") ?? .ok,
            reasons: value["reasons"]?.array?.compactMap(\.string) ?? [],
            domain: value["domain"]?.string ?? fallbackDomain
        )
    }
}

struct ModulaReaderArticle: Equatable {
    enum Block: Hashable {
        case heading(String), paragraph(String), quote(String), listItem(String), image(URL)
    }
    var title: String
    var byline: String?
    var siteName: String?
    var blocks: [Block]
}

/// Reader: native typography, persisted theme / font / size, reading time, neutral colours.
private struct ModulaReaderView: View {
    let article: ModulaReaderArticle
    let scale: CGFloat
    let bottomInset: CGFloat
    var domain: String = ""
    /// Find 470: only to key the exact return point (hashed, retention-gated).
    var pageURL: URL? = nil
    /// Reader tweaks from an active browser extension (font, hide images); user settings otherwise.
    var tweaks: BrowserExtensionManifest.ReaderTweaks? = nil
    var onClose: () -> Void
    @State private var autoReader = false
    @ScaledMetric private var bodySize: CGFloat = 19
    @AppStorage("browser.reader.theme") private var themeRaw = ReaderTheme.auto.rawValue
    @AppStorage("browser.reader.font") private var fontRaw = ReaderFont.serif.rawValue
    @AppStorage("browser.reader.size") private var sizeStep = 0.0
    @AppStorage(ModulaReadingViewStore.spacingKey) private var lineSpacing = 0.42
    @AppStorage("browser.reader.speechRate") private var speechRate = 1.0
    @State private var namedViews = ModulaReadingViewStore.load()
    @State private var namingView = false
    @State private var viewName = ""
    @State private var readerScroll = ScrollPosition()
    @AppStorage(ModulaBrowserRetention.defaultsKey) private var keepBrowsingData = false
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: Double = 0
    @State private var speaker = ModulaReaderSpeaker()
    /// Reader › Translate: Apple's on-device translation sheet over the article text.
    @State private var translating = false

    /// Plain text of the article (title, then blocks), for Listen / Copy / Share.
    private var plainText: String {
        var parts = [article.title]
        for block in article.blocks {
            switch block {
            case .heading(let t), .paragraph(let t), .quote(let t): parts.append(t)
            case .listItem(let t): parts.append("• " + t)
            case .image: break
            }
        }
        return parts.joined(separator: "\n\n")
    }

    /// Find 470: title (-1) then each text block, so the spoken word can be
    /// highlighted where it actually is. On-device speech only.
    private var speechSegments: [(block: Int, text: String)] {
        var segments: [(Int, String)] = [(-1, article.title)]
        for (index, block) in article.blocks.enumerated() {
            switch block {
            case .heading(let t), .paragraph(let t), .quote(let t), .listItem(let t):
                if !t.isEmpty { segments.append((index, t)) }
            case .image: break
            }
        }
        return segments
    }

    private func readerText(_ text: String, block: Int) -> Text {
        Text(speaker.spokenBlock == block
             ? ModulaSpokenHighlight.attributed(text, range: speaker.spokenRange)
             : AttributedString(text))
    }

    enum ReaderTheme: String, CaseIterable, Identifiable {
        case auto, paper, gray, night
        var id: String { rawValue }
        var title: String {
            switch self { case .auto: "Auto"; case .paper: "Paper"; case .gray: "Gray"; case .night: "Night" }
        }
        /// Neutral backgrounds only (no tinted sepia): off-white, light gray, near-black.
        func background(_ scheme: ColorScheme) -> Color {
            switch self {
            case .auto: Color(uiColor: .systemBackground)
            case .paper: Color(white: 0.975)
            case .gray: Color(white: 0.90)
            case .night: Color(white: 0.07)
            }
        }
        var scheme: ColorScheme? {
            switch self { case .auto: nil; case .paper, .gray: .light; case .night: .dark }
        }
    }

    enum ReaderFont: String, CaseIterable, Identifiable {
        case serif, sans, rounded
        var id: String { rawValue }
        var title: String { switch self { case .serif: "Serif"; case .sans: "Sans"; case .rounded: "Rounded" } }
        var design: Font.Design { switch self { case .serif: .serif; case .sans: .default; case .rounded: .rounded } }
    }

    private var theme: ReaderTheme { ReaderTheme(rawValue: themeRaw) ?? .auto }
    private var design: Font.Design { (ReaderFont(rawValue: tweaks?.font ?? fontRaw) ?? ReaderFont(rawValue: fontRaw) ?? .serif).design }
    /// Reader size: its own steps (−3…+5, ~8% each) on top of Dynamic Type and the site's text size.
    private var size: CGFloat { bodySize * scale * (1 + CGFloat(sizeStep) * 0.08) }

    private var wordCount: Int {
        article.blocks.reduce(0) { total, block in
            switch block {
            case .heading(let t), .paragraph(let t), .quote(let t), .listItem(let t):
                total + t.split(whereSeparator: { $0.isWhitespace }).count
            case .image: total
            }
        }
    }
    private var readingMinutes: Int { max(1, Int((Double(wordCount) / 230).rounded())) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: size * 0.85) {
                header
                ForEach(Array(article.blocks.enumerated()), id: \.offset) { index, block in
                    blockView(block, index: index)
                }
                Text("End of article")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
            }
            .textSelection(.enabled)
            .padding(.horizontal, 24)
            .padding(.top, 72)
            .padding(.bottom, bottomInset + 40)
            .frame(maxWidth: 660, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onScrollGeometryChange(for: Double.self) { geo in
            let range = max(geo.contentSize.height - geo.containerSize.height, 1)
            let fraction = Double(min(max((geo.contentOffset.y + geo.contentInsets.top) / range, 0), 1))
            return (fraction * 50).rounded() / 50
        } action: { _, value in
            progress = value
        }
        .overlay(alignment: .top) { readerChrome }
        .background(theme.background(systemScheme).ignoresSafeArea())
        .foregroundStyle(.primary)
        .tint(.primary)
        .environment(\.colorScheme, theme.scheme ?? systemScheme)
        .scrollPosition($readerScroll)
        .onDisappear {
            speaker.stop()
            // Exact return: the point itself, not a fraction or a block.
            if let pageURL, let y = readerScroll.point?.y {
                ModulaReaderExactPosition.save(Double(y), for: pageURL)
            }
        }
        .onAppear {
            autoReader = ModulaReaderAutoDomains.contains(domain)
            if let pageURL, let y = ModulaReaderExactPosition.offset(for: pageURL), y > 0 {
                readerScroll.scrollTo(point: CGPoint(x: 0, y: y))
            }
        }
        .alert("Save reading view", isPresented: $namingView) {
            TextField("Name", text: $viewName)
            Button("Save") {
                if let name = ModulaReadingViewStore.cleanedName(viewName) {
                    ModulaReadingViewStore.save(.init(name: name, theme: themeRaw, font: fontRaw,
                                                       sizeStep: sizeStep, lineSpacing: lineSpacing))
                    namedViews = ModulaReadingViewStore.load()
                }
                viewName = ""
            }
            Button("Cancel", role: .cancel) { viewName = "" }
        } message: {
            Text("Theme, font, size and line spacing, under your name for it. Saving over a name replaces that view. It names no site.")
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: themeRaw)
        .accessibilityIdentifier("browser.reader")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let site = article.siteName, !site.isEmpty {
                Text(site.uppercased())
                    .font(.caption.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
            }
            readerText(article.title, block: -1)
                .font(.system(size: size * 1.55, weight: .bold, design: design))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if let byline = article.byline, !byline.isEmpty {
                    Text(byline).fixedSize(horizontal: false, vertical: true)
                    Text("·")
                }
                Text("\(readingMinutes) min read")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1).padding(.top, 6)
        }
    }

    @ViewBuilder
    private func blockView(_ block: ModulaReaderArticle.Block, index: Int) -> some View {
        switch block {
        case .heading(let text):
            readerText(text, block: index)
                .font(.system(size: size * 1.2, weight: .semibold, design: design))
                .padding(.top, size * 0.5)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            readerText(text, block: index)
                .font(.system(size: size, design: design))
                .lineSpacing(size * CGFloat(lineSpacing))
                .foregroundStyle(Color.primary.opacity(0.9))
        case .quote(let text):
            readerText(text, block: index)
                .font(.system(size: size * 1.05, design: design))
                .italic()
                .lineSpacing(size * CGFloat(lineSpacing))
                .foregroundStyle(.secondary)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Capsule().fill(Color.primary.opacity(0.25)).frame(width: 3) }
        case .listItem(let text):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("•").foregroundStyle(.secondary)
                readerText(text, block: index).lineSpacing(size * CGFloat(lineSpacing))
            }
            .font(.system(size: size, design: design))
        case .image(let url):
            if tweaks?.hideImages != true {
                ModulaRemoteImage(url: url, cacheKey: "reader:\(url.absoluteString)", maximumPixelSize: 1200) { phase in
                    if case .success(let image) = phase { Image(uiImage: image).resizable().scaledToFit() } else { Color.primary.opacity(0.05).frame(height: 180) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.vertical, 4)
            }
        }
    }

    /// Thin reading-progress line + an "Aa" menu (theme, font, size) and exit.
    private var readerChrome: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                Rectangle()
                    .fill(Color.primary.opacity(0.55))
                    .frame(width: proxy.size.width * progress, height: 2)
            }
            .frame(height: 2)
            HStack {
                Spacer()
                Menu {
                    Section("Text size") {
                        Button { step(-1) } label: { Label("Smaller", systemImage: "textformat.size.smaller") }
                            .disabled(sizeStep <= -3)
                        Button { step(+1) } label: { Label("Larger", systemImage: "textformat.size.larger") }
                            .disabled(sizeStep >= 5)
                        if sizeStep != 0 { Button { sizeStep = 0; HapticEngine.shared.play(.selection) } label: { Label("Default size", systemImage: "arrow.counterclockwise") } }
                    }
                    Picker("Font", selection: $fontRaw) {
                        ForEach(ReaderFont.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    Picker("Theme", selection: $themeRaw) {
                        ForEach(ReaderTheme.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    Picker("Line spacing", selection: $lineSpacing) {
                        Text("Tight").tag(0.25); Text("Standard").tag(0.42); Text("Relaxed").tag(0.65)
                    }
                    Section("Saved reading views") {
                        ForEach(namedViews) { view in
                            Button {
                                themeRaw = view.theme; fontRaw = view.font
                                sizeStep = view.sizeStep; lineSpacing = view.lineSpacing
                                HapticEngine.shared.play(.selection)
                            } label: { Label(view.name, systemImage: "book") }
                        }
                        Button { namingView = true } label: { Label("Save current view…", systemImage: "bookmark") }
                        if !namedViews.isEmpty {
                            Menu("Delete a saved view") {
                                ForEach(namedViews) { view in
                                    Button(view.name, role: .destructive) {
                                        ModulaReadingViewStore.delete(name: view.name)
                                        namedViews = ModulaReadingViewStore.load()
                                    }
                                }
                            }
                        }
                    }
                    if !domain.isEmpty {
                        if keepBrowsingData {
                            Toggle(isOn: Binding(get: { autoReader }, set: { on in
                                autoReader = on
                                ModulaReaderAutoDomains.set(on, for: domain)
                                HapticEngine.shared.play(.selection)
                            })) {
                                Label("Always use Reader on \(domain)", systemImage: "doc.plaintext")
                            }
                        } else {
                            // No dead toggle: this site cannot be remembered
                            // while browsing-data retention is off.
                            Text("Turn on Keep browsing data to always use Reader on a site")
                        }
                    }
                    Section {
                        Button { speaker.toggle(segments: speechSegments, rate: speechRate) } label: {
                            Label(speaker.speaking ? "Stop listening" : "Listen on this device", systemImage: speaker.speaking ? "stop.fill" : "headphones")
                        }
                        if speaker.speaking {
                            Button { speaker.skip(-1) } label: { Label("Previous passage", systemImage: "backward.end") }
                            Button { speaker.skip(1) } label: { Label("Next passage", systemImage: "forward.end") }
                        }
                        Picker("Listening speed", selection: $speechRate) {
                            Text("0.75×").tag(0.75); Text("1×").tag(1.0); Text("1.25×").tag(1.25); Text("1.5×").tag(1.5)
                        }
                        Button {
                            UIPasteboard.general.string = plainText
                            HapticEngine.shared.play(.success)
                            ModulaToastCenter.shared.show("Article copied", symbol: "doc.on.doc")
                        } label: { Label("Copy article text", systemImage: "doc.on.doc") }
                        ShareLink(item: plainText) { Label("Share article text", systemImage: "square.and.arrow.up") }
                        Button {
                            translating = true
                            HapticEngine.shared.play(.selection)
                        } label: { Label("Translate", systemImage: "translate") }
                    }
                    Divider()
                    Button { onClose() } label: { Label("Exit reader", systemImage: "doc.richtext") }
                } label: {
                    Image(systemName: "textformat.size")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .modulaGlass(in: Circle())
                }
                .translationPresentation(isPresented: $translating, text: String(plainText.prefix(20_000)))
                .tint(.primary)
                .accessibilityLabel("Reader settings")
                .accessibilityIdentifier("browser.reader.settings")
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
        }
        .padding(.top, 56)
    }

    private func step(_ delta: Double) {
        sizeStep = min(max(sizeStep + delta, -3), 5)
        HapticEngine.shared.play(.selection)
    }
}

/// Local history of pages opened in the in-app browser (never synced or sent anywhere).
/// Saved only while Settings, Links, Keep browsing data is on; while it is
/// off, reads return nothing and writes save nothing, even if stale data
/// from an older build has not been wiped yet.
enum ModulaBrowserHistory {
    struct Entry: Codable, Hashable, Identifiable {
        var url: URL
        var title: String?
        var visitedAt: Date
        var id: String { url.absoluteString }
        /// Page title, else host, else the full address.
        var displayTitle: String { title?.isEmpty == false ? title! : (url.host ?? url.absoluteString) }
    }

    /// Round 55: History grouped by day for the History sheet.
    struct DaySection: Identifiable {
        let title: String
        let entries: [Entry]
        var id: String { title }
    }

    private static let key = "browser.history.v1"
    /// Round 55: decoded once per launch on the main actor (every page load and both history sheets
    /// used to re-decode up to 150 entries of JSON).
    @MainActor private static var cached: [Entry]?

    @MainActor static func load() -> [Entry] {
        guard ModulaBrowserRetention.isEnabled() else { cached = []; return [] }
        if let cached { return cached }
        let decoded = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
        // History is external web pages only. Drop (and rewrite away)
        // any modula or reserved address an older build recorded --
        // a reserved one may carry a token in its query.
        let external = decoded.filter { ModulaIncomingLink.isExternalWeb($0.url) }
        cached = external
        if external.count != decoded.count { store(external) }
        return external
    }

    @MainActor private static func store(_ items: [Entry]) {
        guard ModulaBrowserRetention.isEnabled() else {
            cached = []
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        cached = items
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: key) }
    }

    @MainActor static func record(_ url: URL, title: String?) {
        // Never a modula route, an unavailable modula address or a
        // reserved flow: a tapped reset or verification link must not
        // persist its full address, token query included, in history.
        guard ModulaBrowserRetention.isEnabled(),
              ModulaIncomingLink.isExternalWeb(url) else { return }
        var items = load().filter { $0.url != url }
        items.insert(Entry(url: url, title: title, visitedAt: .now), at: 0)
        store(Array(items.prefix(150)))
    }

    @MainActor static func clear() {
        cached = []
        UserDefaults.standard.removeObject(forKey: key)
        // Clearing history also forgets where you stopped reading.
        ModulaBrowserReadingPosition.clearAll()
    }

    @MainActor static func remove(_ ids: Set<String>) {
        store(load().filter { !ids.contains($0.id) })
    }

    /// Round 55: "Clear Last Hour" / "Clear Today" — drops visits at or after `date`.
    @MainActor static func remove(since date: Date) {
        store(load().filter { $0.visitedAt < date })
    }

    /// Today / Yesterday / Earlier, newest first, empty groups dropped.
    static func sections(_ entries: [Entry], now: Date = .now, calendar: Calendar = .current) -> [DaySection] {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        var todays: [Entry] = [], yesterdays: [Entry] = [], earlier: [Entry] = []
        for entry in entries {
            if entry.visitedAt >= today { todays.append(entry) }
            else if entry.visitedAt >= yesterday { yesterdays.append(entry) }
            else { earlier.append(entry) }
        }
        return [DaySection(title: "Today", entries: todays), DaySection(title: "Yesterday", entries: yesterdays), DaySection(title: "Earlier", entries: earlier)]
            .filter { !$0.entries.isEmpty }
    }
}

private struct ModulaBrowserHistoryView: View {
    var onOpen: (URL) -> Void
    @State private var entries = ModulaBrowserHistory.load()
    @State private var query = ""
    @State private var confirmsClear = false
    @State private var shareItem: ShareSheetItem?
    @AppStorage(ModulaBrowserRetention.defaultsKey) private var keepBrowsingData = false
    @Environment(\.dismiss) private var dismiss

    /// Search by title or address (local only).
    private var shown: [ModulaBrowserHistory.Entry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return entries }
        return entries.filter { ($0.title ?? "").localizedCaseInsensitiveContains(q) || $0.url.absoluteString.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                if entries.isEmpty {
                    ContentUnavailableView("No history yet", systemImage: "clock", description: Text(keepBrowsingData ? "Pages you open in modula stay on this device only." : "Keep browsing data is off, so modula does not save your history."))
                } else if shown.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
                ForEach(ModulaBrowserHistory.sections(shown)) { section in
                    Section(section.title) {
                        ForEach(section.entries) { entry in historyRow(entry) }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search history")
            .modulaShareSheet(item: $shareItem)
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Clear", role: .destructive) { confirmsClear = true }
                        .disabled(entries.isEmpty)
                }
            }
            .confirmationDialog("Clear history", isPresented: $confirmsClear, titleVisibility: .visible) {
                Button("Clear Last Hour", role: .destructive) { clear(since: Date().addingTimeInterval(-3_600)) }
                Button("Clear Today", role: .destructive) { clear(since: Calendar.current.startOfDay(for: .now)) }
                Button("Clear All History", role: .destructive) {
                    ModulaBrowserHistory.clear()
                    entries = []
                    HapticEngine.shared.play(.success)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("History stays on this device only.")
            }
        }
    }

    private func clear(since date: Date) {
        ModulaBrowserHistory.remove(since: date)
        entries = ModulaBrowserHistory.load()
        HapticEngine.shared.play(.success)
    }

    private func historyRow(_ entry: ModulaBrowserHistory.Entry) -> some View {
        Button { onOpen(entry.url) } label: {
            ModulaLinkRow(
                title: entry.displayTitle,
                subtitle: "\(entry.url.host ?? "") · \(entry.visitedAt.formatted(.relative(presentation: .named)))"
            )
        }
        .foregroundStyle(.primary)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                ModulaBrowserHistory.remove([entry.id])
                entries.removeAll { $0.id == entry.id }
                HapticEngine.shared.play(.selection)
            } label: { Label("Delete", systemImage: "trash") }
            .tint(ModulaSwipeTint.red.color)
        }
        .contextMenu {
            Button { UIPasteboard.general.url = entry.url } label: { Label("Copy link", systemImage: "link") }
            Button {
                shareItem = ShareSheetItem(.webLink(entry.url, title: entry.displayTitle))
            } label: { Label("Share", systemImage: "square.and.arrow.up") }
        }
    }
}

// MARK: - Rich link card (Greenfield unfurl)

struct ModulaRichLinkCard: View {
    let url: URL
    var compact = false
    /// A link inside a post inherits that post's audience.
    var shareGate: ShareGate = .established
    @State private var shareItem: ShareSheetItem?
    @State private var preview: ModulaLinkPreviewData?
    @State private var loaded = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.modulaChatLinkContext) private var chatContext

    /// In a chat the preview card goes straight to the browser (with the chat context);
    /// elsewhere it follows the surrounding openURL (post source etc.).
    private func explainGate() {
        if case .post(let id) = shareGate {
            shareItem = ShareSheetItem(.post(id: id, authorName: nil, excerpt: nil, hasMedia: false))
        }
    }

    private func openCard() {
        if let chatContext { ModulaLinkRouter.open(url, source: nil, chat: chatContext) } else { openURL(url) }
    }

    var body: some View {
        Group {
            if let preview {
                Button { openCard() } label: { card(preview) }
                    .buttonStyle(.plain)
                    // Long-press peek with link actions.
                    .contextMenu {
                        Button { openCard() } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                        if ModulaIncomingLink.isExternalWeb(url) {
                            Button { UIApplication.shared.open(url) } label: { Label("Open in Safari", systemImage: "safari") }
                        }
                        Button {
                            PostSharing.run(shareGate, app: app, otherwise: { _ in explainGate() }) {
                                UIPasteboard.general.url = url
                            }
                        } label: { Label("Copy link", systemImage: "link") }
                        Button {
                            PostSharing.run(shareGate, app: app, otherwise: { _ in explainGate() }) {
                                shareItem = ShareSheetItem(.webLink(url, title: preview.title, imageURL: preview.imageURL))
                            }
                        } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    } preview: {
                        ModulaLinkPeek(preview: preview)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(preview.title ?? preview.domain), from \(preview.domain)")
                    .accessibilityHint("Opens the link")
                    .accessibilityIdentifier("link.card")
            }
        }
        .modulaShareSheet(item: $shareItem)
        .task(id: url) {
            // Speed: a link on screen spins up the web processes so the tap opens instantly.
            if ModulaPreferences.openLinksInApp { ModulaBrowserWarmup.warm() }
            // Speed (preload): once the link-safety verdict allows it, load the page
            // in a hidden view sharing the pool + store, so a tap opens a page that
            // is already loading. One at a time; discarded on timeout, scroll-away,
            // memory warning, or when the user opens another link. See
            // ModulaBrowserPreload — the later preconnect step must not
            // double-connect when a preload is already active for the same host.
            if ModulaPreferences.openLinksInApp, !ModulaPreferences.dataSaver {
                ModulaBrowserPreload.request(url) {
                    await ModulaBrowserPreload.safetyAllows(url: url, client: app.client)
                }
            }
            // Speed (preconnect): DNS + TLS only, no fetch — the cheap
            // fallback for links the preload does not cover (a media post's
            // raw URL, a structured-link preview, or a preload skipped by
            // its safety verdict / gates). Skipped automatically when a
            // preload is already loading for this host; see
            // ModulaBrowserPreconnect. The post-text trigger below fires for
            // the same URL too — the manager dedupes by host.
            ModulaBrowserPreconnect.request(url)
            guard !loaded, !ModulaPreferences.dataSaver else { return }
            loaded = true
            preview = await ModulaLinkPreviewStore.shared.preview(for: url, client: app.client)
        }
        .onDisappear {
            ModulaBrowserPreload.cancel(for: url)
            ModulaBrowserPreconnect.cancel(for: url)
        }
    }

    private func card(_ preview: ModulaLinkPreviewData) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let imageURL = preview.imageURL {
                // X-style: large image, title as a dark caption chip, domain underneath.
                ModulaRemoteImage(url: imageURL, cacheKey: "link:\(imageURL.absoluteString)", maximumPixelSize: compact ? 480 : 900) { phase in
                    if case .success(let image) = phase { Image(uiImage: image).resizable().scaledToFill() } else { Color.primary.opacity(0.06) }
                }
                .frame(height: compact ? 130 : 200)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(alignment: .bottomLeading) {
                    if let title = preview.title {
                        Text(title)
                            .font(.caption)
                            .foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .padding(8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.75))
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    if let title = preview.title {
                        Text(title).font(.subheadline.weight(.semibold)).lineLimit(2).foregroundStyle(.primary)
                    }
                    if let summary = preview.description {
                        Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.75))
            }
            Text("From \(preview.domain)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 12)
        }
        .contentShape(Rectangle())
    }
}

/// Context-menu preview for a link card: large image, title, description and domain.
private struct ModulaLinkPeek: View {
    let preview: ModulaLinkPreviewData
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let imageURL = preview.imageURL {
                ModulaRemoteImage(url: imageURL, cacheKey: "link:\(imageURL.absoluteString)", maximumPixelSize: 1000) { phase in
                    if case .success(let image) = phase { Image(uiImage: image).resizable().scaledToFill() } else { Color.primary.opacity(0.06) }
                }
                .frame(width: 320, height: 180)
                .clipped()
            }
            VStack(alignment: .leading, spacing: 4) {
                if let title = preview.title { Text(title).font(.headline).lineLimit(2) }
                if let summary = preview.description { Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(3) }
                Label(preview.domain, systemImage: "globe").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        .frame(width: 320)
        .background(Color(uiColor: .systemBackground))
    }
}


// MARK: - Warm-up, tracker blocking, per-site text size

/// The one browsing-data retention policy behind Settings, Links, Keep
/// browsing data (off by default).
///
/// Retained browsing data is everything site-identifying the in-app
/// browser would otherwise save: persistent WebKit website data (cookies,
/// cache and site storage), history, reading positions, per-site text
/// size, sites set to always use Reader, and browser-extension site
/// permissions. While the setting is off none of it is saved: each store
/// checks this policy itself, so no call site can forget, reads ignore
/// any stale value, website data lives only in the in-memory store, and
/// extension site permissions live only in memory. Turning it off, and
/// the launch check for people who already had it off, erase what an
/// older build or an earlier on period saved (see ModulaBrowserWarmup).
///
/// Deliberately outside retention: Reader appearance (theme, font, size)
/// and which browser extensions are installed. Neither names a site the
/// person visited; both are explicit choices, the Settings copy says
/// they stay, and Clear browsing data removes them too.
enum ModulaBrowserRetention {
    static let defaultsKey = "settings.links.keepBrowsingData"
    /// Reader appearance only. Sites set to always use Reader are
    /// retained browsing data and live under their own key.
    static let readerSettingsKeys = ["browser.reader.theme", "browser.reader.font", "browser.reader.size", ModulaReadingViewStore.spacingKey, ModulaReadingViewStore.key, "browser.reader.speechRate"]

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: defaultsKey)
    }
}

/// Speed: the first WKWebView in a process pays for spinning up the WebContent/Networking
/// processes. One static `sharedProcessPool` is used by every browser configuration (see
/// `makeConfiguration()`) and by the warm-up view, so the warm view's process IS the page's
/// process. `warm()` is called at app start (idle) and when a link appears on screen; the
/// tracker rule list compiles once in the background.
@MainActor
enum ModulaBrowserWarmup {
    /// UserDefaults key behind Settings → Links → "Keep browsing data".
    /// The settings toggle (`@AppStorage` with this same key) and this
    /// accessor must stay in sync — `BrowserCacheSwitchTests` asserts the value.
    static let keepBrowsingDataDefaultsKey = ModulaBrowserRetention.defaultsKey

    /// The private store: in-memory only, nothing written to disk.
    /// Today's behaviour, and the default while the switch is off.
    /// Replaceable (not a `let`): `clearBrowsingData()` swaps in a fresh
    /// instance, so a same-process account switch never keeps sharing the
    /// previous account's in-memory store at all.
    // A wipe of an unused browser should not create a network process
    // solely to throw away an empty, nonpersistent store.
    private static var transientStore: WKWebsiteDataStore?
    static var privateStore: WKWebsiteDataStore {
        if let transientStore { return transientStore }
        let store = WKWebsiteDataStore.nonPersistent()
        transientStore = store
        return store
    }

    /// The persistent store: cookies and cached pages written to disk, shared
    /// across launches. Used only while the switch is on, and wiped when it
    /// is turned off, so turning it back on starts empty.
    static let persistentStore: WKWebsiteDataStore = .default()

    /// Whether the persistent-cache switch is on. Read live from UserDefaults
    /// on every access, so a toggle applies to the next browser open without
    /// a relaunch — and the choice survives relaunches, because it IS the
    /// persisted setting.
    static var persistentCacheEnabled: Bool {
        get { ModulaBrowserRetention.isEnabled() }
        set { UserDefaults.standard.set(newValue, forKey: keepBrowsingDataDefaultsKey) }
    }

    /// The store new browser opens (and the speculative preload) use.
    /// Resolved per call, so the switch takes effect for the next open, not
    /// for a page already open. The shared process pool is unaffected:
    /// pool ≠ store — toggling never respawns the WebContent process.
    static var sharedStore: WKWebsiteDataStore {
        // Never hand the outgoing account's persistent data to a new page
        // while WebKit is processing an erase.
        persistentCacheEnabled && wipeTask == nil ? persistentStore : privateStore
    }
    /// One process pool for every browser web view in the app. A fresh
    /// WKWebViewConfiguration gets its own default pool — i.e. its own cold
    /// WebContent process on every browser open — so every browser
    /// configuration must come from `makeConfiguration()`.
    static let sharedProcessPool: WKProcessPool = WKProcessPool()
    private(set) static var trackerRules: WKContentRuleList?
    private static var warmView: WKWebView?
    private static var warmed = false

    /// The single way to build a browser web view configuration: shared process
    /// pool + the current shared store (private by default; persistent while
    /// Settings → Links → "Keep browsing data" is on).
    static func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.processPool = sharedProcessPool
        configuration.websiteDataStore = sharedStore
        return configuration
    }

    /// The process pool of the warm-up view's configuration, if one exists.
    /// Test seam: asserts the warm view really runs in the shared pool.
    static var warmedViewProcessPool: WKProcessPool? { warmView?.configuration.processPool }

    /// Wipes are serialised: the launch check, a toggle change and Clear
    /// can overlap, and a slow earlier wipe must never land after a later
    /// one has finished and new browsing has begun.
    private static var wipeTask: Task<Void, Never>?
    private static var wipeGeneration: UInt64 = 0

    /// The Settings toggle changed (the new value is already saved).
    /// Off erases the retained browsing data, persistent WebKit store
    /// included, rather than merely stopping new opens from using it.
    /// On first waits out any wipe still running, then drops extension
    /// site permissions chosen in memory while off, so a private-period
    /// choice is never written to disk by a later save.
    static func applyKeepBrowsingDataChange(enabled: Bool) async {
        // A held preload was built with the old store and may still be
        // loading into it; it must not survive the change either way.
        ModulaBrowserPreload.discard()
        if enabled {
            await wipeTask?.value
            ModulaBrowserExtensions.shared.clearSiteDecisions()
            return
        }
        await beginWipe().value
    }

    /// Launch check. The toggle defaults off, so most people never turn
    /// it off themselves, yet older builds saved history, reading
    /// positions, per-site text size and auto-Reader sites regardless,
    /// and an earlier on period may have left the persistent store full.
    /// While off, erase that at launch; reads already ignore it, so
    /// nothing can use it in the meantime.
    static func enforceRetentionPolicy() async {
        guard !persistentCacheEnabled else { return }
        await beginWipe().value
    }

    /// Settings, Links, Clear browsing data: everything the in-app
    /// browser saved, in either mode and whether links open in Modula or
    /// Safari. That is the retained data below, plus the two choices
    /// retention deliberately leaves alone: Reader settings and installed
    /// browser extensions (with their site permissions). Also the
    /// It cannot clear Safari or data held by websites, and the
    /// Settings copy says so.
    static func clearBrowsingData() async {
        resetReaderSettings()
        ModulaBrowserExtensions.shared.clearAll()
        await beginWipe().value
    }

    /// The account-change funnel: the same erase, including the
    /// in-memory extension state the defaults purge cannot reach, except
    /// Reader appearance, which is a device preference and survives an
    /// account change like the retention toggle itself.
    static func clearBrowsingDataForAccountChange() async {
        await beginAccountChange().value
    }

    /// The account-change callback is synchronous. Detach the old stores
    /// before returning to the run loop, even if a prior erase is pending.
    @discardableResult
    static func beginAccountChange() -> Task<Void, Never> {
        ModulaBrowserPresenter.shared.dismissBrowser(then: {})
        ModulaBrowserExtensions.shared.resetForAccountChange()
        ModulaBrowserExtensions.shared.clearAll()
        return beginWipe()
    }

    /// Reader appearance and sites set to always use Reader.
    static func resetReaderSettings() {
        for key in ModulaBrowserRetention.readerSettingsKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        ModulaReaderAutoDomains.clear()
    }

    private static func beginWipe() -> Task<Void, Never> {
        ModulaBrowserPreload.discard()
        warmView?.stopLoading()
        warmView = nil
        warmed = false
        ModulaBrowserHistory.clear() // history and reading positions
        ModulaReaderExactPosition.clearAll()
        ModulaBrowserSiteZoom.clear()
        ModulaReaderAutoDomains.clear()
        ModulaBrowserExtensions.shared.clearSiteDecisions()
        let oldPrivateStore = transientStore
        transientStore = nil
        let previous = wipeTask
        wipeGeneration &+= 1
        let generation = wipeGeneration
        let task = Task { @MainActor in
            await previous?.value
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            if let oldPrivateStore {
                await oldPrivateStore.removeData(ofTypes: types, modifiedSince: .distantPast)
            }
            await persistentStore.removeData(ofTypes: types, modifiedSince: .distantPast)
            if wipeGeneration == generation {
                ModulaBrowserPreload.discard()
                wipeTask = nil
            }
        }
        wipeTask = task
        return task
    }

    static func warm() {
        guard !warmed, wipeTask == nil else { return }
        warmed = true
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: makeConfiguration())
        view.loadHTMLString("<html></html>", baseURL: nil)
        // Kept for the session on purpose: the warm view holds the shared pool's
        // WebContent process alive, so the first real browser open reuses it
        // instead of spawning a cold one. A 1x1 blank view costs ~nothing.
        warmView = view
        compileTrackerRules()
    }

    /// Stable across launches (unlike `hashValue`): changes only when the rule JSON changes.
    nonisolated static func trackerRuleIdentifier(for json: String) -> String {
        var hash: UInt64 = 5381
        for byte in json.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return "modula.trackers.v2." + String(hash, radix: 36)
    }

    /// A small, cheap block list of well-known ad/tracker hosts (third-party loads only).
    private static func compileTrackerRules() {
        let hosts = [
            "doubleclick.net", "googlesyndication.com", "googleadservices.com", "google-analytics.com",
            "googletagmanager.com", "adservice.google.com", "facebook.net", "connect.facebook.net",
            "scorecardresearch.com", "quantserve.com", "taboola.com", "outbrain.com", "criteo.com",
            "adnxs.com", "amazon-adsystem.com", "moatads.com", "hotjar.com", "chartbeat.com",
            "pubmatic.com", "rubiconproject.com", "openx.net", "casalemedia.com", "adsrvr.org"
        ]
        let rules = hosts.map { host -> [String: Any] in
            ["trigger": ["url-filter": "^https?://([a-z0-9-]+\\.)*\(NSRegularExpression.escapedPattern(for: host))", "load-type": ["third-party"]],
             "action": ["type": "block"]]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules), let json = String(data: data, encoding: .utf8),
              let store = WKContentRuleListStore.default() else { return }
        // Speed: the compiled list is cached on disk by WebKit. Look it up first (a cheap read) and
        // only compile when this exact rule set has never been compiled. Before, every launch
        // recompiled it on first browser open, and that first page loaded without tracker rules.
        let identifier = trackerRuleIdentifier(for: json)
        store.lookUpContentRuleList(forIdentifier: identifier) { cached, _ in
            if let cached {
                Task { @MainActor in trackerRules = cached }
                return
            }
            // Re-fetch the store here rather than capture it (it isn't Sendable).
            WKContentRuleListStore.default()?.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, _ in
                Task { @MainActor in trackerRules = list }
            }
        }
    }
}

enum ModulaBrowserSiteZoom {
    private static let key = "browser.siteZoom.v1"
    static func zoom(for host: String?) -> CGFloat {
        guard ModulaBrowserRetention.isEnabled(), let host else { return 1 }
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        return CGFloat(all[host.replacingOccurrences(of: "www.", with: "")] ?? 1)
    }
    static func set(_ zoom: CGFloat, for host: String?) {
        // Off: the page still zooms for this visit; the site is not saved.
        guard ModulaBrowserRetention.isEnabled(), let host else { return }
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        let id = host.replacingOccurrences(of: "www.", with: "")
        if abs(zoom - 1) < 0.01 { all[id] = nil } else { all[id] = Double(zoom) }
        if all.count > 200, let drop = all.keys.first(where: { $0 != id }) { all[drop] = nil }
        UserDefaults.standard.set(all, forKey: key)
    }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

/// "Resume reading": where you stopped on a long page, remembered per page (no fragment), most
/// recent first, capped. Stays on device, and saved only while Keep browsing data is on.
enum ModulaBrowserReadingPosition {
    static let key = "browser.readingPositions.v1"
    /// Below this the page is treated as "at the top" and nothing is kept.
    static let minimumOffset: Double = 600
    static let capacity = 60

    struct Entry: Codable, Equatable, Sendable {
        var page: String
        var offset: Double
        var fraction: Double
    }

    /// scheme://host/path?query, lowercased host, no fragment and no trailing slash, so `#section`
    /// jumps and `www.` variants map to the same page.
    static func pageKey(_ url: URL) -> String? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased() else { return nil }
        parts.fragment = nil
        var path = parts.percentEncodedPath
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let query = parts.percentEncodedQuery.map { "?" + $0 } ?? ""
        return host.replacingOccurrences(of: "www.", with: "", options: .anchored) + (path == "/" ? "" : path) + query
    }

    /// Pure update used by `save` (and tests): moves the page to the front, drops it when the
    /// reader is back near the top, and keeps at most `capacity` pages.
    static func updated(_ entries: [Entry], page: String, offset: Double, contentHeight: Double) -> [Entry] {
        var list = entries.filter { $0.page != page }
        if offset >= minimumOffset, contentHeight > 0 {
            list.insert(Entry(page: page, offset: offset, fraction: min(max(offset / contentHeight, 0), 1)), at: 0)
        }
        return Array(list.prefix(capacity))
    }

    /// A stored key is host plus path plus query -- pageKey drops the
    /// scheme, port and userinfo -- so classify one by putting https
    /// back. That is deliberately stricter than the live URL was: a
    /// key that now reads as a modula or reserved address (say one
    /// saved from a port or www variant) is dropped, never kept.
    static func isExternalStoredPage(_ page: String) -> Bool {
        URL(string: "https://" + page).map(ModulaIncomingLink.isExternalWeb) ?? false
    }

    static func load(_ defaults: UserDefaults = .standard) -> [Entry] {
        guard ModulaBrowserRetention.isEnabled(defaults),
              let data = defaults.data(forKey: key) else { return [] }
        let decoded = (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
        // Reading positions are external web pages only. Drop (and
        // rewrite away) any modula or reserved page an older build
        // stored -- its key includes the query, so a reserved one
        // may carry a token, code or state.
        let external = decoded.filter { isExternalStoredPage($0.page) }
        if external.count != decoded.count {
            if external.isEmpty {
                defaults.removeObject(forKey: key)
            } else {
                defaults.set(try? JSONEncoder().encode(external), forKey: key)
            }
        }
        return external
    }

    static func entry(for url: URL, _ defaults: UserDefaults = .standard) -> Entry? {
        guard ModulaIncomingLink.isExternalWeb(url), let page = pageKey(url) else { return nil }
        return load(defaults).first { $0.page == page }
    }

    static func save(_ url: URL, offset: Double, contentHeight: Double, _ defaults: UserDefaults = .standard) {
        // Never a modula route, an unavailable modula address or a
        // reserved flow: closing a scrolled reset, verification or
        // OAuth page must not persist its page key, token query
        // included, in defaults.
        guard ModulaBrowserRetention.isEnabled(defaults),
              ModulaIncomingLink.isExternalWeb(url), let page = pageKey(url) else { return }
        let next = updated(load(defaults), page: page, offset: offset, contentHeight: contentHeight)
        defaults.set(try? JSONEncoder().encode(next), forKey: key)
    }

    static func clearAll(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }
}

/// Full address: see, copy, edit and go.
private struct ModulaBrowserAddressSheet: View {
    let url: URL
    let title: String?
    var onGo: (URL) -> Void
    @State private var text: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var history = ModulaBrowserHistory.load()

    private var suggestions: [ModulaBrowserHistory.Entry] {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2, q != url.absoluteString else { return [] }
        return Array(history.lazy.filter {
            $0.url != url && (($0.title ?? "").localizedCaseInsensitiveContains(q) || $0.url.absoluteString.localizedCaseInsensitiveContains(q))
        }.prefix(5))
    }

    init(url: URL, title: String?, onGo: @escaping (URL) -> Void) {
        self.url = url
        self.title = title
        self.onGo = onGo
        _text = State(initialValue: url.absoluteString)
    }

    // Shared-sheet step 4a: no NavigationStack here — the stack is greedy,
    // so ModulaSheet could never measure this sheet. The "Address" title and
    // the close button now come from ModulaSheet at the host site.
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
                if let title, !title.isEmpty {
                    Text(title).font(.headline).lineLimit(2)
                }
                TextField("Address", text: $text, axis: .vertical)
                    .font(.callout.monospaced())
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focused)
                    .onSubmit(go)
                    .padding(12)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                HStack {
                    Button("Copy", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = text
                        HapticEngine.shared.play(.success)
                    }
                    .buttonStyle(.modulaSecondary)
                    if UIPasteboard.general.hasURLs || UIPasteboard.general.hasStrings {
                        Button("Paste and go", systemImage: "doc.on.clipboard") {
                            if let pasted = UIPasteboard.general.url?.absoluteString ?? UIPasteboard.general.string {
                                text = pasted
                                go()
                            }
                        }
                        .buttonStyle(.modulaSecondary)
                    }
                    Button("Go", systemImage: "arrow.right", action: go)
                        .buttonStyle(.modulaPrimary)
                }
                // Local history matches as you type (this device only).
                if !suggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("History").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 6)
                        ForEach(suggestions) { entry in
                            Button {
                                onGo(entry.url)
                                dismiss()
                            } label: {
                                ModulaLinkRow(title: entry.displayTitle, subtitle: entry.url.absoluteString, symbol: "clock")
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
            .tint(.primary)
    }

    private func go() {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.contains("://") { value = "https://" + value }
        guard let target = URL(string: value), let scheme = target.scheme?.lowercased(), scheme == "http" || scheme == "https", target.host != nil else {
            HapticEngine.shared.play(.failure)
            return
        }
        onGo(target)
        dismiss()
    }
}


/// Hosts whose links usually have an installed app (offered as "Open in …"; universal links only,
/// so nothing happens if the app isn't installed).
enum ModulaKnownApps {
    static func appName(for url: URL) -> String? {
        guard let host = url.host?.lowercased().replacingOccurrences(of: "www.", with: "") else { return nil }
        let table: [(String, String)] = [
            ("youtube.com", "YouTube"), ("youtu.be", "YouTube"), ("m.youtube.com", "YouTube"),
            ("open.spotify.com", "Spotify"), ("music.apple.com", "Music"), ("podcasts.apple.com", "Podcasts"),
            ("maps.apple.com", "Maps"), ("apps.apple.com", "App Store"), ("x.com", "X"), ("twitter.com", "X"),
            ("instagram.com", "Instagram"), ("tiktok.com", "TikTok"), ("reddit.com", "Reddit"),
            ("github.com", "GitHub"), ("linkedin.com", "LinkedIn"), ("amazon.com", "Amazon"), ("amazon.co.uk", "Amazon")
        ]
        return table.first(where: { host == $0.0 || host.hasSuffix("." + $0.0) })?.1
    }
}


/// Reader "Listen": on-device speech only, block by block so the spoken
/// word is highlighted in place (find 470). The text never leaves the
/// device; there is no server speech path to fall back to.
@MainActor @Observable
final class ModulaReaderSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var speaking = false
    private(set) var spokenBlock: Int?
    private(set) var spokenRange: NSRange?
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var segments: [(block: Int, text: String)] = []
    @ObservationIgnored private var blockByUtterance: [ObjectIdentifier: Int] = [:]
    @ObservationIgnored private var rate = 1.0

    override init() { super.init(); synthesizer.delegate = self }

    func toggle(segments: [(block: Int, text: String)], rate: Double) {
        if synthesizer.isSpeaking { stop(); return }
        self.segments = segments; self.rate = rate
        start(fromBlock: segments.first?.block ?? -1)
        HapticEngine.shared.play(.selection)
    }

    private func start(fromBlock block: Int) {
        synthesizer.stopSpeaking(at: .immediate)
        blockByUtterance = [:]
        let remaining = segments.drop(while: { $0.block < block })
        guard !remaining.isEmpty else { speaking = false; spokenBlock = nil; return }
        for segment in remaining {
            let utterance = AVSpeechUtterance(string: segment.text)
            utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate,
                                 max(AVSpeechUtteranceMinimumSpeechRate,
                                     AVSpeechUtteranceDefaultSpeechRate * Float(rate)))
            utterance.prefersAssistiveTechnologySettings = true
            blockByUtterance[ObjectIdentifier(utterance)] = segment.block
            synthesizer.speak(utterance)
        }
        speaking = true
    }

    /// Scrub by passage: restart the queue at the neighbouring block.
    func skip(_ delta: Int) {
        let current = spokenBlock ?? segments.first?.block ?? -1
        let blocks = segments.map(\.block)
        guard let at = blocks.firstIndex(of: current) else { return }
        let next = min(max(0, at + delta), blocks.count - 1)
        spokenRange = nil
        start(fromBlock: blocks[next])
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        speaking = false; spokenBlock = nil; spokenRange = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.spokenBlock = self.blockByUtterance[id]; self.spokenRange = nil }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            self.spokenBlock = self.blockByUtterance[id]
            self.spokenRange = characterRange
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let stillSpeaking = synthesizer.isSpeaking
        Task { @MainActor in
            if !stillSpeaking { self.speaking = false; self.spokenBlock = nil; self.spokenRange = nil }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let stillSpeaking = synthesizer.isSpeaking
        Task { @MainActor in
            if !stillSpeaking { self.speaking = false; self.spokenBlock = nil; self.spokenRange = nil }
        }
    }
}

/// Page address as a QR code (generated on device), e.g. to open it on another phone.
private struct ModulaBrowserQRSheet: View {
    let url: URL
    let title: String?
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 14) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(width: 220, height: 220)
            .padding(16)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityLabel("QR code for \(url.host ?? url.absoluteString)")
            Text(title?.isEmpty == false ? title! : (url.host ?? "Page"))
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(url.absoluteString)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
            if let image {
                ShareLink(item: Image(uiImage: image), preview: SwiftUI.SharePreview("QR code", image: Image(uiImage: image))) {
                    Label("Share QR code", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.modulaSecondary)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .task { image = ModulaProfileCodeView.qrImage(for: url.absoluteString) }
    }
}


/// Sites the user asked to always open in Reader (this device only, and
/// only while Keep browsing data is on: the list names visited sites).
enum ModulaReaderAutoDomains {
    private static let key = "browser.reader.autoDomains"
    static func contains(_ domain: String) -> Bool {
        ModulaBrowserRetention.isEnabled() && !domain.isEmpty
            && (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(domain)
    }
    static func set(_ on: Bool, for domain: String) {
        guard ModulaBrowserRetention.isEnabled() else { return }
        var all = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        if on { all.insert(domain) } else { all.remove(domain) }
        UserDefaults.standard.set(Array(all).sorted(), forKey: key)
    }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

// MARK: - Browser extensions (declarative modules, manifest-only v1)

/// A published "browser_extension" module. Manifest-only: no arbitrary JavaScript. Everything it can
/// do is declared data that the native host interprets (see /workspace/BROWSER-EXTENSIONS.md).
struct BrowserExtensionManifest: Codable, Equatable, Identifiable, Sendable {
    struct PageAction: Codable, Hashable, Identifiable, Sendable {
        enum Kind: String, Codable, Sendable { case openURL = "open_url", shareToModula = "share_to_modula" }
        var id: String
        var title: String
        var symbol: String?
        var kind: Kind
        /// For open_url: https template with {url}, {host}, {title} placeholders (percent-encoded on fill).
        var urlTemplate: String?
    }
    struct ReaderTweaks: Codable, Hashable, Sendable {
        var hideImages: Bool?
        /// "serif" | "sans" | "rounded"
        var font: String?
    }

    var id: String
    var name: String
    var version: String
    var publisherName: String?
    var summary: String?
    /// Host patterns: "example.com", "*.example.com" or "*" (all sites, still per-site permission).
    var matches: [String]
    /// WKContentRuleList JSON (array of {trigger, action}); compiled natively, never executed.
    var blockRules: JSONValue?
    /// Plain CSS inserted as a <style> element by a fixed native template.
    var css: String?
    var pageActions: [PageAction]?
    var reader: ReaderTweaks?
    /// Registry review + signing (verified by the server before it is listed; the client also
    /// refuses anything not approved or unsigned).
    var reviewStatus: String?
    var signature: String?

    func matches(host: String) -> Bool {
        let host = host.lowercased()
        return matches.contains { raw in
            let pattern = raw.lowercased()
            if pattern == "*" { return true }
            if pattern.hasPrefix("*.") {
                let base = String(pattern.dropFirst(2))
                return host == base || host.hasSuffix("." + base)
            }
            return host == pattern || host == "www." + pattern
        }
    }

    var isTrusted: Bool { reviewStatus == "approved" && !(signature ?? "").isEmpty }
}

/// Native host for browser extensions. Hidden entirely unless the server advertises the capability.
@MainActor @Observable
final class ModulaBrowserExtensions {
    static let shared = ModulaBrowserExtensions()

    enum SiteDecision: String, Codable { case allowed, denied }

    /// `GET /v1/browser-extensions/capabilities` → `{ "enabled": true, "schemaVersion": 1 }`.
    private(set) var enabled = false
    private(set) var catalog: [BrowserExtensionManifest] = []
    private(set) var installedIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "browser.extensions.installed") ?? [])
    /// extensionID → host → decision. Per-site permission (asked once) and per-site toggle.
    private(set) var siteDecisions: [String: [String: SiteDecision]] = ModulaBrowserExtensions.loadDecisions()
    @ObservationIgnored private var probed = false
    @ObservationIgnored private var accountGeneration: UInt64 = 0
    @ObservationIgnored private var compiled: [String: WKContentRuleList] = [:]

    static let capabilitiesPath = "/v1/browser-extensions/capabilities"
    static let catalogPath = "/v1/browser-extensions"

    func probeIfNeeded(client: GreenfieldClient?) async {
        guard !probed, let client else { return }
        probed = true
        let generation = accountGeneration
        guard let caps = try? await client.json("GET", path: Self.capabilitiesPath) else {
            if generation == accountGeneration { probed = false }
            return
        }
        guard generation == accountGeneration, caps["enabled"]?.bool == true, (caps["schemaVersion"]?.int ?? 1) <= 1 else { return }
        enabled = true
        await refreshCatalog(client: client)
    }

    func refreshCatalog(client: GreenfieldClient) async {
        guard enabled else { return }
        let generation = accountGeneration
        guard let value = try? await client.json("GET", path: Self.catalogPath) else {
            if generation == accountGeneration { probed = false }
            return
        }
        guard generation == accountGeneration else { return }
        let items = value["items"]?.array ?? value.array ?? []
        let decoded: [BrowserExtensionManifest] = items.compactMap { item in
            guard let data = try? JSONEncoder().encode(item) else { return nil }
            return try? JSONDecoder().decode(BrowserExtensionManifest.self, from: data)
        }
        catalog = decoded.filter(\.isTrusted)
        await compileRules()
    }

    func resetForAccountChange() {
        accountGeneration &+= 1
        probed = false
        enabled = false
        catalog = []
        compiled = [:]
    }

    /// Site permissions name visited sites, so they are retained browsing
    /// data: erased when retention is turned off, at launch while it is
    /// off, and by Clear. Installed extensions stay.
    func clearSiteDecisions() {
        siteDecisions = [:]
        UserDefaults.standard.removeObject(forKey: "browser.extensions.sites")
    }

    /// Clear browsing data and account change: installed extensions and
    /// their site permissions, in memory as well as in defaults. The
    /// account defaults purge alone left this singleton holding the
    /// previous account's choices for the rest of the process.
    func clearAll() {
        installedIDs = []
        compiled = [:]
        UserDefaults.standard.removeObject(forKey: "browser.extensions.installed")
        clearSiteDecisions()
    }

    // MARK: Install / permissions

    func isInstalled(_ id: String) -> Bool { installedIDs.contains(id) }

    func setInstalled(_ id: String, _ on: Bool) {
        if on { installedIDs.insert(id) } else { installedIDs.remove(id); siteDecisions[id] = nil; saveDecisions() }
        UserDefaults.standard.set(Array(installedIDs).sorted(), forKey: "browser.extensions.installed")
        Task { await compileRules() }
    }

    func decision(_ id: String, host: String) -> SiteDecision? { siteDecisions[id]?[Self.siteKey(host)] }

    func setDecision(_ id: String, host: String, _ decision: SiteDecision?) {
        var hosts = siteDecisions[id] ?? [:]
        hosts[Self.siteKey(host)] = decision
        siteDecisions[id] = hosts.isEmpty ? nil : hosts
        saveDecisions()
    }

    /// Installed, trusted extensions that match this host.
    func candidates(for host: String) -> [BrowserExtensionManifest] {
        guard enabled, !host.isEmpty else { return [] }
        return catalog.filter { installedIDs.contains($0.id) && $0.matches(host: host) }
    }

    /// Extensions allowed to run on this page (permission granted, not a sensitive page).
    func active(for url: URL) -> [BrowserExtensionManifest] {
        guard let host = url.host, !Self.isSensitive(url) else { return [] }
        return candidates(for: host).filter { decision($0.id, host: host) == .allowed }
    }

    /// Installed extensions that match but haven't been asked about on this site yet.
    func needsPrompt(for url: URL) -> [BrowserExtensionManifest] {
        guard let host = url.host, !Self.isSensitive(url) else { return [] }
        return candidates(for: host).filter { decision($0.id, host: host) == nil }
    }

    // MARK: Applying to a web view

    /// Content rules + CSS for the extensions active on `url`. Called by `ModulaWebPage` whenever
    /// its policies are rebuilt (load, host change, toggles).
    func apply(to controller: WKUserContentController, url: URL) {
        for ext in active(for: url) {
            if let list = compiled[ext.id + "@" + ext.version] { controller.add(list) }
            if let css = ext.css, !css.isEmpty, css.utf8.count < 64_000 {
                controller.addUserScript(Self.styleScript(css: css, id: ext.id))
            }
        }
    }

    func readerTweaks(for url: URL) -> BrowserExtensionManifest.ReaderTweaks? {
        active(for: url).compactMap(\.reader).first
    }

    /// Page actions of the extensions active on this page; ids are namespaced by extension.
    func pageActions(for url: URL) -> [BrowserExtensionManifest.PageAction] {
        active(for: url).flatMap { ext in
            (ext.pageActions ?? []).prefix(4).map { action in
                var action = action
                action.id = ext.id + "." + action.id
                return action
            }
        }
    }

    /// Fills an https URL template; nothing else is allowed.
    static func fill(_ template: String, page: URL, title: String?) -> URL? {
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?+#"))) ?? "" }
        let filled = template
            .replacingOccurrences(of: "{url}", with: enc(page.absoluteString))
            .replacingOccurrences(of: "{host}", with: enc(page.host ?? ""))
            .replacingOccurrences(of: "{title}", with: enc(title ?? ""))
        guard let url = URL(string: filled), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }

    // MARK: Safety

    /// Never inject on sign-in or payment pages: known auth/payment hosts and login-like paths here;
    /// pages with a password field are also skipped by the injected style template itself.
    static func isSensitive(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return true }
        let hosts = ["accounts.google.com", "appleid.apple.com", "idmsa.apple.com", "login.microsoftonline.com",
                     "login.live.com", "auth0.com", "okta.com", "paypal.com", "stripe.com", "checkout.stripe.com",
                     "pay.google.com", "klarna.com", "adyen.com", "braintreegateway.com", "squareup.com",
                     "modula.digital"]
        if hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return true }
        let prefixes = ["login.", "auth.", "accounts.", "account.", "signin.", "sso.", "secure.", "pay.", "checkout.", "billing."]
        if prefixes.contains(where: { host.hasPrefix($0) }) { return true }
        let path = url.path.lowercased()
        let words = ["/login", "/signin", "/sign-in", "/auth", "/oauth", "/checkout", "/payment", "/billing", "/account/security", "/2fa"]
        return words.contains { path.contains($0) }
    }

    /// Fixed template: inserts one <style> with the manifest's CSS (as a JSON string literal), and
    /// does nothing on pages that contain a password or card field. Runs in an isolated content world.
    private static func styleScript(css: String, id: String) -> WKUserScript {
        let cssLiteral = (try? String(data: JSONEncoder().encode(css), encoding: .utf8)) ?? "\"\""
        let idLiteral = (try? String(data: JSONEncoder().encode("modula-ext-" + id), encoding: .utf8)) ?? "\"modula-ext\""
        let source = """
        (function(){
          if (document.querySelector('input[type=password], input[autocomplete~="cc-number"], input[autocomplete~="one-time-code"]')) return;
          if (document.getElementById(\(idLiteral))) return;
          var s = document.createElement('style'); s.id = \(idLiteral); s.textContent = \(cssLiteral);
          (document.head || document.documentElement).appendChild(s);
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
    }

    // MARK: Storage / compile

    private func compileRules() async {
        let generation = accountGeneration
        for ext in catalog where installedIDs.contains(ext.id) {
            let key = ext.id + "@" + ext.version
            guard compiled[key] == nil, let rules = ext.blockRules, case .array(let array) = rules, !array.isEmpty, array.count <= 5_000,
                  let data = try? JSONEncoder().encode(rules), let json = String(data: data, encoding: .utf8) else { continue }
            guard let store = WKContentRuleListStore.default() else { return }
            if let list = try? await store.compileContentRuleList(forIdentifier: "modula.ext." + key, encodedContentRuleList: json) {
                guard generation == accountGeneration, installedIDs.contains(ext.id) else { return }
                compiled[key] = list
            }
        }
    }

    private static func siteKey(_ host: String) -> String {
        host.lowercased().replacingOccurrences(of: "www.", with: "")
    }

    private static func loadDecisions() -> [String: [String: SiteDecision]] {
        guard ModulaBrowserRetention.isEnabled(),
              let data = UserDefaults.standard.data(forKey: "browser.extensions.sites"),
              let value = try? JSONDecoder().decode([String: [String: SiteDecision]].self, from: data) else { return [:] }
        return value
    }

    private func saveDecisions() {
        // While retention is off the permission works for this session
        // only and is never written down. Turning retention on drops
        // those in-memory choices first (applyKeepBrowsingDataChange),
        // so they cannot be saved by a later decision either.
        guard ModulaBrowserRetention.isEnabled() else {
            UserDefaults.standard.removeObject(forKey: "browser.extensions.sites")
            return
        }
        if let data = try? JSONEncoder().encode(siteDecisions) { UserDefaults.standard.set(data, forKey: "browser.extensions.sites") }
    }
}

/// Extensions manager: install / remove, and each extension's per-site permissions.
struct ModulaBrowserExtensionsView: View {
    /// When opened from the browser: the current site, for the quick "on this site" toggles.
    var currentHost: String?
    @State private var store = ModulaBrowserExtensions.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !store.enabled {
                    ContentUnavailableView("Extensions aren’t available", systemImage: "puzzlepiece.extension",
                                           description: Text("Browser extensions appear here when modula offers them."))
                } else if store.catalog.isEmpty {
                    ContentUnavailableView("No extensions yet", systemImage: "puzzlepiece.extension",
                                           description: Text("Reviewed extensions from the modula registry will be listed here."))
                }
                if let host = currentHost, store.enabled {
                    let here = store.candidates(for: host)
                    if !here.isEmpty {
                        Section("On \(host)") {
                            ForEach(here) { ext in
                                Toggle(isOn: Binding(
                                    get: { store.decision(ext.id, host: host) == .allowed },
                                    set: { store.setDecision(ext.id, host: host, $0 ? .allowed : .denied); HapticEngine.shared.play(.selection) }
                                )) { Label(ext.name, systemImage: "puzzlepiece.extension") }
                            }
                        }
                    }
                }
                ForEach(store.catalog) { ext in
                    Section {
                        Toggle(isOn: Binding(get: { store.isInstalled(ext.id) }, set: { store.setInstalled(ext.id, $0); HapticEngine.shared.play(.selection) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ext.name).font(.body.weight(.semibold))
                                Text([ext.publisherName, "v\(ext.version)"].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if let summary = ext.summary, !summary.isEmpty {
                            Text(summary).font(.footnote).foregroundStyle(.secondary)
                        }
                        Text(capabilitiesLine(ext)).font(.caption).foregroundStyle(.secondary)
                        if store.isInstalled(ext.id), let sites = store.siteDecisions[ext.id], !sites.isEmpty {
                            ForEach(sites.keys.sorted(), id: \.self) { site in
                                HStack {
                                    Text(site)
                                    Spacer()
                                    Text(sites[site] == .allowed ? "Allowed" : "Off").foregroundStyle(.secondary)
                                }
                                .font(.subheadline)
                                .swipeActions {
                                    Button("Forget", systemImage: "nosign", role: .destructive) { store.setDecision(ext.id, host: site, nil) }
                                    .tint(ModulaSwipeTint.red.color)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Extensions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                await store.probeIfNeeded(client: ModulaBrowserPresenter.shared.environment?.client)
            }
        }
        .tint(.primary)
    }

    private func capabilitiesLine(_ ext: BrowserExtensionManifest) -> String {
        var parts: [String] = []
        if ext.blockRules != nil { parts.append("Blocks content") }
        if !(ext.css ?? "").isEmpty { parts.append("Restyles pages") }
        if !(ext.pageActions ?? []).isEmpty { parts.append("Menu actions") }
        if ext.reader != nil { parts.append("Reader tweaks") }
        let sites = ext.matches.contains("*") ? "all sites (asks per site)" : ext.matches.prefix(3).joined(separator: ", ")
        return (parts.isEmpty ? "No permissions" : parts.joined(separator: " · ")) + " — " + sites
    }
}
