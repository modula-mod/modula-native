import SwiftUI

struct AppGateHost: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @ModulaLivePalette private var palette
    @State private var showPrivacyCover = false

    var body: some View {
        ZStack {
            rootContent
            // The launch intro owns the boot splash across the gate
            // change, so its wordmark can fly onto the Home header
            // instead of being swapped for it (Andrei, 2026-12-25).
            LaunchIntroOverlay()
            if showPrivacyCover {
                PrivacyCoverView()
            }
        }
        .task {
            // `onChange(of: scenePhase)` does not fire for the phase the
            // app launches in, so time in Modula starts here as well.
            // Idempotent, so the scene-phase call that follows is a no-op.
            if scenePhase == .active, app.auth.isSignedIn { BoardStore.shared.appBecameActive() }
            await app.bootstrapLaunch()
            ModulaPerf.mark("bootstrapDone")
            ModulaSignpost.end("Bootstrap")
        }
        .onOpenURL { url in
            app.handleIncomingURL(url)
        }
        .onChange(of: scenePhase) { _, phase in
            app.handleScenePhase(phase)
            showPrivacyCover = shouldCover(phase)
        }
        .onChange(of: app.appLock.isAuthenticating) { _, _ in
            showPrivacyCover = shouldCover(scenePhase)
        }
        .onChange(of: app.gate.state) { _, state in
            if state == .ready { ModulaPerf.mark("gateReady") }
            showPrivacyCover = shouldCover(scenePhase)
        }
        .onChange(of: app.auth.account?.accountId) { _, _ in
            app.refreshLaunchState()
            Task { await app.push.accountChanged(signedIn: app.auth.isSignedIn) }
        }
        .onChange(of: app.activity.state(for: .all).unreadCount) { _, unread in
            app.push.syncBadge(unread: unread)
        }
        .sheet(isPresented: Binding(
            get: { app.push.prePromptPresented && app.gate.state == .ready },
            set: { presented in if !presented, app.push.prePromptPresented { app.push.dismissPrePrompt() } }
        )) {
            Group {
                // Shared-sheet step 5. Find 468: the explanation scrolls
                // (examples plus what will and will not happen), so it
                // takes the scrollable sizing, not a measured card.
                ModulaSheet(sizing: .form, contentScrolls: true) {
                    PushPrePromptSheet()
                        .environment(app)
                }
                }
            .modulaSheetStyle()
        }
        // The live appearance choices (canvas selection + Contrast &
        // Transparency) are injected by ModulaApp ABOVE this host and
        // the call overlay, outermost in the window: a sheet inherits
        // the environment its sheet modifier sees, and the call screen
        // sits outside this tree entirely, so injecting here left calls
        // on the defaults. Leaves resolve the palette against their
        // own scheme (ModulaLivePalette).
    }

    @ViewBuilder
    private var rootContent: some View {
        #if DEBUG
        if PDFInlineLab.isEnabled {
            PDFInlineLabView()
        } else if ProcessInfo.processInfo.arguments.contains("--debug-moliboo-picker") {
            MolibooPickerHarnessView()
        } else if ProcessInfo.processInfo.arguments.contains("--debug-moliboo-hub") {
            // Straight to the Moliboo settings hub (World → ⋯ → Moliboo settings), e.g. for device screenshots.
            NavigationStack { MolibooSettingsView() }
        } else if ProcessInfo.processInfo.arguments.contains("--debug-moliboo-studio") {
            // Straight to the 2D Moliboo Studio, for simulator screenshots.
            // `--debug-studio-scene <n>` equips the n-th owned background scene first (local only).
            NavigationStack { MascotStudioView() }
                .task {
                    // After the Studio's own outfit-of-the-day pass on appear.
                    try? await Task.sleep(for: .milliseconds(700))
                    DebugSettingsHarness.equipStudioSceneIfRequested()
                }
        } else if ProcessInfo.processInfo.arguments.contains("--debug-moliboo-world") {
            // Straight to the Moliboo home (World), for simulator screenshots of the hero / number label.
            NavigationStack { MolibooWorldView() }
        } else if ProcessInfo.processInfo.arguments.contains("--debug-modula-unit") {
            // Every Modula Unit mark style + app-icon tiles, for simulator screenshots.
            ModulaUnitGalleryView()
        } else if let mode = DebugSettingsHarness.modulaCodeMode {
            // `--debug-modula-code mycode|scan`: the Modula Code screen with a sample public profile link.
            ModulaCodeView(subject: DebugSettingsHarness.sampleCodeSubject, initialMode: mode) {}
        } else if let payload = DebugSettingsHarness.sharePayload {
            // `--debug-share profile|post|link`: the share sheet over a plain canvas, for screenshots.
            palette.canvas.ignoresSafeArea()
                .sheet(isPresented: .constant(true)) {
                    Group {
                        // Shared-sheet step 3 (F1): same .form wrap as the
                        // production share hosts, so the harness shows the
                        // real half-height sheet.
                        ModulaSheet(sizing: .content()) { ModulaShareSheet(payload: payload) }
                    }
                    .modulaSheetStyle()
                }
        } else if let (sheet, context) = DebugSettingsHarness.sheetPresentation {
            // `--debug-sheet …`: a shell option sheet over a plain canvas, for screenshots.
            DebugSheetHarnessView(presentation: sheet, context: context)
        } else if let route = DebugSettingsHarness.route ?? DebugSettingsHarness.anyRoute {
            DebugSettingsHarnessView(route: route)
        } else {
            gatedContent
        }
        #else
        gatedContent
        #endif
    }

    @ViewBuilder
    private var gatedContent: some View {
        #if DEBUG
        if OnboardingLandingDebug.isEnabled {
            // `--debug-onboarding-landing`: render the landing regardless of session, for screenshots.
            OnboardingLandingView(onContinue: {})
        } else {
            launchContent
        }
        #else
        launchContent
        #endif
    }

    /// Locked and ready share one tree: the app is built *under* the lock screen, so unlocking
    /// only fades the lock away instead of constructing the whole RootView after success
    /// (that cold build was most of the 1–2s Face ID → app delay).
    @ViewBuilder
    private var launchContent: some View {
        if app.gate.state == .locked || app.gate.state == .ready {
            ZStack {
                RootView()
                    .allowsHitTesting(app.gate.state == .ready)
                    .accessibilityHidden(app.gate.state != .ready)
                if app.gate.state == .locked {
                    AppLockView()
                        .background(palette.canvas.ignoresSafeArea())
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
        } else {
            otherLaunchContent
        }
    }

    @ViewBuilder
    private var otherLaunchContent: some View {
        switch app.gate.state {
        case .booting:
            // Canvas only: LaunchIntroOverlay draws the splash. It has
            // to own the wordmark across the gate change to fly it onto
            // the header; a second wordmark here would double it.
            // BootSplashView still serves the `.boot` route.
            palette.canvas.ignoresSafeArea()
        case .signedOut:
            PreShellAuthHost()
        case .firstRun:
            FirstRunView()
        case .locked:
            AppLockView()
        case .ready:
            RootView()
        case .failed(let message):
            FailedBootView(message: message)
        }
    }

    private func shouldCover(_ phase: ScenePhase) -> Bool {
        // Only while backgrounded or in the app switcher — never over our own Face ID prompt.
        guard phase != .active, !app.appLock.isAuthenticating else { return false }
        return app.appLock.shouldCoverAppSwitcher
    }
}

struct BootSplashView: View {
    @ModulaLivePalette private var palette
    var body: some View {
        // Branded splash matching the launch background (no white "Starting" page). The spinner
        // only fades in if boot is actually slow.
        BootSplashContent()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas.ignoresSafeArea())
        .accessibilityIdentifier("appgate.booting")
        .accessibilityLabel("Starting Modula")
    }
}

