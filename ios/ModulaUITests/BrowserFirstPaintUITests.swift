import CoreGraphics
import ImageIO
import XCTest

/// Browser speed (first-paint UI test, PR 6): the in-app browser opens
/// `--debug-browser` with the KLCC URL and the web area actually paints.
///
/// What it asserts, in order:
/// 1. The browser sheet presents (the `browser` accessibility identifier
///    appears) — so a failure here means presentation broke, not paint.
/// 2. The central web area stops being uniform — i.e. the page really
///    painted (hero text / photo), not just a blank sheet sitting over the
///    onboarding. A blank web view is one flat colour (white in light
///    mode, black in dark mode); a painted KLCC page has dark text and a
///    photo on a light background, so the brightness range across the
///    sampled grid jumps from ~0 to well over 100.
///
/// Threshold rationale — read this before tightening it:
/// Measured present → first paint on this simulator across the PR 1–5
/// runs is ~0.9–2.7 s mid with ~±2 s run-to-run variance; the worst
/// observed upper bounds are 4.40 s (KLCC, cache-clear arm) and 4.82 s
/// (example.org control). A tight bound (say 5 s) would flake on a loaded
/// machine — PR 5's repeat round took ~45 s just to get past the splash
/// and its screenshot cadence degraded to 1–3 s. The first run of this
/// very test proved the point: on a storm-degraded network the page
/// painted only ~30 s after presentation (the final poll read range 236,
/// the run before it a healthy ~2 s), and the 30 s bound failed a page
/// that did paint. So this test asserts paint happens at all within 60 s
/// of presentation: more than 12× the observed worst case on a healthy
/// machine, so it passes reliably (expected ~1–5 s) while still catching
/// a real regression — a web view that never paints, a load that fails, a
/// blank sheet. This test is the "does it paint" regression guard; the
/// performance benchmark is the in-app telemetry line (`BrowserTiming`,
/// category `BrowserTiming`), not this test.
///
/// Two consecutive painted polls (0.5 s apart) are required, so a single
/// transient frame — e.g. the 0.46 s Liquid Glass morph veil mid-flight —
/// cannot pass the test on its own. (Measured blank ranges after
/// presentation are 0–5; painted KLCC reads 233–236, so the 25 threshold
/// below sits far above blank noise and far below a real paint.)
final class BrowserFirstPaintUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The KLCC URL from the investigation: the post links to the
    /// redirecting host (`new.kl-cc.co.uk` 301s to `www.kl-cc.co.uk`),
    /// so this also exercises the redirect path.
    private let klccURL = "https://www.new.kl-cc.co.uk/"

    /// Paint counts when the central web area's brightness range clears
    /// this (0–255 scale). A blank sheet measures ~0–3; a painted KLCC
    /// page measures >100. The bound sits far above blank noise and far
    /// below a real paint, on purpose — see the class comment.
    private let paintedRangeThreshold: Double = 25

    /// How long the browser sheet may take to appear after launch, and
    /// how long the page may then take to paint. Both are generous on
    /// purpose (see the class comment); the test returns as soon as the
    /// condition is met, so a healthy run takes ~10 s total.
    private let presentTimeout: TimeInterval = 30
    private let paintTimeout: TimeInterval = 60
    private let pollInterval: TimeInterval = 0.5

    @MainActor
    func testBrowserFirstPaint() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-skip-first-run", "--debug-browser", klccURL]
        let launchedAt = Date()
        app.launch()

        // 1. The sheet presents. (The DEBUG harness presents ~3 s after
        // first frame; cold bootstrap variance is why this waits 30 s.)
        let browser = app.descendants(matching: .any)["browser"].firstMatch
        guard browser.waitForExistence(timeout: presentTimeout) else {
            print("BROWSER_TREE_BEGIN\n\(app.debugDescription)\nBROWSER_TREE_END")
            XCTFail("Browser sheet never presented after --debug-browser \(klccURL)")
            return
        }
        let presentedAt = Date()
        print("BROWSER_FIRST_PAINT presentedAfterLaunch=\(Int(presentedAt.timeIntervalSince(launchedAt) * 1000))ms")

        // 2. The web area actually paints.
        var paintedAt: Date?
        var consecutivePainted = 0
        var polls = 0
        let deadline = presentedAt.addingTimeInterval(paintTimeout)
        var lastRange: Double?
        while Date() < deadline {
            if let range = webAreaBrightnessRange(in: app.screenshot()) {
                polls += 1
                lastRange = range
                if range > paintedRangeThreshold {
                    if consecutivePainted == 0 {
                        print("BROWSER_FIRST_PAINT firstPaintedPoll range=\(String(format: "%.1f", range))")
                    }
                    consecutivePainted += 1
                    if consecutivePainted >= 2 {
                        paintedAt = Date()
                        break
                    }
                } else {
                    consecutivePainted = 0
                }
            }
            Thread.sleep(forTimeInterval: pollInterval)
        }
        guard let paintedAt else {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "browser-never-painted"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Browser sheet presented but the web area never painted within \(Int(paintTimeout))s " +
                "(polls: \(polls), last brightness range: \(lastRange.map { String(format: "%.1f", $0) } ?? "n/a"), " +
                "threshold: \(paintedRangeThreshold))")
            return
        }
        let paintMs = Int(paintedAt.timeIntervalSince(presentedAt) * 1000)
        print("BROWSER_FIRST_PAINT presentToPaint=\(paintMs)ms range=\(lastRange.map { String(format: "%.1f", $0) } ?? "n/a")")
        XCTAssertLessThanOrEqual(paintMs, Int(paintTimeout * 1000),
            "First paint took \(paintMs)ms after presentation (limit \(Int(paintTimeout * 1000))ms)")
    }

    /// Brightness range (max − min, 0–255) across a grid sampled from the
    /// central web area of a screenshot. The region (x 20–80%, y 25–70%)
    /// stays clear of the URL pill, the bottom bar and the screen edges.
    /// Returns nil when the screenshot cannot be decoded.
    private func webAreaBrightnessRange(in screenshot: XCUIScreenshot) -> Double? {
        let data = screenshot.pngRepresentation
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.bitsPerComponent == 8, image.bitsPerPixel >= 24 else { return nil }
        let width = image.width, height = image.height
        // Crop to the central web area, then read known-format RGBA8
        // pixels — never assume the PNG decode's byte order.
        let crop = CGRect(x: width * 20 / 100, y: height * 25 / 100,
                          width: width * 60 / 100, height: height * 45 / 100)
        let cropWidth = Int(crop.width), cropHeight = Int(crop.height)
        guard cropWidth > 0, cropHeight > 0,
              let context = CGContext(data: nil, width: cropWidth, height: cropHeight,
                                      bitsPerComponent: 8, bytesPerRow: cropWidth * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data else { return nil }
        context.draw(image, in: CGRect(x: -crop.origin.x, y: -crop.origin.y,
                                       width: CGFloat(width), height: CGFloat(height)))
        let bytes = pixels.bindMemory(to: UInt8.self, capacity: cropWidth * cropHeight * 4)
        var minBrightness = Double.greatestFiniteMagnitude
        var maxBrightness = -Double.greatestFiniteMagnitude
        // Every 8th pixel in each direction: ~a hundred samples, plenty
        // to tell a painted page (text + photo) from a flat blank.
        let step = 8
        for y in stride(from: 0, to: cropHeight, by: step) {
            for x in stride(from: 0, to: cropWidth, by: step) {
                let offset = (y * cropWidth + x) * 4
                let brightness = (Double(bytes[offset]) + Double(bytes[offset + 1]) + Double(bytes[offset + 2])) / 3
                minBrightness = min(minBrightness, brightness)
                maxBrightness = max(maxBrightness, brightness)
            }
        }
        guard maxBrightness >= 0, minBrightness < Double.greatestFiniteMagnitude else { return nil }
        return maxBrightness - minBrightness
    }
}
