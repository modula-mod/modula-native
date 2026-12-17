import Foundation
import Network
import UIKit
import WebKit

/// Speculative preload (browser speed, PR 2 of the fix plan).
///
/// When a post link becomes visible, load its page in a hidden `WKWebView` that
/// shares the browser's process pool and data store
/// (`ModulaBrowserWarmup.makeConfiguration()`), so a tap opens a page that is
/// already loading — or already loaded — instead of starting cold. The store is
/// resolved through the same accessor the browser uses; the later
/// persistent-cache switch (PR 5) changes the store behind that accessor and
/// the preload follows it automatically — nothing here hardcodes a store.
///
/// "Very slowly", by design:
/// * The load starts only after a delay (2 s on Wi-Fi, 6 s on cellular) so the
///   post has time to render and a quick scroll-past never spends anything.
/// * It starts only when the app is active, Low Power Mode is off, the battery
///   is not low, and the network is not constrained (Low Data Mode) — and the
///   gates are re-checked at fire time, not just at request time.
/// * At most ONE preload exists at a time. A new request replaces the old one;
///   any tap consumes (or discards) whatever is held, so a background load can
///   never compete with the foreground page load.
///
/// Safety + privacy:
/// * A preload starts only after `GET /v1/link-safety` returns an explicit
///   non-blocked verdict. A failed or unknown check means NO preload — the tap
///   still runs the browser's own check on open. A blocked link is never
///   preloaded, even if it later becomes visible again.
/// * The preloaded view uses the shared (currently non-persistent) store, so in
///   private mode nothing persists; it sends nothing beyond what opening the
///   link would send, and it never autoplays media or opens windows while hidden.
///
/// Lifecycle ("delete if not opened"): a preload is discarded when a newer link
/// requests one, when its post scrolls away (`cancel(for:)`), after 90 s of
/// sitting ready (TTL) or 120 s of never finishing, on memory warning, when the
/// app backgrounds, or when any browser opens. A tap hands the live view to the
/// browser (`take(for:)`); a stale, failed, or not-yet-started preload falls
/// back to a normal cold load.
///
/// Follow-up (built in PR 4, `ModulaBrowserPreconnect`): the preconnect
/// step must not double-connect when a preload is already active for the
/// same host — see `hasActiveLoad(forHost:)` below.
@MainActor
enum ModulaBrowserPreload {
    enum State: Equatable { case waiting, loading, ready, failed }

    /// Delayed start: Wi-Fi first, cellular waits longer.
    static var wifiDelay: TimeInterval = 2.0
    static var cellularDelay: TimeInterval = 6.0
    /// A ready preload goes stale this long after its load finished.
    static var timeToLive: TimeInterval = 90
    /// A preload that never finishes is discarded after this long.
    static var maxLoadTime: TimeInterval = 120

    /// Tests only: when set, the delayed start uses this delay regardless of network.
    static var testStartDelay: TimeInterval?
    /// Tests only: when set, replaces all start gates (preferences, power, network).
    static var testGatesAllow: Bool?

    /// The one held preload, if any. At most one exists at a time.
    private static var current: PreloadEntry?

    /// Test seams: the URL / state of the held preload, if any.
    static var currentURL: URL? { current?.url }
    static var currentState: State? { current?.state }

    /// Preconnect coordination (browser speed, PR 4): true while a preload is
    /// actually loading — or ready — for this host, i.e. a live connection
    /// already exists for the host, so a transport preconnect would
    /// double-connect. A merely `.waiting` preload has not connected to
    /// anything yet, so it does not block a preconnect: the preconnect's DNS
    /// result is then reused by the preload's own load a moment later.
    static func hasActiveLoad(forHost host: String) -> Bool {
        guard let current, current.state == .loading || current.state == .ready else { return false }
        return current.url.host?.lowercased() == host.lowercased()
    }

    /// Reset everything (tests only).
    static func resetForTests() {
        discard()
        testStartDelay = nil
        testGatesAllow = nil
    }

    // MARK: - Request

