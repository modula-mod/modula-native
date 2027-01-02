import SwiftUI
import UIKit
import CoreSpotlight
import os
import UserNotifications

@main
struct ModulaApp: App {
    @UIApplicationDelegateAdaptor(ModulaAppDelegate.self) private var appDelegate
    @State private var environment = AppEnvironment()

    init() {
        // Find 60: TipKit configures once, before any tip can render;
        // a reset requested by an account change or Replay tips is
        // applied here, the only point resetDatastore() takes effect.
        ModulaTips.configureAtLaunch()
    }

    var body: some Scene {
        WindowGroup {
            AppGateHost()
                .modifier(CallOverlayHost())
                .environment(environment)
                // t169u: no accent on controls — back, menus, toolbar icons and links use the label colour.
                .tint(.primary)
                // …except switches: every Toggle uses the app accent (Settings → Appearance).
                .toggleStyle(SettingsHapticToggleStyle())
                .preferredColorScheme(environment.appearance.colorScheme)
                // Web links anywhere in the app open in the Modula browser (Settings → Links).
                .environment(\.openURL, OpenURLAction { url in ModulaLinkRouter.handle(url, source: nil) })
                .onAppear {
                    ModulaPerf.mark("firstFrame")
                    #if DEBUG
                    if ProcessInfo.processInfo.environment["MODULA_HOSTED_CI"] != "1" {
                        MainThreadHangWatchdog.start()
                    }
                    #endif
                    ModulaBrowserPresenter.shared.environment = environment
                    ModulaLiveAppearance.shared.store = environment.appearance
                    appDelegate.environment = environment
                    // Speed: quick actions are refreshed by bootstrapLaunch's deferred utility task;
                    // doing it here as well ran it on the first-frame path twice.
                    // Speed (browser): spin up the shared WebContent process while idle, so the
                    // first browser open doesn't pay for a cold process spawn. Delayed off the
                    // first-frame path; the warm view runs in the shared pool (ModulaBrowserWarmup).
                    Task { @MainActor in
                        // Keep browsing data defaults off, so erase at
                        // launch what an older build or an earlier on
                        // period saved while it is off. Reads ignore
                        // stale data in the meantime; the wipe itself is
                        // asynchronous and off the first-frame path.
                        await ModulaBrowserWarmup.enforceRetentionPolicy()
                        #if DEBUG
                        // The unit host tests warm-up explicitly. Keep launch
                        // retention active, but don't race the test's own view.
                        if ProcessInfo.processInfo.environment["MODULA_HOSTED_CI"] == "1" { return }
                        #endif
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        ModulaBrowserWarmup.warm()
                    }
                }
                #if DEBUG
                .task {
                    guard let url = DebugSettingsHarness.browserURL else { return }
                    if ProcessInfo.processInfo.arguments.contains("--debug-browser-cache") {
                        // DEBUG measurement only: act as if the user turned on
                        // Settings → Links → "Keep browsing data" — the same
                        // UserDefaults key the toggle writes, so the browser
                        // opens with the persistent store. Compare against the
                        // same binary without this flag.
                        ModulaBrowserWarmup.persistentCacheEnabled = true
                    }
                    if ProcessInfo.processInfo.arguments.contains("--debug-browser-clear-data") {
                        // DEBUG measurement only: run "Clear browsing data"
                        // before presenting, so a run after a cached run shows
                        // the escape hatch working (slow again, like the
                        // first open).
                        await ModulaBrowserWarmup.clearBrowsingData()
                    }
                    if ProcessInfo.processInfo.arguments.contains("--debug-browser-preconnect") {
                        // DEBUG measurement only: simulate a visible link —
                        // preconnect to this host now, so the present ~3 s later
                        // can reuse the cached DNS. Compare against the same
                        // binary without this flag. The task fires on first
                        // frame, when the app may still be activating and
                        // the preconnect's active-app gate refuses it, so
                        // request again a second later: the repeat is a
                        // dedup no-op when the first one already went out.
                        ModulaBrowserPreconnect.request(url)
                        try? await Task.sleep(for: .seconds(1))
                        ModulaBrowserPreconnect.request(url)
                    }
                    if ProcessInfo.processInfo.arguments.contains("--debug-browser-preload") {
                        // DEBUG measurement only: start the preload now (no safety
                        // verdict — the harness runs without a session), then present
                        // once it has had time to load.
                        ModulaBrowserPreload.request(url, safetyCheck: { true })
                        try? await Task.sleep(for: .seconds(12))
                    } else {
                        // Equalised present time: the preconnect arm above already
                        // waited 1 s for the app to activate before its retry,
                        // so it sleeps 2 s here (1 + 2 = 3) while the control
                        // sleeps the full 3 s — both arms present at ~3 s after
                        // first frame, so the A/B compares the same warm-up
                        // time instead of the preconnect itself.
                        if ProcessInfo.processInfo.arguments.contains("--debug-browser-preconnect") {
                            try? await Task.sleep(for: .seconds(2))
                        } else {
                            try? await Task.sleep(for: .seconds(3))
                        }
                    }
                    var source: ModulaBrowserSource?
                    if let id = DebugSettingsHarness.browserPostID,
                       let post = try? await GreenfieldPostRepository(client: environment.client).post(id: id) {
                        source = ModulaBrowserSource(post: post, onLike: {}, onComment: {}, onRepost: {}, onSave: {}, onShare: nil)
                    }
                    ModulaBrowserPresenter.shared.present(url, source: source)
                }
                .modifier(MOL01DebugCover())
                .modifier(MOL01StudioCover())
                .modifier(MOL03StudioCover(environment: environment))
                #endif
                // Universal Links: inert until the associated-domains
                // entitlement and a live AASA file land together (neither
                // is in this build), then cold and warm opens take the
                // exact route a tapped in-app link takes.
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { environment.handleIncomingURL(url) }
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
                    handleSpotlight(id)
                }
                // Outermost on purpose: the canvas selection and the
                // Contrast & Transparency choice must reach the call
                // overlay (outside AppGateHost), every sheet and cover
                // presented from this window, and the DEBUG covers.
                // Leaves resolve against their own scheme, so a
                // forced-dark subtree never draws the light canvas.
                .modulaAppearanceEnvironment(environment.appearance)
        }
        .commands {
            ModulaKeyboardCommands(
                openCommandCenter: {
                    guard environment.gate.state == .ready else { return }
                    environment.navigation.present(.commandCenter)
                    HapticEngine.shared.play(.contextOpen)
                },
                openCreate: {
                    guard environment.gate.state == .ready else { return }
                    environment.navigation.present(.createPicker)
                },
                openSearch: {
                    guard environment.gate.state == .ready else { return }
                    environment.openRouted(.search(.root(nil)))
                }
            )
            ModulaPolishKeyboardCommands(environment: environment)
        }
    }

    private func handleSpotlight(_ identifier: String) {
        guard environment.gate.state == .ready else { return }
        if let route = ModulaSpotlightDestinations.route(for: identifier) {
            environment.openRouted(route)
            return
        }
        if identifier.hasPrefix("module:") {
            let moduleID = String(identifier.dropFirst("module:".count))
            guard environment.catalogue.installedIDs.contains(moduleID) else { return }
            environment.openRouted(.module(moduleID, localPath: nil))
        } else if identifier.hasPrefix("settings:") {
            let key = String(identifier.dropFirst("settings:".count))
            switch key {
            case "appearance": environment.openRouted(.settings(.appearance(.root)))
            case "notifications": environment.openRouted(.settings(.notifications(.root)))
            case "privacy": environment.openRouted(.settings(.privacy(.root)))
            case "accessibility": environment.openRouted(.settings(.accessibility(.root)))
            default: environment.openRouted(.settings(.root))
            }
        }
    }
}

