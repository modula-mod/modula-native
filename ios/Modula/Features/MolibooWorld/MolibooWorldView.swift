import SwiftUI
import UIKit

/// MOL-03 Living World: the Moliboo home. Sits inside Modula's real navigation (Settings → Moliboo / modula://moliboo);
/// its own floating nav is a section switcher, not a second tab bar. Character data comes from the shared registry,
/// selection is the existing mascot kind key, care state is `MolibooCareStore`, Studio/Wardrobe are the Living Studio.
struct MolibooWorldView: View {
    enum Section: String, CaseIterable, Identifiable {
        // Home · Studio · Stickers. Wardrobe lives inside Studio; Care is Activities on Home.
        case home, studio, stickers
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .home: "house"
            case .studio: "paintbrush.pointed"
            case .stickers: "face.smiling"
            }
        }
        var selectedSymbol: String {
            switch self {
            case .home: "house.fill"
            case .studio: "paintbrush.pointed.fill"
            case .stickers: "face.smiling.inverse"
            }
        }
        var accessibilityHint: String {
            switch self {
            case .home: "Your Moliboo's home"
            case .studio: "Opens the Studio and wardrobe"
            case .stickers: "Opens stickers"
            }
        }
    }
    enum Route: Hashable { case studio, photo, preview(String), collection, cards, settings }

    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Catalogue preview is LOCAL state only (A0 fix): no AppStorage,
    /// no kind key, nothing a resident surface can read.
    @State private var preview: MolibooCataloguePreview?
    @AppStorage("moliboo.world.navCollapsed") private var navCollapsed = true
    @AppStorage("moliboo.studio.forceReduceMotion") private var forceReduceMotion = false
    @State private var care = MolibooCareStore.shared
    @State private var wardrobe = MolibooResidentWardrobeStore.shared
    /// The resident's cosmetic outfit and chosen scene, explicit values
    /// from the account-keyed local store. Bare/Studio for any other body.
    private var residentFamily: String {
        AliveMolibooResidentFigure.resolve(dna: resident?.dna)?.rig.family ?? ""
    }
    private var residentOutfit: ResidentOutfit {
        resident.map { wardrobe.outfit(registryID: $0.registryID, family: residentFamily) } ?? .bare
    }
    private var residentScene: ShellScene {
        resident.map { wardrobe.scene(registryID: $0.registryID) } ?? .studio
    }
    @State private var chat: MolibooChatModel?
    @State private var stage = MolibooStageState()
    @State private var genesisStore: MolibooGenesisStore?
    /// Presence S2 (§1.3): the server bonding state for the revealed
    /// companion — the care reflection's only input. No state yet means
    /// the neutral profile (exact S1 behaviour), never an invented one.
    @State private var bondingStore: MolibooBondingStore?
    /// Presence S6 (§5): the celebration coordinator for this visit.
    /// Evaluated once, at the World-arrival seam in the load task below.
    @State private var celebrationStore: MolibooCelebrationStore?
    /// Presence S4 (§3): the greeting coordinator for this visit.
    /// Evaluated once, at the World-arrival seam in the load task
    /// below, after the mode is resolved (suppression needs it).
    @State private var greetingStore: MolibooGreetingStore?
    /// Presence S2: this view's own read of the server-confirmed Focus
    /// state. Same `FocusSession` type the tab bar uses; the bar's own
    /// instance is private to it, so World loads its own read-back.
    @State private var focusSession = FocusSession()
    // Presence S3 (§2): this visit's mode — a posture of this Moliboo,
    // resolved in the appear task (pre-selection → conversation → home
    // default) and changed only by the user: the rail, the composer
    // mode mark, or an accepted suggestion. Presentation state only.
    @State private var currentMode: MolibooMode = .companion
    @State private var activePreSelection: MolibooStagePreSelection?
    @State private var modeSuggestion = MolibooModeSuggestionState()
    private let modeStore = MolibooModeStore()
    /// The World conversation's stable id for per-conversation mode.
    private var worldConversationID: String { "world.\(resident?.registryID ?? "unresolved")" }
    /// What the current mode is allowed to change (§2.2), resolved from
    /// the DNA palette and the wardrobe truth (owned + equipped).
    private var modeEffects: MolibooModeEffects {
        MolibooModeEffects.resolve(mode: currentMode, dna: presenceDNA,
                                   equippedFaceItem: nil, // no resident wardrobe exists yet; a preview never dresses them
                                   owns: { MascotWardrobeStore.shared.owns($0) })
    }
    private var modeAccent: Color { modeEffects.accent?.color ?? stageAccent }
    @State private var gazeFollow: Double?
    @State private var gazeFollowAt: Date = .distantPast
    @State private var gazeDrift: Double = 0
    @State private var stageWidth: CGFloat = 1
    @State private var route: Route?
    @State private var showSwitcher = false
    @State private var switcherQuery = ""
    @State private var showCareSheet = false
    @State private var showAlivePlay = false
    /// Goals domain (modula-goals DESIGN §7): the goals surface is
    /// presented from Home, beside the care panel — not a new tab.
    @State private var showGoalsSheet = false
    /// Presence §2.4.1: a mode the user chose themselves THIS visit
    /// beats any goal-card pre-selection returning mid-visit.
    @State private var userChoseModeThisVisit = false
    @State private var game: MolibooMiniGame?
    @State private var sheet: Section?
    @State private var scrollY: CGFloat = 0
    /// Global bottom of the pinned header and top of the inline family tabs: once the tabs reach the
    /// header they stick under it (like a pinned section header) instead of fading out beneath it.
    @State private var headerBottom: CGFloat = 0
    @State private var headerHeight: CGFloat = 0
    @State private var inlineTabsTop: CGFloat = .greatestFiniteMagnitude
    private var tabsPinned: Bool { shows("collection") && inlineTabsTop < headerBottom + 4 }
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var toast: String?
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @FocusState private var composerFocused: Bool
    @State private var didApplyDebugKind = false
    @State private var rippleTick = 0
    @State private var joyPulseTick = 0
    @AppStorage(MolibooSettings.onboardedKey) private var onboarded = false
    @State private var showWelcome = false
    @Namespace private var heroNS
    @Namespace private var zoomNS
    @Namespace private var glassNS
    @State private var speech: String?
    @State private var speechToken = UUID()
    /// Segment shown as selected in the Home · Studio · Stickers switcher. Studio / Stickers open their own
    /// screens, so the capsule glides there first and glides back to Home when they close.
    @State private var navSelection: Section = .home
    @Namespace private var navNS
    /// Family page shown in "Choose your Moliboo" (tab strip and pager share it).
    @State private var pickerFamily: MolibooFamily?
    @Namespace private var familyTabNS
    #if DEBUG
    @AppStorage("moliboo.world.debugHour") private var debugHour = -1
    #endif

    /// A0: `kindRaw`/`characterID` are catalogue-PREVIEW only. The
    /// resident, name and every care record come from Genesis alone;
    /// unresolved means an honest placeholder and no care writes.
    /// The ONE World input: every resident claim, care id and figure
    /// below reads this state, never a kind key.
    private var residentState: MolibooResidentState {
        genesisStore?.residentState
            ?? .resolve(accountID: app.auth.account?.accountId, phase: nil, companion: nil)
    }
    private var resident: MolibooGenesisCompanion? { residentState.companion }
    private var careID: String { resident?.registryID ?? "" }
    private var displayName: String { resident?.displayName ?? "Your Moliboo" }
    private var careState: MolibooCareState { careID.isEmpty ? MolibooCareState() : care.state(for: careID) }
    /// Shelf figurines: other registered characters only.
    private let teal = Color(red: 0.22, green: 0.80, blue: 0.82)
    private var reduceMotion: Bool { systemReduceMotion || forceReduceMotion }
    /// Animation runs only while foreground, not in Low Power Mode, not under Reduced Motion.
    private var motionAllowed: Bool { scenePhase == .active && !lowPower && !reduceMotion }
    /// Presence S1 (§1.4): breathing + blink are the Low Power floor, so the
    /// idle set runs whenever the stage is foregrounded and Reduce Motion is
    /// off — Low Power Mode no longer freezes the companion solid.
    private var idleMotionAllowed: Bool { scenePhase == .active && !reduceMotion }
    /// The acting identity's revealed Personal Moliboo DNA, when the server
    /// has returned one — the stage sky derives from it (§1.2). Nil keeps
    /// today's stage; no DNA is ever invented locally.
    private var presenceDNA: MolibooGenesisDNA? { resident?.dna }
    /// The figure's care energy (Presence S2, §1.3), derived only from the
    /// server bonding state. Quietens the figure; never saddens it.
    private var careProfile: MolibooCareEnergyProfile { bondingStore?.profile ?? .neutral }
    /// The day's mood: the existing PR #319 derivation (local care state,
    /// mascot streak, clock) — the same one Home resolves. Worn lightly by
    /// the figure as its resting expression (§1.3).
    private var dayMood: MolibooDayMood {
        MolibooDayMood.resolve(now: Date(), resident: resident, streak: MascotProgressStore.shared.streak)
    }
    /// The Focus kind the companion mirrors: the server-confirmed
    /// read-back when one has loaded, else the local truth — which can
    /// only ever say Online Focus or Do Not Disturb, never a guessed
    /// Idle or Invisible.
    private var focusKind: ModulaFocusKind {
        focusSession.focus != nil ? focusSession.reachability : ModulaFocus.effective()
    }
    /// A3: the one real signal the alive figure may act on, from state
    /// this view already holds. Quiet wins (Do Not Disturb or quiet
    /// hours, verified the same way celebrations are suppressed), then a
    /// presented real milestone by its idempotency key, then the chat run
    /// actually in flight, then a failed or unavailable chat. No care
    /// mood, streak or clock is dressed up as work, sleep or celebration.
    /// With no signal the figure is alive on its stage (the ambient
    /// cycle in the rig view); a signal stops that cycle and stands.
    private var aliveSignal: AliveMolibooSignal {
        if focusKind == .doNotDisturb || focusSession.quietActive(now: Date()) { return .quietHours }
        if let presented = celebrationStore?.presented { return .milestone(id: presented.idempotencyKey) }
        if let runID = chat?.activeRunID { return .working(runID: runID) }
        if let phase = chat?.phase {
            if case .failed = phase { return .blocked }
            if case .unavailable = phase { return .blocked }
        }
        return .none
    }
    private var aliveFocusOrDND: Bool {
        currentMode == .focus || focusKind == .doNotDisturb || focusKind == .invisible
    }
    private var dnaSky: MolibooStageSky? { MolibooStageSky(dna: presenceDNA, period: period) }
    /// Gaze (§1.3): the composer wins (looking down at the work), then a
    /// recent finger or tap on the stage, then the idle machine's slow drift.
    private var stageGaze: Double {
        if chat?.isTyping == true { return 1 }
        if let gazeFollow, Date().timeIntervalSince(gazeFollowAt) < 3 { return gazeFollow }
        return gazeDrift
    }
    private var period: MolibooTimeOfDay {
        #if DEBUG
        if (0..<24).contains(debugHour) { return MolibooTimeOfDay.at(Calendar.current.date(bySettingHour: debugHour, minute: 0, second: 0, of: Date()) ?? Date()) }
        #endif
        return MolibooTimeOfDay.at(Date())
    }
    private var emotion: MolibooEmotion {
        if case .awaiting = chat?.phase { return .thinking }
        if case .submitting = chat?.phase { return .excited }
        if stage.dozing { return .sleepy }
        if let e = stage.transient { return e }
        if chat?.isTyping == true { return .curious }
        // Day-mood wearing (§1.3): the day mood's emotion — derived from
        // the same local care state, plus the streak and the clock — is
        // the figure's resting expression. Characters with no mascot kind
        // keep the plain care emotion, exactly as before.
        let resting = careState.emotion
        // Presence S3 (§2.2): the mode's expression weighting leans the
        // RESTING expression only — every live state above is untouched,
        // and Companion returns the resting emotion exactly as before.
        return MolibooModeEffects.weightedRestingEmotion(mode: currentMode, resting: resting)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            LinearGradient(
                colors: [
                    Color(uiColor: .systemBackground),
                    Color(uiColor: .secondarySystemBackground).opacity(0.45),
                    Color(uiColor: .systemBackground)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            // Scene art is drawn inside a fixed-size, clipped box: a bare `scaledToFill()` image widened the
            // whole ZStack past the screen, clipping every Moliboo page off the left/right edges.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 220)
                .overlay(alignment: .top) { ShellSceneImage(scene: .misty).scaledToFill() }
                .clipped()
                .mask(
                    LinearGradient(colors: [.white, .white.opacity(0.92), .clear], startPoint: .top, endPoint: .bottom)
                )
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            ScrollView {
                VStack(spacing: ModulaSpacing.xl) {
                    if shows("stage") {
                        navBar.padding(.top, 6)
                        if let activePreSelection { preSelectionBanner(activePreSelection) }
                        stageArea.padding(.top, ModulaSpacing.sm)
                    }
                    if shows("identity") || shows("stage") { heroDashboardCard }
                    if shows("stage"), residentState.isResident { atHomeCard }
                    if residentState.isResident, let greetingLine = greetingStore?.line {
                        // Presence S4 (§3): the ONE proactive line for
                        // this arrival — rendered only when the pure
                        // selector found a true fact; silence (nil)
                        // renders nothing at all.
                        greetingLineView(greetingLine)
                    }
                    if let genesisAccountID = app.auth.account?.accountId {
                        // Re-offer for accounts that never saw the Genesis
                        // reveal in FirstRun (e.g. created before it shipped,
                        // or "Meet them later"). Hides itself once the
                        // server says the reveal is done — no local invention.
                        MolibooGenesisBanner(client: app.client, accountID: genesisAccountID)
                    }
                    if shows("activities"), residentState.isResident { careSections }
                    if shows("collection") { collection.padding(.top, ModulaSpacing.sm).padding(.horizontal, -24) }
                }
                // Extra bottom room so the last cards settle fully above the floating chat field.
                .padding(.horizontal, ModulaSpacing.lg).padding(.bottom, 72)
            }
            .scrollIndicators(.hidden)
            // Find 41: sticky chat bar rides the keyboard safe area; a drag here
            // dismisses keyboard and bar together, interactively.
            .scrollDismissesKeyboard(.interactively)
            .scrollPosition($scrollPosition)
            // Clear the floating tab bar so Activities / Choose your Moliboo never clip under it.
            .contentMargins(.bottom, 36, for: .scrollContent)
            // Nothing scrolls under the clock: content fades out beneath a scene-coloured status-bar scrim.
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in if route == nil, abs(y - scrollY) >= 8 { scrollY = y } }
            .modulaCustomScrollEdge([.top, .bottom])
            // Sticky chat bar: pinned above the safe area / keyboard (safeAreaInset follows the keyboard), over a
            // progressive bottom blur; the inset also pads the scroll content so nothing hides beneath it.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if shows("composer"), residentState.isResident {
                    composer
                        .padding(.horizontal, ModulaSpacing.md).padding(.top, 10).padding(.bottom, ModulaSpacing.xs)
                        // The inset reserves the composer's height at the end of
                        // the scroll, but mid-scroll the care and feeling cards
                        // showed straight through the floating field. The shared
                        // bottom edge blur fades them out behind it.
                        .background { ModulaEdgeBlur(edge: .bottom, solid: 0.72).padding(.top, -28) }
                }
            }
            // Header (back · moliboos title · sparkle · more) is pinned below the safe area (never under
            // the Dynamic Island) and stays put while content scrolls, over a progressive blur strip.
            .safeAreaInset(edge: .top, spacing: 8) {
                if shows("header") {
                    header
                        .padding(.horizontal, 20)
                        .padding(.bottom, ModulaSpacing.xs)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { headerBottom = $0.maxY; headerHeight = $0.height }
                        .background(alignment: .top) {
                            // Round 20: the shared edge blur (behind the header, ramping out below it).
                            ModulaEdgeBlur(edge: .top, solid: 0.55)
                                .padding(.bottom, -36)
                                .opacity(min(1, max(0, (scrollY - 8) / 28)))
                        }
                        .overlay(alignment: .top) {
                            if tabsPinned {
                                // Sticky family tabs just below the header. Overlay = layout-neutral, so the scroll
                                // content never jumps when they pin / unpin.
                                familyTabs
                                    .fixedSize(horizontal: false, vertical: true)
                                    .offset(y: headerHeight)
                                    .transition(.opacity)
                                    .accessibilityIdentifier("world.family.tabs.pinned")
                            }
                        }
                }
            }
            if let toast { toastView(toast) }
            if showWelcome {
                // First visit: the welcome lives over the World; "Let's go" morphs its hero onto the pedestal.
                MolibooWelcomeSheet(done: { onboarded = true; showWelcome = false }, heroNS: heroNS)
                    .transition(.opacity)
                    .zIndex(10)
            }
            if residentState.isResident, let presentedCelebration = celebrationStore?.presented {
                // Presence S6 (§5): a celebration, full-screen, over the
                // home it belongs to — presented only by the arrival-seam
                // evaluation below, never over another surface.
                MolibooCelebrationView(milestone: presentedCelebration,
                                       sky: dnaSky,
                                       genesis: resident,
                                       certificate: genesisStore?.originCertificate,
                                       bonding: bondingStore?.state) {
                    Task { await celebrationStore?.dismissPresented() }
                }
                .transition(.opacity)
                .zIndex(20)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { if !onboarded { showWelcome = true } }
        .navigationDestination(item: $route) { r in destination(r) }
        .sheet(isPresented: $showSwitcher) { 
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    switcher
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $sheet) { s in 
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    sectionSheet(s)
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showCareSheet) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    MolibooCareSheet(characterID: careID, name: displayName, care: care) { a in
                        if a == .photo { showCareSheet = false }
                        performAction(a)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showAlivePlay) {
            Group {
                ModulaSheet(sizing: .full) {
                    ScrollView {
                        if let resident {
                            AliveMolibooResidentView(companion: resident, signal: aliveSignal,
                                                     focusOrDND: aliveFocusOrDND,
                                                     forceReduceMotion: forceReduceMotion,
                                                     restingExpression: emotion.aliveExpression,
                                                     dozing: stage.dozing, outfit: residentOutfit)
                                .accessibilityIdentifier("world.alive.play")
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showGoalsSheet) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    GoalsListView(client: app.client) { goal in
                        // Goals §6.3: the card routes to World with a
                        // SUGGESTED mode, through the S3 seam — the
                        // suggestion is requested here and applied
                        // (visibly, reversibly) when the sheet closes.
                        // Nothing is switched by the card itself.
                        modeStore.requestStagePreSelection(GoalModeSuggestion.preSelection(for: goal))
                        showGoalsSheet = false
                    }
                }
            }
            .modulaSheetStyle()
        }
        .onChange(of: showGoalsSheet) { _, isShown in
            if !isShown { applyPendingStagePreSelectionOnReturn() }
        }
        .task {
            #if DEBUG
            if let k = MOL03DebugHarness.arg("-MOLWorldKind"), !didApplyDebugKind { didApplyDebugKind = true; preview = MolibooCataloguePreview(kindRaw: k) }
            if let f = MOL03DebugHarness.arg("-MOLWorldFamily").flatMap(MolibooFamily.init(rawValue:)) { pickerFamily = f }
            if let y = MOL03DebugHarness.arg("-MOLWorldScrollY").flatMap(Double.init) {
                Task { try? await Task.sleep(for: .seconds(1.5)); scrollPosition.scrollTo(y: y) }
            }
            if MOL03DebugHarness.arg("-MOLWorldPush") == "studio", route == nil { try? await Task.sleep(for: .seconds(2)); route = .studio }
            #endif
            if genesisStore == nil, let accountID = app.auth.account?.accountId {
                let created = MolibooGenesisStore(client: app.client, accountID: accountID)
                genesisStore = created
                await created.load()   // adopts into the centre through the guarded store path
            }
            // Presence S2: the bonding read-back for the revealed
            // companion (keyed by the Genesis instance id the server
            // sends), and this view's Focus read-back. Both are
            // best-effort ambience inputs: a failure leaves the neutral
            // profile / local Focus truth standing, never a fake state.
            if bondingStore == nil { bondingStore = MolibooBondingStore(client: app.client) }
            if let instanceId = genesisStore?.genesis?.instanceId {
                await bondingStore?.load(instanceId: instanceId)
            }
            if app.auth.isSignedIn {
                let client = app.client
                focusSession.transport = { @MainActor (method, path, body) in
                    try await client.authenticatedJSON(method, path: path, body: body)
                }
                await focusSession.load()
            }
            if chat == nil { chat = MolibooChatModel(backend: MolibooIntelligenceChatBackend(service: app.intelligence, memory: app.nodusMemoryStore)) }
            // Presence arrival order: the visit mode is resolved
            // BEFORE either arrival check, through MolibooWorldArrival.
            // currentMode starts at Companion, so checking first (the
            // old order for celebrations) read Companion suppression
            // on a cold open even when Focus was saved — a pending
            // milestone could present and be recorded instead of
            // waiting. The coordinator applies the resolved visit,
            // then runs the celebration seam (S6 §5.2: once-only
            // against the server ledger, suppressed under Focus mode
            // or Do Not Disturb / quiet hours, waiting never consumed,
            // deferred when the ledger is unreachable) and the
            // greeting seam (S4 §3: the one true line or silence, a
            // suppressed arrival consumes nothing). Neither runs while
            // the first-visit welcome or a pushed route owns the screen.
            if celebrationStore == nil { celebrationStore = MolibooCelebrationStore(client: app.client) }
            if genesisStore?.certificates.isEmpty == true {
                await genesisStore?.loadCertificates()
            }
            if greetingStore == nil { greetingStore = MolibooGreetingStore() }
            await MolibooWorldArrival.run(
                isResident: residentState.isResident,
                modeStore: modeStore,
                conversationID: worldConversationID,
                doNotDisturbOrQuiet: { focusKind == .doNotDisturb || focusSession.quietActive(now: Date()) },
                applyVisit: { visit in
                    if let preSelection = visit.preSelection { activePreSelection = preSelection }
                    currentMode = visit.mode
                },
                evaluateCelebration: { suppressed in
                    guard !showWelcome, route == nil else { return }
                    await celebrationStore?.evaluateAtWorldArrival(
                        companion: genesisStore?.genesis,
                        bonding: bondingStore?.state,
                        hasOriginCertificate: genesisStore?.originCertificate != nil,
                        suppressed: suppressed)
                },
                evaluateGreeting: { suppressed in
                    guard !showWelcome, route == nil else { return }
                    await greetingStore?.evaluateAtWorldArrival(
                        client: app.client,
                        resident: genesisStore?.genesis,
                        bonding: bondingStore?.state,
                        suppressed: suppressed)
                })
            if !careID.isEmpty { care.refresh(careID) }
            stage.wake(allowed: idleMotionAllowed, for: MolibooStageState.launchWakeSeconds)   // brief hello, then settle
            stage.startAmbient { motionAllowed && route == nil && sheet == nil && stage.mayInitiateAmbient && modeEffects.allowsAmbientInitiation }
            // Prefetch static roster thumbs so family grids never ImageRenderer mid-scroll.
            let ids = MolibooFamily.allCases.filter { !$0.isDraft }.flatMap { $0.kinds.map(\.rawValue) }
            Task(priority: .utility) { MolibooPortrait.warmThumbs(ids: ids) }
        }
        .task {
            // Presence S1 idle tick: low-frequency and coalescable (every
            // 5 s), never a frame loop. Drives sleep/wake, the Focus Do Not
            // Disturb calm state and gaze drift from the idle state machine.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { break }
                stage.careProfile = careProfile
                stage.evaluateIdle(now: Date(), period: period, focus: focusKind, quietActive: focusSession.quietActive(now: Date()))
                gazeDrift = MolibooIdleStateMachine.gazeDrift(at: Date(), phase: stage.idlePhase, reduceMotion: reduceMotion)
            }
        }
        .onChange(of: scenePhase) { _, p in
            if p == .active { if !careID.isEmpty { care.refresh(careID) }; stage.wake(allowed: idleMotionAllowed, for: MolibooStageState.launchWakeSeconds) } else { stage.sleepNow() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        // A0: changing the catalogue preview touches no care and no stage resident.
        .onChange(of: chat?.draft ?? "") { _, _ in stage.poke(allowed: motionAllowed) }
        .onDisappear { stage.sleepNow(); stage.stopAmbient(); chat?.cancel() }
        #if DEBUG
        .overlay(alignment: .bottomTrailing) { probe }
        #endif
    }

    /// Neutral Liquid Glass for chrome only (top bar, segment, actions, chat).
    private var glassTint: Color { Color.primary.opacity(0.04) }

    private func shows(_ s: String) -> Bool {
        #if DEBUG
        return !(MOL03DebugHarness.arg("-MOLWorldHide")?.split(separator: ",").contains(Substring(s)) ?? false)
        #else
        return true
        #endif
    }

    // MARK: Header

    private var header: some View {
        ModulaGlassGroup(spacing: 10) {
            ZStack {
                // 28 pt keeps the centred logo clear of the 44 pt back / sparkle / more buttons on every iPhone width.
                MoliboosWordmark(height: 28)
                    .accessibilityIdentifier("world.logo")
                HStack(spacing: 10) {
                    MolibooWorldBackButton()
                    Spacer()
                    Button { surprise() } label: {
                        Image(systemName: "sparkles").font(.headline).frame(width: 44, height: 44)
                            .symbolEffect(.bounce, value: joyPulseTick)
                            .modulaGlass(in: Circle(), interactive: true, specular: true)
                    }
                    .buttonStyle(MolibooSpringPressStyle())
                    .accessibilityIdentifier("world.sparkle").accessibilityLabel("Surprise")
                    Menu {
                        Button { route = .settings } label: { Label("Moliboo settings", systemImage: "gearshape") }
                        Button { route = .collection } label: { Label("Collection", systemImage: "square.grid.2x2") }
                        if MolibooCardFlags.enabled {
                            Button { route = .cards } label: { Label("Trading Cards", systemImage: "rectangle.portrait.on.rectangle.portrait.angled") }
                        }
                        Button { showSwitcher = true } label: { Label("Preview a Moliboo", systemImage: "arrow.left.arrow.right") }
                    } label: {
                        Image(systemName: "ellipsis").font(.headline).frame(width: 44, height: 44)
                            .modulaGlass(in: Circle(), interactive: true, specular: true)
                    }
                    .accessibilityIdentifier("world.more").accessibilityLabel("More")
                }
            }
        }
        .foregroundStyle(.primary)
        .padding(.top, ModulaSpacing.xxs)
    }

    private func surprise() {
        guard residentState.isResident else { return }
        let pick: MolibooEmotion = [.happy, .excited, .curious].randomElement() ?? .happy
        joyPulseTick += 1
        HapticEngine.shared.play(.lightImpact)
        stage.bounce(allowed: motionAllowed); stage.react(pick, allowed: motionAllowed)
        care.interact(careID, mood: 1, bond: 1)
    }

    // MARK: Stage

    /// Extra drawing room around the stage pet for the tap wave effects.
    private static let waveRoom: CGFloat = 72

    private var stageArea: some View {
        // Large unclipped pet + soft contact shadow. No platform glow, arches, or clip masks.
        Color.clear.frame(maxWidth: .infinity).frame(height: 292)
            // Soft tinted stage in the character's own colour fills what was an empty white area.
            .background { stageBackdrop }
            .overlay {
                ZStack {
                    // Contact shadow lives in the rig renderer, at the body's real height.
                    // The rig draws its own shadow and it travels with
                    // the figure; a fixed ellipse would be left behind.
                    if resident?.dna == nil {
                        Ellipse()
                            .fill(Color.primary.opacity(0.10))
                            .frame(width: 140, height: 26)
                            .blur(radius: reduceMotion ? 0 : 8)
                            .offset(y: 108)
                            .allowsHitTesting(false)
                    }
                    Group {
                        if let resident, resident.dna != nil {
                            // A3: the resident's own family rig, or the
                            // static DNA figure for a body with no rig yet.
                            // The World's own life goes in with it: the
                            // real emotion to rest in, the gaze (finger,
                            // composer, idle drift), dozing from the idle
                            // machine, and care/game reactions as the
                            // transient expression and the bounce counter.
                            AliveMolibooResidentView(companion: resident, signal: aliveSignal,
                                                     focusOrDND: aliveFocusOrDND, compact: true,
                                                     forceReduceMotion: forceReduceMotion,
                                                     restingExpression: emotion.aliveExpression,
                                                     externalGaze: stageGaze,
                                                     dozing: stage.dozing,
                                                     transientExpression: stage.transient?.aliveExpression,
                                                     bounceToken: stage.bounceToken,
                                                     outfit: residentOutfit)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "pawprint.fill").font(.system(size: 56)).foregroundStyle(.secondary)
                                Text(residentState.unresolvedTitle ?? "Your Moliboo")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            }
                        }
                    }
                        // The whole stage, not a 248pt square: a run needs
                        // somewhere to run to.
                        .frame(maxWidth: .infinity)
                        .frame(height: 248)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.9), value: stageGaze)
                        // Room for the tap ripple / joy wave: the effects only draw inside the view's
                        // bounds, so they ran into the 248pt square's edges. Pad, apply, un-pad.
                        .padding(Self.waveRoom)
                        .molibooRipple(trigger: rippleTick, origin: CGPoint(x: stageWidth / 2 + Self.waveRoom, y: 130 + Self.waveRoom))
                        .molibooJoyPulse(trigger: joyPulseTick, tint: stageAccent)
                        .padding(-Self.waveRoom)
                        .opacity(showWelcome ? 0 : 1)
                        .modifier(MolibooHeroMorph(ns: showWelcome ? nil : heroNS))
                        .id(resident?.registryID ?? "unresolved")
                        .transition(.opacity)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { composerFocused = true; stage.react(.curious, allowed: motionAllowed) }
                        .onTapGesture { guard residentState.isResident else { return }; rippleTick += 1; joyPulseTick += 1; care.interact(careID, mood: 1, bond: 1); say(emotion.speech) }
                        .onLongPressGesture(minimumDuration: 0.5) { showSwitcher = true }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(displayName), \(emotion.label)")
                        .accessibilityHint(residentState.isResident ? "Tap your Moliboo to poke or tickle it, tap the stage to send it there, double-tap to chat, hold to preview the catalogue." : "Hold to preview the catalogue")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("world.stage")
                        .matchedTransitionSource(id: "world.hero", in: zoomNS)
                    if let speech {
                        Text(speech)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .modulaGlass(in: Capsule(), interactive: false)
                            .offset(y: -150)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.8, anchor: .bottom).combined(with: .opacity))
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("world.speech")
                    }
                    // Round 30: the most pressing need floats by its head; tap for Care.
                    if speech == nil, !showWelcome, residentState.isResident, let need = MolibooNeed.top(careState) {
                        MolibooNeedBubble(need: need, animating: motionAllowed && scrollY < 90) { showCareSheet = true }
                            .offset(x: 92, y: -118)
                            .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.6, anchor: .bottomLeading).combined(with: .opacity))
                    }
                }
            }
            .overlay(alignment: .trailing) {
                // Presence S3 (§2.3): the modes rail — this Moliboo's own
                // posture portraits on the stage's right edge, selected
                // mode centred. Stage only: never the tab bar, never the
                // Board. Re-ordering animates only when motion is allowed.
                if !showWelcome, residentState.isResident {
                    MolibooModeRail(kind: nil, outfit: .empty,
                                    selected: currentMode, accent: modeAccent,
                                    animates: motionAllowed) { userSelectedMode($0) }
                        .padding(.trailing, 2)
                        .accessibilityIdentifier("world.mode.rail")
                }
            }
            .overlay(alignment: .bottomLeading) {
                // Play lives on the stage it plays on, not under the
                // hero and the At home facts where nobody found it.
                if !showWelcome, residentState.isResident {
                    Button { showAlivePlay = true } label: {
                        Label("Play together", systemImage: "hand.tap")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .modulaGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .padding(12)
                    .accessibilityIdentifier("world.stage.play")
                    .accessibilityHint("Opens the stage where \(displayName) can move, be poked and tickled. Teasing can be turned off there.")
                }
            }
            .padding(.vertical, ModulaSpacing.md)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stageWidth = $0 }
            // Gaze follows a finger or tap near the figure (§1.3); a touch is
            // also stage interaction, so it wakes a dozing companion at once.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        stage.poke(allowed: idleMotionAllowed)
                        guard !reduceMotion else { return }
                        gazeFollow = min(1, max(-1, (value.location.x / max(stageWidth, 1)) * 2 - 1))
                        gazeFollowAt = Date()
                    }
            )
    }

    private var stageAccent: Color { presenceDNA?.paletteAccent.map { Color(genesisHex: $0) } ?? teal }

    /// The stage sky (§1.2): the DNA-derived gradient pair when the acting
    /// identity's revealed companion carries DNA; otherwise today's accent
    /// stage, unchanged. The equipped Scene image at the top of the page
    /// still applies exactly as today, either way.
    private var stageBackdropColors: [Color] {
        if let dnaSky { return dnaSky.gradientColors }
        // No DNA sky: the fallback stage wears the mode accent, which is
        // itself the DNA accent when a palette exists and the character
        // accent otherwise — never a themed colour (§2.2).
        return [modeAccent.opacity(0.24), modeAccent.opacity(0.08)]
    }

    /// Static gradient stage (no blur, no animation): cheap to draw and calm behind the 2D rig.
    private var stageBackdrop: some View {
        let shape = RoundedRectangle(cornerRadius: 36, style: .continuous)
        return shape
            .fill(LinearGradient(colors: stageBackdropColors, startPoint: .top, endPoint: .bottom))
            .overlay {
                // 2026-12-13: a real home, not the being's own colour
                // painted behind it. Bundled character-free Studio scene
                // (Meadow/Library are the same seam); the DNA gradient
                // stays underneath as the no-art fallback, particles and
                // care/Focus dimming still compose on top. Fixed-size
                // clipped box so scaledToFill cannot widen the page.
                GeometryReader { geo in
                    ShellSceneImage(scene: residentScene)
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
                .clipShape(shape)
            }
            .overlay {
                // The DNA particle field: static unless the sky itself
                // changes (§1.4) — no TimelineView, no ambient loop.
                if let dnaSky {
                    MolibooStageParticleField(sky: dnaSky).clipShape(shape)
                }
            }
            .overlay {
                RadialGradient(colors: [Color.white.opacity(0.42), .clear], center: UnitPoint(x: 0.5, y: 0.42), startRadius: 8, endRadius: 170)
                    .clipShape(shape)
                    .opacity(0.35)
            }
            .overlay {
                // Care reflection (§1.2/§1.3): a companion whose care has
                // lapsed sits in a little dimmer light — at most ~8
                // points of black, never a grey punishment world.
                if careProfile.stageDimAmount > 0 {
                    shape.fill(Color.black.opacity(careProfile.stageDimAmount))
                }
            }
            .overlay {
                // Presence S3 (§2.1): Focus dims the stage a step, on top
                // of any care dimming — the two truths compose.
                if modeEffects.stageDimAmount > 0 {
                    shape.fill(Color.black.opacity(modeEffects.stageDimAmount))
                }
            }
            .overlay { shape.strokeBorder(stageAccent.opacity(0.18), lineWidth: 0.75) }
            .padding(.horizontal, -8)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Home · Studio · Stickers — Wardrobe is inside Studio; Care is Activities on Home.
    /// Native Liquid Glass segmented switcher: icon + short label, one glass capsule track the same 44 pt height as
    /// the header buttons, and a selection capsule that glides between segments (no motion under Reduce Motion).
    private var navBar: some View {
        ModulaSegmentedControl("World sections", selection: Binding(get: { navSelection }, set: { select($0) }),
                               options: Section.allCases, symbol: { $0.symbol },
                               identifier: { "world.nav.\($0.rawValue)" }) { $0.title }
            .frame(height: 44)
        .frame(maxWidth: 320)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Moliboo sections")
        .onChange(of: route) { _, r in if r == nil { settleNav() } }
        .onChange(of: sheet) { _, s in if s == nil { settleNav() } }
    }

    private var navAnimation: Animation? { reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82) }

    /// Glide the capsule to the tapped segment, then open it (immediately under Reduce Motion).
    private func select(_ s: Section) {
        guard s != .home else { withAnimation(navAnimation) { navSelection = .home }; return }
        withAnimation(navAnimation) { navSelection = s }
        let delay: Duration = reduceMotion ? .zero : .milliseconds(180)
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            open(s)
        }
    }

    private func settleNav() {
        guard navSelection != .home else { return }
        withAnimation(navAnimation) { navSelection = .home }
    }

    /// Open typography on the clean surface — no glass card under the pet.
    private var heroDashboardCard: some View {
        // The selected character's own catalogue number. 2D-only characters have no 3D descriptor,
        // and the old fallback (index in the Originals list, else 0 → "#001") pinned them all to #001.
        let familyName = (resident?.displayFamilyLabel ?? "Modula Genesis").uppercased()
        return VStack(alignment: .center, spacing: ModulaSpacing.md) {
            if shows("identity") {
                VStack(alignment: .center, spacing: 10) {
                    Text(residentState.isResident ? "YOURS · BONDED  ·  \(familyName)" : "YOUR MOLIBOO")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(stageAccent)
                        .textCase(.uppercase)
                        .padding(.horizontal, 10).padding(.vertical, ModulaSpacing.xxs)
                        .background(stageAccent.opacity(0.14), in: Capsule())
                        .accessibilityIdentifier("world.identity.caption")
                    Text(resident?.displayName ?? residentState.unresolvedTitle ?? "Your Moliboo")
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("world.identity.name")
                    Text(resident.map { $0.isNamed ? "Born to you · one bond" : "Not named yet · born to you" } ?? residentState.unresolvedMessage ?? "")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, ModulaSpacing.sm)
                    // Trait capsules stack at accessibility sizes instead
                    // of squeezing three labels across the phone.
                    let traitLayout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: ModulaSpacing.xs))
                        : AnyLayout(HStackLayout(spacing: ModulaSpacing.xs))
                    if residentState == .failed {
                        Button("Try again") {
                            Task { await genesisStore?.load() }   // guarded store adoption

                        }
                        .buttonStyle(.modulaSecondary)
                        .accessibilityIdentifier("world.resident.retry")
                    }
                    if residentState.isResident {
                    traitLayout {
                        ForEach(traits, id: \.1) { t in
                            HStack(spacing: 5) {
                                Image(systemName: t.0)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(t.2)
                                Text(t.1)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .background(t.2.opacity(0.13), in: Capsule())
                            .overlay(Capsule().strokeBorder(t.2.opacity(0.22), lineWidth: 0.6))
                        }
                    }
                    .padding(.top, ModulaSpacing.xxs)
                    .accessibilityIdentifier("world.identity.traits")
                    }
                }
            }
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, ModulaSpacing.xs)
    }

    /// The venue, in one card: where this Moliboo is, how it is present,
    /// and the doors that matter. Every fact is live state this view
    /// already holds — the chosen mode (a posture, switchable here as
    /// well as on the stage rail), the identity's real Focus read-back,
    /// the time of day the stage is lit for, and the companion's current
    /// emotion. No other creatures are invented to make the World look
    /// busy: it is this Moliboo's home, honestly sparse.
    private var atHomeCard: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: ModulaSpacing.xs) {
                Text("At home").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Label(period.rawValue.capitalized,
                      systemImage: period.isDark ? "moon.stars.fill" : "sun.max.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            // Two facts across where they fit, one where they do not —
            // the grid decides from real width, not a device guess.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 260 : 148),
                                          spacing: ModulaSpacing.sm, alignment: .topLeading)],
                      alignment: .leading, spacing: ModulaSpacing.sm) {
                Menu {
                    ForEach(MolibooMode.allCases, id: \.self) { mode in
                        Button { userSelectedMode(mode) } label: {
                            Label(mode.title, systemImage: mode == currentMode ? "checkmark" : mode.symbol)
                        }
                    }
                } label: {
                    homeFact(symbol: currentMode.symbol, title: currentMode.title,
                             detail: "Mode · tap to change posture")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("world.home.mode")
                .accessibilityHint("Companion, Planner, Coach or Focus. The same Moliboo in every posture.")
                homeFact(symbol: focusKind.symbol, title: focusKind.title,
                         detail: "Your Focus, mirrored here")
                    .accessibilityIdentifier("world.home.focus")
                homeFact(symbol: emotion.symbol, title: emotion.label,
                         detail: "How \(displayName) seems now")
                    .accessibilityIdentifier("world.home.emotion")
            }
            Text("A mode is a posture, never a different Moliboo: name, face, colours and certificate stay exactly as they are.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            MolibooGenesisCertificateEntry(characterID: careID)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ModulaSpacing.md)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous)
                .strokeBorder(stageAccent.opacity(0.16), lineWidth: 0.75)
        }
        .accessibilityIdentifier("world.home")
    }

    private func homeFact(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: ModulaSpacing.xs) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(modeAccent)
                .frame(width: 34, height: 34)
                .background(modeAccent.opacity(0.13), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Presence S4 (§3.3): the greeting line itself. Tapping it opens
    /// the thing it is about — the goals surface for a goal line, the
    /// care sheet for a care line — never an upsell. The absence line
    /// is about nothing tappable and is plain text.
    @ViewBuilder
    private func greetingLineView(_ line: MolibooGreetingLine) -> some View {
        switch line.target {
        case .goal:
            Button { showGoalsSheet = true } label: { greetingLineLabel(line) }
                .buttonStyle(.plain)
        case .care:
            Button { showCareSheet = true } label: { greetingLineLabel(line) }
                .buttonStyle(.plain)
        case .none:
            greetingLineLabel(line)
        }
    }

    private func greetingLineLabel(_ line: MolibooGreetingLine) -> some View {
        Text(line.text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, ModulaSpacing.sm)
            .accessibilityIdentifier("world.greeting.line")
    }

    private var compactHeader: some View {
        HStack(spacing: 10) {
            if let dna = resident?.dna {
                MolibooGenesisDNAFigure(dna: dna, size: 34).frame(width: 34, height: 34)
            }
            Text(displayName).font(.headline)
            Spacer()
            Label("\(Int(careState.mood))%", systemImage: "heart.fill").font(.caption.weight(.bold)).labelStyle(.titleAndIcon)
            Label("Lv. \(careState.bondLevel)", systemImage: "star.fill").font(.caption.weight(.bold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14).frame(height: 52)
        .modulaGlass(in: Capsule(), interactive: false)
        .contentTransition(.numericText())
        .animation(.snappy, value: careState.mood)
        .padding(.horizontal, ModulaSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .top)
        .accessibilityIdentifier("world.compactHeader")
    }

    // MARK: Identity

    private var traits: [(String, String, Color)] {
        let mood = resident?.dna?.humour?.capitalized ?? "Gentle"
        return [("leaf.fill", mood, .green), (emotion.symbol, emotion.label, .pink), ("star.fill", "Always with you", .yellow)]
    }

    // MARK: Composer

    @ViewBuilder private var composer: some View {
        if let chat {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                if let pending = modeSuggestion.pending, pending.conversationID == worldConversationID {
                    // Presence S3 (§2.4.3): the one suggestion this
                    // conversation may get — a chip, never a self-switch.
                    // Offers are raised through `modeSuggestion` by S5's
                    // work-type detection; S3 ships the state + the chip.
                    MolibooModeSuggestionChip(mode: pending.mode,
                                              onAccept: { if let m = modeSuggestion.accept() { userSelectedMode(m) } },
                                              onDismiss: { modeSuggestion.dismiss() })
                }
                if chat.phase != .composing { chatStatus(chat) }
                ModulaGlassGroup(spacing: 8) {
                    HStack(spacing: 10) {
                        // Presence S3 (§2.3): the chat surface's mode
                        // control — the current mode's mark; tap cycles.
                        // Changing mode here is a user choice, like the rail.
                        Button { userSelectedMode(currentMode.next) } label: {
                            Image(systemName: currentMode.symbol)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(modeAccent)
                                .frame(width: 38, height: 38)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Mode: \(currentMode.title)")
                        .accessibilityHint("Tap to change mode")
                        .accessibilityIdentifier("world.composer.mode")
                        Image(systemName: "sparkles")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(
                                Circle().fill(LinearGradient(colors: [teal, teal.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            )
                            .modulaGlass(in: Circle(), interactive: false, tint: teal.opacity(0.35), specular: true)
                        HStack(spacing: 6) {
                        TextField("", text: Binding(get: { chat.draft }, set: { chat.draft = $0; if chat.phase != .composing && !$0.isEmpty { chat.reset() } }))
                            .font(.body)
                            // Higher-contrast placeholder than the system default over the scene.
                            .background(alignment: .leading) {
                                if chat.draft.isEmpty {
                                    Text("Chat with \(displayName)…")
                                        .foregroundStyle(Color.secondary)
                                        .allowsHitTesting(false)
                                }
                            }
                            .focused($composerFocused)
                            .submitLabel(.send)
                            .onSubmit { send() }
                            .accessibilityIdentifier("world.composer.field")
                        Button { chat.draft += emotion.emoji; HapticEngine.shared.play(.selection) } label: {
                            Image(systemName: "face.smiling")
                                .font(.body.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 34, height: 34)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("world.composer.attach").accessibilityLabel("Add \(displayName)'s mood emoji")
                        }
                        .padding(.leading, ModulaSpacing.md).padding(.trailing, 6)
                        .frame(minHeight: 46)
                        .modulaGlass(in: Capsule(), interactive: false, specular: true)
                        ModulaGlassSendButton(
                            ready: chat.canSend,
                            busy: chat.phase == .submitting || chat.phase == .awaiting,
                            size: 40,
                            tint: teal
                        ) { send() }
                        .accessibilityIdentifier("world.composer.send")
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
    }

    // MARK: Presence S3 — mode selection (§2.4)

    /// The user shifts their Moliboo's posture (§2.4.1): the choice
    /// sticks for this conversation, becomes the home default, clears
    /// any pre-selection, and is announced by the Moliboo as itself
    /// shifting posture — never as a replacement arriving. Switching
    /// never resets the conversation, memory or knowledge.
    private func userSelectedMode(_ mode: MolibooMode) {
        guard mode != currentMode || activePreSelection != nil else { return }
        userChoseModeThisVisit = true
        currentMode = mode
        activePreSelection = nil
        modeStore.userChose(mode, forConversation: worldConversationID)
        say(mode.postureLine)
    }

    /// A goal card's pre-selection, applied when the goals sheet
    /// closes mid-visit (modula-goals DESIGN §6.3): the visit takes
    /// the suggested posture WITH its visible reason banner and
    /// one-tap reversal — unless the user already chose a mode
    /// themselves in this visit, which always wins (§2.4.1). The
    /// seam is consumed exactly as at arrival; no stored user
    /// choice (conversation mode, home default) is overwritten.
    private func applyPendingStagePreSelectionOnReturn() {
        let pending = modeStore.pendingStagePreSelection()
        guard GoalModeSuggestion.shouldApplyPreSelectionOnReturn(
            userChoseModeThisVisit: userChoseModeThisVisit,
            hasPendingPreSelection: pending != nil),
              let pending else { return }
        activePreSelection = pending
        modeStore.consumeStagePreSelection()
        currentMode = pending.mode
    }

    /// One-tap reversal of a stage pre-selection (§2.4.2): back to this
    /// conversation's own remembered mode, or the home default.
    private func revertPreSelection() {
        activePreSelection = nil
        currentMode = modeStore.mode(forConversation: worldConversationID) ?? modeStore.homeDefault
    }

    /// The visible stage pre-selection (§2.4.2): the visit arrived
    /// already shifted, with the one-line reason — built from the real
    /// referring source by whoever requested it — and a one-tap way back.
    private func preSelectionBanner(_ pre: MolibooStagePreSelection) -> some View {
        HStack(spacing: 8) {
            Image(systemName: pre.mode.symbol)
                .font(.footnote.weight(.semibold))
            Text(pre.reasonLine)
                .font(.footnote.weight(.medium))
                .lineLimit(2)
            Spacer(minLength: 0)
            Button("Not now") { revertPreSelection() }
                .font(.footnote.weight(.semibold))
                .accessibilityIdentifier("world.mode.preselection.revert")
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.vertical, 8)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("world.mode.preselection")
    }

    @ViewBuilder private func chatStatus(_ chat: MolibooChatModel) -> some View {
        Group {
            switch chat.phase {
            case .composing: EmptyView()
            case .submitting: Label("Sending…", systemImage: "paperplane")
            case .awaiting: Label("\(displayName) is thinking…", systemImage: "ellipsis.bubble")
            case .done(let reply, _): Text(reply).font(.subheadline)
            case .failed(let msg):
                HStack { Label(msg, systemImage: "exclamationmark.triangle"); Spacer(); Button("Retry") { chat.draft = chat.lastSent; send() }.accessibilityIdentifier("world.composer.retry") }
            case .unavailable(let msg): Label("Chat unavailable: \(msg)", systemImage: "bubble.left.and.exclamationmark.bubble.right")
            }
        }
        .font(.footnote)
        .padding(.horizontal, ModulaSpacing.sm).padding(.vertical, chat.phase == .composing ? 0 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium), interactive: false)
        .opacity(chat.phase == .composing ? 0 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("world.chat.status")
    }

    private func send() {
        guard residentState.isResident else { return }
        // The onSent hook fires only when a message actually sends, so
        // the server "chat" care action is recorded for real chats only.
        chat?.send(as: displayName) {
            stage.react(.excited, allowed: motionAllowed)
            recordServerCare(.chat)
        }
        composerFocused = false
    }

    /// Presence S2: records a care action in the server bonding domain
    /// and adopts the bonding state the server returns, so the figure
    /// reflects the care in the same visit. Fire-and-forget: the local
    /// action already happened truthfully in the local store, and a
    /// failed record changes nothing on stage.
    private func recordServerCare(_ action: MolibooServerCareAction) {
        guard let instanceId = genesisStore?.genesis?.instanceId,
              let bondingStore else { return }
        Task { await bondingStore.recordCare(instanceId: instanceId, action: action) }
    }

    // MARK: Care (status · activities · moments)

    private var careSections: some View {
        let life = care.life(for: careID)
        return VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            HStack {
                Text("How \(displayName) is doing").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                // The single entry point to the Care sheet (details + full moments log).
                Button { showCareSheet = true } label: {
                    Label("Care", systemImage: "chevron.right").labelStyle(.titleOnly).font(.footnote.weight(.semibold))
                }
                .accessibilityIdentifier("world.care.open").accessibilityHint("Opens Care details")
            }
            MolibooStatusPanel(state: careState, life: life) { checkIn() }
            MolibooGoalsCard(life: life)
            HStack {
                Text("Your goals").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { showGoalsSheet = true } label: {
                    Label("Goals", systemImage: "chevron.right").labelStyle(.titleOnly).font(.footnote.weight(.semibold))
                }
                .accessibilityIdentifier("world.goals.open").accessibilityHint("Opens your goals")
            }
            .padding(.top, ModulaSpacing.xs)
            Button { showGoalsSheet = true } label: {
                HStack(spacing: ModulaSpacing.sm) {
                    Image(systemName: "target")
                    Text("Goals you set, tracked together — progress, streaks and deadlines from your real goals.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(ModulaSpacing.sm)
                .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("world.goals.card")
            Text("Activities").font(.headline).padding(.top, ModulaSpacing.xs).accessibilityAddTraits(.isHeader)
            MolibooActionGrid(life: life, asleep: careState.asleep, columns: 4) { performAction($0) }
            Text("Mini-games").font(.headline).padding(.top, ModulaSpacing.xs).accessibilityAddTraits(.isHeader)
            MolibooGamesRow { game = $0 }
            Text("How are you feeling?").font(.headline).padding(.top, ModulaSpacing.xs).accessibilityAddTraits(.isHeader)
            MolibooFeelingRow { shareFeeling($0) }
            Text("Recent moments").font(.headline).padding(.top, ModulaSpacing.xs).accessibilityAddTraits(.isHeader)
            MolibooMomentsList(moments: life.moments)
        }
        .sheet(item: $game) { g in
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    Group {
                        switch g {
                        case .treats: MolibooTreatCatchGame { finishGame(g, score: $0) }
                        case .match: MolibooMemoryGame { finishGame(g, score: $0) }
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
    }

    private func finishGame(_ g: MolibooMiniGame, score: Int) {
        if care.recordGame(careID, name: displayName, game: g.title, score: score) {
            joyPulseTick += 1
            stage.bounce(allowed: motionAllowed)
            stage.react(score >= 8 ? .excited : .happy, allowed: motionAllowed)
            say(score >= 8 ? "That was amazing!" : "Again, again!")
        } else {
            say("That was fun… I need a rest.")
        }
    }

    private func shareFeeling(_ f: MolibooFeeling) {
        guard residentState.isResident else { return }
        care.shareFeeling(f, id: careID, name: displayName)
        stage.react(f.reaction, allowed: motionAllowed)
        say(f.line)
    }

    /// Runs a care action through the shared store and shows the pet's reaction (pose, pulse, speech, haptic).
    private func performAction(_ a: MolibooCareAction) {
        switch care.perform(a, for: careID, name: displayName) {
        case .done(let line):
            // Only a completed local action is recorded server-side, and
            // only where an honest counterpart exists (feed/play/bath).
            if let serverAction = MolibooServerCareAction.forLocalCareAction(a) {
                recordServerCare(serverAction)
            }
            HapticEngine.shared.play(a == .dance || a == .play ? .mediumImpact : .drop)
            joyPulseTick += 1
            if a == .play || a == .dance || a == .feed { stage.bounce(allowed: motionAllowed) }
            stage.react(a == .nap ? (careState.asleep ? .sleepy : .happy) : a.reaction, allowed: motionAllowed)
            say(line)
            if a == .photo { route = .photo }
        case .blocked(let why):
            HapticEngine.shared.play(.warning)
            flash(why)
        }
    }

    private func checkIn() {
        if care.checkIn(careID, name: displayName) {
            HapticEngine.shared.play(.success)
            joyPulseTick += 1
            stage.react(.happy, allowed: motionAllowed)
            say("You came back! Day \(care.life(for: careID).streak)")
        }
    }

    /// Mood-reactive speech bubble over the pet for a couple of seconds.
    private func say(_ line: String) {
        let token = UUID()
        speechToken = token
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) { speech = line }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            guard speechToken == token else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { speech = nil }
        }
    }

    // MARK: Collection

    /// Families with members, read from data (new families such as Legends appear automatically).
    private var pickerFamilies: [MolibooFamily] { MolibooFamily.allCases.filter { !$0.isDraft && !$0.kinds.isEmpty } }
    private var currentPickerFamily: MolibooFamily { pickerFamily ?? pickerFamilies.first ?? .originals }

    private static let pickerColumns = 4
    private static let pickerTileHeight: CGFloat = 130
    private static let pickerSpacing: CGFloat = 10
    private static let pickerPageHeader: CGFloat = 64

    private func pickerPageHeight(_ f: MolibooFamily) -> CGFloat {
        let rows = CGFloat((f.kinds.count + Self.pickerColumns - 1) / Self.pickerColumns)
        return Self.pickerPageHeader + rows * Self.pickerTileHeight + max(0, rows - 1) * Self.pickerSpacing + 8
    }

    private var collection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // "See all" was a duplicate of More → Collection, so the picker title stands alone.
            Text("Meet Moliboos").font(.headline)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, ModulaSpacing.lg)
            familyTabs
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { inlineTabsTop = $0 }
                .opacity(tabsPinned ? 0 : 1)
                .accessibilityHidden(tabsPinned)
            familyPages
        }
        .onAppear { if pickerFamily == nil { pickerFamily = pickerFamilies.first } }
    }

    /// Liquid Glass family tab strip, kept in sync with the pager below.
    private var familyTabs: some View {
        ModulaSegmentedControl("Families", selection: Binding(get: { currentPickerFamily }, set: { f in withAnimation(navAnimation) { pickerFamily = f } }),
                               options: pickerFamilies, identifier: { "world.family.tab.\($0.rawValue)" }) { $0.displayTitle }
            .padding(.horizontal, ModulaSpacing.lg)
    }

    /// One page per family, paged horizontally. Height follows the visible page so short families leave no gap.
    private var familyPages: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(pickerFamilies) { f in
                    familyPage(f)
                        .padding(.horizontal, ModulaSpacing.lg)
                        .containerRelativeFrame(.horizontal)
                        .id(f)
                }
            }
            .scrollTargetLayout()
        }
        .modulaHorizontalRail()
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: Binding(get: { Optional(currentPickerFamily) }, set: { if let f = $0 { withAnimation(navAnimation) { pickerFamily = f } } }))
        .frame(height: pickerPageHeight(currentPickerFamily), alignment: .top)
        .animation(navAnimation, value: currentPickerFamily)
        .accessibilityIdentifier("world.family.pages")
    }

    private func familyPage(_ f: MolibooFamily) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                MolibooFamilyTitle(text: f.displayTitle)
                // Region under the title; skip it when it just repeats the title (The Underground).
                let numbers = String(format: "#%03d–%03d", f.range.lowerBound, f.range.upperBound)
                Text(f.world == f.displayTitle ? numbers : "\(f.world) · \(numbers)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(height: Self.pickerPageHeader - 12, alignment: .bottomLeading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            // Tiles are static UIImage thumbs, never live figures (scroll performance).
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.pickerSpacing), count: Self.pickerColumns),
                      spacing: Self.pickerSpacing) {
                ForEach(f.kinds.map(\.rawValue), id: \.self) { id in collectionTile(id) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("world.family.page.\(f.rawValue)")
    }

    private func collectionTile(_ id: String) -> some View {
        let selected = id == preview?.kindRaw
        let kind = ModulaMascotKind(rawValue: id)
        let num = kind?.number ?? MolibooRegistry.descriptor(for: id)?.canonicalNumber ?? 0
        let state = MolibooCatalogueState.resolve(canPreview: kind != nil)
        return Button { preview = MolibooCataloguePreview(kindRaw: id); route = .preview(id) } label: {
            VStack(spacing: ModulaSpacing.xxs) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let img = MolibooPortrait.thumb(for: id, dressed: false) ?? MolibooPortrait.image(for: id) {
                            Image(uiImage: img).resizable().interpolation(.medium).scaledToFit()
                        } else {
                            Color(uiColor: .tertiarySystemFill)
                        }
                    }
                    .frame(width: 60, height: 60)
                }
                Text(String(format: "#%03d", num))
                    .font(.caption2.monospaced()).foregroundStyle(.secondary)
                Text(kind?.name ?? id.capitalized)
                    .font(.caption.weight(.semibold)).lineLimit(1)
                Text(state.label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.vertical, 10).padding(.horizontal, 6)
            .frame(maxWidth: .infinity).frame(height: Self.pickerTileHeight)
            .foregroundStyle(.primary)
            .background(
                RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                    .strokeBorder(selected ? teal.opacity(0.9) : Color.primary.opacity(0.06), lineWidth: selected ? 1.5 : 0.5)
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.body).foregroundStyle(.white, teal).padding(ModulaSpacing.xxs)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("world.collection.\(id)")
        .accessibilityLabel("\(kind?.name ?? id), \(state.label). Preview only, not your Moliboo")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sectionTitle(_ t: String, seeAll: @escaping () -> Void) -> some View {
        ModulaSectionHeader(title: t, action: seeAll, style: .compact,
                            actionIdentifier: "world.seeall.\(t.lowercased().replacingOccurrences(of: " ", with: "-"))")
        // Sections bleed edge to edge (padding -24), so the title restores the page margin.
        .padding(.horizontal, ModulaSpacing.lg)
    }

    // MARK: Navigation

    private func open(_ s: Section) {
        switch s {
        case .home: break
        case .studio:
            if residentState.isResident { route = .studio } else { flash(residentState.unresolvedTitle ?? "Your Moliboo is not here yet") }
        case .stickers:
            if residentState.isResident { sheet = .stickers } else { flash(residentState.unresolvedTitle ?? "Your Moliboo is not here yet") }
        }
    }

    @ViewBuilder private func destination(_ r: Route) -> some View {
        switch r {
        case .studio:
            if let resident { MolibooResidentStudioView(resident: resident) } else { ContentUnavailableView(residentState.unresolvedTitle ?? "Your Moliboo", systemImage: "pawprint") }
        case .photo:
            if let resident { MolibooResidentPhotoView(resident: resident) } else { ContentUnavailableView(residentState.unresolvedTitle ?? "Your Moliboo", systemImage: "pawprint") }
        case .preview(let id):
            if let kind = ModulaMascotKind(rawValue: id) { MolibooCharacterDetailView(kind: kind) } else { ContentUnavailableView("Not yet available", systemImage: "sparkles") }
        case .collection: MolibooCollectionView()
        case .cards: MolibooCardsHomeView()
        case .settings: MolibooSettingsView()
        }
    }

    @ViewBuilder private func sectionSheet(_ s: Section) -> some View {
        switch s {
        case .stickers:
            if let resident { MolibooStickerSheet(resident: resident) { flash($0) } }
        case .home, .studio: EmptyView()
        }
    }

    private var switcher: some View {
        let ids = MolibooRegistry.available3D.map(\.id)
        let q = switcherQuery.trimmingCharacters(in: .whitespaces)
        let shown = q.isEmpty ? ids : ids.filter { (MolibooRegistry.descriptor(for: $0)?.displayName ?? $0).localizedCaseInsensitiveContains(q) }
        return NavigationStack {
            List(shown, id: \.self) { id in
                Button {
                    HapticEngine.shared.play(.selection)
                    preview = MolibooCataloguePreview(kindRaw: id); showSwitcher = false
                    Task { try? await Task.sleep(for: .milliseconds(350)); route = .preview(id) }
                } label: {
                    HStack(spacing: ModulaSpacing.sm) {
                        // Speed: the small cached thumb (64 pt) instead of rendering a 180 pt portrait per row.
                        if let img = MolibooPortrait.thumb(for: id) { Image(uiImage: img).resizable().scaledToFit().frame(width: 40, height: 40) }
                        Text(MolibooRegistry.descriptor(for: id)?.displayName ?? id).foregroundStyle(.primary)
                        Spacer()
                        if id == preview?.kindRaw { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.primary) }
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(id == preview?.kindRaw ? .isSelected : [])
                .accessibilityIdentifier("world.switcher.\(id)")
            }
            .overlay {
                if shown.isEmpty { ContentUnavailableView.search(text: q) }
            }
            .searchable(text: $switcherQuery, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Moliboos")
            .navigationTitle("Preview — not your Moliboo").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSwitcher = false } } }
        }
        .tint(.primary)
        .onDisappear { switcherQuery = "" }
    }

    private func flash(_ s: String) {
        ModulaToastCenter.shared.show(s, symbol: "sparkles", tone: .info)
    }

    private func toastView(_ s: String) -> some View {
        ModulaInlineToast(text: s)
            .frame(maxWidth: .infinity).padding(.top, 54)
            .accessibilityIdentifier("world.toast")
    }

    #if DEBUG
    private var probe: some View {
        let s = careState
        let v = "resident=\(careID) preview=\(preview?.kindRaw ?? "none") emotion=\(emotion.rawValue) period=\(period.rawValue) mood=\(Int(s.mood)) energy=\(Int(s.energy)) bond=\(s.bondLevel) xp=\(Int(s.bondXP)) asleep=\(s.asleep ? 1 : 0) chat=\(chat?.phase.key ?? "nil") awake=\(stage.awake ? 1 : 0) anim=\(motionAllowed && stage.awake ? 1 : 0) bounces=\(stage.bounces) nav=\(navCollapsed ? "collapsed" : "open") route=\(route.map { "\($0)" } ?? "none")"
        return Text(v).font(.system(size: 1)).opacity(0.01).frame(width: 1, height: 1)
            .accessibilityIdentifier("world.state").accessibilityLabel(v)
    }
    #endif
}

extension MolibooEmotion {
    /// This emotion in the alive rig's expression vocabulary. Only
    /// clips the art actually carries: calm and happy wear the smile
    /// the stage figure always had, excited laughs, sleepy and low
    /// energy rest, and curious, thinking and lonely stay neutral —
    /// there is no curious or thinking face yet, and no sad-face
    /// punishment ever.
    var aliveExpression: AliveMolibooExpression {
        switch self {
        case .calm, .happy: .smile
        case .excited: .laugh
        case .sleepy, .tired: .sleepy
        case .curious, .thinking, .sad: .neutral
        }
    }
}

/// Short-lived stage reactions + idle settling. The stage is "awake" (animating) for a while after any
/// interaction, then settles: no continuous redraw while idle.
@MainActor
@Observable
final class MolibooStageState {
    /// Brief hello on appear/foreground. UI tests pass -MOLWorldNoLaunchWake so XCTest snapshots never race the wake animation.
    static var launchWakeSeconds: Double {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-MOLWorldNoLaunchWake") { return 0 }
        #endif
        return min(3, awakeSeconds)
    }

    private(set) var awake = false
    private(set) var transient: MolibooEmotion?
    private(set) var bounceToken = 0
    private(set) var bounces = 0
    private(set) var blinkToken = 0
    /// Presence S1 idle machine (sleep / Focus-calm / gaze), driven by the
    /// World view's low-frequency tick and by every stage interaction. Its
    /// thresholds come from the user's selected Presence style (§5.3).
    private(set) var idleMachine = MolibooIdleStateMachine(style: MolibooPresenceStyleStore().currentStyle(), start: Date())
    var idlePhase: MolibooIdleStateMachine.Phase { idleMachine.phase }
    var dozing: Bool { idleMachine.phase == .dozing }
    /// Ambient initiation needs both the idle machine awake (S1) and the
    /// care energy to initiate a Play beat (S2): a quieter companion
    /// still breathes and blinks, it just does not start games.
    var mayInitiateAmbient: Bool { idleMachine.mayInitiateAmbient && careProfile.mayInitiatePlay }
    /// Presence S2 care energy, pushed in by the World view's tick
    /// whenever the bonding state (or the day) changes.
    var careProfile: MolibooCareEnergyProfile = .neutral

    /// Advances sleep/calm from the tick. Entering doze keeps the blink
    /// loop alive — a sleeping companion still breathes and blinks, slowly.
    func evaluateIdle(now: Date, period: MolibooTimeOfDay, quietActive: Bool) {
        evaluateIdle(now: now, period: period, focus: quietActive ? .doNotDisturb : .online, quietActive: quietActive)
    }

    /// S2: the Focus-kind-aware advance (Do Not Disturb / Idle /
    /// Invisible all settle the companion; see the machine's tick).
    func evaluateIdle(now: Date, period: MolibooTimeOfDay, focus: ModulaFocusKind, quietActive: Bool) {
        let was = idleMachine.phase
        idleMachine.tick(now: now, period: period, focus: focus, quietActive: quietActive)
        if idleMachine.phase == .dozing, was != .dozing { scheduleBlinks() }
    }

    private func noteInteraction() { idleMachine.interact(at: Date()) }
    private var blinkInterval: ClosedRange<Double> { MolibooPresenceStyleStore().currentStyle().blinkInterval }
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var blinkTask: Task<Void, Never>?
    @ObservationIgnored private var transientTask: Task<Void, Never>?
    /// How long the stage keeps animating after the last interaction (test hook: `moliboo.world.awakeSeconds`).
    static var awakeSeconds: Double {
        let v = UserDefaults.standard.double(forKey: "moliboo.world.awakeSeconds")
        return v > 0 ? v : 10
    }

    func wake(allowed: Bool, for seconds: Double? = nil) {
        noteInteraction()
        guard allowed else { sleepNow(); return }
        awake = true
        settleTask?.cancel()
        let span = seconds ?? Self.awakeSeconds
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(span))
            guard !Task.isCancelled else { return }
            self?.awake = false
        }
        scheduleBlinks()
    }

    func poke(allowed: Bool) { if allowed { wake(allowed: true) } }

    func sleepNow() {
        awake = false; settleTask?.cancel(); blinkTask?.cancel(); blinkTask = nil
    }

    func bounce(allowed: Bool) {
        bounces += 1
        bounceToken += 1
        wake(allowed: allowed)
    }

    func react(_ e: MolibooEmotion, allowed: Bool, for seconds: Double = 2.5) {
        transient = e
        wake(allowed: allowed)
        transientTask?.cancel()
        transientTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.transient = nil
        }
    }

    /// Occasional ambient life while the World is on screen: every 14–28 s a short wake (≈3 s of breathing,
    /// sway and particles) with a happy/curious emote. Duty-cycled so an untouched World stays mostly still.
    @ObservationIgnored private var ambientTask: Task<Void, Never>?
    func startAmbient(allowed: @escaping @MainActor () -> Bool) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-MOLWorldNoLaunchWake") { return }
        #endif
        guard ambientTask == nil else { return }
        ambientTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double.random(in: 14...28)))
                guard let self, !Task.isCancelled else { break }
                guard allowed(), !self.awake else { continue }
                self.react([.happy, .curious, .excited].randomElement() ?? .happy, allowed: true, for: 2.2)
                self.wake(allowed: true, for: 3)
            }
        }
    }
    func stopAmbient() { ambientTask?.cancel(); ambientTask = nil }

    /// Irregular blinks (2.5–6 s apart at full care energy) while awake.
    /// One-shot animations, not a frame loop. The Presence S2 care energy
    /// stretches the interval (a quieter companion blinks more slowly);
    /// the range is re-read on every blink so a care action or a day
    /// rollover takes effect without restarting the loop.
    private func scheduleBlinks() {
        guard blinkTask == nil else { return }
        blinkTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let base = self.blinkInterval
                let scale = self.careProfile.blinkIntervalScale
                let interval = (base.lowerBound * scale)...(base.upperBound * scale)
                try? await Task.sleep(for: .seconds(Double.random(in: interval)))
                guard self.awake || self.dozing, !Task.isCancelled else { break }
                self.blinkToken += 1
            }
            self?.blinkTask = nil
        }
    }
}


/// Reads `dismiss` in its own tiny view: when the World itself depended on `\.dismiss`, pushing a destination
/// (Studio) made SwiftUI re-invalidate both views endlessly (100% CPU, UI-test snapshot timeouts).
private struct MolibooWorldBackButton: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44)
                .modulaGlass(in: Circle(), interactive: true, specular: true)
        }
        .accessibilityIdentifier("world.back").accessibilityLabel("Back")
    }
}

/// iOS 26 soft scroll edge at the top (content blurs out under the status bar); a fade mask on earlier systems.
extension MolibooFamily {
    /// Chip colour for the selected family tab: the family's first Moliboo's deep tone.
    var chipTint: Color { (kinds.first?.palette.dark ?? .accentColor).opacity(0.9) }
}
