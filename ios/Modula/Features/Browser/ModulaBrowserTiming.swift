import Foundation
import os

/// Browser speed (telemetry, PR 6 of the fix plan): tap → present → first
/// paint for one in-app browser open, as one `os_log` line.
///
/// The earlier PRs measured the browser with screenshots and stopwatches
/// (see `~/workspace/inbrowser-speed/REPORT.md` and the PR 1–5 reports);
/// this makes the measurement live in the app, so any open — on any device,
/// not just a simulator run — can be timed from the log.
///
/// Phases, in order:
/// * `tap` — the link tap, noted in `ModulaLinkRouter.open` (the single
///   entry point for post, chat, bio, comment and notification links). The
///   DEBUG harness (`--debug-browser`) presents with no tap, so that phase
///   is absent there and the line says so by omitting `tap-present`.
/// * `presented` — the browser sheet is on screen (view `.onAppear`).
/// * `committed` — the navigation committed (`WKNavigationDelegate`
///   `didCommit`), i.e. the first bytes are in and the WebContent process
///   is rendering. The closest in-app signal before paint.
/// * `firstPaint` / `firstContentfulPaint` — the real paint entries from
///   the page's own `PerformanceObserver` (`type: 'paint'`, `buffered`),
///   installed by `ModulaWebPage` at commit (and re-tried at finish, which
///   still sees buffered entries). Converted to wall-clock time with the
///   `performance.now()` anchor captured by the same `evaluateJavaScript`
///   call that installs the observer. If the page never reports paint
///   (non-HTML content, script blocked), the keys are simply absent.
/// * `finished` — the main-frame load finished (`didFinish`); the closest
///   in-app proxy for the "fully rendered" marker the screenshot runs
///   measured. A failed load marks `failed` instead.
///
/// One line per open, emitted at finish / failure, or 10 s after first
/// paint if the load never finishes — never twice (`emitted` guard).
///
/// Privacy: the line carries the **host only** (`url.host`, lowercased) —
/// never the path, query, or full URL — plus three booleans that explain
/// the number (`preloaded`, the cache mode). Nothing leaves the device:
/// this is `os_log` only, no analytics pipeline, no server.
///
/// How to read it (simulator):
/// ```
/// xcrun simctl spawn booted log stream \
///   --predicate 'subsystem == "Modula" AND category == "BrowserTiming"' \
///   --level info
/// ```
/// then open a link (or launch with `--debug-browser <url>`). One line
/// per open, e.g.:
/// ```
/// browser timing host=kl-cc.co.uk preloaded=no cache=private tap-present=182ms present-commit=96ms present-paint=1873ms present-fcp=2011ms present-finish=2840ms
/// ```
/// All `present-*` values are milliseconds from the sheet appearing;
/// a `present-paint` of 0 means the page had already painted before the
/// sheet arrived (a preloaded open — the paint predates presentation, and
/// elapsed times clamp at 0 rather than going negative).
///
/// `@MainActor`: every access is MainActor-confined in practice (the link
/// router, the web page, the tests), and the pending-tap clock is shared
/// mutable state — it must not be touched from a background thread.
@MainActor
struct ModulaBrowserTiming {
    /// One phase of a browser open. `tap` is the only phase that may be
    /// absent (DEBUG harness opens have no tap).
    enum Phase {
        case tap
        case presented
        case committed
        case firstPaint
        case firstContentfulPaint
        case finished
        case failed
    }

    private static let log = Logger(subsystem: "Modula", category: "BrowserTiming")

    /// The host only, lowercased — never the path, query, or full URL.
    let host: String
    /// The open adopted a speculative preload (PR 2) instead of a cold load.
    let preloaded: Bool
    /// The cache switch (PR 5) was on for this open: persistent store.
    let cachePersistent: Bool

    private(set) var tapAt: Date?
    private(set) var presentedAt: Date?
    private(set) var committedAt: Date?
    private(set) var firstPaintAt: Date?
    private(set) var firstContentfulPaintAt: Date?
    private(set) var finishedAt: Date?
    private(set) var failedAt: Date?
    /// True once the line has gone out — an open is logged exactly once.
    private(set) var emitted = false

    init(url: URL, preloaded: Bool, cachePersistent: Bool, now: Date = Date()) {
        self.host = url.host?.lowercased() ?? ""
        self.preloaded = preloaded
        self.cachePersistent = cachePersistent
        self.tapAt = Self.consumeTap(for: url, at: now)
    }

    /// Record a phase. Keeps the FIRST mark only: a later in-browser
    /// navigation must not overwrite the open's first commit / first paint.
    /// Marks after the line went out are dropped — the open is done.
    mutating func mark(_ phase: Phase, at date: Date = Date()) {
        guard !emitted else { return }
        switch phase {
        case .tap: if tapAt == nil { tapAt = date }
        case .presented: if presentedAt == nil { presentedAt = date }
        case .committed: if committedAt == nil { committedAt = date }
        case .firstPaint: if firstPaintAt == nil { firstPaintAt = date }
        case .firstContentfulPaint: if firstContentfulPaintAt == nil { firstContentfulPaintAt = date }
        case .finished: if finishedAt == nil { finishedAt = date }
        case .failed: if failedAt == nil { failedAt = date }
        }
    }

