import SwiftUI
import UIKit

/// Find 842: the Moliboo home scroller, quantised. The offset was only
/// ever read as three questions -- is the need bubble still near the
/// top, is the scene ambience still near enough to animate, has the
/// sheet scrolled its identity strip away (R1's bond strip pins) --
/// yet it was
/// published as a continuous CGFloat, written to view state every 8pt
/// of travel, invalidating the home for answers that had not changed.
/// These steps are the value handed to onScrollGeometryChange, which
/// fires only when the value changes, so an ordinary scroll writes no
/// state at all and crossing a line writes once. Each line keeps a
/// dead band (the old line turns a step back on; it takes a little
/// more travel to turn it off), so a finger resting on a threshold
/// cannot flicker an animation on and off. No speed claim: nothing
/// here has been profiled, and no pagination gate rides along.
struct MolibooHomeScrollSteps: Equatable, Sendable {
    var needBubbleNear = true
    var ambienceNear = true
    var bondStripPinned = false

    static let needBubbleOn: CGFloat = 90
    static let needBubbleOff: CGFloat = 104
    static let ambienceOn: CGFloat = 520
    static let ambienceOff: CGFloat = 552
    /// The identity strip is the first ~184pt of the facts sheet; once
    /// it has scrolled away, the pinned bond strip takes its place
    /// under the section bar (proposal S3.3, the Finch rule).
    static let bondStripOn: CGFloat = 260
    static let bondStripOff: CGFloat = 235

    /// The raw content offset, exactly as this scroller always read it
    /// (no inset added), so the lines stay where they were.
    static func next(previous: MolibooHomeScrollSteps, offset: CGFloat) -> MolibooHomeScrollSteps {
        guard offset.isFinite else { return previous }
        return MolibooHomeScrollSteps(
            needBubbleNear: offset < (previous.needBubbleNear ? needBubbleOff : needBubbleOn),
            ambienceNear: offset < (previous.ambienceNear ? ambienceOff : ambienceOn),
            bondStripPinned: offset > (previous.bondStripPinned ? bondStripOff : bondStripOn))
    }
}

/// What the home's scroll must clear, as pure numbers. An explicit
/// bottom content margin replaces the safe-area one, so the old fixed
/// 36pt erased the shell's chrome reservation (RootView: "a screen
/// that sets its own bottom margin still wins"). The composer is NOT
/// counted here any more: it used to float over the scroll view (its
/// bottom safe-area inset hung on the ScrollView itself, which only
/// ever extends the scrollable range -- the last cards could be
/// scrolled clear, but mid-sheet cards still rested behind the
/// near-opaque chat field; the At home card's Posture row sat clipped
/// mid-text in Andrei's screenshot, 2026-12-18). The inset now docks
/// on the container that holds the scroll view -- the
/// PostCommentsView pattern -- so the layout reserves the composer's
/// space and the scroll view's frame ends above it: no card can sit
/// under the field at any scroll position. What the margin still
/// clears is the shell's reserved chrome, plus breathing room.
enum MolibooHomeInsets {
    static let breathingRoom: CGFloat = 16
    /// The resting composer (46pt field, 10 above, 8 below), held
    /// until the first measurement so the first layout is the layout.
    /// Only the mode reel's placement reads this now; the margin
    /// above no longer counts the composer at all.
    static let restingComposerHeight: CGFloat = 64

    static func bottomContentMargin(shellReserved: CGFloat) -> CGFloat {
        shellReserved + breathingRoom
    }

    /// The breathing gap between the awake notch and the content
    /// column that reserves its side.
    static let notchGap: CGFloat = 8

    /// The width the home's content column reserves on the edge
    /// notch's side: the notch at its awake depth -- the widest the
    /// picker ever gets, read from the picker's own metrics so the
    /// two never drift -- plus the gap. The whole column (the facts
    /// sheet and the chat bar alike) is laid out in the width that
    /// remains and centred there, so no card or action ever runs
    /// under the flag and the column never centres on space the
    /// flag owns. Zero when no notch is built (off, or
    /// accessibility sizes).
    static func contentReservation(notchBuilt: Bool) -> CGFloat {
        notchBuilt ? ProductHubDistricts.notchAwakeDepth + notchGap : 0
    }
}