    /// Request a preload for `url`. The safety check runs first and must allow
    /// the link; the load itself starts after the slow-start delay. A request
    /// for the same URL while one is pending/loading/ready is a no-op (it does
    /// not restart the clock); any other URL replaces the held preload.
    static func request(_ url: URL, safetyCheck: @escaping () async -> Bool) {
        // modula links open natively and reserved flows are never fetched
        // speculatively.
        guard ModulaIncomingLink.isExternalWeb(url) else { return }
        ensureObservers()
        ensurePathMonitor()
        if let current, normalized(current.url) == normalized(url), current.state != .failed, !isStale(current) {
            return
        }
        guard requestAllowed() else { return }
        discard()
        let entry = PreloadEntry(url: url)
        current = entry
        entry.startTask = Task { @MainActor in
            // Safety first: only an explicit non-blocked verdict may preload.
            // Unknown (check failed / signed out / offline) means no preload.
            guard await safetyCheck() else {
                if current === entry { discard() }
                return
            }
            guard current === entry else { return }
            // "Very slowly": let the post settle before spending anything.
            if let test = testStartDelay {
                try? await Task.sleep(for: .seconds(test))
            } else {
                try? await Task.sleep(for: .seconds(wifiDelay))
                guard current === entry else { return }
                // Cellular waits longer still.
                if currentPath?.usesInterfaceType(.cellular) == true {
                    try? await Task.sleep(for: .seconds(cellularDelay - wifiDelay))
                }
            }
            guard current === entry else { return }
            // Gates are re-checked at fire time, not just at request time.
            guard gatesAllowStart() else {
                if current === entry { discard() }
                return
            }
            entry.startLoading()
        }
    }

    // MARK: - Hand-off / discard

    /// Hand the preloaded view for `url` to the browser, if one is loading or
    /// ready and not stale. Any other held preload is discarded: a tap must
    /// never leave a background load competing with the foreground page.
    /// Returns nil when there is nothing usable — the caller does a normal load.
    static func take(for url: URL) -> WKWebView? {
        guard let entry = current else { return nil }
        guard normalized(entry.url) == normalized(url) else { discard(); return nil }
        guard !isStale(entry) else { discard(); return nil }
        switch entry.state {
        case .waiting, .failed:
            // Never started, or failed: nothing to hand over.
            discard()
            return nil
        case .loading, .ready:
            guard let view = entry.webView else { discard(); return nil }
            current = nil
            entry.startTask?.cancel()
            entry.ttlTask?.cancel()
            entry.startTask = nil
            entry.ttlTask = nil
            view.navigationDelegate = nil
            view.uiDelegate = nil
            entry.webView = nil
            return view
        }
    }

    /// Drop the held preload for `url` (post scrolled away / link left the screen).
    /// A no-op for any other URL.
    static func cancel(for url: URL) {
        guard let entry = current, normalized(entry.url) == normalized(url) else { return }
        discard()
    }

    /// Drop whatever is held (stop loading, detach, release the view).
    static func discard() {
        guard let entry = current else { return }
        current = nil
        entry.startTask?.cancel()
        entry.ttlTask?.cancel()
        entry.startTask = nil
        entry.ttlTask = nil
        if let view = entry.webView {
            view.stopLoading()
            view.navigationDelegate = nil
            view.uiDelegate = nil
            view.loadHTMLString("", baseURL: nil)
            entry.webView = nil
        }
    }

    /// Drop the held preload if it is stale (ready past its TTL, or loading /
    /// waiting past the max load time, or failed). Cheap enough to call from
    /// the TTL timers and from `take(for:)`.
    static func discardIfStale(now: Date = Date()) {
        guard let entry = current, isStale(entry, now: now) else { return }
        discard()
    }

    fileprivate static func isStale(_ entry: PreloadEntry, now: Date = Date()) -> Bool {
        switch entry.state {
        case .ready:
            guard let finishedAt = entry.finishedAt else { return false }
            return now.timeIntervalSince(finishedAt) > timeToLive
        case .loading, .waiting:
            return now.timeIntervalSince(entry.requestedAt) > maxLoadTime
        case .failed:
            return true
        }
    }

    // MARK: - Safety

    /// The link-safety verdict for a preload. Only an explicit non-blocked
    /// verdict allows one; a failed check (signed out, offline, server error)
    /// returns false — no preload — and the tap still runs the browser's own
    /// check on open.
    static func safetyAllows(url: URL, client: GreenfieldClient) async -> Bool {
        // Through the guarded seam, not just the guarded request()
        // above: a non-external link never reaches the fetcher, and
        // no verdict (failed check included) means no preload.
        guard let verdict = await ModulaLinkSafety.verdict(for: url, fallbackDomain: url.host ?? "", fetch: { path in
            try? await client.authenticatedJSON("GET", path: path)
        }) else { return false }
        return verdict.level != .blocked
    }

