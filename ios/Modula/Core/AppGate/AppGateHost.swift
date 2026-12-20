import SwiftUI

struct AppGateHost: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @ModulaLivePalette private var palette
    @State private var showPrivacyCover = false

    var body: some View {
        ZStack {
            rootContent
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
            BootSplashView()
                .transition(.opacity)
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
        .accessibilityLabel("Starting modula")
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
            Label("modula couldn’t start", systemImage: "exclamationmark.triangle")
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