/// MOL-03 Living World: the Moliboo home. Sits inside Modula's real navigation (Settings → Moliboo / modula://moliboo);
/// its own floating nav is a section switcher, not a second tab bar. Character data comes from the shared registry,
/// selection is the existing mascot kind key, care state is `MolibooCareStore`, Studio/Wardrobe are the Living Studio.
struct MolibooWorldView: View {
    enum Section: String, CaseIterable, Identifiable {
        // Home · Room · Studio · Inventory · Stickers. The room is a
        // named section of its own, second only to Home: on the
        // 5410bd30 phone build its only door sat below the whole care
        // section (status, goals, activities, mini-games, feelings,
        // moments), so Andrei could not find a room that was there.
        // Wardrobe lives inside Studio; Care is Activities on Home.
        case home, room, studio, inventory, stickers
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .home: "house"
            case .room: "sofa"
            case .studio: "paintbrush.pointed"
            case .inventory: "backpack"
            case .stickers: "face.smiling"
            }
        }
        var selectedSymbol: String {
            switch self {
            case .home: "house.fill"
            case .room: "sofa.fill"
            case .studio: "paintbrush.pointed.fill"
            case .inventory: "backpack.fill"
            case .stickers: "face.smiling.inverse"
            }
        }
        var accessibilityHint: String {
            switch self {
            case .home: "Your Moliboo's home"
            case .room: "Opens your Moliboo's room, free to arrange"
            case .studio: "Opens the Studio and wardrobe"
            case .inventory: "Opens your inventory"
            case .stickers: "Opens stickers"
            }
        }
    }
    /// Genuine drill-ins only. Sections (Room / Studio / Inventory)
    /// are tabs of the shell now, never routes: a section push over
    /// the live home was the ghosting this overhaul removes
    /// (Overhaul §1, §3 rule 1).
    enum Route: Hashable { case photo, together, preview(String), districts, cards, settings }

    @Environment(AppEnvironment.self) private var app
    @Environment(\.shellChromeMetrics) private var shellChromeMetrics
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var composerHeight: CGFloat = MolibooHomeInsets.restingComposerHeight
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
        resident.map { wardrobe.outfit(registryID: $0.registryID, family: residentFamily,
                                      spriteFamily: MolibooResidentWardrobeOffering.spriteFamily(dna: $0.dna)) } ?? .bare
    }
    private var residentScene: MolibooHomeScene {
        resident.map { wardrobe.scene(registryID: $0.registryID) } ?? .studio
    }
    /// The one home stage placement for this frame: derived from the
    /// measured container (or its first-frame fallback) and the
    /// resident's scene, and shared by the stage view and the scroll
    /// window (MolibooHomeStageGeometry).
    private var homeStagePlacement: MolibooHomeStageGeometry.Placement {
        let metrics = homeStageMetrics ?? .fallback
        return MolibooHomeStageGeometry.placement(
            container: metrics.size, safeAreaTop: metrics.safeAreaTop, scene: residentScene)
    }

    /// Stage metrics are SETTLED numbers, never a live feed. The
    /// reader reports on every layout pass, and arriving at the World
    /// animates the container's width (the shell's entry transition),
    /// so a cold open used to write a fresh metrics value -- and
    /// re-place the stage, the painting and the whole facts sheet --
    /// on every animation frame: 139 writes on one simulator arrival,
    /// each a full home layout, the tap blocked ~5s; on Andrei's
    /// phone the same storm ran past the 10s scene-update watchdog
    /// (0x8BADF00D, 2026-12-19 18:49). A value is therefore applied
    /// only once it REPEATS -- during any continuous animation no two
    /// consecutive reports are ever equal, and at rest they always
    /// are -- with a short timer as the backstop for a visit whose
    /// layout goes quiet before a confirming second report arrives.
    /// The first frame is unaffected: it reads the window fallback,
    /// which is the settled size already.
    private func settleHomeStageMetrics(_ metrics: MolibooHomeStageMetrics) {
        // Keyboard appearance shrinks the visible container height; never
        // adopt a keyboard-compressed height or the painted stage will zoom.
        if composerFocused { return }
        if let current = homeStageMetrics,
           abs(metrics.size.width - current.size.width) < 2,
           metrics.size.height < current.size.height * 0.85 {
            return
        }
        if metrics == homeStageMetrics { homeStageMetricsCandidate = nil; return }
        if metrics == homeStageMetricsCandidate {
            homeStageMetrics = metrics
            homeStageMetricsCandidate = nil
            return
        }
        homeStageMetricsCandidate = metrics
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            if homeStageMetricsCandidate == metrics, homeStageMetrics != metrics {
                homeStageMetrics = metrics
                homeStageMetricsCandidate = nil
            }
        }
    }

    /// The stage width settles the same way, for the same reason: it
    /// only ever feeds the ripple's origin and the gaze maths, which
    /// want the resting width, not 79 intermediate widths on an arrival.
    private func settleStageWidth(_ width: CGFloat) {
        if width == stageWidth { stageWidthCandidate = nil; return }
        if width == stageWidthCandidate {
            stageWidth = width
            stageWidthCandidate = nil
            return
        }
        stageWidthCandidate = width
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            if stageWidthCandidate == width, stageWidth != width {
                stageWidth = width
                stageWidthCandidate = nil
            }
        }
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
    /// Sound's own read-back, apart from motion's: it confirms the
    /// server Focus AND Quiet Hours for this account or stays
    /// unconfirmed, so the stage figure is quiet until both answer
    /// -- the local fallback that keeps the figure moving honestly
    /// can never sound it.
    @State private var soundFenceSession = MolibooSoundFenceSession()
    // Presence S3 (§2): this visit's mode — a posture of this Moliboo,
    // resolved in the appear task (pre-selection → conversation → home
    // default) and changed only by the user: the edge reel, the composer
    // mode mark, or an accepted suggestion. Presentation state only.
    @State private var currentMode: MolibooMode = .companion
    /// Whether arrival has actually resolved this visit's posture.
    /// The Companion above is a presentation starting point only:
    /// until `applyVisit` lands, every World-origin sound is quiet,
    /// even when the parallel sound session confirms the server
    /// first -- the visit it has not resolved yet may be Focus.
    @State private var visitModeResolved = false
    private var visitModeResolution: MolibooVisitModeResolution {
        visitModeResolved ? .resolved(currentMode) : .unresolved
    }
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
    /// The mode edge reel is the Product Hub's own shared notch, so it
    /// reads the same stored hand: side (left / right / off), haptics
    /// and sounds are the person's one choice in Settings > Gestures,
    /// never a second set of toggles to keep in agreement. Off removes
    /// the notch only -- the At home card's named menu and the composer
    /// mode mark still switch posture.
    @AppStorage(ProductHubSpinePreferences.sideKey) private var modeReelSide = ProductHubSpineSide.right.rawValue
    @AppStorage(ProductHubSpinePreferences.hapticsKey) private var modeReelHaptics = true
    @AppStorage(ProductHubSpinePreferences.soundsKey) private var modeReelSounds = true
    @State private var modeReelPanelOpen = false
    @State private var gazeFollow: Double?
    @State private var gazeFollowAt: Date = .distantPast
    @State private var gazeDrift: Double = 0
    /// One-shot glance requests for the hero's life driver (Slice 2):
    /// a completed care action glances at the care control just used.
    @State private var heroGlanceTarget: MolibooLifeGlance = .user
    @State private var heroGlanceToken = 0
    @State private var stageWidth: CGFloat = 1
    /// The last unconfirmed stage-width report: a width is only
    /// applied once it repeats (see settleStageWidth).
    @State private var stageWidthCandidate: CGFloat?
    @State private var route: Route?
    @State private var showSwitcher = false
    @State private var switcherQuery = ""
    /// The shell's one open panel (Stickers / Care), if any. Panels
    /// live inside the shell — never a system sheet over a tab.
    @State private var activePanel: MolibooWorldPanel?
    @State private var showAlivePlay = false
    /// Goals domain (modula-goals DESIGN §7): the goals surface is
    /// presented from Home, beside the care panel — not a new tab.
    @State private var showGoalsSheet = false
    /// This visit's ONE goals store, shared by the Home goals card
    /// and the Goals sheet, so a record intent keeps its
    /// idempotency key across both. Scoped to the account it was
    /// made for and replaced when that changes; it holds no disk
    /// state, and signing out unmounts this tree altogether.
    @State private var goalsStore: GoalsStore?
    @State private var goalsStoreAccountID: String?
    /// Presence §2.4.1: a mode the user chose themselves THIS visit
    /// beats any goal-card pre-selection returning mid-visit.
    @State private var userChoseModeThisVisit = false
    @State private var game: MolibooMiniGame?
    @State private var scrollSteps = MolibooHomeScrollSteps()
    /// The home stage's measured container (full-screen size and the
    /// device's top inset), reported by the stage's own reader; the
    /// placement every stage layer and the scroll window share is
    /// derived from it, so the painting and the being can never be
    /// anchored to two different screens.
    @State private var homeStageMetrics: MolibooHomeStageMetrics?
    /// The last unconfirmed stage-metrics report: metrics are only
    /// applied once they repeat (see settleHomeStageMetrics).
    @State private var homeStageMetricsCandidate: MolibooHomeStageMetrics?
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var toast: String?
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @FocusState private var composerFocused: Bool
    @State private var didApplyDebugKind = false
    @State private var rippleTick = 0
    @State private var joyPulseTick = 0
    @State private var joyBurstKind: MolibooJoyBurstKind = .hearts
    @State private var showDNATraits = false
    @AppStorage(MolibooSettings.onboardedKey) private var onboarded = false
    @State private var showWelcome = false
    @Namespace private var heroNS
    @Namespace private var zoomNS
    @Namespace private var glassNS
    @State private var speech: String?
    @State private var speechToken = UUID()
    /// The shell's selected tab. Selection state changes the moment
    /// a segment is tapped and the morph IS the transition (Overhaul
    /// §3 rule 3): there is no separate "shown as selected" segment
    /// state and no settle-back on pop — that pair (a gliding
    /// capsule plus a pushed route) was the doubling in Andrei's
    /// video. Stickers is never a value here: it is a panel, not a
    /// tab.
    @State private var selectedTab: Section = .home
    @Namespace private var navNS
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
    /// Whether the mode notch is part of this visit's layout (the
    /// stable half of the reel's own conditions: a sheet or route
    /// opening must never re-pad the home underneath it).
    private var notchInLayout: Bool {
        (ProductHubSpineSide(rawValue: modeReelSide) ?? .right) != .off
            && dynamicTypeSize < .accessibility1 && shows("stage") && residentState.isResident
    }
    /// The width this visit's layout reserves on the notch's side,
    /// taken by the content column and the chat bar alike.
    private var contentReservation: CGFloat {
        MolibooHomeInsets.contentReservation(notchBuilt: notchInLayout)
    }
    /// The notch is physical (left / right), padding is leading /
    /// trailing: map, never assume.
    private var notchEdge: Edge.Set {
        let right = (ProductHubSpineSide(rawValue: modeReelSide) ?? .right) == .right
        return right == (layoutDirection == .leftToRight) ? .trailing : .leading
    }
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
            if case .failed = phase { return .failed }
            if case .unavailable = phase { return .blocked }
        }
        return .none
    }
    private var aliveFocusOrDND: Bool {
        currentMode == .focus || focusKind == .doNotDisturb || focusKind == .invisible
    }
    /// The full fence every World stage sound is judged by: this
    /// visit's resolution and the session's server confirmation,
    /// with the motion fence allowed only to add quiet. Before the
    /// session confirms -- or when its load fails -- this is
    /// unconfirmed however online the local fallback reads, and
    /// before arrival resolves the visit it is unresolved however
    /// confirmed the session is: never the guessed Companion.
    private var aliveSoundFences: MolibooSoundFences {
        soundFenceSession.fences(registryID: resident?.registryID,
                                 visitMode: visitModeResolution,
                                 knownFocusOrDND: aliveFocusOrDND,
                                 reduceMotion: reduceMotion,
                                 sceneActive: scenePhase == .active)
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

    // Type-erased boundaries, here and in every large piece below
    // (header, stage, scene, nav, cards, composer, mode reel, care,
    // destination, sheets). Load-bearing, not style -- the same
    // shape CreationStudioView was fixed for on 2026-12-15 after
    // device crash logs proved an unoptimised build overflowed the
    // 1 MB main-thread stack evaluating one nested generic type.
    // Moliboo World on the #822 phone build never rendered a single
    // frame before exiting to the Home Screen (video, 2026-12-15
    // 23:06 GMT); no Moliboo crash log was available, so this is a
    // code-evidence candidate fix, not a proven cause. As opaque
    // some View helpers the whole home -- scroll, stage, cards,
    // composer, five sheets, a navigation destination and three
    // tasks -- was one nested generic type reached through two
    // further large route switches. Erasing each piece and splitting
    // the modifier chain keeps every parent type small and flat; the
    // views, state and identity inside each piece are unchanged. Do
    // not tidy these back to some View.
    var body: some View { worldTasks }

    private var worldBase: AnyView {
        AnyView(
        ZStack(alignment: .topLeading) {
            tabStage
            shellChrome
            modeEdgeReel
            shellPanels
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
        // The one animation owner for tab changes (Overhaul §3 rules
        // 2 and 5): the section thumb and the tab hierarchies morph
        // on this spring, and a second tap mid-flight retargets it
        // instead of queueing behind the first.
        .animation(MolibooMotionLanguage.resolve(.morph, reduceMotion: reduceMotion), value: selectedTab)
        )
    }

    /// The four tab hierarchies of the shell (Overhaul §3 rule 1):
    /// exactly one is alive at a time, crossfaded by the morph the
    /// shell owns. Nothing pushes over a live sibling; the chrome is
    /// the shell's alone (shellChrome, above the stage).
    private var tabStage: AnyView {
        AnyView(ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            switch selectedTab {
            case .home:
                homeTab
                    .transition(.opacity.animation(reduceMotion ? nil : .easeInOut(duration: 0.24)))
            case .room:
                roomTab
                    .transition(.opacity.animation(reduceMotion ? nil : .easeInOut(duration: 0.26)))
            case .studio:
                studioTab
                    .transition(.opacity.animation(reduceMotion ? nil : .easeInOut(duration: 0.24)))
            case .inventory:
                inventoryTab
                    .transition(.opacity.animation(reduceMotion ? nil : .easeInOut(duration: 0.24)))
            case .stickers:
                homeTab
                    .transition(.opacity.animation(reduceMotion ? nil : .easeInOut(duration: 0.24)))
            }
        })
    }

    /// The shell's one chrome (Overhaul §3 rule 2): the header and
    /// the section bar exist exactly once, owned by the shell and
    /// floating over every tab, so a tab change can never show two
    /// titles or two bars at once. Their heights are the ones the
    /// home scene geometry is anchored to (64 + 50), unchanged.
    private var shellChrome: AnyView {
        AnyView(VStack(spacing: 0) {
            if shows("header") {
                header
                    .padding(.top, 8)
                    .padding(.horizontal, 20)
                    .padding(.bottom, ModulaSpacing.xs)
            }
            if shows("stage") {
                navBar.padding(.top, 6).padding(.horizontal, ModulaSpacing.lg)
            }
        }
        .padding(.bottom, ModulaSpacing.xs)
        .frame(maxWidth: .infinity, alignment: .top)
        .background(alignment: .top) {
            Group {
                if selectedTab == .home || selectedTab == .room {
                    if selectedTab == .home && scrollSteps.bondStripPinned {
                        // Scrolled: a solid scrim behind the header and the
                        // section bar so sheet content never bleeds through
                        // the top chrome.
                        Color(uiColor: .systemBackground)
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(height: 0.5)
                            }
                    } else {
                        LinearGradient(
                            colors: [
                                Color(uiColor: .systemBackground).opacity(colorScheme == .dark ? 0.52 : 0.42),
                                Color(uiColor: .systemBackground).opacity(colorScheme == .dark ? 0.18 : 0.12),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                } else {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay(
                            Color(uiColor: .systemBackground)
                                .opacity(colorScheme == .dark ? 0.24 : 0.32)
                        )
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.35))
                                .frame(height: 0.5)
                        }
                }
            }
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
        )
    }

    /// Home: the home stage and the facts-sheet scroller. The shell
    /// changed how Home is reached, not how it is laid out; R1
    /// changed the stage itself (MolibooHomeStageView): the being at
    /// hero scale on the painting's ground, the sheet resting at its
    /// collapsed detent, and the bond strip pinned under the section
    /// bar when the facts scroll the identity strip away.
    private var homeTab: AnyView {
        AnyView(
        ZStack(alignment: .topLeading) {
            // The composer docks on this container, not on the scroll
            // view: a bottom safe-area inset hung on a ScrollView only
            // extends its scrollable range, so the sheet still ran
            // full-height underneath the floating field and mid-sheet
            // cards rested behind it (Andrei's screenshot,
            // 2026-12-18). On the container -- the PostCommentsView
            // pattern -- the layout reserves the composer's space and
            // the scroll view's frame ends above it, so no card can
            // sit under the field. The stage view and the mode reel
            // are siblings outside this container and keep the full
            // frame, so the stage and the reel do not move.
            Group {
            ScrollView {
                VStack(spacing: 0) {
                    if shows("stage") {
                        // The pre-selection banner floats over the
                        // stage window: arriving or leaving, it never
                        // pushes the being, the ground or the facts
                        // sheet (no-jump, 2026-12-13).
                        stageWindow
                            .overlay(alignment: .top) {
                                if let activePreSelection {
                                    preSelectionBanner(activePreSelection)
                                        .padding(.horizontal, ModulaSpacing.lg)
                                        .padding(.top, ModulaSpacing.sm)
                                }
                            }
                    }
                    // The home's facts live on one sheet that scrolls
                    // over the scene: painted room above, calm readable
                    // surface below, no card floating on artwork.
                    VStack(spacing: ModulaSpacing.xl) {
                        Capsule()
                            .fill(Color.primary.opacity(0.16))
                            .frame(width: 40, height: 4.5)
                            .padding(.top, -6)
                            .accessibilityHidden(true)
                        if shows("identity") || shows("stage") { heroDashboardCard }
                        if shows("stage"), residentState.isResident { atHomeCard }
                        // The room's own door, directly under At home --
                        // the being, where they are, then their room.
                        // It used to sit below the whole care section,
                        // where nobody scrolling a home would meet it;
                        // the Room section above is the other way in.
                        if shows("stage"), residentState.isResident, let resident {
                            MolibooRoomDoor(resident: resident, accountID: app.auth.account?.accountId) { selectTab(.room) }
                        }
                        if residentState.isResident, let greetingLine = greetingStore?.line {
                            // Presence S4 (§3): the ONE proactive line for
                            // this arrival — rendered only when the pure
                            // selector found a true fact; silence (nil)
                            // renders nothing at all. No reserved void:
                            // a permanent blank on every quiet arrival is
                            // worse than the line arriving, and a fixed
                            // reserve cannot hold accessibility sizes.
                            // The arrival is animated below, not hidden:
                            // this is a conscious trade, not no-jump.
                            greetingLineView(greetingLine)
                        }
                        if genesisStore?.needsReveal == true,
                           let genesis = genesisStore?.genesis,
                           let genesisAccountID = app.auth.account?.accountId {
                            // Re-offer for accounts that never saw the Genesis
                            // reveal in FirstRun (e.g. created before it shipped,
                            // or "Meet them later"). Hides itself once the
                            // server says the reveal is done — no local invention.
                            MolibooGenesisBanner(client: app.client, accountID: genesisAccountID, genesis: genesis)
                        }
                        if residentState.isResident, let planAccountID = app.auth.account?.accountId {
                            // The starter plan kept at birth, if one was:
                            // the card renders nothing at all otherwise.
                            MolibooBirthStarterPlanCard(accountID: planAccountID)
                        }
                        if shows("activities"), residentState.isResident { careSections }
                        if shows("collection") { collection.padding(.top, ModulaSpacing.sm) }
                    }
                    .animation(reduceMotion ? nil : MolibooMotionLanguage.calm,
                               value: greetingStore?.line)
                    .padding(.horizontal, ModulaSpacing.lg)
                    .frame(maxWidth: 860)
                    .padding(.top, ModulaSpacing.lg)
                    // Extra bottom room so the last cards settle fully
                    // above the floating chat field and tab bar: the
                    // At home card used to end cut off behind the
                    // composer with nowhere left to scroll.
                    .padding(.bottom, max(44, composerHeight + shellChromeMetrics.reservedBottomHeight + 24))
                    .frame(maxWidth: .infinity)
                    .background(
                        Color(uiColor: .systemBackground)
                            .opacity(colorScheme == .dark ? 0.96 : 0.98),
                        in: UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30,
                                                   style: .continuous)
                    )
                    .overlay(
                        UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30,
                                               style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                    )
                    .shadow(color: .black.opacity(0.10), radius: 18, y: -4)
                }
            }
            .scrollIndicators(.hidden)
            // Find 41: sticky chat bar rides the keyboard safe area; a drag here
            // dismisses keyboard and bar together, interactively.
            .scrollDismissesKeyboard(.interactively)
            .scrollPosition($scrollPosition)
            // The shell's reserved chrome plus breathing room, so
            // the last card rests clear of the shell's floating bar.
            // The composer needs no share of this margin: the
            // container inset below reserves its space in the layout
            // itself (see MolibooHomeInsets).
            .contentMargins(.bottom, MolibooHomeInsets.bottomContentMargin(
                shellReserved: shellChromeMetrics.reservedBottomHeight),
                for: .scrollContent)
            // Nothing scrolls under the clock: content fades out beneath a scene-coloured status-bar scrim.
            // Find 842: steps, never a continuous offset (see
            // MolibooHomeScrollSteps). The old route guard froze a
            // continuous value while a route was pushed; a step is
            // recorded whenever it genuinely changes, so returning
            // from a route can never leave a stale answer waiting for
            // the next crossing. Attached directly to this ScrollView,
            // so it can never report a nested rail.
            .onScrollGeometryChange(for: MolibooHomeScrollSteps.self) { [scrollSteps] geometry in
                MolibooHomeScrollSteps.next(previous: scrollSteps, offset: geometry.contentOffset.y)
            } action: { _, steps in
                if steps != scrollSteps { scrollSteps = steps }
            }
            // Outside tap dismisses the mode reel's named panel, as in
            // the Hub: simultaneous, so the home keeps every scroll and
            // tap -- this only closes the panel above it.
            .simultaneousGesture(TapGesture().onEnded { modeReelPanelOpen = false })
            // Clip boundaries for the floating chrome. The scroll view
            // runs under the top chrome and under the floating composer,
            // so scrolled sheet content used to read through the glass
            // composer and, once pinned, behind the bond strip. When the
            // bond strip is pinned the scrolled content is cut just below
            // it; the bottom is always cut at the top of the composer
            // dock, so no card can collide with the dock.
            .mask(alignment: .top) {
                GeometryReader { proxy in
                    let topCut: CGFloat = (scrollSteps.bondStripPinned && residentState.isResident && !composerFocused)
                        ? proxy.safeAreaInsets.top
                            + MolibooHomeStageGeometry.headerInsetHeight
                            + MolibooHomeStageGeometry.sectionBarHeight + 6 + 40 + 12
                        : 0
                    let dock: CGFloat = (shows("composer") && residentState.isResident)
                        ? composerHeight + 6 + ModulaSpacing.sm + proxy.safeAreaInsets.bottom
                        : 0
                    VStack(spacing: 0) {
                        Color.clear.frame(height: topCut)
                        Rectangle().fill(Color.black)
                        Color.clear.frame(height: dock)
                    }
                }
                .ignoresSafeArea()
            }

            }
            // Sticky chat bar: pinned above the safe area / keyboard
            // (safeAreaInset follows the keyboard), floating as its own
            // glass field. Andrei, 2026-12-13: no progressive blur at
            // the chat input -- the home stays visible around it. The
            // bar itself is unchanged; only its anchor moved, from the
            // scroll view to the container around it (see the Group
            // above), so the space it occupies is reserved by layout
            // and the sheet ends above it instead of scrolling beneath.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if shows("composer"), residentState.isResident {
                    composer
                        .padding(.horizontal, ModulaSpacing.md)
                        .padding(.top, 6)
                        .padding(.bottom, ModulaSpacing.sm)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            if abs($0 - composerHeight) > 0.5 { composerHeight = $0 }
                        }
                        // Opaque dock backing: the scroll view runs under
                        // this inset, and scrolled cards used to read
                        // through the glass composer.
                        .background(
                            Color(uiColor: .systemBackground)
                                .ignoresSafeArea(edges: .bottom)
                        )
                }
            }
            // The header and the section bar are the shell's chrome
            // now (shellChrome, floating over every tab); the scroll
            // keeps the exact clearance the scene geometry is
            // anchored to — header inset plus section bar — so the
            // stage, the ground and the facts sheet rest exactly
            // where they rested when the chrome lived here.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear
                    .frame(height: MolibooHomeStageGeometry.headerInsetHeight
                           + MolibooHomeStageGeometry.sectionBarHeight)
                    .accessibilityHidden(true)
            }
            // The bond strip (proposal S3.3, the Finch rule): once
            // the facts have scrolled the identity strip away, the
            // being's name and its Mood/Energy rings stay pinned
            // directly under the section bar, over the stage, so the
            // connection is never scrolled off. Read-only glass; the
            // facts themselves stay in the sheet below.
            if scrollSteps.bondStripPinned, residentState.isResident, !composerFocused {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: MolibooHomeStageGeometry.headerInsetHeight
                               + MolibooHomeStageGeometry.sectionBarHeight + 6)
                    MolibooBondStrip(name: displayName, mood: careState.mood,
                                     energy: careState.energy)
                        .padding(.horizontal, ModulaSpacing.lg)
                        .padding(.bottom, 10)
                }
                .background(
                    // Solid scrim: scrolled cards used to read through the
                    // translucent bond strip.
                    Color(uiColor: .systemBackground)
                        .ignoresSafeArea(edges: .top)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .background {
            ZStack(alignment: .topLeading) {
                MolibooHomeStageMetricsReader { metrics in
                    settleHomeStageMetrics(metrics)
                }
                MolibooHomeStageView(scene: residentScene, period: period, dnaSky: dnaSky,
                                     careDimAmount: careProfile.stageDimAmount,
                                     focusDimAmount: modeEffects.stageDimAmount,
                                     ambienceAnimating: motionAllowed && scrollSteps.ambienceNear,
                                     placement: homeStagePlacement)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .animation(reduceMotion ? nil : MolibooMotionLanguage.calm,
                   value: scrollSteps.bondStripPinned)
        )
    }

    /// Room as a tab of the shell: the same room, embedded. Its own
    /// floating back/title pair is the shell's chrome now, so the
    /// room drops it and keeps only its options (MolibooRoomView's
    /// embedded mode); its door back to Studio is a tab switch, not
    /// a pop-then-push.
    private var roomTab: AnyView {
        AnyView(Group {
            if let resident {
                MolibooRoomView(resident: resident, accountID: app.auth.account?.accountId,
                                outfit: residentOutfit, family: residentFamily,
                                reduceMotion: reduceMotion,
                                embeddedInShell: true) { selectTab(.studio) }
                    .id(resident.registryID)
            } else {
                ContentUnavailableView(residentState.unresolvedTitle ?? "Your Moliboo", systemImage: "sofa")
            }
        })
    }

    /// Studio as a tab of the shell: the same Studio, embedded. Its
    /// navigation title is inert here — the shell's title zone is
    /// the only one.
    private var studioTab: AnyView {
        AnyView(Group {
            if let resident {
                MolibooResidentStudioView(resident: resident, knownFocusOrDND: aliveFocusOrDND, visitMode: visitModeResolution)
                    .modifier(MolibooShellTabClearance())
            } else {
                ContentUnavailableView(residentState.unresolvedTitle ?? "Your Moliboo", systemImage: "pawprint")
            }
        })
    }

    /// Inventory as a tab of the shell: the same bag, embedded.
    private var inventoryTab: AnyView {
        AnyView(Group {
            if let resident {
                MolibooBagView(resident: resident, client: app.client, accountID: app.auth.account?.accountId, outfit: residentOutfit, scene: residentScene, family: residentFamily)
                    .id(app.auth.account?.accountId)
                    .modifier(MolibooShellTabClearance())
            } else {
                ContentUnavailableView(residentState.unresolvedTitle ?? "Your Moliboo", systemImage: "backpack")
            }
        })
    }

    /// Stickers and Care as panels of the shell (Overhaul §3 rule
    /// 1): a scrim over the tab — which stays exactly where it was —
    /// and one bottom panel on the panel spring. No system sheet, no
    /// push underneath, nothing to ghost.
    private var shellPanels: AnyView {
        AnyView(ZStack {
            if let activePanel {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .onTapGesture { closePanel() }
                    .transition(.opacity)
                    .accessibilityHidden(true)
                GeometryReader { geo in
                    panelContent(activePanel)
                        .frame(width: geo.size.width, height: geo.size.height * 0.86)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                .ignoresSafeArea(edges: .bottom)
                .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom))
            }
        }
        .animation(MolibooMotionLanguage.resolve(.panel, reduceMotion: reduceMotion), value: activePanel)
        )
    }

    private func panelContent(_ panel: MolibooWorldPanel) -> AnyView {
        AnyView(Group {
            switch panel {
            case .stickers:
                if let resident {
                    MolibooShellPanel(title: "\(displayName) stickers",
                                      panelIdentifier: "world.panel.stickers",
                                      reduceMotion: reduceMotion,
                                      onClose: { closePanel() }) {
                        MolibooStickerSheet(resident: resident, outfit: residentOutfit, knownFocusOrDND: aliveFocusOrDND, visitMode: visitModeResolution, embeddedInPanel: true) { flash($0) }
                    }
                }
            case .care:
                MolibooShellPanel(title: "Care",
                                  panelIdentifier: "world.panel.care",
                                  reduceMotion: reduceMotion,
                                  onClose: { closePanel() }) {
                    MolibooCareSheet(characterID: careID, name: displayName, care: care, embeddedInPanel: true) { a in
                        if a == .photo { closePanel() }
                        performAction(a)
                    }
                }
            }
        })
    }

    private func closePanel() { activePanel = nil }

    // Presentations applied to the erased base (see above).
    private var worldPresented: AnyView {
        AnyView(worldBase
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
        // Stickers and Care are shell panels now (shellPanels in
        // worldBase), not sheets: nothing here presents them.
        .sheet(isPresented: $showAlivePlay) {
            Group {
                ModulaSheet(sizing: .full) {
                    ScrollView {
                        if let resident {
                            AliveMolibooResidentView(companion: resident, signal: aliveSignal,
                                                     focusOrDND: aliveFocusOrDND,
                                                     soundFences: aliveSoundFences,
                                                     forceReduceMotion: forceReduceMotion,
                                                     restingExpression: emotion.aliveExpression,
                                                     dozing: stage.dozing, outfit: residentOutfit,
                                                     mode: currentMode)
                                .accessibilityIdentifier("world.alive.play")
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showDNATraits) {
            if let resident {
                ModulaSheet(sizing: .content()) {
                    MolibooDNATraitInspectorView(resident: resident, accent: stageAccent)
                }
                .modulaSheetStyle()
            }
        }
        .sheet(isPresented: $showGoalsSheet) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    GoalsListView(client: app.client, sharedStore: goalsStore, companion: resident) { goal in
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
        )
    }

    // Arrival and idle tasks on the erased presented home (see above).
    private var worldTasks: AnyView {
        AnyView(worldPresented
        .task {
            // Every arrival re-earns its resolution, like the sound
            // session re-earns its confirmation: quiet until this
            // run's applyVisit, never sounding on a posture an
            // earlier visit left standing.
            visitModeResolved = false
            #if DEBUG
            if let k = MOL03DebugHarness.arg("-MOLWorldKind"), !didApplyDebugKind { didApplyDebugKind = true; preview = MolibooCataloguePreview(kindRaw: k) }
            if let y = MOL03DebugHarness.arg("-MOLWorldScrollY").flatMap(Double.init) {
                Task { try? await Task.sleep(for: .seconds(1.5)); scrollPosition.scrollTo(y: y) }
            }
            if let pushArg = MOL03DebugHarness.arg("-MOLWorldPush"), let tab = Section(rawValue: pushArg), route == nil { try? await Task.sleep(for: .seconds(2)); selectTab(tab) }
            #endif
            // The composer exists before any network read, so its
            // safe-area inset is in the first layout and the home
            // never jumps when the chat model arrives.
            if chat == nil { chat = MolibooChatModel(backend: MolibooIntelligenceChatBackend(service: app.intelligence, memory: app.nodusMemoryStore, doorsClient: app.client)) }
            await ensureGenesisStoreLoaded()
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
                focusSession.transport = { @MainActor method, path, body in
                    try await client.authenticatedJSON(method, path: path, body: body)
                }
                await focusSession.load()
            }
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
                    visitModeResolved = true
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
            stage.startAmbient { motionAllowed && route == nil && selectedTab == .home && activePanel == nil && stage.mayInitiateAmbient && modeEffects.allowsAmbientInitiation }
            // Prefetch static roster thumbs so family grids never ImageRenderer mid-scroll.
            let ids = MolibooFamily.allCases.filter { !$0.isDraft }.flatMap { $0.kinds.map(\.rawValue) }
            Task(priority: .utility) { await MolibooPortrait.warmThumbs(ids: ids) }
        }
        .task(id: app.auth.account?.accountId) {
            // The shared goals store follows the account: made for
            // this account, dropped and remade if the account
            // changes under this visit, and never remade on a mere
            // re-arrival -- that would throw away a pending record
            // intent's idempotency key.
            let accountID = app.auth.account?.accountId
            if goalsStoreAccountID != accountID || goalsStore == nil {
                goalsStoreAccountID = accountID
                goalsStore = accountID == nil ? nil : GoalsStore(client: app.client)
            }
            // Keyed by account: a new identity starts unconfirmed,
            // and every arrival re-earns the Focus + Quiet Hours
            // confirmation before the figure may sound.
            await soundFenceSession.load(client: app.client,
                                         accountID: app.auth.account?.accountId)
            // The resident store follows the account too. At a cold
            // start the arrival task can run before the session has
            // finished restoring the account, so its single pass must
            // not be the visit's only chance to bind the store:
            // unbound, residentState stays at .loading for the whole
            // visit even though the server has answered and the
            // resident centre has resolved the same account.
            let boundAccountID = genesisStore?.accountID
            await ensureGenesisStoreLoaded()
            if let genesisStore, genesisStore.accountID != boundAccountID {
                // Bound after the arrival pass: run the read-backs the
                // arrival task keyed on a companion it did not have.
                if bondingStore == nil { bondingStore = MolibooBondingStore(client: app.client) }
                if let instanceId = genesisStore.genesis?.instanceId {
                    await bondingStore?.load(instanceId: instanceId)
                }
                if genesisStore.certificates.isEmpty {
                    await genesisStore.loadCertificates()
                }
            }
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
        )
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

    /// The wordmark over painted art. In light themes the accent
    /// letterforms read on all three scenes as they are. In dark
    /// themes the wordmark is the original pastel artwork, and the
    /// scenes do not go dark with the theme -- cream Studio shelves,
    /// pale Meadow sky, lavender Library window -- so pastel sat on
    /// pastel once the header blur went (review 6321090676). It gets
    /// its own deep capsule instead: one floating mark, the same
    /// width the bare 28pt logo had, no top strip and no blur back.
    /// The buttons beside it keep the shared glass, which already
    /// answers the scheme.
    @ViewBuilder private var homeWordmark: some View {
        if colorScheme == .dark {
            MoliboosWordmark(height: 24, onDark: true)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color(red: 0.07, green: 0.09, blue: 0.16).opacity(0.84),
                            in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        } else {
            MoliboosWordmark(height: 28)
        }
    }

    private var header: AnyView {
        AnyView(Group {
        ModulaGlassGroup(spacing: 10) {
            ZStack {
                // 28 pt keeps the centred logo clear of the 44 pt back / sparkle / more buttons on every iPhone width.
                homeWordmark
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
                        if selectedTab == .room {
                            Button(role: .destructive) {
                                NotificationCenter.default.post(name: .modulaMolibooRequestRoomReset, object: nil)
                            } label: {
                                Label("Start again with the starter room", systemImage: "arrow.counterclockwise")
                            }
                            Divider()
                        }
                        Button { route = .settings } label: { Label("Moliboo settings", systemImage: "gearshape") }
                        Button { route = .districts } label: { Label("Districts", systemImage: "map") }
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
        })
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

    private var stageWindow: AnyView {
        let place = homeStagePlacement
        return AnyView(Group {
        // Large unclipped pet + soft contact shadow. No platform glow, arches, or clip masks.
        // No card and no backdrop of its own: the being stands in the
        // full-bleed scene behind the whole home.
        //
        // The stage window (R1): the clear span of the scroller the
        // facts sheet rests below. Its height is the stage geometry's
        // -- sheet rest minus chrome -- not a fixed box: the 408pt
        // contract is deleted. The figure canvas inside it is placed
        // by the ground, so the rig's contact shadow lands exactly on
        // the painting's standing fraction, the same anchor the stage
        // view paints behind it.
        Color.clear.frame(maxWidth: .infinity).frame(height: place.windowHeight)
            .overlay(alignment: .top) {
                ZStack {
                    // Contact shadow lives in the rig renderer, at the body's real height.
                    // The rig draws its own shadow and it travels with
                    // the figure; a fixed ellipse would be left behind.
                    // This one answers the no-DNA placeholder only, at
                    // the point the old centred canvas put its centre:
                    // 0.36 of the canvas height.
                    if resident?.dna == nil {
                        Ellipse()
                            .fill(Color.primary.opacity(0.10))
                            .frame(width: 140, height: 26)
                            .blur(radius: reduceMotion ? 0 : 8)
                            .offset(y: 0.36 * place.figureCanvas.height)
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
                                                     focusOrDND: aliveFocusOrDND,
                                                     soundFences: aliveSoundFences, compact: true,
                                                     forceReduceMotion: forceReduceMotion,
                                                     restingExpression: emotion.aliveExpression,
                                                     externalGaze: stageGaze,
                                                     dozing: stage.dozing,
                                                     transientExpression: stage.transient?.aliveExpression,
                                                     bounceToken: stage.bounceToken,
                                                     careReaction: stage.careReaction,
                                                     outfit: residentOutfit,
                                                     onReaction: { stage.noteReaction($0, for: $1) },
                                                     mode: currentMode,
                                                     topNeed: speech == nil && residentState.isResident
                                                        ? MolibooNeed.top(careState) : nil,
                                                     glanceTarget: heroGlanceTarget,
                                                     glanceToken: heroGlanceToken)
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
                        .frame(height: place.figureCanvas.height)
                        .scaleEffect(composerFocused ? 0.76 : 1.0, anchor: .center)
                        .offset(y: composerFocused ? -min(place.windowHeight * 0.14, 48) : 0)
                        .animation(reduceMotion ? nil : .spring(response: 0.40, dampingFraction: 0.84), value: composerFocused)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.9), value: stageGaze)
                        // Room for the tap ripple / joy wave: the effects only draw inside the view's
                        // bounds, so they ran into the 248pt square's edges. Pad, apply, un-pad.
                        .padding(Self.waveRoom)
                        // The same point on the figure the ripple has
                        // always left from -- 158pt down the old 300pt
                        // canvas -- scaled to this canvas.
                        .molibooRipple(trigger: rippleTick, origin: CGPoint(x: stageWidth / 2 + Self.waveRoom, y: 158 * place.figureCanvas.height / 300 + Self.waveRoom))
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
                        .accessibilityLabel("\(displayName), \(stage.reactionLabel ?? emotion.label)")
                        .accessibilityHint(residentState.isResident ? "Tap your Moliboo to poke or tickle it, tap the stage to send it there, double-tap to chat, hold to preview the catalogue." : "Hold to preview the catalogue")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("world.stage")
                        .matchedTransitionSource(id: "world.hero", in: zoomNS)
                    if joyPulseTick > 0, !reduceMotion {
                        MolibooJoyBurstOverlay(tick: joyPulseTick, kind: joyBurstKind, accent: stageAccent)
                            .allowsHitTesting(false)
                    }
                    if let speech, !composerFocused {
                        Text(speech)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 15).padding(.vertical, 9)
                            .modulaGlass(in: Capsule(), interactive: false, specular: true)
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
                            .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                            .offset(y: -(0.73 * place.figureUnit) - 18)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("world.speech")
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: place.figureCanvas.height)
                .offset(y: place.canvasTopInWindow)
            }
            .overlay(alignment: .top) {
                // Interactive care prompt docked cleanly at the top of the
                // stage — never overlapping Matei's ear or the keyboard.
                if speech == nil, !composerFocused, !showWelcome, residentState.isResident,
                   activePreSelection == nil, let need = MolibooNeed.top(careState) {
                    MolibooNeedBubble(need: need, animating: motionAllowed && scrollSteps.needBubbleNear) {
                        joyPulseTick += 1
                        performAction(need.careAction)
                    }
                    .padding(.top, 10)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .top).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                // Interactive stage action dock: quick tactile care + Play together.
                if !showWelcome, residentState.isResident, !composerFocused {
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            stageQuickAction(symbol: "hand.wave.fill", tint: Color(red: 0.36, green: 0.66, blue: 0.98), label: "Wave to \(displayName)") {
                                joyBurstKind = .sparkles
                                joyPulseTick += 1
                                stage.care(.wave, allowed: motionAllowed)
                                care.interact(careID, mood: 1, bond: 1)
                                say("Hey there!")
                            }
                            stageQuickAction(symbol: "music.note", tint: Color(red: 0.68, green: 0.44, blue: 0.98), label: "Dance with \(displayName)") {
                                joyBurstKind = .notes
                                joyPulseTick += 1
                                stage.care(.dance, allowed: motionAllowed)
                                care.interact(careID, mood: 2, bond: 1)
                            }
                            stageQuickAction(symbol: "party.popper.fill", tint: Color(red: 0.98, green: 0.64, blue: 0.22), label: "Celebrate with \(displayName)") {
                                joyBurstKind = .confetti
                                joyPulseTick += 1
                                stage.care(.celebrate, allowed: motionAllowed)
                                care.interact(careID, mood: 2, bond: 1)
                            }
                            stageQuickAction(symbol: "heart.fill", tint: .pink, label: "Pet \(displayName)") {
                                joyBurstKind = .hearts
                                rippleTick += 1
                                joyPulseTick += 1
                                stage.care(.cuddle, allowed: motionAllowed)
                                care.interact(careID, mood: 2, bond: 1)
                                say(emotion.speech)
                            }
                            stageQuickAction(symbol: "bubbles.and.sparkles.fill", tint: Color(red: 0.20, green: 0.76, blue: 0.92), label: "Bathe \(displayName)") {
                                joyBurstKind = .bubbles
                                joyPulseTick += 1
                                performAction(.bath)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .modulaGlass(in: Capsule(), interactive: true, specular: true)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75))

                        Spacer(minLength: 8)

                        Button {
                            HapticEngine.shared.play(.selection)
                            showAlivePlay = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "hand.tap.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(stageAccent)
                                Text("Play")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .modulaGlass(in: Capsule(), interactive: true, tint: stageAccent.opacity(0.14), specular: true)
                            .overlay(Capsule().strokeBorder(stageAccent.opacity(0.32), lineWidth: 0.85))
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                        .accessibilityIdentifier("world.stage.play")
                        .accessibilityHint("Opens the stage where \(displayName) can move, be poked and tickled. Teasing can be turned off there.")
                    }
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.bottom, 16)
                    .transition(.opacity)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { settleStageWidth($0) }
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
        })
    }

    private var stageAccent: Color { presenceDNA?.paletteAccent.map { Color(genesisHex: $0) } ?? teal }

    /// Home · Room · Studio · Inventory · Stickers — Wardrobe is inside Studio; Care is Activities on Home.
    /// Native Liquid Glass segmented switcher: icon + short label, one glass capsule track the same 44 pt height as
    /// the header buttons, and a selection capsule that glides between segments (no motion under Reduce Motion).
    private var navBar: AnyView {
        AnyView(
            ModulaGlassGroup(spacing: 4) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Section.allCases) { section in
                            let active = selectedTab == section
                            Button {
                                HapticEngine.shared.play(.selection)
                                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82)) {
                                    selectTab(section)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: section.symbol)
                                        .font(.system(size: 13, weight: .semibold))
                                        .symbolEffect(.bounce, value: active)
                                    Text(section.title)
                                        .font(.system(size: 13, weight: active ? .bold : .semibold, design: .rounded))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(active ? .primary : .secondary)
                                .padding(.horizontal, 12)
                                .frame(height: 36)
                                .background {
                                    if active {
                                        Capsule()
                                            .fill(stageAccent.opacity(colorScheme == .dark ? 0.28 : 0.20))
                                            .modulaGlass(in: Capsule(), interactive: false, tint: stageAccent.opacity(0.22), specular: true)
                                            .matchedGeometryEffect(id: "moliboo.nav.active", in: navNS)
                                    }
                                }
                                .contentShape(Capsule())
                            }
                            .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                            .modulaGlassID("nav.\(section.rawValue)", in: navNS)
                            .accessibilityIdentifier("world.nav.\(section.rawValue)")
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                    .padding(4)
                }
                .modulaGlass(in: Capsule(), interactive: true, specular: true)
            }
            .frame(height: 44)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Moliboo sections")
        )
    }

    /// A segment tap, answered at once (Overhaul §3 rule 3). The old
    /// choreography — glide the capsule, sleep 180 ms, then push a
    /// destination over the still-live home, and glide the capsule
    /// back when it popped — is deleted with the pushes it served.
    /// Room, Studio and Inventory switch the tab; Stickers opens its
    /// panel and the selection never moves; a section the resident
    /// cannot enter yet says so and nothing moves.
    private func selectTab(_ s: Section) {
        switch s {
        case .home:
            selectedTab = .home
        case .room, .studio, .inventory:
            if residentState.isResident { selectedTab = s }
            else { flash(residentState.unresolvedTitle ?? "Your Moliboo is not here yet") }
        case .stickers:
            if residentState.isResident { activePanel = .stickers }
            else { flash(residentState.unresolvedTitle ?? "Your Moliboo is not here yet") }
        }
    }

    /// Binds this visit's Genesis store to the signed-in account and
    /// loads it, unless the store is already bound to that account.
    /// Called from the arrival task AND from the account-keyed task:
    /// at a cold start the World can be presented before the session
    /// finishes restoring the account (token refresh, then
    /// /v1/accounts/me), so the arrival pass may find no account yet.
    /// The check-and-create is synchronous up to the load, so the two
    /// callers can never create two stores for one account.
    private func ensureGenesisStoreLoaded() async {
        guard MolibooWorldStoreBinding.needsStore(existingAccountID: genesisStore?.accountID,
                                                  currentAccountID: app.auth.account?.accountId),
              let accountID = app.auth.account?.accountId else { return }
        let created = MolibooGenesisStore(client: app.client, accountID: accountID)
        genesisStore = created
        await created.load()   // adopts into the centre through the guarded store path
    }

    /// Open typography on the clean surface — no glass card under the pet.
    private var heroDashboardCard: AnyView {
        // The selected character's own catalogue number. 2D-only characters have no 3D descriptor,
        // and the old fallback (index in the Originals list, else 0 → "#001") pinned them all to #001.
        let familyName = (resident?.displayFamilyLabel ?? "modula Genesis").uppercased()
        return AnyView(VStack(alignment: .center, spacing: ModulaSpacing.md) {
            if shows("identity") {
                VStack(alignment: .center, spacing: 10) {
                    Text(residentState.isResident ? "YOURS · BONDED  ·  \(familyName)" : "YOUR MOLIBOO")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        // Primary text, accent only as the wash: a pale
                        // DNA accent (a light yellow lineage) made this
                        // line near-unreadable on the sheet.
                        .foregroundStyle(.primary)
                        .textCase(.uppercase)
                        .padding(.horizontal, 10).padding(.vertical, ModulaSpacing.xxs)
                        .background(stageAccent.opacity(0.20), in: Capsule())
                        .overlay(Capsule().strokeBorder(stageAccent.opacity(0.40), lineWidth: 0.75))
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
                            HStack(spacing: 6) {
                                Image(systemName: t.0)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(t.2)
                                    .frame(width: 22, height: 22)
                                    .background(t.2.opacity(0.16), in: Circle())
                                Text(t.1)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.leading, 5).padding(.trailing, 12).padding(.vertical, 5)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                            .overlay(Capsule().strokeBorder(t.2.opacity(0.30), lineWidth: 0.85))
                            .shadow(color: t.2.opacity(0.10), radius: 6, y: 2)
                        }
                    }
                    .padding(.top, ModulaSpacing.xxs)
                    .accessibilityIdentifier("world.identity.traits")
                    if resident?.dna != nil {
                        Button {
                            HapticEngine.shared.play(.selection)
                            showDNATraits = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(stageAccent)
                                Text("Inspect unique DNA traits")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.primary)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(stageAccent.opacity(0.12), in: Capsule())
                            .overlay(Capsule().strokeBorder(stageAccent.opacity(0.32), lineWidth: 0.85))
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                        .padding(.top, 4)
                        .accessibilityIdentifier("world.identity.dnaTraits")
                    }
                    }
                }
            }
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, ModulaSpacing.xs)
        )
    }

    /// The venue, in one card: where this Moliboo is, how it is present,
    /// and the doors that matter. Every fact is live state this view
    /// already holds — the chosen mode (a posture, switchable here as
    /// well as on the edge reel), the identity's real Focus read-back,
    /// the time of day the stage is lit for, and the companion's current
    /// emotion. No other creatures are invented to make the World look
    /// busy: it is this Moliboo's home, honestly sparse.
    private var atHomeCard: AnyView {
        AnyView(Group {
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
                             detail: "Posture · tap to change")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("world.home.mode")
                .accessibilityHint("Companion, Planner, Coach or Focus. The same Moliboo in every posture.")
                homeFact(symbol: focusKind.symbol, title: focusKind.title,
                         detail: "How others can reach you")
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
        .background(
            Color(uiColor: .secondarySystemGroupedBackground).opacity(colorScheme == .dark ? 0.70 : 0.85),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75)
        }
        .accessibilityIdentifier("world.home")
        })
    }

    private func homeFact(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(modeAccent.opacity(0.14))
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(modeAccent)
            }
            .frame(width: 34, height: 34)
            .fixedSize()
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(uiColor: .systemBackground).opacity(colorScheme == .dark ? 0.55 : 0.92),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05), lineWidth: 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
            Button { activePanel = .care } label: { greetingLineLabel(line) }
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

    private var composer: AnyView {
        AnyView(Group {
        if chat == nil {
            // Same height as the real composer, so the inset never
            // changes under the scroll.
            Color.clear.frame(height: dynamicTypeSize.isAccessibilitySize ? 64 : 46).accessibilityHidden(true)
        }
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
                        // Changing mode here is a user choice, like the reel.
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80)) {
                                userSelectedMode(currentMode.next)
                            }
                        } label: {
                            Image(systemName: currentMode.symbol)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(modeAccent)
                                .frame(width: 40, height: 40)
                                .modulaGlass(in: Circle(), interactive: true, tint: modeAccent.opacity(0.16), specular: true)
                                .contentShape(Circle())
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                        .modulaGlassID("composer.mode", in: glassNS)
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
                                        .lineLimit(1).minimumScaleFactor(0.75)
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
                        // A near-solid theme surface under the glass:
                        // scrolling facts must never read through the
                        // field a person is typing in. No blur strip —
                        // the home still shows around the capsule.
                        .modulaGlass(in: Capsule(), interactive: true, specular: true)
                        .modulaGlassID("composer.field", in: glassNS)
                        ModulaGlassSendButton(
                            ready: chat.canSend,
                            busy: chat.phase == .submitting || chat.phase == .awaiting,
                            size: 40,
                            tint: teal
                        ) { send() }
                        .modulaGlassID("composer.send", in: glassNS)
                        .accessibilityIdentifier("world.composer.send")
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
        })
    }

    // MARK: Presence S3 — mode selection (§2.4)

    /// The modes on the shared edge notch reel (2026-12-13): flush in
    /// the physical screen edge like the Product Hub's districts,
    /// placed from the measured container and the shell's bottom
    /// chrome plus this home's composer, so it sits where a thumb is
    /// and can never reach either. It exists only on the resident's
    /// home itself -- no welcome, celebration, pushed route or sheet
    /// ever has a hole cut in its edge, because the reel (and with it
    /// its registered shell window) simply is not built then. A drag
    /// previews and ticks; the posture changes once, on release
    /// (`ModulaEdgeReelSelectionTiming.onRelease`), so Focus, Do Not
    /// Disturb and dozing fences are never toggled by a finger passing
    /// through, and the tick itself is judged by the full
    /// aliveSoundFences -- silent until the visit resolves and
    /// the server confirms, and silent in Focus, Do Not Disturb,
    /// Invisible and dozing alike. At accessibility type sizes it
    /// is not built at all -- the same rule the Product Hub
    /// follows -- because a flag that large would cover the
    /// Moliboo it names; the At home card's named mode menu and
    /// the composer mode mark remain, at full size.
    private var modeEdgeReel: AnyView {
        AnyView(Group {
        let side = ProductHubSpineSide(rawValue: modeReelSide) ?? .right
        if side != .off, dynamicTypeSize < .accessibility1,
           shows("stage"), residentState.isResident, !showWelcome, !composerFocused,
           celebrationStore?.presented == nil, route == nil, selectedTab == .home, activePanel == nil, game == nil,
           !showSwitcher, !showAlivePlay, !showGoalsSheet {
            GeometryReader { geometry in
                ModulaEdgeNotchReel(
                    items: MolibooMode.edgeReelItems,
                    currentIndex: currentMode.edgeReelIndex, side: side,
                    haptics: modeReelHaptics,
                    sounds: modeReelSounds
                        && aliveSoundFences.allowsModeReelTick(stageDozing: stage.dozing),
                    panelOpen: $modeReelPanelOpen,
                    selectionTiming: .onRelease,
                    accessibilityLabel: "Moliboo mode",
                    accessibilityHint: "Swipe up or down to change posture. The same Moliboo in every mode.",
                    accessibilityIdentifier: "world.mode.edge",
                    rowIdentifier: { "world.mode.edge.\($0)" }) { index in
                    guard MolibooMode.allCases.indices.contains(index) else { return }
                    userSelectedMode(MolibooMode.allCases[index])
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: side == .left ? .topLeading : .topTrailing)
                .padding(.top, ProductHubDistricts.notchTop(
                    containerHeight: geometry.size.height,
                    // The shell's chrome, and room for the sticky
                    // composer riding above it on this home.
                    bottomClearance: shellChromeMetrics.occupiedBottomHeight
                        + shellChromeMetrics.opticalClearance + composerHeight + MolibooHomeInsets.breathingRoom))
            }
            .padding(.horizontal, 6)
            // Physical sides, not leading/trailing: a left-handed
            // person in an RTL language is still left-handed.
            .environment(\.layoutDirection, .leftToRight)
        }
        })
    }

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
            case .submitting:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(teal)
                    Text("Sending…").font(.footnote.weight(.semibold))
                }
            case .awaiting:
                HStack(spacing: 8) {
                    MolibooThinkingDots(tint: teal)
                    Text("\(displayName) is thinking…")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                }
            case .done(let reply, _):
                Text(reply)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            case .failed(let msg):
                HStack(spacing: 8) {
                    Label(msg, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Retry") { chat.draft = chat.lastSent; send() }
                        .font(.footnote.weight(.bold))
                        .buttonStyle(.modulaSecondary)
                        .accessibilityIdentifier("world.composer.retry")
                }
            case .unavailable(let msg):
                Label("Chat unavailable: \(msg)", systemImage: "bubble.left.and.exclamationmark.bubble.right")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
        .padding(.horizontal, 12).padding(.vertical, chat.phase == .composing ? 0 : 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(
            in: RoundedRectangle(cornerRadius: 20, style: .continuous),
            interactive: false,
            tint: chat.phase == .awaiting ? teal.opacity(0.14) : nil,
            specular: true
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(teal.opacity(chat.phase == .awaiting ? 0.42 : 0.16), lineWidth: 0.85)
        )
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .transition(.scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
        .opacity(chat.phase == .composing ? 0 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("world.chat.status")
    }

    private func stageQuickAction(symbol: String, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.14), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.88, haptic: nil))
        .accessibilityLabel(label)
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

    private var careSections: AnyView {
        let life = care.life(for: careID)
        return AnyView(VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            HStack {
                Text("How \(displayName) is doing").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                // The single entry point to the Care panel (details + full moments log).
                Button { activePanel = .care } label: {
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
            MolibooGoalsSummaryCard(client: app.client, store: goalsStore,
                                    accountID: app.auth.account?.accountId,
                                    goalsSheetOpen: showGoalsSheet) { showGoalsSheet = true }
            Text("Activities").font(.headline).padding(.top, ModulaSpacing.xs).accessibilityAddTraits(.isHeader)
            MolibooActionGrid(life: life, asleep: careState.asleep, columns: 4) { performAction($0) }
            Button { route = .together } label: {
                HStack(spacing: ModulaSpacing.sm) {
                    Image(systemName: "heart.circle.fill")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Together").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        Text("Your day noticed, tiny rituals, keepsakes, dress rehearsal and a photo.")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(ModulaSpacing.sm)
                .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("world.together.open")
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
        )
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
        // Opening a camera is not care done: photo records nothing,
        // celebrates nothing and logs no moment here. A picture really
        // made in Together records the action at that moment.
        if a == .photo {
            if residentState.isResident { route = .photo }
            else { flash("Your Moliboo is not here yet.") }
            return
        }
        switch care.perform(a, for: careID, name: displayName) {
        case .done(let line):
            // Only a completed local action is recorded server-side, and
            // only where an honest counterpart exists (feed/play/bath).
            if let serverAction = MolibooServerCareAction.forLocalCareAction(a) {
                recordServerCare(serverAction)
            }
            HapticEngine.shared.play(a == .dance || a == .play ? .mediumImpact : .drop)
            joyPulseTick += 1
            // The figure glances at the care control just used
            // (Slice 2): gaze follows life, not only fingers.
            heroGlanceTarget = .careControl
            heroGlanceToken += 1
            if a == .play || a == .dance || a == .feed { stage.bounce(allowed: motionAllowed) }
            // Typed, completed care only: the sprite answers the real
            // action. Play keeps its bounce, nap its sleepy face and
            // photo its camera; no clip is invented for them.
            switch a {
            case .dance: stage.care(.dance, allowed: motionAllowed)
            case .feed: stage.care(.feed, allowed: motionAllowed)
            case .cuddle: stage.care(.cuddle, allowed: motionAllowed)
            case .bath: stage.care(.bath, allowed: motionAllowed)
            case .play, .nap, .photo: break
            }
            stage.react(a == .nap ? (careState.asleep ? .sleepy : .happy) : a.reaction, allowed: motionAllowed)
            say(line)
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
        withAnimation(reduceMotion ? nil : MolibooMotionLanguage.pop) { speech = line }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            guard speechToken == token else { return }
            withAnimation(reduceMotion ? nil : MolibooMotionLanguage.calm) { speech = nil }
        }
    }

    // MARK: Citizens

    /// The citizens live in their districts now, behind one door. The
    /// inline family pager that used to sit under the resident's home
    /// was a second catalogue with the same truth; it is gone, and the
    /// tiles it carried live in the district screens.
    private var collection: some View {
        MolibooDistrictsDoor { route = .districts }
    }

    // MARK: Navigation

    private func destination(_ r: Route) -> AnyView {
        AnyView(Group {
        switch r {
        case .photo:
            if let resident { MolibooResidentPhotoView(resident: resident) } else { ContentUnavailableView(residentState.unresolvedTitle ?? "Your Moliboo", systemImage: "pawprint") }
        case .preview(let id):
            if let kind = ModulaMascotKind(rawValue: id) { MolibooCharacterDetailView(kind: kind) } else { ContentUnavailableView("Not yet available", systemImage: "sparkles") }
        case .together:
            if let resident {
                MolibooTogetherView(resident: resident, outfit: residentOutfit, family: residentFamily,
                                    homeScene: residentScene, life: care.life(for: careID),
                                    bonding: bondingStore?.state,
                                    // Server-confirmed only, mapped directly:
                                    // focusSession.reachability falls back to
                                    // .online whenever reachabilityKind is
                                    // nil, and nil covers a confirmed offline
                                    // read-back as well as no read-back at
                                    // all — so either way Together shows no
                                    // Focus row rather than claiming Online
                                    // Focus for someone the server says is
                                    // offline.
                                    confirmedFocusKind: ModulaFocus.reachabilityKind(
                                        for: focusSession.focus?.effectiveStatus),
                                    // One resolved fence set, Home's own
                                    // rules: Invisible fences exactly as Do
                                    // Not Disturb does, and reduceMotion is
                                    // the system setting or the in-app choice.
                                    fences: MolibooTogetherFences(
                                        quiet: focusKind == .doNotDisturb
                                            || focusKind == .invisible
                                            || focusSession.quietActive(now: Date()),
                                        focusPosture: currentMode == .focus,
                                        resting: stage.dozing || careState.asleep,
                                        reduceMotion: reduceMotion),
                                    onPhotoMade: {
                                        _ = care.perform(.photo, for: careID, name: displayName)
                                    })
                    // A resident change can never leave a previous
                    // figure, picture or game standing.
                    .id(resident.registryID)
            } else { ContentUnavailableView(residentState.unresolvedTitle ?? "Your Moliboo", systemImage: "heart") }
        case .districts: MolibooDistrictsView(resident: resident)
        case .cards: MolibooCardsHomeView()
        case .settings: MolibooSettingsView()
        }
        })
    }

    private var switcher: AnyView {
        let ids = MolibooRegistry.available3D.map(\.id)
        let q = switcherQuery.trimmingCharacters(in: .whitespaces)
        let shown = q.isEmpty ? ids : ids.filter { (MolibooRegistry.descriptor(for: $0)?.displayName ?? $0).localizedCaseInsensitiveContains(q) }
        return AnyView(NavigationStack {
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
        )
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
    private(set) var careReaction: AliveMolibooCareReaction?
    /// What the sprite is really doing, while it is doing it — the
    /// World owns the stage's VoiceOver element, so the reaction
    /// label has to reach here or it is never heard.
    private(set) var reactionLabel: String?
    @ObservationIgnored private var reactionTask: Task<Void, Never>?
    func noteReaction(_ label: String, for seconds: Double) {
        reactionLabel = label; reactionTask?.cancel()
        reactionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.reactionLabel = nil
        }
    }
    private var careToken = 0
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

    func care(_ kind: AliveMolibooCareReaction.Kind, allowed: Bool) {
        careToken += 1
        careReaction = AliveMolibooCareReaction(kind: kind, token: careToken)
        wake(allowed: allowed)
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


// MARK: - Interactive Joy Burst & Thinking Dots

private enum MolibooJoyBurstKind {
    case hearts, notes, confetti, bubbles, sparkles
}

private struct MolibooJoyBurstOverlay: View {
    let tick: Int
    let kind: MolibooJoyBurstKind
    let accent: Color
    @State private var animate = false

    private var particles: [(symbol: String, dx: CGFloat, dy: CGFloat, size: CGFloat, tint: Color)] {
        switch kind {
        case .hearts:
            [
                ("heart.fill", -54, -96, 17, .pink),
                ("heart.fill", 48, -108, 15, Color(red: 0.98, green: 0.38, blue: 0.58)),
                ("sparkle", 20, -80, 13, .yellow),
                ("heart.fill", -24, -118, 14, Color(red: 1.0, green: 0.55, blue: 0.72)),
                ("sparkles", 62, -72, 12, .pink),
            ]
        case .notes:
            [
                ("music.note", -56, -98, 18, Color(red: 0.68, green: 0.44, blue: 0.98)),
                ("music.note.list", 52, -106, 16, .cyan),
                ("music.note", 18, -82, 14, .pink),
                ("sparkles", -26, -116, 13, .yellow),
                ("music.note", 60, -70, 13, .indigo),
            ]
        case .confetti:
            [
                ("star.fill", -58, -102, 17, .orange),
                ("sparkle", 52, -112, 16, .yellow),
                ("party.popper.fill", -18, -120, 15, .pink),
                ("star.fill", 26, -86, 13, .cyan),
                ("sparkles", 64, -74, 14, .green),
            ]
        case .bubbles:
            [
                ("circle.fill", -50, -96, 16, Color.cyan.opacity(0.75)),
                ("bubbles.and.sparkles.fill", 48, -110, 18, Color(red: 0.25, green: 0.80, blue: 0.96)),
                ("circle.fill", -22, -118, 12, Color.white.opacity(0.85)),
                ("sparkle", 22, -82, 14, .cyan),
                ("circle.fill", 56, -72, 10, Color.mint.opacity(0.80)),
            ]
        case .sparkles:
            [
                ("sparkles", -54, -96, 17, accent),
                ("sparkle", 48, -108, 16, .yellow),
                ("star.fill", 20, -80, 13, .cyan),
                ("sparkle", -26, -116, 14, .pink),
                ("star.fill", 60, -70, 12, .orange),
            ]
        }
    }

    var body: some View {
        ZStack {
            ForEach(Array(particles.enumerated()), id: \.offset) { idx, p in
                Image(systemName: p.symbol)
                    .font(.system(size: p.size, weight: .bold))
                    .foregroundStyle(p.tint)
                    .shadow(color: p.tint.opacity(0.45), radius: 5)
                    .offset(x: animate ? p.dx : 0, y: animate ? p.dy : -10)
                    .scaleEffect(animate ? 1.15 : 0.35)
                    .opacity(animate ? 0 : 0.95)
                    .animation(
                        .easeOut(duration: 0.85).delay(Double(idx) * 0.04),
                        value: animate
                    )
            }
        }
        .onChange(of: tick, initial: true) { _, _ in
            animate = false
            DispatchQueue.main.async {
                animate = true
            }
        }
    }
}

private struct MolibooThinkingDots: View {
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = 0

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                    .scaleEffect(phase == index ? 1.25 : 0.72)
                    .opacity(phase == index ? 1.0 : 0.40)
            }
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(260))
                withAnimation(.easeInOut(duration: 0.22)) {
                    phase = (phase + 1) % 3
                }
            }
        }
    }
}


// MARK: - DNA / Lineage Trait Inspector

struct MolibooDNATraitInspectorView: View {
    let resident: MolibooGenesisCompanion
    let accent: Color

    @State private var tapReaction: AliveMolibooCareReaction?
    @State private var tapBounce = 0
    @State private var gestureIndex = 0

    private let reactions: [AliveMolibooCareReaction.Kind] = [.wave, .dance, .celebrate, .cuddle, .feed]

    private struct TraitRow: Identifiable {
        let id = UUID()
        let category: String
        let value: String
        let symbol: String
    }

    private var traits: [TraitRow] {
        guard let dna = resident.dna else { return [] }
        let charTraits = AliveMolibooResidentFigure.resolve(dna: dna)?.style.characterTraits
            ?? MolibooCharacterTraits.derive(from: dna)
        var out: [TraitRow] = [
            TraitRow(category: "Body Silhouette", value: charTraits.bodySilhouetteLabel, symbol: "figure.stand"),
            TraitRow(category: "Hands & Arms", value: charTraits.handStyleLabel, symbol: "hand.raised.fill"),
            TraitRow(category: "Head Crest", value: charTraits.crestStyleLabel, symbol: "leaf.fill"),
            TraitRow(category: "Eyes", value: charTraits.eyeStyleLabel, symbol: "eye.fill"),
            TraitRow(category: "Cheeks", value: charTraits.cheekStyleLabel, symbol: "sun.max.fill"),
            TraitRow(category: "Coat Markings", value: charTraits.markingStyleLabel, symbol: "sparkles"),
        ]
        let familyForm = [dna.body?.capitalized, dna.silhouette?.capitalized]
            .compactMap { $0 }.joined(separator: " · ")
        if !familyForm.isEmpty {
            out.append(TraitRow(category: "Family & Form", value: familyForm, symbol: "circle.hexagongrid.fill"))
        }
        if let temp = dna.humour ?? dna.patience ?? dna.communication, !temp.isEmpty {
            out.append(TraitRow(category: "Temperament", value: temp.capitalized, symbol: "heart.fill"))
        }
        return out
    }

    private var swatches: [(String, String)] {
        guard let dna = resident.dna else { return [] }
        return [
            ("Primary", dna.palettePrimary),
            ("Secondary", dna.paletteSecondary),
            ("Accent", dna.paletteAccent)
        ].compactMap { label, hex in
            guard let hex, !hex.isEmpty else { return nil }
            return (label, hex)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            HStack(spacing: 14) {
                Button {
                    HapticEngine.shared.play(.selection)
                    let kind = reactions[gestureIndex % reactions.count]
                    gestureIndex += 1
                    tapBounce += 1
                    let next = AliveMolibooCareReaction(kind: kind, token: tapBounce)
                    tapReaction = next
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        if tapReaction == next { tapReaction = nil }
                    }
                } label: {
                    ZStack(alignment: .bottom) {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [accent.opacity(0.26), accent.opacity(0.06)],
                                    center: .center, startRadius: 6, endRadius: 48
                                )
                            )
                        AliveMolibooResidentView(
                            companion: resident,
                            compact: true,
                            bounceToken: tapBounce,
                            careReaction: tapReaction,
                            ambientLife: false
                        )
                        .frame(width: 86, height: 86)
                        .clipShape(Circle())

                        Text("Tap")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.62), in: Capsule())
                            .padding(.bottom, 4)
                    }
                    .frame(width: 92, height: 92)
                    .overlay(Circle().strokeBorder(accent.opacity(0.42), lineWidth: 1.4))
                }
                .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                .accessibilityLabel("Tap \(resident.displayName) to animate")

                VStack(alignment: .leading, spacing: 4) {
                    Text("\(resident.displayName)'s unique DNA")
                        .font(.system(.title3, design: .rounded).weight(.bold))
                    Text("Deterministic anatomy, hands, crest, eyes, cheeks, and markings derived from \(resident.displayName)'s birth lineage. Tap portrait to animate.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                alignment: .leading,
                spacing: 10
            ) {
                ForEach(traits) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(accent)
                            .frame(width: 30, height: 30)
                            .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.category.uppercased())
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(item.value)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                    )
                }
            }

            if !swatches.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("LINEAGE PALETTE")
                        .font(.caption2.weight(.bold))
                        .tracking(1.0)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        ForEach(swatches, id: \.0) { label, hex in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color(genesisHex: hex))
                                    .frame(width: 18, height: 18)
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.75))
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(label).font(.caption2.weight(.bold))
                                    Text(hex.uppercased()).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(ModulaSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("world.dna.inspector")
    }
}
