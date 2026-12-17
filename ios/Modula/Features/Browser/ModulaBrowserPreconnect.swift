import Foundation
import Network
import UIKit
import os

/// Transport preconnect (browser speed, PR 4 of the fix plan).
///
/// When a post link becomes visible — link card, structured-link preview, or a
/// raw URL in the post text — open a throwaway `NWConnection` to the link's
/// host on port 443 and let the TLS handshake complete, then close it. No
/// HTTP request is ever sent: no path or query leaves the device, no cookies,
/// nothing is fetched or rendered. What the tap can reuse afterwards is the
/// system DNS cache (and, on cellular, a woken radio / evaluated network
/// path); the TCP connection and the TLS session themselves are thrown away
/// with the socket.
///
/// Honest limit of the mechanism, measured on the simulator (see the PR
/// body): `WKWebView` does its own networking inside the WebContent process,
/// so it cannot adopt this socket. A preconnect saves the tap exactly one DNS
/// lookup — a few ms on simulator Wi-Fi, up to ~200 ms plus radio wake on
/// cellular — and nothing else. It does not warm the web view's own connection
/// pool; the mechanism that does that is the speculative preload (PR 2), which
/// already covers link cards. This step is the cheap fallback for the links
/// the preload does not cover, and its trigger sites are shared with the
/// preload so a future step can extend the preload to those surfaces instead.
///
/// What it does NOT do:
/// * It does not follow redirects. A preconnect to `new.kl-cc.co.uk` warms
///   nothing for `www.kl-cc.co.uk`, which is where the KLCC tap actually
///   lands after the 301 — the tap still pays full setup for the redirect
///   host. (Site-side fix, not app code.)
/// * It does not double-connect when a preload is already live for the same
///   host: `request` is skipped while `ModulaBrowserPreload` holds a
///   `.loading` or `.ready` preload for that host (the follow-up noted in
///   PR #345's body). A merely `.waiting` preload has not connected to
///   anything yet, so it does not block a preconnect — the preconnect's DNS
///   result is then reused by the preload's own load a moment later.
///
/// Cheap and cancellable, following the preload's restraint model:
/// * At most 2 concurrent handshakes; a third visible link is dropped (a
///   later appearance retries). One active preconnect per host; a host that
///   completed within the last 60 s is not preconnected again.
/// * A handshake that has not completed in 10 s is cancelled.
/// * Cancelled when its link scrolls away (`cancel(for:)`), when any browser
///   opens (`cancelAll()` from `ModulaBrowserPresenter.present`), on memory
///   warning, and when the app backgrounds.
/// * Gates: "Open links in Modula" on, Data Saver off, app active, Low Power
///   Mode off, network not constrained (Low Data Mode). Cellular is allowed
///   — a single handshake is ~1–2 KB, and cellular is where the DNS saving
///   is largest. No link-safety verdict is required: no content is fetched.
///   No battery gate: the cost is one handshake, not a page load.
/// * The network path is fail-open while unknown (`NWPathMonitor` has not
///   reported yet): a cheap handshake is allowed rather than skipped.
///   A known-constrained path still blocks it.
@MainActor
enum ModulaBrowserPreconnect {
    /// At most this many handshakes in flight at once.
    static var maxConcurrent = 2
    /// A handshake that has not completed by now is cancelled.
    static var handshakeTimeout: TimeInterval = 10
    /// Do not preconnect to a host that completed within this window.
    static var recentWindow: TimeInterval = 60

    /// Tests only: when set, replaces all gates.
    static var testGatesAllow: Bool?
    /// Tests only: when true, requests are recorded as active but no real
    /// connection is started, so cap / cancel / dedup are deterministic.
    static var testHoldConnections = false

    private static let log = Logger(subsystem: "Modula", category: "BrowserPreconnect")

    /// In-flight handshakes, keyed by lowercased host.
    private static var active: [String: PreconnectEntry] = [:]
    /// Hosts whose handshake completed recently (DNS cache is warm).
    private static var recent: [String: Date] = [:]

    /// Test seams.
    static var activeHosts: [String] { Array(active.keys) }
    static var recentHosts: [String] { Array(recent.keys) }

    /// Reset everything (tests only).
    static func resetForTests() {
        cancelAll()
        recent.removeAll()
        testGatesAllow = nil
        testHoldConnections = false
    }

    // MARK: - Request / cancel