private struct BootSplashContent: View {
    @Environment(\.colorScheme) private var scheme
    @State private var slow = false
    var body: some View {
        VStack(spacing: 22) {
            ModulaWordmark(height: 28, onDark: scheme == .dark)
            ProgressView()
                .controlSize(.small)
                .opacity(slow ? 0.7 : 0)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(.easeIn(duration: 0.3)) { slow = true }
        }
    }
}

struct FailedBootView: View {
    let message: String
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ContentUnavailableView {
            Label("Modula couldn’t start", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again") {
                Task { await app.bootstrapLaunch() }
            }
        }
        .modulaCanvas()
        .accessibilityIdentifier("appgate.failed")
    }
}

#if DEBUG
enum OnboardingLandingDebug {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("--debug-onboarding-landing") }
}
#endif

struct PreShellAuthHost: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The landing is the front door for every signed-out launch. It is passed once per
    /// app session, and skipped if something (a deep link, sign-out) already opened an
    /// auth route.
    @State private var landingPassed = false
    @State private var introPassed = false
    private let introStore = CinematicIntroStore()

    var body: some View {
        if showsIntro {
            CinematicIntroView {
                introStore.markSeen()
                withAnimation(ModulaMotion.animation(.presentation, personality: app.appearance.motion, reduceMotion: reduceMotion)) {
                    introPassed = true
                }
            }
            .transition(.opacity)
        } else {
            signedOutFlow
        }
    }

    private var signedOutFlow: some View {
        ZStack {
            // One backdrop for the whole signed-out flow, created once: the wave keeps its
            // clock running while only the foreground (landing, onboarding, auth screens)
            // transitions above it.
            ModulaAuthBackdrop(calm: !showsLanding)
            if showsLanding {
                OnboardingLandingView {
                    withAnimation(ModulaMotion.animation(.presentation, personality: app.appearance.motion, reduceMotion: reduceMotion)) {
                        landingPassed = true
                    }
                }
                .transition(.opacity)
                .zIndex(1)
            } else {
                authFlow
                    .transition(.opacity)
            }
        }
        .environment(\.authBackdropHoisted, true)
        // Suppression is latched for the session: an auth route popped
        // back to empty must not make the film appear mid-session.
        .onAppear { introPassed = true }
    }

    /// Once, before the landing, and only at a genuinely new front
    /// door. A deep link or an auth route already open goes straight
    /// where it was headed; Settings can replay the film any time.
    private var showsIntro: Bool {
        !introPassed && CinematicIntroScript.shouldShow(
            hasSeenIntro: introStore.hasSeenIntro,
            hasSeenOnboarding: app.gate.onboarding.hasSeenOnboarding,
            // Both places a followed link can wait: an auth route in
            // the stack, or any other destination queued in the gate
            // (persisted across a relaunch during sign-in).
            hasPendingRoute: !app.navigation.binding(for: .home).wrappedValue.isEmpty
                || app.gate.pendingDestination != nil
        )
    }

    private var showsLanding: Bool {
        !landingPassed && app.navigation.binding(for: .home).wrappedValue.isEmpty
    }

    private var authFlow: some View {
        @Bindable var navigation = app.navigation
        return NavigationStack(path: navigation.binding(for: .home)) {
            Group {
                if app.gate.signedOutSurface == .onboarding {
                    OnboardingView()
                } else {
                    SignInView()
                }
            }
            .modulaAuthBackdrop()
            .navigationDestination(for: AppRoute.self) { route in
                if case .auth(let authRoute) = route {
                    AuthRouteView(route: authRoute)
                } else {
                    AuthRouteView(route: .login)
                }
            }
        }
        .accessibilityIdentifier("appgate.signed-out")
    }
}

