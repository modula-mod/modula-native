import SwiftUI

struct AppGateHost: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var systemContrast
    @State private var showPrivacyCover = false

    var body: some View {
        ZStack {
            rootContent
            if showPrivacyCover {
                PrivacyCoverView()
            }
        }
        .task {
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
                // Shared-sheet step 5.
                ModulaSheet(sizing: .content()) {
                    PushPrePromptSheet()
                        .environment(app)
                }
                }
            .modulaSheetStyle()
        }
        // Find 218: Modula's own Appearance > Contrast & Transparency choice,
        // injected once here for the shared glass kit and the edge blur to
        // resolve against the system settings. It sits AFTER the sheet
        // modifier, outermost in this chain: later modifiers are ancestors
        // of earlier ones, and a sheet inherits the environment its sheet
        // modifier sees — injected before it, the push pre-prompt sheet
        // above would read the .standard default instead. Auth, the shell
        // and sheets presented from inside that tree remain descendants
        // either way. Reading the observable store in this body is what
        // re-renders the tree when the choice changes.
        .environment(\.modulaContrastTransparency, app.appearance.contrastTransparency)
        // The live palette, same reasoning and same outermost position:
        // the edge blur and the glass kit's opaque fallback must settle
        // into the canvas the person chose (Dim, Paper, Midnight…), not
        // a system background. Reading the observable store and the
        // scheme here re-renders the tree when either changes.
        .environment(\.modulaPalette, ModulaPalette.resolve(
            app.appearance, scheme: scheme,
            increasedContrast: systemContrast == .increased
                || app.appearance.contrastTransparency == .higherContrast))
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
            Color(uiColor: .systemBackground).ignoresSafeArea()
                .sheet(isPresented: .constant(true)) {
                    Group {
                        // Shared-sheet step 3 (F1): same .form wrap as the
                        // production share hosts, so the harness shows the
                        // real half-height sheet.
                        ModulaSheet(sizing: .form) { ModulaShareSheet(payload: payload) }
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
                        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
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
    var body: some View {
        // Branded splash matching the launch background (no white "Starting" page). The spinner
        // only fades in if boot is actually slow.
        BootSplashContent()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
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

    var body: some View {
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