    // MARK: - Gates ("slowly" mechanism)

    private static func requestAllowed() -> Bool {
        if let test = testGatesAllow { return test }
        return ModulaPreferences.openLinksInApp && !ModulaPreferences.dataSaver
    }

    /// Re-checked at fire time: active app, no Low Power Mode, battery not low,
    /// network up and not constrained (Low Data Mode).
    static func gatesAllowStart() -> Bool {
        if let test = testGatesAllow { return test }
        guard requestAllowed() else { return false }
        guard UIApplication.shared.applicationState == .active else { return false }
        guard !ModulaPowerMonitor.shared.lowPower else { return false }
        guard batteryAllows() else { return false }
        guard let path = currentPath, path.status == .satisfied, !path.isConstrained else { return false }
        return true
    }

    /// Unknown battery level (-1, e.g. simulator) counts as allowed; a low
    /// battery only blocks the preload while unplugged.
    private static func batteryAllows() -> Bool {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        guard device.batteryLevel >= 0, device.batteryLevel < 0.2 else { return true }
        return device.batteryState == .charging || device.batteryState == .full
    }

    // MARK: - Network path

    private static let pathMonitor: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.start(queue: DispatchQueue(label: "modula.browser.preload.path"))
        return monitor
    }()

    private static var currentPath: NWPath? { pathMonitor.currentPath }

    private static func ensurePathMonitor() { _ = pathMonitor }

    // MARK: - System discard triggers

    private static var observersRegistered = false
    private static var observerTokens: [NSObjectProtocol] = []

    private static func ensureObservers() {
        guard !observersRegistered else { return }
        observersRegistered = true
        let center = NotificationCenter.default
        observerTokens = [
            center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in ModulaBrowserPreload.discard() }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in ModulaBrowserPreload.discard() }
            }
        ]
    }

    // MARK: - Configuration

    /// The preloaded view's configuration: the shared pool + the current data
    /// store, exactly like a browser page (`ModulaBrowserWarmup.makeConfiguration()`),
    /// plus the browser page's content defaults. Keep in sync with
    /// `ModulaWebPage.init` — the preload must not autoplay media or open
    /// windows while hidden.
    static func preloadConfiguration() -> WKWebViewConfiguration {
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
        return configuration
    }

    /// URLs match ignoring the fragment: a `#section` difference is the same page.
    static func normalized(_ url: URL) -> String {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        return components?.url?.absoluteString ?? url.absoluteString
    }
}

/// One held preload: the hidden view plus its load state. The entry is the
/// view's navigation delegate only while preloading; `take(for:)` detaches it
/// before the browser adopts the view.
@MainActor
fileprivate final class PreloadEntry: NSObject, WKNavigationDelegate {
    let url: URL
    var webView: WKWebView?
    var state: ModulaBrowserPreload.State = .waiting
    var requestedAt = Date()
    var finishedAt: Date?
    var startTask: Task<Void, Never>?
    var ttlTask: Task<Void, Never>?

    init(url: URL) { self.url = url }

    func startLoading() {
        let view = WKWebView(frame: .zero, configuration: ModulaBrowserPreload.preloadConfiguration())
        view.navigationDelegate = self
        webView = view
        state = .loading
        view.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30))
        // Kill switch: a load that never finishes is discarded, never handed over.
        ttlTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(ModulaBrowserPreload.maxLoadTime))
            guard ModulaBrowserPreload.currentURL.map(ModulaBrowserPreload.normalized) == ModulaBrowserPreload.normalized(url) else { return }
            ModulaBrowserPreload.discardIfStale()
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.state = .ready
            self.finishedAt = Date()
            // TTL: a ready preload goes stale; a tap after that does a normal load.
            self.ttlTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(ModulaBrowserPreload.timeToLive))
                guard ModulaBrowserPreload.currentURL.map(ModulaBrowserPreload.normalized) == ModulaBrowserPreload.normalized(url),
                      state == .ready else { return }
                ModulaBrowserPreload.discard()
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.fail() }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.fail() }
    }

    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor in self.fail() }
    }

    private func fail() {
        if state != .ready { state = .failed }
    }
}
