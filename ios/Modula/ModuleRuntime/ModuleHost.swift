import SwiftUI

struct ModuleHost: View {
    let moduleID: String
    var initialLocalPath: String? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric private var textScale: Double = 1
    @State private var session: ModuleSession?
    @State private var showsModuleInfo = false
    @State private var launchTask: Task<Void, Never>?
    #if DEBUG
    @State private var showLifecycleLab = false
    @AppStorage("modula.developer.moduleDebugEnabled") private var moduleDebugEnabled = false
    #endif
    private var appearance: ModuleEnvironment {
        ModuleEnvironment(colorScheme: scheme == .dark ? "dark" : "light", theme: app.appearance.theme.rawValue,
                          darkStyle: app.appearance.darkStyle.rawValue, lightStyle: app.appearance.lightStyle.rawValue, oled: app.appearance.darkStyle == .oled && scheme == .dark,
                          accent: app.appearance.liveAccentHex, fontFamily: app.appearance.fontFamily.rawValue,
                          density: app.appearance.density.rawValue, motionPersonality: app.appearance.motion.rawValue,
                          hapticIntensity: app.appearance.haptics.rawValue,
                          contrastPreference: app.appearance.contrastTransparency == .higherContrast ? "higherContrast" : "standard",
                          transparencyPreference: app.appearance.contrastTransparency == .reduceTransparency ? "reduceTransparency" : "standard",
                          iconStyle: app.appearance.iconStyle.rawValue, interfaceShape: app.appearance.interfaceShape.rawValue,
                          moduleBranding: app.appearance.moduleBranding.rawValue, reduceMotion: reduceMotion || ModulaPreferences.extraMotionReduction,
                          textScale: textScale * app.appearance.textSize.scale)
    }
    private var palette: ModulaPalette { ModulaPalette.resolve(app.appearance, scheme: scheme) }

    /// The version the shell shows: the version the account has installed, not the
    /// version of the frontend bytes sitting in the active slot. The two can diverge
    /// while a stale slot waits for a re-install (the digest-mismatch banner on the
    /// module page is the same situation) — the header must agree with the Product
    /// Hub, so it reads the catalogue first and only falls back to the running
    /// manifest when the catalogue has no installation record for this module
    /// (offline, bundled, or local-dev). ProductHubStore is @Observable, so the
    /// header flips to the installed version as soon as the catalogue loads.
    private var displayedVersion: String? {
        app.catalogue.installations[moduleID]?.version ?? session?.manifest.version
    }