    /// Preconnect to `url`'s host (DNS + TLS, no fetch). A no-op when the
    /// gates fail, a preload is already live for the host, a preconnect for
    /// the host is already in flight or recently completed, or the
    /// concurrency cap is reached.
    static func request(_ url: URL) {
        guard ModulaIncomingLink.isExternalWeb(url) else { return }
        ensureObservers()
        ensurePathMonitor()
        guard let host = hostKey(url) else { return }
        guard gatesAllow() else {
            log.debug("preconnect skipped (gates): \(host, privacy: .public)")
            return
        }
        // Coordination (PR #345 follow-up): never double-connect when a
        // preload is already loading — or ready — for the same host.
        if ModulaBrowserPreload.hasActiveLoad(forHost: host) {
            log.debug("preconnect skipped (preload active): \(host, privacy: .public)")
            return
        }
        if active[host] != nil {
            return
        }
        if let completedAt = recent[host], Date().timeIntervalSince(completedAt) < recentWindow {
            return
        }
        guard active.count < maxConcurrent else {
            log.debug("preconnect skipped (cap): \(host, privacy: .public)")
            return
        }
        let entry = PreconnectEntry(host: host)
        active[host] = entry
        if testHoldConnections { return }
        log.debug("preconnect start: \(host, privacy: .public)")
        let connection = NWConnection(host: NWEndpoint.Host(host), port: .https, using: .tls)
        entry.connection = connection
        connection.stateUpdateHandler = { [weak entry] state in
            guard let entry else { return }
            Task { @MainActor in
                switch state {
                case .ready:
                    ModulaBrowserPreconnect.connectionDidBecomeReady(entry)
                case .failed:
                    ModulaBrowserPreconnect.connectionDidFail(entry)
                case .cancelled:
                    ModulaBrowserPreconnect.connectionDidCancel(entry)
                default:
                    break
                }
            }
        }
        connection.start(queue: preconnectQueue)
        // Kill switch: a handshake that never completes is cancelled, never kept.
        let id = entry.id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(handshakeTimeout))
            guard let current = active[host], current.id == id else { return }
            log.debug("preconnect timeout: \(host, privacy: .public)")
            current.cancelConnection()
        }
    }

    /// Drop the in-flight preconnect for `url`'s host (link scrolled away).
    /// A no-op for any other host.
    static func cancel(for url: URL) {
        guard let host = hostKey(url), let entry = active[host] else { return }
        active.removeValue(forKey: host)
        entry.cancelConnection()
    }

    /// Drop every in-flight preconnect (any browser open, memory warning,
    /// app background). A tap must never leave a handshake competing with
    /// the foreground page load.
    static func cancelAll() {
        guard !active.isEmpty else { return }
        let entries = active
        active.removeAll()
        for entry in entries.values { entry.cancelConnection() }
    }

    // MARK: - Connection outcomes

    /// The handshake completed: DNS + TLS are done. The socket is closed —
    /// WebKit cannot adopt it — and the host is remembered so a scroll
    /// bounce does not repeat the handshake while the DNS cache is warm.
    private static func connectionDidBecomeReady(_ entry: PreconnectEntry) {
        guard active[entry.host]?.id == entry.id else { return }
        active.removeValue(forKey: entry.host)
        recent[entry.host] = Date()
        let milliseconds = Int(Date().timeIntervalSince(entry.startedAt) * 1000)
        log.info("preconnect ready: \(entry.host, privacy: .public) in \(milliseconds) ms")
        entry.cancelConnection()
    }

    private static func connectionDidFail(_ entry: PreconnectEntry) {
        guard active[entry.host]?.id == entry.id else { return }
        active.removeValue(forKey: entry.host)
        log.debug("preconnect failed: \(entry.host, privacy: .public)")
    }

    private static func connectionDidCancel(_ entry: PreconnectEntry) {
        guard active[entry.host]?.id == entry.id else { return }
        active.removeValue(forKey: entry.host)
    }

    // MARK: - Gates

    private static func gatesAllow() -> Bool {
        if let test = testGatesAllow { return test }
        guard ModulaPreferences.openLinksInApp else {
            log.debug("preconnect skipped (openLinksInApp off)")
            return false
        }
        guard !ModulaPreferences.dataSaver else {
            log.debug("preconnect skipped (Data Saver on)")
            return false
        }
        guard UIApplication.shared.applicationState == .active else {
            log.debug("preconnect skipped (app not active)")
            return false
        }
        guard !ModulaPowerMonitor.shared.lowPower else {
            log.debug("preconnect skipped (Low Power Mode)")
            return false
        }
        // Fail-open while the path is unknown (the monitor has not reported
        // its first update yet — a fresh monitor's currentPath can read
        // unsatisfied before the first update arrives); a known-constrained
        // path (Low Data Mode) or a known-unsatisfied one still blocks it.
        if pathHasReported, let path = currentPath, (path.status != .satisfied || path.isConstrained) {
            log.debug("preconnect skipped (network constrained or unsatisfied)")
            return false
        }
        return true
    }

    /// Lowercased host for http(s) URLs only.
    private static func hostKey(_ url: URL) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url.host?.lowercased()
    }

    // MARK: - Network path

    private static let preconnectQueue = DispatchQueue(label: "modula.browser.preconnect")

    private static let pathMonitor: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { _ in
            Task { @MainActor in pathHasReported = true }
        }
        monitor.start(queue: DispatchQueue(label: "modula.browser.preconnect.path"))
        return monitor
    }()

    /// True once the path monitor has delivered its first update. Until then
    /// the path is unknown and the gate fails open (see `gatesAllow()`).
    private static var pathHasReported = false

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
                Task { @MainActor in ModulaBrowserPreconnect.cancelAll() }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in ModulaBrowserPreconnect.cancelAll() }
            }
        ]
    }
}

/// One in-flight handshake: the throwaway connection plus its start time.
/// The entry is the unit the manager tracks; the connection's state handler
/// only ever acts on it when it is still the current entry for its host
/// (checked by `id`), so a stale callback can never cancel or forget a
/// newer preconnect for the same host.
@MainActor
fileprivate final class PreconnectEntry {
    let id = UUID()
    let host: String
    let startedAt = Date()
    var connection: NWConnection?

    init(host: String) { self.host = host }

    func cancelConnection() {
        connection?.cancel()
        connection = nil
    }
}