    /// Milliseconds from `presentedAt` to `date`, clamped at 0: a phase
    /// that predates presentation (a preloaded page that had already
    /// painted) reads as 0, not a negative number. Rounded, not truncated:
    /// a `TimeInterval` like 2.011 s is really 2010.999… ms in binary
    /// floating point, and truncating it would report 2010.
    func milliseconds(fromPresentedTo date: Date?) -> Int? {
        guard let presentedAt, let date else { return nil }
        return max(0, Int((date.timeIntervalSince(presentedAt) * 1000).rounded()))
    }

    /// The one log line for this open. Phases that never happened are
    /// omitted (except the finish outcome, which always says what
    /// happened: `present-finish=<ms>`, `finish=pending`, or
    /// `finish=failed`).
    var logLine: String {
        var parts = [
            "browser timing",
            "host=\(host.isEmpty ? "-" : host)",
            "preloaded=\(preloaded ? "yes" : "no")",
            "cache=\(cachePersistent ? "persistent" : "private")",
        ]
        if let tapAt, let presentedAt {
            parts.append("tap-present=\(max(0, Int((presentedAt.timeIntervalSince(tapAt) * 1000).rounded())))ms")
        }
        if let ms = milliseconds(fromPresentedTo: committedAt) { parts.append("present-commit=\(ms)ms") }
        if let ms = milliseconds(fromPresentedTo: firstPaintAt) { parts.append("present-paint=\(ms)ms") }
        if let ms = milliseconds(fromPresentedTo: firstContentfulPaintAt) { parts.append("present-fcp=\(ms)ms") }
        if let ms = milliseconds(fromPresentedTo: finishedAt) {
            parts.append("present-finish=\(ms)ms")
        } else if failedAt != nil {
            parts.append("finish=failed")
        } else {
            parts.append("finish=pending")
        }
        return parts.joined(separator: " ")
    }

    /// Emits the line once. Returns false when it already went out.
    @discardableResult
    mutating func emit() -> Bool {
        guard !emitted else { return false }
        emitted = true
        // Copy out first: the log interpolation is an escaping autoclosure
        // and must not capture mutating `self`.
        let line = logLine
        Self.log.info("\(line, privacy: .public)")
        return true
    }

    /// Emits only when a paint was observed but the load never finished
    /// (or failed): the 10 s fallback, so a never-finishing page still
    /// produces its line instead of going silent. Returns false when
    /// there is nothing to emit yet, or the line already went out.
    @discardableResult
    mutating func emitIfPendingFinish() -> Bool {
        guard !emitted, firstPaintAt != nil, finishedAt == nil, failedAt == nil else { return false }
        return emit()
    }

    // MARK: - Tap clock

    /// The pending tap: the tap time `ModulaLinkRouter.open` noted, waiting
    /// for the browser open that follows it. Keyed by exact URL so a tap
    /// that hands off to an external app (universal link) never gets
    /// claimed by a later, different open; a tap older than 10 s is stale
    /// (the universal-links IPC answers in milliseconds).
    private static var pendingTap: (url: URL, at: Date)?

    /// Noted by `ModulaLinkRouter.open` for every web link, before the
    /// universal-links check — the IPC hop is on the critical path, so the
    /// tap time is taken before it, not after.
    static func noteTap(_ url: URL, at date: Date = Date()) {
        pendingTap = (url: url, at: date)
    }

    /// Consumed by the page for this open when the tap matches this URL.
    static func consumeTap(for url: URL, at now: Date = Date()) -> Date? {
        guard let pending = pendingTap else { return nil }
        guard pending.url == url, now.timeIntervalSince(pending.at) < 10 else {
            // A stale tap for this URL is dropped; a tap for a different
            // URL is left pending — its own open may still claim it.
            if pending.url == url { pendingTap = nil }
            return nil
        }
        pendingTap = nil
        return pending.at
    }

    /// Tests only.
    static func resetForTests() {
        pendingTap = nil
    }

    // MARK: - Paint clock

    /// Converts a `PerformanceObserver` paint entry's `startTime`
    /// (milliseconds since the page's time origin) to a wall-clock `Date`,
    /// using the anchor captured when the observer was installed: the wall
    /// time and `performance.now()` returned by the same
    /// `evaluateJavaScript` call.
    static func paintDate(anchorWall: Date, anchorPerformanceNow: Double, entryStartTime: Double) -> Date {
        anchorWall.addingTimeInterval((entryStartTime - anchorPerformanceNow) / 1000)
    }
}
