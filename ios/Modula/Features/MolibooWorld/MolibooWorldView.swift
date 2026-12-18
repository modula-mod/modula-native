import SwiftUI
import UIKit

/// Find 842: the Moliboo home scroller, quantised. The offset was only
/// ever read as two questions -- is the need bubble still near the top,
/// is the scene ambience still near enough to animate -- yet it was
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

    static let needBubbleOn: CGFloat = 90
    static let needBubbleOff: CGFloat = 104
    static let ambienceOn: CGFloat = 520
    static let ambienceOff: CGFloat = 552

    /// The raw content offset, exactly as this scroller always read it
    /// (no inset added), so the lines stay where they were.
    static func next(previous: MolibooHomeScrollSteps, offset: CGFloat) -> MolibooHomeScrollSteps {
        guard offset.isFinite else { return previous }
        return MolibooHomeScrollSteps(
            needBubbleNear: offset < (previous.needBubbleNear ? needBubbleOff : needBubbleOn),
            ambienceNear: offset < (previous.ambienceNear ? ambienceOff : ambienceOn))
    }
}

/// Where the painted home art sits in its container, as pure numbers,
/// anchored to the GROUND the being stands on, not only to the
/// container rectangle (review 6321202910).
///
/// The previous frame proved coverage by moving the whole scene
/// 170pt down, which put the Studio rug behind the facts sheet and
/// left the figure floating in front of the shelves. Coverage and
/// standing are two separate jobs, so they are solved separately:
///
/// 1. Standing. Each shipped painting (1120x2240, measured on the
///    actual art) carries the band its ground occupies and the
///    fraction inside that band where a figure stands: the Studio
///    rug runs 0.746-0.923 of the height (standing 0.82), the
///    Library rug 0.700-0.908 (standing 0.79), the Meadow clearing
///    0.460-0.905 (standing 0.70, well into the clear grass with
///    the horizon behind the being). The art is scaled no larger
///    than full width needs (or than reaching the top needs) and
///    lifted so that standing fraction lands exactly on the rig's
///    contact shadow at rest: safe area, the header inset, the
///    section bar, then the stage with its centred figure canvas.
/// 2. Coverage. A ground-anchored painting ends above the bottom
///    of a tall phone -- that part of the screen is under the facts
///    sheet at rest, but it must still be painted, never a system
///    strip (review 6321090676). The same art, mirrored vertically
///    so its own bottom edge meets itself, extends below the seam.
///    Scene-matched by construction, and it never moves the ground.
enum MolibooHomeSceneGeometry {
    /// Every home painting is 1120x2240.
    static let artHeightOverWidth: CGFloat = 2
    /// Stage and figure canvas, shared with the view below so the
    /// anchor can never drift from the layout it anchors to.
    static let stageHeight: CGFloat = 408
    static let figureCanvasHeight: CGFloat = 300
    /// Above the stage at rest: the header safe-area inset (44pt
    /// buttons, 4pt above, 8pt below, 8pt inset spacing) and the
    /// section bar (6pt above, 44pt). All fixed heights, so Dynamic
    /// Type does not move the ground. A transient pre-selection
    /// banner pushes the scroll content, not the home; the anchor
    /// is the resting home.
    static let headerInsetHeight: CGFloat = 64
    static let sectionBarHeight: CGFloat = 50

    /// The measured ground band of a scene's painting, as fractions
    /// of the art height, and where in it the being stands.
    /// Bands are measured on each painting in `MolibooHomeScene`.
    static func groundBand(_ scene: MolibooHomeScene) -> ClosedRange<CGFloat> {
        scene.groundBand
    }
    static func standingFraction(_ scene: MolibooHomeScene) -> CGFloat {
        scene.standingFraction
    }

    struct Placement {
        /// The stage at rest, in container coordinates. The facts
        /// sheet begins at its bottom edge.
        let stage: CGRect
        /// Where the rig's contact shadow centres at rest.
        let groundY: CGFloat
        let art: CGRect
        /// The mirrored scene below the art's own bottom edge.
        let extensionBelow: CGRect
    }