final class ModulaAppDelegate: NSObject, UIApplicationDelegate {
    weak var environment: AppEnvironment?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if let shortcut = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
            pendingShortcut = shortcut
        }
        // Set before launch finishes so a notification that cold-launched the app is delivered.
        UNUserNotificationCenter.current().delegate = PushNotificationDelegate.shared
        // PushKit must be registered during launch so a VoIP push that woke the app is delivered.
        CallManager.shared.bootstrapAtLaunch()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in await PushNotificationController.current?.didRegister(deviceToken: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in PushNotificationController.current?.didFailToRegister(message) }
    }

    func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        ModulaPlayerPool.shared.drain()
        guard let environment else { return }
        Task { await environment.intelligence.unloadNodus() }
    }

    private var pendingShortcut: UIApplicationShortcutItem?

    func application(
        _ application: UIApplication,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(handle(shortcutItem))
    }

    func consumePendingShortcutIfNeeded() {
        guard let pendingShortcut else { return }
        _ = handle(pendingShortcut)
        self.pendingShortcut = nil
    }

    private func handle(_ shortcut: UIApplicationShortcutItem) -> Bool {
        guard let environment else { return false }
        guard environment.gate.state == .ready else { return false }
        return QuickActionRouter.handle(
            shortcut,
            navigation: environment.navigation,
            signedIn: environment.auth.isSignedIn,
            capabilities: environment.commandCapabilities()
        ) { presentation in
            environment.navigation.present(presentation)
        }
    }
}

#if DEBUG
import Darwin