// MARK: - Launch intro wordmark flight

/// The landing target for the launch intro's wordmark flight.
///
/// The Home header's wordmark reports its own frame — in window
/// coordinates, from its own layout — here while the intro is armed.
/// The boot splash reads it to fly its centred wordmark onto exactly
/// that frame, so the launch reads as one motion into the app
/// (Andrei, 2026-12-25: the logo appears, make it move to the top
/// left, as it is). Nothing else consumes the frame, and the header
/// reports only while armed: the intro disarms when it finishes, so
/// the reporter costs nothing for the rest of the session.
@MainActor @Observable
final class LaunchWordmarkLanding {
    /// The header wordmark's frame in window coordinates, or nil
    /// until the shell's first layout reports it.
    private(set) var headerFrame: CGRect?
    private(set) var isArmed = true

    func reportHeaderFrame(_ frame: CGRect) {
        guard isArmed, frame.width > 0, frame.height > 0 else { return }
        headerFrame = frame
    }

    func arm() {
        headerFrame = nil
        isArmed = true
    }

    func disarm() {
        isArmed = false
        headerFrame = nil
    }
}

/// Attaches behind the Home header wordmark and reports its frame to
/// the launch intro while the intro is armed. Renders nothing.
struct LaunchWordmarkFrameReporter: View {
    let landing: LaunchWordmarkLanding

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { landing.reportHeaderFrame(proxy.frame(in: .global)) }
                .onChange(of: proxy.frame(in: .global)) { _, frame in
                    landing.reportHeaderFrame(frame)
                }
        }
    }
}