    static func placement(container: CGSize, safeAreaTop: CGFloat,
                          scene: MolibooHomeScene) -> Placement {
        let stageTop = safeAreaTop + headerInsetHeight + sectionBarHeight
        let stage = CGRect(x: 0, y: stageTop, width: container.width,
                           height: stageHeight)
        // The figure as the rig actually draws it on the compact
        // stage: its own sizing and centre, then the middle of the
        // contact shadow (0.455 of the figure below the centre,
        // 0.105 tall -- AliveMolibooRigRenderer.draw).
        let canvas = CGSize(width: container.width, height: figureCanvasHeight)
        let figure = CGFloat(AliveMolibooRigRenderer.figureSize(in: canvas, largeFigure: true))
        let centre = AliveMolibooRigRenderer.centre(in: canvas, fraction: 0.5, largeFigure: true)
        let groundY = stageTop + (stageHeight - figureCanvasHeight) / 2
            + centre.y + figure * (0.455 + 0.105 / 2)
        let standing = standingFraction(scene)
        // No larger than needed: full width at the art's own aspect,
        // unless reaching the top from the ground needs more.
        let artHeight = max(container.width * artHeightOverWidth, groundY / standing)
        let artWidth = artHeight / artHeightOverWidth
        let art = CGRect(x: (container.width - artWidth) / 2,
                         // min(0,...): when artHeight is groundY/standing
                         // the subtraction can land a few 1e-14 above the
                         // top in floating point, leaving a hairline gap.
                         y: min(0, groundY - standing * artHeight),
                         width: artWidth, height: artHeight)
        let extensionBelow = CGRect(
            x: art.minX, y: art.maxY, width: artWidth,
            height: max(artHeight, container.height - art.maxY))
        return Placement(stage: stage, groundY: groundY, art: art,
                         extensionBelow: extensionBelow)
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
        AnyView(Group {
            switch selectedTab {
            case .home:
                homeTab.transition(.opacity)
            case .room:
                roomTab.transition(.opacity)
            case .studio:
                studioTab.transition(.opacity)
            case .inventory:
                inventoryTab.transition(.opacity)
            case .stickers:
                // Never a tab: Stickers is a panel (see shellPanels).
                homeTab.transition(.opacity)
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
        .frame(maxWidth: .infinity, alignment: .top)
        )
    }

    /// Home: the painted scene bleed and the facts-sheet scroller —
    /// exactly the layout Andrei approved. The shell changed how
    /// Home is reached, not how it is laid out.
    private var homeTab: AnyView {
        AnyView(
        ZStack(alignment: .topLeading) {
            homeSceneBleed
            // The composer docks on this container, not on the scroll
            // view: a bottom safe-area inset hung on a ScrollView only
            // extends its scrollable range, so the sheet still ran
            // full-height underneath the floating field and mid-sheet
            // cards rested behind it (Andrei's screenshot,
            // 2026-12-18). On the container -- the PostCommentsView
            // pattern -- the layout reserves the composer's space and
            // the scroll view's frame ends above it, so no card can
            // sit under the field. The scene bleed and the mode reel
            // are siblings outside this container and keep the full
            // frame, so the stage and the reel do not move.
            Group {
            ScrollView {
                VStack(spacing: 0) {
                    if shows("stage") {
                        // The pre-selection banner floats over the
                        // stage's own fixed height: arriving or leaving,
                        // it never pushes the being, the ground or the
                        // facts sheet (no-jump, 2026-12-13).
                        stageArea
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
                    .padding(.bottom, 36)
                    .frame(maxWidth: .infinity)
                    .background(
                        Color(uiColor: .systemBackground),
                        in: UnevenRoundedRectangle(topLeadingRadius: 36, topTrailingRadius: 36,
                                                   style: .continuous))
                    .shadow(color: .black.opacity(0.14), radius: 24, y: -6)
                    // The mode flag owns its edge: the whole sheet
                    // is laid out in the width left after reserving
                    // the notch's side and centres there, so no card
                    // or action ever runs underneath the flag and
                    // the column never centres on space the flag
                    // owns (Andrei, 2026-12-18).
                    .padding(notchEdge, contentReservation)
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
            // Header (back · moliboos title · sparkle · more) is pinned
            // below the safe area (never under the Dynamic Island) and
            // stays put while content scrolls: floating glass straight
            // over the scene, no blur strip behind it.
            .safeAreaInset(edge: .top, spacing: 8) {
                if shows("header") {
                    header
                        .padding(.horizontal, 20)
                        .padding(.bottom, ModulaSpacing.xs)
                }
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
                        .padding(.horizontal, ModulaSpacing.md).padding(.top, 10).padding(.bottom, ModulaSpacing.xs)
                        // The chat bar lives in the same reserved
                        // column as the sheet above it.
                        .padding(notchEdge, contentReservation)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            if abs($0 - composerHeight) > 0.5 { composerHeight = $0 }
                        }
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
                    .frame(height: MolibooHomeSceneGeometry.headerInsetHeight
                           + MolibooHomeSceneGeometry.sectionBarHeight)
                    .accessibilityHidden(true)
            }
        }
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
                    .modifier(MolibooShellTabClearance())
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
                MolibooBagView(resident: resident, client: app.client, outfit: residentOutfit, scene: residentScene, family: residentFamily)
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
            if MOL03DebugHarness.arg("-MOLWorldPush") == "studio", route == nil { try? await Task.sleep(for: .seconds(2)); selectTab(.studio) }
            #endif
            // The composer exists before any network read, so its
            // safe-area inset is in the first layout and the home
            // never jumps when the chat model arrives.
            if chat == nil { chat = MolibooChatModel(backend: MolibooIntelligenceChatBackend(service: app.intelligence, memory: app.nodusMemoryStore)) }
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
                focusSession.transport = { @MainActor (method, path, body) in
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
            Task(priority: .utility) { MolibooPortrait.warmThumbs(ids: ids) }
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

    private var stageArea: AnyView {
        AnyView(Group {
        // Large unclipped pet + soft contact shadow. No platform glow, arches, or clip masks.
        // No card and no backdrop of its own: the being stands in the
        // full-bleed scene behind the whole home.
        Color.clear.frame(maxWidth: .infinity).frame(height: MolibooHomeSceneGeometry.stageHeight)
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
                        .frame(height: MolibooHomeSceneGeometry.figureCanvasHeight)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.9), value: stageGaze)
                        // Room for the tap ripple / joy wave: the effects only draw inside the view's
                        // bounds, so they ran into the 248pt square's edges. Pad, apply, un-pad.
                        .padding(Self.waveRoom)
                        // 158, not the old 130: the same point on the figure, scaled from the 248pt square to the 300pt stage.
                        .molibooRipple(trigger: rippleTick, origin: CGPoint(x: stageWidth / 2 + Self.waveRoom, y: 158 + Self.waveRoom))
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
                    // The most pressing need floats by its head, and
                    // tapping it does the care it names -- a bath for
                    // "Needs a bath" -- through the same store path
                    // (cooldowns and all) as the Care sheet.
                    if speech == nil, !showWelcome, residentState.isResident, let need = MolibooNeed.top(careState) {
                        MolibooNeedBubble(need: need, animating: motionAllowed && scrollSteps.needBubbleNear) {
                            performAction(need.careAction)
                        }
                            .offset(x: 92, y: -118)
                            .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.6, anchor: .bottomLeading).combined(with: .opacity))
                    }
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
                    .padding(.leading, ModulaSpacing.lg).padding(.bottom, 18)
                    .accessibilityIdentifier("world.stage.play")
                    .accessibilityHint("Opens the stage where \(displayName) can move, be poked and tickled. Teasing can be turned off there.")
                }
            }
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
        })
    }

    private var stageAccent: Color { presenceDNA?.paletteAccent.map { Color(genesisHex: $0) } ?? teal }

    /// The home itself, full screen (Andrei, 2026-12-13: "Delete the
    /// top background... make scene full screen bleed"). The resident's
    /// chosen scene, in the original painted portrait art made for it,
    /// edge to edge and under the header; the old pastel strip and the
    /// rounded stage card are gone. The art is lifted so its clear rug
    /// or clearing sits where the being stands, and the facts scroll
    /// over it on their sheet. DNA particles, care dimming and Focus
    /// dimming compose on top exactly as they did on the card.
    private var homeSceneBleed: AnyView {
        AnyView(Group {
        GeometryReader { geo in
            // Top-leading, and every layer sized outright, so the
            // placement is exactly the pure geometry: the painting's
            // standing fraction on the contact shadow, and the same
            // scene mirrored below its own bottom edge for coverage
            // (MolibooHomeSceneGeometry). This reader ignores the
            // safe area, so its insets are the device's.
            let place = MolibooHomeSceneGeometry.placement(
                container: geo.size, safeAreaTop: geo.safeAreaInsets.top,
                scene: residentScene)
            ZStack(alignment: .topLeading) {
                Color(uiColor: .systemBackground)
                    .frame(width: geo.size.width, height: geo.size.height)
                Image(residentScene.assetName)
                    .resizable().interpolation(.high)
                    .frame(width: place.extensionBelow.width,
                           height: place.extensionBelow.height)
                    .scaleEffect(x: 1, y: -1)
                    .offset(x: place.extensionBelow.minX, y: place.extensionBelow.minY)
                Image(residentScene.assetName)
                    .resizable().interpolation(.high)
                    .frame(width: place.art.width, height: place.art.height)
                    .offset(x: place.art.minX, y: place.art.minY)
                // The place's own air and the device's real time of
                // day, under the DNA sky. One 12 fps Canvas, paused
                // outright off screen, in Low Power and under Reduce
                // Motion; the painting never moves, so nothing jumps.
                MolibooSceneAmbience(scene: residentScene, period: period,
                                     animating: motionAllowed && scrollSteps.ambienceNear)
                    .frame(width: geo.size.width, height: geo.size.height)
                if let dnaSky {
                    MolibooStageParticleField(sky: dnaSky)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                // Care reflection (§1.2/§1.3): a companion whose care
                // has lapsed sits in a little dimmer light — at most
                // ~8 points of black, never a grey punishment world.
                if careProfile.stageDimAmount > 0 {
                    Color.black.opacity(careProfile.stageDimAmount)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                // Presence S3 (§2.1): Focus dims the home a step, on
                // top of any care dimming — the two truths compose.
                if modeEffects.stageDimAmount > 0 {
                    Color.black.opacity(modeEffects.stageDimAmount)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        })
    }

    /// Home · Room · Studio · Inventory · Stickers — Wardrobe is inside Studio; Care is Activities on Home.
    /// Native Liquid Glass segmented switcher: icon + short label, one glass capsule track the same 44 pt height as
    /// the header buttons, and a selection capsule that glides between segments (no motion under Reduce Motion).
    private var navBar: AnyView {
        AnyView(Group {
        // The shell owns the selection animation
        // (withoutSelectionAnimation): the thumb glides on the
        // shell's morph spring — the same spring that crossfades
        // the tab hierarchies — so the two can never disagree
        // mid-flight.
        ModulaSegmentedControl("World sections", selection: Binding(get: { selectedTab }, set: { selectTab($0) }),
                               options: Section.allCases, symbol: { $0.symbol },
                               identifier: { "world.nav.\($0.rawValue)" }) { $0.title }
            .withoutSelectionAnimation()
            .frame(height: 44)
        .frame(maxWidth: 400)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Moliboo sections")
        })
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
        let familyName = (resident?.displayFamilyLabel ?? "Modula Genesis").uppercased()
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
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous)
                .strokeBorder(stageAccent.opacity(0.16), lineWidth: 0.75)
        }
        .accessibilityIdentifier("world.home")
        })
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
                    .lineLimit(2, reservesSpace: true)
                Text(detail).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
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
                        .background(Color(uiColor: .systemBackground)
                            .opacity(reduceTransparency ? 1 : 0.92), in: Capsule())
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
           shows("stage"), residentState.isResident, !showWelcome,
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
            .ignoresSafeArea(edges: [.leading, .trailing])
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