/// DEBUG-only main-thread hang watchdog. When the main thread stops answering
/// for >1.2 s it signals it repeatedly and appends the main-thread backtrace to
/// Documents/hangs/hang-<ts>.txt (pull with `devicectl device copy from`).
///
/// Signal-safety contract: the SIGUSR2 handler runs in signal context on the
/// main thread and interrupts whatever it was doing — including code that
/// holds the Objective-C runtime lock (a message send in flight). The handler
/// may therefore only read storage allocated before it was installed and call
/// async-signal-safe functions. The previous handler allocated a Swift Array
/// on every sample; the first allocation triggered generic metadata
/// initialisation for the array storage type, which re-entered the ObjC
/// runtime lock and aborted the process with
/// _os_unfair_lock_recursive_abort (Modula-2026-12-18-141451.ips and
/// Modula-2026-12-18-143433.ips — both fault on exactly that path). The
/// capture buffer is now allocated and warmed up in start(), and the sample
/// header is written by the watchdog thread, outside the handler.
enum MainThreadHangWatchdog {
    nonisolated(unsafe) static var fd: Int32 = -1
    nonisolated(unsafe) static var mainThread: pthread_t?
    nonisolated(unsafe) static var lastPong = Date()
    nonisolated(unsafe) static var started = false

    /// Frames captured per sample. The storage behind `framesBuffer` is
    /// allocated once by prepareBuffers() — never inside the signal handler.
    static let sampleCapacity = 128
    nonisolated(unsafe) static var framesBuffer: UnsafeMutableBufferPointer<UnsafeMutableRawPointer?>?

    static func start() {
        // XCTest startup can briefly stall the simulator main thread. Its
        // signal handler is diagnostic only and is unsafe during that stall.
        guard !ProcessInfo.processInfo.arguments.contains("--modula-disable-hang-watchdog") else { return }
        guard !started else { return }
        started = true
        mainThread = pthread_self()
        prepareBuffers()
        signal(SIGUSR2) { _ in MainThreadHangWatchdog.captureSample() }
        let thread = Thread {
            var hangSamples = 0
            while true {
                DispatchQueue.main.async { MainThreadHangWatchdog.lastPong = Date() }
                Thread.sleep(forTimeInterval: 0.25)
                let stalled = Date().timeIntervalSince(lastPong)
                if stalled > 1.2 {
                    if hangSamples == 0 { openFile() }
                    if hangSamples < 12, fd >= 0, let main = mainThread {
                        writeSampleHeader()
                        pthread_kill(main, SIGUSR2)
                        hangSamples += 1
                    }
                } else if hangSamples > 0 {
                    if fd >= 0 { close(fd); fd = -1 }
                    hangSamples = 0
                }
            }
        }
        thread.name = "modula.hang-watchdog"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Allocates the capture buffer and performs one throwaway capture so
    /// any lazy initialisation inside backtrace()/backtrace_symbols_fd()
    /// happens here, in ordinary thread context — not later, for the first
    /// time, inside the signal handler.
    static func prepareBuffers() {
        guard framesBuffer == nil else { return }
        let buffer = UnsafeMutableBufferPointer<UnsafeMutableRawPointer?>.allocate(capacity: sampleCapacity)
        framesBuffer = buffer
        guard let base = buffer.baseAddress else { return }
        let n = backtrace(base, Int32(sampleCapacity))
        let devNull = open("/dev/null", O_WRONLY)
        if devNull >= 0 {
            backtrace_symbols_fd(base, n, devNull)
            close(devNull)
        }
    }

    /// The entire signal-handler body; also called directly by tests.
    /// Async-signal-safe by construction: reads preallocated storage and
    /// calls only backtrace()/backtrace_symbols_fd() — no Swift allocation,
    /// no type metadata initialisation, no locking.
    static func captureSample() {
        guard let base = framesBuffer?.baseAddress else { return }
        let n = backtrace(base, Int32(sampleCapacity))
        if fd >= 0 { backtrace_symbols_fd(base, n, fd) }
    }

    private static func writeSampleHeader() {
        let header = "\n--- main thread sample ---\n"
        _ = header.withCString { write(fd, $0, strlen($0)) }
    }

    private static func openFile() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("hangs", isDirectory: true)
        try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let path = docs.appendingPathComponent("hang-\(Int(Date().timeIntervalSince1970)).txt").path
        fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    }
}
#endif