/// The boot splash, owned across the gate change.
///
/// Until now the splash was the `.booting` branch itself: the moment
/// the gate opened, the branch swapped and the centred wordmark was
/// replaced by the header's — a cut, not a motion. This overlay is
/// the splash from the first frame and stays over the shell the gate
/// builds underneath; when the gate opens onto the shell, it flies
/// its wordmark onto the header's own reported frame and only then
/// crossfades away. At that moment the flying wordmark and the
/// header's are the same asset on the same frame, so the handoff
/// shows one logo throughout.
///
/// Every other destination keeps the old behaviour — a crossfade in
/// place — and so do Reduce Motion and VoiceOver: the flight is
/// decoration, and decoration does not move under them (the rule
/// CinematicIntro follows). A followed link never waits behind it
/// either: a pending destination skips the flight, as does any
/// launch whose header never reports (a pushed route restored over
/// Home, a surface without that header). The flight happens at most
/// once per process, on the first launch that reaches the shell: a
/// re-boot after a failed first boot can still use it; a re-boot
/// after a completed flight gets the plain splash and fade.
private struct LaunchIntroOverlay: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.colorScheme) private var scheme
    @ModulaLivePalette private var palette

    private enum Phase: Equatable {
        case centred
        case flying
        case fading
        case gone
    }

    @State private var phase: Phase = .centred
    /// The splash was actually shown for this boot. The host can be
    /// created after the gate has already resolved (warm paths), and
    /// then there is nothing to hand off.
    @State private var showedSplash = false
    @State private var flightUsed = false
    /// Whether a destination was pending at any point during this
    /// boot, latched. It cannot be read at the `.ready` transition
    /// itself: refreshLaunchState takes the destination in the same
    /// call that opens the gate, so by the time the overlay runs the
    /// gate's own property is already clear again.
    @State private var hadPendingDestination = false
    /// The centred wordmark's measured frame: the flight's start.
    @State private var startFrame: CGRect?
    /// The header's measured frame: the flight's destination.
    @State private var flightTarget: CGRect?
    /// The flying wordmark's centre and height, animated together.
    @State private var flightCenter: CGPoint?
    @State private var flightHeight: CGFloat = 28
    @State private var slow = false

    /// DEBUG screenshot harnesses drive the shell through --debug-
    /// launch arguments and never show the gate; the intro stays out
    /// of their way entirely.
    private var isArmed: Bool {
        #if DEBUG
        return !ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--debug-") }
        #else
        return true
        #endif
    }

    var body: some View {
        Group {
            if isArmed, phase != .gone {
                splash
            }
        }
        .task(id: app.gate.state) { await driveGateChange() }
        .task(id: phase) { await runSpinnerTimer() }
        .onChange(of: app.gate.pendingDestination) { _, pending in
            if pending != nil { hadPendingDestination = true }
        }
    }

    private var splash: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            ZStack {
                palette.canvas.ignoresSafeArea()

                if showsCentredWordmark {
                    VStack(spacing: 22) {
                        brandWordmark(height: 28)
                            .background {
                                GeometryReader { wordmarkProxy in
                                    Color.clear
                                        .onAppear { startFrame = wordmarkProxy.frame(in: .global) }
                                        .onChange(of: wordmarkProxy.frame(in: .global)) { _, frame in
                                            startFrame = frame
                                        }
                                }
                            }
                        ProgressView()
                            .controlSize(.small)
                            .opacity(slow ? 0.7 : 0)
                    }
                }

                if let center = flightCenter, phase == .flying || phase == .fading {
                    brandWordmark(height: flightHeight)
                        .position(x: center.x - origin.x, y: center.y - origin.y)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .opacity(phase == .fading ? 0 : 1)
        .accessibilityIdentifier("appgate.booting")
        .accessibilityLabel("Starting Modula")
    }

    /// The centred stack shows during the boot itself, and during a
    /// fade that never flew (the wordmark fades where it stands).
    private var showsCentredWordmark: Bool {
        phase == .centred || (phase == .fading && flightCenter == nil)
    }

    /// The wordmark the header will show, at an explicit height: the
    /// same brand choice and the same traced assets as
    /// `ModulaShellWordmark`. The shell component sizes itself; the
    /// flight needs the height as a value so it can land on the
    /// header's measured frame.
    @ViewBuilder
    private func brandWordmark(height: CGFloat) -> some View {
        switch app.appearance.brandWordmark {
        case .modula:
            ModulaWordmark(height: height, onDark: scheme == .dark)
        case .moliboos:
            MoliboosWordmark(height: height)
        }
    }

    // MARK: - Driving the gate change

    private func driveGateChange() async {
        switch app.gate.state {
        case .booting:
            if phase == .gone {
                // A re-boot after the intro finished: the splash
                // again, the flight state cleared, the header
                // reporting anew.
                app.launchWordmark.arm()
                flightTarget = nil
                flightCenter = nil
                startFrame = nil
                hadPendingDestination = false
                phase = .centred
            }
            // Snapshot pending-ness now, while it can still be seen:
            // a destination restored at launch is already sitting in
            // the gate, and one that arrives mid-boot is latched by
            // the onChange above.
            if app.gate.pendingDestination != nil { hadPendingDestination = true }
            showedSplash = true
        case .ready:
            guard showedSplash else {
                // The host arrived after the gate had already opened:
                // no splash preceded this shell, so no handoff — and
                // nothing for the header to report to any more.
                app.launchWordmark.disarm()
                phase = .gone
                return
            }
            guard phase == .centred else { return }
            if await prepareFlight() {
                await fly()
            }
            await fadeOut()
        case .signedOut, .firstRun, .locked, .failed:
            guard showedSplash else {
                app.launchWordmark.disarm()
                phase = .gone
                return
            }
            guard phase == .centred || phase == .flying else { return }
            await fadeOut()
        }
    }

    /// Waits briefly for the header to report its frame and, if the
    /// flight is permitted, stages its start. Returns whether to fly.
    private func prepareFlight() async -> Bool {
        guard !flightUsed, !reduceMotion, !voiceOverEnabled,
              !hadPendingDestination,
              let start = startFrame else { return false }
        // The shell is building under the still-opaque splash and its
        // header reports within a frame or two. The wait is short and
        // bounded — launch never waits on decoration.
        for _ in 0..<45 {
            if let target = app.launchWordmark.headerFrame {
                flightTarget = target
                flightCenter = CGPoint(x: start.midX, y: start.midY)
                flightHeight = start.height
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    private func fly() async {
        guard let target = flightTarget else { return }
        flightUsed = true
        phase = .flying
        // A hero move in the intro's own language: CinematicIntro's
        // logo beat springs the same way, with a longer response for
        // its longer journey.
        withAnimation(.spring(response: 0.55, dampingFraction: 0.9)) {
            flightCenter = CGPoint(x: target.midX, y: target.midY)
            flightHeight = target.height
        }
        try? await Task.sleep(for: .milliseconds(700))
    }

    private func fadeOut() async {
        guard phase != .fading, phase != .gone else { return }
        withAnimation(.easeOut(duration: 0.28)) { phase = .fading }
        try? await Task.sleep(for: .milliseconds(300))
        phase = .gone
        app.launchWordmark.disarm()
    }

    /// The spinner only fades in if boot is actually slow, as
    /// BootSplashContent had it.
    private func runSpinnerTimer() async {
        slow = false
        guard phase == .centred else { return }
        try? await Task.sleep(for: .milliseconds(900))
        guard phase == .centred else { return }
        withAnimation(.easeIn(duration: 0.3)) { slow = true }
    }
}
