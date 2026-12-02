import XCTest
@testable import Modula

/// Browser speed (telemetry, PR 6): tap → present → first paint for one
/// in-app browser open, as one `os_log` line (`Logger(subsystem: "Modula",
/// category: "BrowserTiming")`, `.info` so a plain `log stream` shows it).
/// The recorder is a pure value type: phase math, the log-line shape, and
/// the privacy rule (host only — never the path, query, or full URL) are
/// all testable without a `WKWebView`. The wiring — tap noted in
/// `ModulaLinkRouter.open`, phases marked from `ModulaWebPage`'s navigation
/// delegate and paint observer, presented marked from the view's
/// `.onAppear` — is verified on the simulator (the telemetry line appears
/// in `log stream` with sane phase timings), not here: `ModulaWebPage` is
/// fileprivate to `ModulaInAppBrowser.swift`.
@MainActor
final class BrowserTimingTests: XCTestCase {
    private let url = URL(string: "https://www.new.kl-cc.co.uk/some/page?x=1&secret=2")!

    override func tearDown() async throws {
        ModulaBrowserTiming.resetForTests()
        try await super.tearDown()
    }

    /// Fixed clock: tap at t=0, presented at 182 ms, commit at 278 ms,
    /// first paint at 2055 ms, first contentful paint at 2193 ms, finish
    /// at 3022 ms.
    private func fullTiming() -> ModulaBrowserTiming {
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
        ModulaBrowserTiming.noteTap(url, at: t0)
        var timing = ModulaBrowserTiming(url: url, preloaded: false, cachePersistent: false, now: t0)
        timing.mark(.presented, at: t0.addingTimeInterval(0.182))
        timing.mark(.committed, at: t0.addingTimeInterval(0.278))
        timing.mark(.firstPaint, at: t0.addingTimeInterval(2.055))
        timing.mark(.firstContentfulPaint, at: t0.addingTimeInterval(2.193))
        timing.mark(.finished, at: t0.addingTimeInterval(3.022))
        return timing
    }

    func testPhaseElapsedMathIsExact() {
        let timing = fullTiming()
        XCTAssertEqual(timing.milliseconds(fromPresentedTo: timing.committedAt), 96)
        XCTAssertEqual(timing.milliseconds(fromPresentedTo: timing.firstPaintAt), 1873)
        XCTAssertEqual(timing.milliseconds(fromPresentedTo: timing.firstContentfulPaintAt), 2011)
        XCTAssertEqual(timing.milliseconds(fromPresentedTo: timing.finishedAt), 2840)
    }

    func testLogLineShape() {
        let line = fullTiming().logLine
        XCTAssertEqual(
            line,
            "browser timing host=www.new.kl-cc.co.uk preloaded=no cache=private " +
            "tap-present=182ms present-commit=96ms present-paint=1873ms " +
            "present-fcp=2011ms present-finish=2840ms"
        )
    }

    func testLogLineNeverContainsURLPathOrQuery() {
        // The URL above carries a path and a query (with a `secret`
        // value); the line must carry the host only.
        let line = fullTiming().logLine
        XCTAssertTrue(line.contains("host=www.new.kl-cc.co.uk"))
        XCTAssertFalse(line.contains("/some/page"))
        XCTAssertFalse(line.contains("x=1"))
        XCTAssertFalse(line.contains("secret"))
        XCTAssertFalse(line.contains("https://"))
    }

    func testHostIsLowercased() {
        let timing = ModulaBrowserTiming(
            url: URL(string: "https://WWW.Example.COM/")!,
            preloaded: false, cachePersistent: false
        )
        XCTAssertEqual(timing.host, "www.example.com")
        XCTAssertTrue(timing.logLine.contains("host=www.example.com"))
    }

    func testNoTapMeansNoTapPresentKey() {
        // The DEBUG harness presents with no tap: the line must not invent
        // a tap time — it just omits the key.
        var timing = ModulaBrowserTiming(url: url, preloaded: false, cachePersistent: false)
        timing.mark(.presented)
        timing.mark(.finished)
        XCTAssertFalse(timing.logLine.contains("tap-present"))
        XCTAssertTrue(timing.logLine.contains("present-finish="))
    }

    func testPreloadedAndPersistentCacheAreLogged() {
        var timing = ModulaBrowserTiming(url: url, preloaded: true, cachePersistent: true)
        timing.mark(.presented)
        timing.mark(.finished)
        XCTAssertTrue(timing.logLine.contains("preloaded=yes"))
        XCTAssertTrue(timing.logLine.contains("cache=persistent"))
    }

    func testMissingPhasesAreOmittedAndFinishStaysPending() {
        var timing = ModulaBrowserTiming(url: url, preloaded: false, cachePersistent: false)
        timing.mark(.presented)
        let line = timing.logLine
        XCTAssertFalse(line.contains("present-commit"))
        XCTAssertFalse(line.contains("present-paint"))
        XCTAssertFalse(line.contains("present-fcp"))
        XCTAssertFalse(line.contains("present-finish"))
        XCTAssertTrue(line.contains("finish=pending"))
    }