// MARK: - Perf probe
// Prints `MODULA_PERF <mark> <ms since process start>` once per mark to stdout
// (visible with `devicectl device process launch --console`), plus a 1 s
// frame-hitch summary for the first ~12 s after launch. No network, no files.
@MainActor
enum ModulaPerf {
    static let processStart: Double = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date().timeIntervalSince1970 }
        let tv = info.kp_proc.p_un.__p_starttime
        return Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000
    }()
    private static var marked = Set<String>()
    private static var monitor: HitchMonitor?

    static func mark(_ name: String) {
        guard !marked.contains(name) else { return }
        marked.insert(name)
        ModulaSignpost.event("Mark", name)
        switch name {
        case "firstFrame": ModulaSignpost.end("Launch")
        case "gateReady": ModulaSignpost.end("Bootstrap")
        case "firstFeedRow": ModulaSignpost.end("FeedFirstPaint"); ModulaSignpost.end("LaunchToFeed")
        default: break
        }
        let ms = Int((Date().timeIntervalSince1970 - processStart) * 1000)
        print("MODULA_PERF \(name) \(ms)ms")
        // Settings → About → Performance shows the last launch (local only).
        UserDefaults.standard.set(ms, forKey: "modula.perf.\(name)")
        if name == "firstFrame", monitor == nil {
            let m = HitchMonitor()
            monitor = m
            m.start()
        }
    }

    final class HitchMonitor: NSObject {
        private var link: CADisplayLink?
        private var last: CFTimeInterval = 0
        private var windowStart: CFTimeInterval = 0
        private var frames = 0, hitches = 0
        private var hitchMs: Double = 0, worst: Double = 0
        private var windows = 0
        private var totalFrames = 0, totalHitches = 0
        private var totalHitchMs: Double = 0

        func start() {
            let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }

        @objc private func tick(_ l: CADisplayLink) {
            let now = l.timestamp
            if last > 0 {
                let expected = max(l.targetTimestamp - l.timestamp, 1.0 / 120.0)
                let dt = now - last
                frames += 1
                if dt > expected * 1.5 {
                    hitches += 1
                    hitchMs += (dt - expected) * 1000
                    worst = max(worst, dt * 1000)
                }
            } else { windowStart = now }
            last = now
            if now - windowStart >= 1 {
                windows += 1
                print("MODULA_PERF hitch w=\(windows) frames=\(frames) hitches=\(hitches) hitchMs=\(Int(hitchMs)) worstMs=\(Int(worst))")
                totalFrames += frames; totalHitches += hitches; totalHitchMs += hitchMs
                frames = 0; hitches = 0; hitchMs = 0; worst = 0; windowStart = now
                if windows >= 12 {
                    l.invalidate(); link = nil
                    let d = UserDefaults.standard
                    d.set(totalFrames, forKey: "modula.perf.launchFrames")
                    d.set(totalHitches, forKey: "modula.perf.launchHitches")
                    d.set(Int(totalHitchMs), forKey: "modula.perf.launchHitchMs")
                }
            }
        }
    }
}


// MARK: - Signposts (Instruments → Points of Interest / os_signpost)
/// Interval + event markers for the hot paths. Open Instruments → "Points of Interest" (or the
/// "os_signpost" instrument, subsystem `digital.modula.app.native`) to see before/after timings.
/// Intervals: Launch (AppEnvironment.init → first frame), LaunchToFeed (→ first feed row),
/// Bootstrap (bootstrapLaunch → gate ready), FeedFirstPaint (feed load → first row), ChatOpen
/// (thread appears → first messages on screen), SheetOpen (sheet content built → on screen),
/// SideSheetOpen, Request (each Greenfield call), ImageDecode. Release builds keep them: signposts
/// are near-free when no tool is recording.
enum ModulaSignpost {
    nonisolated static let signposter = OSSignposter(subsystem: "digital.modula.app.native", category: .pointsOfInterest)
    private nonisolated static let open = OSAllocatedUnfairLock(initialState: [String: OSSignpostIntervalState]())

    /// Begins `name` for `key` (one open interval per name+key; a second begin restarts it).
    nonisolated static func begin(_ name: StaticString, _ key: String = "") {
        let state = signposter.beginInterval(name, id: signposter.makeSignpostID(), "\(key, privacy: .public)")
        let slot = "\(name)|\(key)"
        open.withLock { $0[slot] = state }
    }

    nonisolated static func end(_ name: StaticString, _ key: String = "") {
        let slot = "\(name)|\(key)"
        guard let state = open.withLock({ $0.removeValue(forKey: slot) }) else { return }
        signposter.endInterval(name, state)
    }

    nonisolated static func event(_ name: StaticString, _ detail: String = "") {
        signposter.emitEvent(name, "\(detail, privacy: .public)")
    }

    /// Wraps synchronous work in an interval.
    nonisolated static func measure<T>(_ name: StaticString, _ key: String = "", _ work: () throws -> T) rethrows -> T {
        let state = signposter.beginInterval(name, id: signposter.makeSignpostID(), "\(key, privacy: .public)")
        defer { signposter.endInterval(name, state) }
        return try work()
    }
}