    var body: some View {
        VStack(spacing: 0) {
            if let session {
                if let gate = gateContent(for: session) {
                    gate
                } else if session.state == .failed || session.state == .unavailable {
                    ContentUnavailableView {
                        Label("\(session.manifest.name) failed to load", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(session.error ?? "Module unavailable")
                    } actions: {
                        Button("Retry") { retry() }.buttonStyle(.modulaPrimary).tint(.primary)
                        Button("Close") { app.navigation.close() }
                    }
                    .accessibilityIdentifier("module.host.failed")
                } else if !session.isValid || session.state == .expired {
                    stateView(
                        title: "Session ended",
                        symbol: "clock.arrow.circlepath",
                        message: "\(session.manifest.name) was closed for your security. Reopen it to continue.",
                        retryTitle: "Reopen",
                        showsProductHub: false
                    )
                } else if session.runtimeKind == .webGame, let entry = session.webGameEntry {
                    WebGameHost(gameID: moduleID, name: session.manifest.name, entry: entry, client: app.client) { app.navigation.close() }
                        .id(session.id)
                } else if session.runtimeKind == .declarativeProductUI, let document = session.productUI {
                    ProductUIHostView(session: session, document: document)
                        .id(session.id)
                        .background(palette.canvas)
                } else {
                    ReactNativeContainer(session: session, runtime: app.runtime)
                        .id(session.id)
                        .background(palette.canvas)
                        .overlay {
                            if session.state == .loadingModule || session.state == .startingRuntime {
                                if moduleID == ConnectPreview.moduleID {
                                    // Connect is a bundled RN module (spec: "RN module owns screens"); it opens
                                    // on its own branded splash rather than the generic module card.
                                    ConnectOpeningSplash()
                                        .transition(reduceMotion ? .identity : .opacity)
                                } else {
                                    ModuleOpeningOverlay(name: session.manifest.name, accent: app.appearance.liveAccent, reduceMotion: reduceMotion)
                                        .transition(reduceMotion ? .identity : .opacity)
                                }
                            }
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: session.state)
                }
            } else {
                ContentUnavailableView {
                    Label("Module unavailable", systemImage: "square.stack.3d.up.slash")
                } description: {
                    Text(app.runtime.unavailableReason(for: moduleID) ?? "This module can’t be opened right now.")
                } actions: {
                    Button("Close") { app.navigation.close() }.buttonStyle(.modulaSecondary)
                }
                .accessibilityIdentifier("module.host.unavailable")
            }
        }
        .background(palette.canvas.ignoresSafeArea())
        .modulaSoftScrollEdge()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if moduleID == ConnectPreview.moduleID {
                    ModulaConnectLogo(markSize: 24)
                        .accessibilityIdentifier("module.host.title")
                } else {
                VStack(spacing: 0) {
                    Text(session?.manifest.name ?? "Module")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let version = displayedVersion {
                        Text(version)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(session?.manifest.name ?? "Module")
                .accessibilityIdentifier("module.host.title")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                ModulaHeaderActionGroup {
                    Button { showsModuleInfo = true } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel("Info")
                    .accessibilityIdentifier("module.host.info")
                    #if DEBUG
                    if moduleDebugEnabled {
                        Menu {
                            Button("Lifecycle lab") { showLifecycleLab = true }
                            Button("Use Light Appearance") { app.appearance.appearance = .light }
                            Button("Use Dark Appearance") { app.appearance.appearance = .dark }
                            Button("Use OLED Appearance") { app.appearance.appearance = .oled }
                        } label: {
                            Image(systemName: "ladybug")
                                .font(.body)
                                .foregroundStyle(ModulaColor.accent)
                        }
                        .accessibilityLabel("Module debug")
                        .accessibilityIdentifier("module.host.debug")
                    }
                    #endif
                    Menu {
                        Button("Close module", systemImage: "xmark") { app.navigation.close() }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                    .accessibilityIdentifier("module.host.more")
                }
            }
        }
        .sheet(isPresented: $showsModuleInfo) {
            Group {
                ModulaSheet(sizing: .form) {
                    NavigationStack {
                        Form {
                            LabeledContent("Module", value: session?.manifest.name ?? "Module")
                            if let version = displayedVersion {
                                LabeledContent("Version", value: version)
                            }
                            // When the running frontend is older than the installed release
                            // (stale slot), say so plainly instead of hiding the gap.
                            if let installed = app.catalogue.installations[moduleID]?.version,
                               let running = session?.manifest.version, running != installed {
                                LabeledContent("Running version", value: running)
                            }
                        }
                        .navigationTitle("Module info")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showsModuleInfo = false }
                            }
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        #if DEBUG
        .sheet(isPresented: $showLifecycleLab) {
            ModuleLifecycleLab(moduleID: moduleID) { reloadSession() }
                .presentationDetents([.medium, .large])
        }
        .background {
            if ModulaAppNetworkIsolation.isActive {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityIdentifier("module.host.network-isolated")
                    .accessibilityLabel("App network isolated")
            }
        }
        #endif
        .onAppear {
            if let session, session.isValid {
                // Back from a tab switch or a pushed route: same surface, same React state.
                app.runtime.resume(session)
            } else if session == nil || session?.isValid == false && session?.state != .expired {
                openSession()
            }
        }
        .onChange(of: appearance) { _, value in if let session { app.runtime.update(value, session: session) } }
        .task(id: session?.id) {
            // `surface.close` asks; the module placement dismisses.
            if let session {
                app.runtime.registerSurfaceHandlers(session, close: { app.navigation.close() })
            }
        }
        // Hidden ≠ closed: suspend so tab switches and pushed routes keep the module alive.
        // Real teardown happens when the surface is dismantled (ReactNativeViewController.stop).
        .onDisappear {
            launchTask?.cancel()
            if let session { app.runtime.suspend(session) }
        }
    }
    /// Native gate states decided before any module JavaScript runs.
    private func gateContent(for session: ModuleSession) -> AnyView? {
        let name = session.manifest.name
        let message = session.error ?? ""
        switch session.state {
        case .notInstalled:
            return AnyView(stateView(title: "\(name) isn’t installed", symbol: "arrow.down.app", message: message,
                                     retryTitle: "Try again", showsProductHub: true)
                .accessibilityIdentifier("module.host.notInstalled"))
        case .integrityFailed:
            return AnyView(stateView(title: "Couldn’t verify \(name)", symbol: "xmark.shield", message: message,
                                     retryTitle: "Try again", showsProductHub: true)
                .accessibilityIdentifier("module.host.integrityFailed"))
        case .updateRequired:
            return AnyView(stateView(title: "Update required", symbol: "arrow.triangle.2.circlepath", message: message,
                                     retryTitle: "Check again", showsProductHub: true)
                .accessibilityIdentifier("module.host.updateRequired"))
        case .permissionDenied:
            let list = session.deniedCapabilities.map(ModuleHostPermissions.purpose(for:))
            let detail = list.isEmpty ? message : message + "\n\n" + Array(Set(list)).sorted().joined(separator: "\n")
            return AnyView(stateView(title: "Permission needed", symbol: "hand.raised", message: detail,
                                     retryTitle: "Try again", showsProductHub: true)
                .accessibilityIdentifier("module.host.permissionDenied"))
        default:
            return nil
        }
    }

    private func stateView(title: String, symbol: String, message: String, retryTitle: String = "Retry", showsProductHub: Bool) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            Button(retryTitle) { retry() }
                .buttonStyle(.modulaPrimary)
                .tint(.primary)
                .frame(minHeight: ModulaLayout.minimumTouch)
            if showsProductHub {
                Button("View in Product Hub") {
                    app.navigation.push(.productHub(.module(moduleID, .overview)))
                }
                .frame(minHeight: ModulaLayout.minimumTouch)
            }
            Button("Close") { app.navigation.close() }
                .frame(minHeight: ModulaLayout.minimumTouch)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func retry() {
        reloadSession()
    }

    private func reloadSession() {
        if let session { app.runtime.unmount(session) }
        session = nil
        openSession()
    }

    private func openSession() {
        launchTask?.cancel()
        guard app.catalogue.isWebGameCached(moduleID) else {
            session = app.runtime.prepare(moduleID: moduleID, environment: appearance, initialLocalPath: initialLocalPath)
            return
        }
        launchTask = Task { @MainActor in
            await app.catalogue.refreshRollbackEligibility(for: moduleID)
            guard !Task.isCancelled else { return }
            session = app.runtime.prepare(moduleID: moduleID, environment: appearance, initialLocalPath: initialLocalPath)
        }
    }
}

/// Opening state drawn with design-system materials; static (no spinner) under Reduce Motion.
private struct ModuleOpeningOverlay: View {
    let name: String
    let accent: Color
    let reduceMotion: Bool

    var body: some View {
        VStack(spacing: ModulaSpacing.sm) {
            if reduceMotion {
                Image(systemName: "square.stack.3d.up").font(.title2).foregroundStyle(accent)
            } else {
                ProgressView().controlSize(.large).tint(accent)
            }
            Text("Opening \(name)…").font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
        }
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.vertical, 20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Opening \(name)")
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("module.host.loading")
    }
}