    func testFailedLoadReportsFinishFailed() {
        var timing = ModulaBrowserTiming(url: url, preloaded: false, cachePersistent: false)
        timing.mark(.presented)
        timing.mark(.committed)
        timing.mark(.failed)
        XCTAssertTrue(timing.logLine.contains("present-commit="))
        XCTAssertTrue(timing.logLine.contains("finish=failed"))
        XCTAssertFalse(timing.logLine.contains("present-finish="))
    }

    func testFirstMarkWins() {
        // A later in-browser navigation must not overwrite the open's
        // first commit / first paint.
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
        var timing = ModulaBrowserTiming(url: url, preloaded: false, cachePersistent: false, now: t0)
        timing.mark(.presented, at: t0)
        timing.mark(.committed, at: t0.addingTimeInterval(0.1))
        timing.mark(.committed, at: t0.addingTimeInterval(5.0))
        timing.mark(.firstPaint, at: t0.addingTimeInterval(1.0))
        timing.mark(.firstPaint, at: t0.addingTimeInterval(6.0))
        XCTAssertEqual(timing.milliseconds(fromPresentedTo: timing.committedAt), 100)
        XCTAssertEqual(timing.milliseconds(fromPresentedTo: timing.firstPaintAt), 1000)
    }

    func testPaintBeforePresentClampsToZero() {
        // A preloaded page can paint before the sheet arrives; the elapsed
        // time is 0, never negative.
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
        var timing = ModulaBrowserTiming(url: url, preloaded: true, cachePersistent: false, now: t0)
        timing.mark(.firstPaint, at: t0.addingTimeInterval(-1.5))
        timing.mark(.presented, at: t0)
        XCTAssertEqual(timing.milliseconds(fromPresentedTo: timing.firstPaintAt), 0)
        XCTAssertTrue(timing.logLine.contains("present-paint=0ms"))
    }

    func testEmitOnlyOnce() {
        var timing = fullTiming()
        XCTAssertTrue(timing.emit())
        XCTAssertTrue(timing.emitted)
        XCTAssertFalse(timing.emit())
    }

    func testMarksAfterEmitAreDropped() {
        var timing = fullTiming()
        XCTAssertTrue(timing.emit())
        let line = timing.logLine
        timing.mark(.finished, at: Date(timeIntervalSinceReferenceDate: 2_000_000))
        XCTAssertEqual(timing.logLine, line)
    }

    func testEmitIfPendingFinishOnlyWhenPaintedAndUnfinished() {
        var unpainted = ModulaBrowserTiming(url: url, preloaded: false, cachePersistent: false)
        unpainted.mark(.presented)
        XCTAssertFalse(unpainted.emitIfPendingFinish())
        XCTAssertFalse(unpainted.emitted)

        var painted = ModulaBrowserTiming(url: url, preloaded: false, cachePersistent: false)
        painted.mark(.presented)
        painted.mark(.firstPaint)
        XCTAssertTrue(painted.emitIfPendingFinish())
        XCTAssertTrue(painted.emitted)
        XCTAssertTrue(painted.logLine.contains("finish=pending"))
        XCTAssertFalse(painted.emitIfPendingFinish())

        var finished = ModulaBrowserTiming(url: url, preloaded: false, cachePersistent: false)
        finished.mark(.presented)
        finished.mark(.firstPaint)
        finished.mark(.finished)
        XCTAssertFalse(finished.emitIfPendingFinish())
    }

    func testTapConsumedOnlyForMatchingURL() {
        let other = URL(string: "https://example.com/")!
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
        ModulaBrowserTiming.noteTap(url, at: t0)
        // A different open must not claim this tap.
        let mismatched = ModulaBrowserTiming(url: other, preloaded: false, cachePersistent: false, now: t0)
        XCTAssertNil(mismatched.tapAt)
        // The tap is still pending for its own URL.
        let matched = ModulaBrowserTiming(url: url, preloaded: false, cachePersistent: false, now: t0)
        XCTAssertEqual(matched.tapAt, t0)
        // And consumed: a second open for the same URL gets no tap.
        let second = ModulaBrowserTiming(url: url, preloaded: false, cachePersistent: false, now: t0)
        XCTAssertNil(second.tapAt)
    }

    func testStaleTapIsIgnored() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
        ModulaBrowserTiming.noteTap(url, at: t0)
        // 11 s later (past the 10 s window): a tap that handed off to an
        // external app must not be claimed by a later open.
        let timing = ModulaBrowserTiming(url: url, preloaded: false, cachePersistent: false, now: t0.addingTimeInterval(11))
        XCTAssertNil(timing.tapAt)
    }

    func testPaintDateAnchorMath() {
        // Observer installed at wall time W when performance.now() read
        // 1200 ms; a paint entry with startTime 3055 ms happened
        // (3055 − 1200) = 1855 ms after the install.
        let anchorWall = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let date = ModulaBrowserTiming.paintDate(
            anchorWall: anchorWall, anchorPerformanceNow: 1200, entryStartTime: 3055
        )
        XCTAssertEqual(date.timeIntervalSince(anchorWall), 1.855, accuracy: 0.001)
    }
}
