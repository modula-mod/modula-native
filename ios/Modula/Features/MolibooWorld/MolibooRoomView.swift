import SwiftUI

extension Notification.Name {
    static let modulaMolibooRequestRoomReset = Notification.Name("modula.moliboo.requestRoomReset")
}
import UIKit

// A room of their own (Andrei, 2026-12-17: "Apparently it has an room
// as well, maybe just maybe we could build one too").
//
// Ours from the first shape: an original vector room, the resident's
// own DNA figure in their real worn outfit standing on the rug, the
// real local light in the window and the real local time on the wall
// clock. Tap a piece of furniture and the editor below opens on that
// kind of piece; tap a card and the room above changes at once, so
// the preview is the room, never a picture of one. Every starter
// piece is free and usable by everyone -- no price, no currency, no
// lock, no rarity, and the bonded Personal is never for sale here or
// anywhere. The wardrobe row is the real worn outfit from Studio,
// named as it is, with the door back to Studio to change it.
//
// The room is saved on this iPhone, for this account, because no
// server room route exists in this build. The screen says exactly
// that, and an account switch purges it with the rest of the
// departing account's things.
//
// Layout (Andrei, 2026-12-18: "full bleed room, more nicer UI
// alignments and more"): the room fills the screen edge to edge,
// under floating Liquid Glass controls -- back, the room's name and
// the options menu -- and the light chip sits over the scene. The
// catalogue is a panel that draws over the room's lower part at
// three resting heights and can be dragged between them; the room
// stays visible above it, and tapping a card still changes the room
// at once. One inset (ModulaSpacing.lg) lines up the chip rail, the
// panel's header and the card grid, and every card in a row is the
// same height, swatch, name, line and status in the same places.

struct MolibooRoomView: View {
    let resident: MolibooGenesisCompanion
    let outfit: ResidentOutfit
    let family: String
    /// System Reduce Motion or modula's own choice, resolved by the
    /// World the same way its stage resolves it.
    let reduceMotion: Bool
    var onOpenStudio: () -> Void
    /// True when the room is a tab of the World shell rather than a
    /// pushed screen: the shell owns the back button and the title
    /// zone, so the room drops its own floating pair (keeping its
    /// options menu) and does not reach up under the shell's chrome.
    let embeddedInShell: Bool

    @State private var store: MolibooRoomStore
    @State private var selection: MolibooRoomSelection
    @State private var category: MolibooRoomCategory = .wall
    /// The piece the editor is pointed at, outlined in the room. Nil
    /// until a person actually points at something.
    @State private var focused: MolibooRoomCategory?
    @State private var now = Date()
    @State private var speech: String?
    @State private var speechToken = UUID()
    @Namespace private var roomTabNS
    @State private var burst = 0
    @State private var totalTaps = 0
    @State private var lastTap = Date.distantPast
    @State private var hopping = false
    @State private var hearts = 0
    @State private var confirmReset = false
    @State private var showRoomNotes = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// The catalogue panel's resting height, and how far a drag in
    /// progress has pulled it from there.
    @State private var panelDetent: MolibooRoomPanelDetent = .low
    @State private var panelDrag: CGFloat = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    /// The app's own palette, resolved here at the leaf. The
    /// panel's secondary words take its secondary colour -- the
    /// standard secondary-text treatment -- because the semantic
    /// `.secondary` style renders near-black inside this panel
    /// (Andrei's phone, 2026-12-18: the cards' lines and Free
    /// labels all but invisible on the dark panel) while
    /// `.primary` beside them renders white.
    @ModulaLivePalette private var palette

    @MainActor
    init(resident: MolibooGenesisCompanion, accountID: String?,
         outfit: ResidentOutfit, family: String, reduceMotion: Bool,
         embeddedInShell: Bool = false,
         onOpenStudio: @escaping () -> Void) {
        self.resident = resident
        self.outfit = outfit
        self.family = family
        self.reduceMotion = reduceMotion
        self.embeddedInShell = embeddedInShell
        self.onOpenStudio = onOpenStudio
        let store = MolibooRoomStore(accountID: accountID, registryID: resident.registryID)
        _store = State(initialValue: store)
        _selection = State(initialValue: store.saved)
    }

    private var period: MolibooTimeOfDay { MolibooTimeOfDay.at(now) }
    private var name: String { resident.displayName }

    private var worn: [MolibooWardrobePiece] {
        let spriteFamily = MolibooResidentWardrobeOffering.spriteFamily(dna: resident.dna)
        let clean = MolibooResidentWardrobeOffering.sanitised(
            outfit, rigFamily: family, spriteFamily: spriteFamily)
        return MolibooResidentWardrobeOffering
            .pieces(rigFamily: family, spriteFamily: spriteFamily)
            .filter { clean.items[$0.slot] == $0.id }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                room(in: geo)
                panel(in: geo)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                if !embeddedInShell {
                    floatingHeader
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("Start again with the starter room?",
                            isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Start again", role: .destructive) {
                selection = .starter
                store.save(selection)
                focused = nil
            }
            Button("Keep this room", role: .cancel) {}
        } message: {
            Text("Every piece goes back to the starter set. Nothing is lost for good — the whole set stays free to choose again.")
        }
        .task {
            // The window and the clock tell the real time, so the
            // room looks at the clock again twice a minute.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name.NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onReceive(NotificationCenter.default.publisher(for: .modulaMolibooRequestRoomReset)) { _ in
            if selection.sanitised != .starter {
                confirmReset = true
            }
        }
        .accessibilityIdentifier("world.room")
    }

    // MARK: The room, full bleed

    /// The scene fills the screen's width with no card around it and
    /// reaches up under the floating header. The light chip's
    /// clearance is the top safe area plus the header's height, so
    /// the chip sits over the wall, below the controls, under
    /// neither. The canvas is exactly the space above the catalogue
    /// panel at the panel's current height, so the painted room
    /// ends where the panel begins at every resting height and
    /// follows a drag of the panel's handle. Inside the canvas the
    /// scene is painted at its design aspect
    /// (MolibooRoomSceneLayout), standing on the canvas's bottom
    /// edge -- the panel's top edge -- with its wall carried on
    /// above it in its own tones, so a tall screen shows a taller
    /// wall, never a taller window, and the room never reads as a
    /// band floating over a flat slab of floor. The being and the
    /// furniture targets are placed inside the same fitted rect
    /// the painter uses, so a tap lands on the piece a person sees
    /// and the being stands on the rug the door card shows.
    private func room(in geo: GeometryProxy) -> some View {
        // The canvas starts at the screen's top edge (the top safe
        // area is ignored below) and its bottom edge is the panel's
        // top edge: the panel rests against the geometry reader's
        // bottom, which sits one top safe area above the screen's
        // bottom, hence the added inset.
        // Full-bleed from the very top edge: both pushed and embedded in the
        // World shell, the room reaches up behind the status bar, title, and
        // floating Liquid Glass nav pill, matching how Home bleeds from top.
        let topExtension: CGFloat = geo.safeAreaInsets.top
        let sceneHeight = max(0, geo.size.height + topExtension
                                 - panelHeight(in: geo))
        let chipTopPadding: CGFloat = embeddedInShell
            ? geo.safeAreaInsets.top
                + MolibooHomeStageGeometry.headerInsetHeight
                + MolibooHomeStageGeometry.sectionBarHeight
                + ModulaSpacing.xs
            : geo.safeAreaInsets.top + 60
        return GeometryReader { sceneGeo in
            let frame = MolibooRoomSceneLayout.fittedRect(
                in: CGRect(origin: .zero, size: sceneGeo.size))
            ZStack {
                MolibooRoomScene(selection: selection, period: period, now: now)
                MolibooRoomAtmosphereOverlay(
                    period: period,
                    lampLit: MolibooRoomLight.lampLit(period: period, lamp: selection.item(.lamp)),
                    animating: !reduceMotion && !lowPower && scenePhase == .active
                )
                .allowsHitTesting(false)
                furnitureTargets(in: frame)
                being(in: frame)
                lightChip
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, chipTopPadding)
                    .padding(.leading, ModulaSpacing.md)
            }
        }
        .frame(width: geo.size.width, height: sceneHeight)
        .ignoresSafeArea(edges: .top)
    }

    /// The catalogue panel's current height: its resting height at
    /// the chosen detent, pulled by a drag in progress, kept
    /// between the panel's floor and nearly the whole screen. The
    /// room above reads the same number, so the two can never
    /// disagree about where the panel begins.
    private func panelHeight(in geo: GeometryProxy) -> CGFloat {
        let fullHeight = geo.size.height
            + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
        let resting = panelDetent.fraction * fullHeight
        return min(fullHeight * 0.97,
                   max(fullHeight * 0.30, resting - panelDrag))
    }

    /// Back, the room's name and the options menu, floating in
    /// Liquid Glass over the scene -- the same glass circles the
    /// World itself uses, so the room reads as part of the World.
    private var floatingHeader: some View {
        HStack(spacing: ModulaSpacing.sm) {
            if embeddedInShell {
                // The shell's chrome owns Back and the title; the
                // room keeps only its options, at the trailing edge.
                Spacer(minLength: 0)
            } else {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .modulaGlass(in: Circle(), interactive: true, specular: true)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                .accessibilityIdentifier("world.room.back")
                Spacer(minLength: ModulaSpacing.xs)
                Text("\(name)'s room")
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, ModulaSpacing.md)
                    .frame(minHeight: 44)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: ModulaSpacing.xs)
            }
            Menu {
                Button(role: .destructive) { confirmReset = true } label: {
                    Label("Start again with the starter room", systemImage: "arrow.counterclockwise")
                }
                .disabled(selection.sanitised == .starter)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .modulaGlass(in: Circle(), interactive: true, specular: true)
                    .contentShape(Circle())
            }
            .accessibilityLabel("Room options")
            .accessibilityIdentifier("world.room.options")
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.top, ModulaSpacing.xs)
    }

    // MARK: The catalogue panel

    /// The catalogue as a panel over the room: grab handle, the
    /// kinds rail, then the cards, the wardrobe and the plain notes,
    /// scrolling inside the panel. The panel rests at the detent's
    /// height and follows a drag on its handle, settling on the
    /// nearest resting height when let go.
    private func panel(in geo: GeometryProxy) -> some View {
        let fullHeight = geo.size.height
            + (embeddedInShell ? 0 : geo.safeAreaInsets.top) + geo.safeAreaInsets.bottom
        let height = panelHeight(in: geo)
        return VStack(spacing: 0) {
            panelHandle(fullHeight: fullHeight)
            categoryRail
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                    editor
                    wardrobeRow
                    honestNotes
                }
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.top, ModulaSpacing.xs)
                .padding(.bottom, 36)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(reduceTransparency ? AnyShapeStyle(Color(uiColor: .systemBackground))
                                       : AnyShapeStyle(.regularMaterial),
                    in: UnevenRoundedRectangle(topLeadingRadius: 26,
                                               topTrailingRadius: 26,
                                               style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 20, y: -6)
        .accessibilityIdentifier("world.room.panel")
    }

    private func panelHandle(fullHeight: CGFloat) -> some View {
        ZStack {
            ModulaSheetHandle(topPadding: ModulaSpacing.sm, bottomPadding: ModulaSpacing.sm)
        }
            .accessibilityElement(children: .ignore)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(panelDragGesture(fullHeight: fullHeight))
            .accessibilityLabel("Catalogue panel")
            .accessibilityHint("Drag to make the catalogue taller or shorter")
            .accessibilityIdentifier("world.room.panel.handle")
            .accessibilityAction(named: "Make the catalogue taller") {
                stepPanel(up: true)
            }
            .accessibilityAction(named: "Make the catalogue shorter") {
                stepPanel(up: false)
            }
    }

    private func stepPanel(up: Bool) {
        let next = min(MolibooRoomPanelDetent.allCases.count - 1,
                       max(0, panelDetent.rawValue + (up ? 1 : -1)))
        withAnimation(reduceMotion ? nil : MolibooMotionLanguage.panel) {
            panelDetent = MolibooRoomPanelDetent(rawValue: next) ?? .low
        }
    }

    private func panelDragGesture(fullHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { panelDrag = $0.translation.height }
            .onEnded { value in
                let fraction = (panelDetent.fraction * fullHeight
                                - value.translation.height) / fullHeight
                withAnimation(reduceMotion ? nil : MolibooMotionLanguage.panel) {
                    panelDetent = MolibooRoomPanelDetent.snapped(fraction: fraction)
                    panelDrag = 0
                }
            }
    }

    private var lightChip: some View {
        Label {
            Text("\(MolibooRoomLight.line(period: period, lamp: selection.item(.lamp))) · \(now.formatted(date: .omitted, time: .shortened))")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        } icon: {
            Image(systemName: MolibooRoomLight.symbol(period: period))
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .modulaGlass(in: Capsule(), interactive: false, specular: true)
        .accessibilityLabel("The light here now: \(MolibooRoomLight.line(period: period, lamp: selection.item(.lamp))), \(now.formatted(date: .omitted, time: .shortened))")
        .accessibilityIdentifier("world.room.light")
    }

    /// Where each kind of piece stands, as fractions of the scene --
    /// the same places MolibooRoomPaint paints them, so a tap lands
    /// on the thing a person sees. Walls and floor keep to the parts
    /// no furniture covers; the rail below reaches everything too.
    private func place(_ category: MolibooRoomCategory) -> CGRect {
        switch category {
        case .wall: CGRect(x: 0.60, y: 0.05, width: 0.26, height: 0.20)
        case .floor: CGRect(x: 0.38, y: 0.94, width: 0.24, height: 0.06)
        case .rug: CGRect(x: 0.27, y: 0.84, width: 0.20, height: 0.12)
        case .bed: CGRect(x: 0.025, y: 0.64, width: 0.33, height: 0.26)
        case .seat: CGRect(x: 0.66, y: 0.645, width: 0.315, height: 0.255)
        case .lamp: CGRect(x: 0.755, y: 0.30, width: 0.13, height: 0.34)
        case .corner: CGRect(x: 0.165, y: 0.24, width: 0.15, height: 0.37)
        case .plant: selection.item(.plant).motif == "ivy" ? CGRect(x: 0.295, y: 0.04, width: 0.095, height: 0.25) : CGRect(x: 0.305, y: 0.44, width: 0.10, height: 0.20)
        case .art: CGRect(x: 0.74, y: 0.095, width: 0.11, height: 0.13)
        case .decor: CGRect(x: 0.56, y: 0.77, width: 0.13, height: 0.13)
        }
    }

    private func furnitureTargets(in frame: CGRect) -> some View {
        ForEach(MolibooRoomCategory.allCases) { kind in
            let rect = place(kind)
            Button {
                point(at: kind)
            } label: {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(focused == kind ? Color.white.opacity(0.95) : .clear,
                                  style: StrokeStyle(lineWidth: 2.4, dash: [6, 5]))
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(focused == kind ? Color.black.opacity(0.35) : .clear,
                                      lineWidth: 4.4))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: frame.width * rect.width, height: frame.height * rect.height)
            .position(x: frame.minX + frame.width * rect.midX,
                      y: frame.minY + frame.height * rect.midY)
            .accessibilityLabel("\(kind.title): \(selection.item(kind).name)")
            .accessibilityHint("Opens \(kind.title.lowercased()) in the editor below")
            .accessibilityIdentifier("world.room.piece.\(kind.rawValue)")
        }
    }

    private func point(at kind: MolibooRoomCategory) {
        HapticEngine.shared.play(.selection)
        category = kind
        focused = kind
    }

    @ViewBuilder
    private func being(in frame: CGRect) -> some View {
        if let dna = resident.dna {
            let figureSize = frame.width * 0.30
            VStack(spacing: 2) {
                // The bubble's place is held whether or not a line is
                // being said, so the being never jumps to make room.
                Group {
                    if let speech {
                        MolibooSpeechBubble(text: speech)
                            .transition(.opacity)
                    } else {
                        Color.clear
                    }
                }
                .frame(height: 52)
                ZStack {
                    ZStack {
                        Ellipse()
                            .fill(Color.black.opacity(period.isDark ? 0.34 : 0.22))
                            .frame(width: figureSize * 0.78, height: figureSize * 0.19)
                            .blur(radius: 9)
                        Ellipse()
                            .fill(Color.black.opacity(period.isDark ? 0.42 : 0.28))
                            .frame(width: figureSize * 0.50, height: figureSize * 0.11)
                            .blur(radius: 3)
                    }
                    .scaleEffect(hopping && !reduceMotion ? 0.76 : 1.0)
                    .opacity(hopping && !reduceMotion ? 0.58 : 1.0)
                    .offset(y: figureSize * 0.42)
                    .allowsHitTesting(false)
                    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.58), value: hopping)

                    Button {
                        tapBeing()
                    } label: {
                        figure(dna: dna, size: figureSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityHint("Tap \(name)")
                    .accessibilityIdentifier("world.room.being")
                    .offset(y: hopping && !reduceMotion ? -16 : 0)
                    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.55),
                               value: hopping)

                    MolibooPetHearts(trigger: hearts)
                        .offset(y: -figureSize * 0.42)
                }
            }
            // Placed by the feet, not by a fraction of the frame:
            // the bubble's room above the figure is a fixed height,
            // so a centre fraction would walk the being off the rug
            // whenever the frame's shape changed. The feet stand on
            // the rug (painted at 0.76...0.96 of the scene) at 0.88
            // of the fitted rect the painter uses.
            .position(x: frame.midX,
                      y: frame.minY + frame.height * 0.88
                         - (52 + 2 + figureSize) / 2)
        }
    }

    /// The resident's own figure, breathing and blinking from their
    /// own body and tempo where motion is allowed -- the same idle
    /// policy, and the same fences, as every other resident surface.
    private func figure(dna: MolibooGenesisDNA, size: CGFloat) -> some View {
        let allowed = MolibooResidentIdlePolicy.allowsMotion(
            reduceMotion: reduceMotion, lowPower: lowPower,
            sceneActive: scenePhase == .active, onScreen: true)
        return TimelineView(.animation(
            minimumInterval: MolibooResidentIdlePolicy.breathTickSeconds,
            paused: !allowed)) { ctx in
            MolibooGenesisDNAFigure(
                dna: dna, size: size, outfit: outfit,
                idle: allowed ? .breath(at: ctx.date.timeIntervalSinceReferenceDate) : .still)
        }
    }

    private func tapBeing() {
        let moment = Date()
        if moment.timeIntervalSince(lastTap) > 4 { burst = 0 }
        lastTap = moment
        burst += 1
        let answer = MolibooRoomReaction.answer(burstCount: burst, totalTaps: totalTaps)
        totalTaps += 1
        HapticEngine.shared.play(.lightImpact)
        let token = UUID()
        speechToken = token
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            speech = answer.line
        }
        if answer.hops {
            hearts += 1
            if !reduceMotion {
                hopping = true
                Task {
                    try? await Task.sleep(for: .milliseconds(190))
                    hopping = false
                }
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(2.8))
            if speechToken == token {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                    speech = nil
                }
            }
        }
    }

    // MARK: Editor

    private var categoryRail: some View {
        ModulaGlassGroup(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(MolibooRoomCategory.allCases) { kind in
                        let active = category == kind
                        Button {
                            HapticEngine.shared.play(.selection)
                            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80)) {
                                category = kind
                                focused = kind
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: kind.symbol)
                                    .font(.caption.weight(.bold))
                                Text(kind.title)
                                    .font(.caption.weight(active ? .bold : .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(active ? Color(uiColor: .systemBackground) : Color.primary.opacity(0.78))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background {
                                if active {
                                    // Solid high-contrast fill: white in
                                    // dark mode, black in light mode. No
                                    // matched geometry and no glass ID on
                                    // this rail: with them the fill never
                                    // drew, leaving dark text on the dark
                                    // panel. Color.primary resolved dark
                                    // here too, so the fill is explicit.
                                    Capsule()
                                        .fill(colorScheme == .dark ? Color.white : Color.black)
                                } else {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.08))
                                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
                                }
                            }
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                        // No glass ID: inside the glass container it kept
                        // the selected pill's solid fill from drawing.
                        .accessibilityIdentifier("world.room.category.\(kind.rawValue)")
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
        }
        .accessibilityLabel("Kinds of piece")
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(category.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text("Free starter set")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondary)
            }
            LazyVGrid(
                columns: editorColumns,
                alignment: .leading, spacing: 12) {
                ForEach(MolibooRoomCatalogue.items(in: category)) { item in
                    card(item)
                }
            }
        }
    }

    /// Two even columns (one at accessibility sizes), so every row
    /// of the grid is a row of equals -- the adaptive grid's uneven
    /// last-minute widths are what made the old cards wander.
    private var editorColumns: [GridItem] {
        dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible(), spacing: 12)]
            : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
    }

    private func card(_ item: MolibooRoomItem) -> some View {
        let chosen = selection.item(item.category).id == item.id
        return Button {
            HapticEngine.shared.play(.selection)
            selection.choose(item)
            store.save(selection)
            focused = item.category
        } label: {
            // Fixed places for swatch, name, line and status, so the
            // cards in a row line up with each other whatever the
            // words' lengths: the name always gets two lines' room,
            // the line always two, the status always one.
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .topTrailing) {
                    MolibooRoomItemArt(item: item)
                        .frame(height: 86)
                        .frame(maxWidth: .infinity)
                        .background(
                            LinearGradient(
                                colors: [
                                    chosen ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04),
                                    Color.primary.opacity(0.09)
                                ],
                                startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    if chosen {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Color(uiColor: .systemBackground), Color.accentColor)
                            .padding(6)
                    }
                }
                Text(item.name)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
                Text(item.line)
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 34, alignment: .topLeading)
                HStack(spacing: 4) {
                    Image(systemName: chosen ? "sparkles" : "gift.fill")
                        .font(.caption2.weight(.bold))
                    Text(chosen ? "Placed in room" : "Free starter")
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(chosen ? Color.accentColor : palette.secondary)
                .frame(height: 18, alignment: .leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? nil : 202)
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous)
            .strokeBorder(chosen ? Color.accentColor : Color.primary.opacity(0.08),
                          lineWidth: chosen ? 2 : 0.85))
        .shadow(color: chosen ? Color.accentColor.opacity(0.18) : .black.opacity(0.05), radius: chosen ? 10 : 4, y: 3)
        .accessibilityLabel("\(item.name). \(item.line). \(chosen ? "In the room" : "Free")")
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
        .accessibilityIdentifier("world.room.item.\(item.id)")
    }

    // MARK: Wardrobe and the plain truth

    private var wardrobeRow: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Wardrobe")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: ModulaSpacing.sm) {
                if let dna = resident.dna {
                    MolibooGenesisDNAFigure(dna: dna, size: 76, outfit: outfit)
                        .frame(width: 92, height: 92)
                }
                VStack(alignment: .leading, spacing: 5) {
                    if worn.isEmpty {
                        Text("Natural, exactly as born.")
                            .font(.subheadline.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(worn) { piece in
                            Label(piece.name, systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("Worn now · free resident pieces, saved on this iPhone")
                        .font(.caption)
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(ModulaSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
            Button {
                HapticEngine.shared.play(.selection)
                onOpenStudio()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "paintbrush.pointed.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.75)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Circle()
                        )
                    Text("Style outfit in Studio")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 1))
                .shadow(color: Color.accentColor.opacity(0.10), radius: 8, y: 3)
            }
            .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
            .accessibilityIdentifier("world.room.studio")
        }
    }

    private var honestNotes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.24)) { showRoomNotes.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Room storage & lighting notes")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: showRoomNotes ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.65),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            if showRoomNotes {
                VStack(alignment: .leading, spacing: 6) {
                    Label(store.canSave
                          ? "Saved on this iPhone for this account."
                          : "Saved for this visit only.",
                          systemImage: "iphone")
                    Label(MolibooRoomLight.note(lamp: selection.item(.lamp)),
                          systemImage: "clock")
                    Label("Every starter piece is free. \(name) is yours and never for sale.",
                          systemImage: "heart")
                }
                .font(.caption)
                .foregroundStyle(palette.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.45),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .accessibilityIdentifier("world.room.notes")
    }
}

/// The World's door into the room: the room as it really is right
/// now, small, with the being's name on it. Reloaded whenever the
/// World comes back into view, so a room just changed is the room
/// the door shows.
struct MolibooRoomDoor: View {
    let resident: MolibooGenesisCompanion
    let accountID: String?
    var action: () -> Void

    @State private var selection = MolibooRoomSelection.starter
    @State private var now = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("A room of their own")
                .font(.headline)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            Button(action: action) {
                ZStack(alignment: .bottomLeading) {
                    MolibooRoomScene(selection: selection,
                                     period: MolibooTimeOfDay.at(now), now: now)
                    MolibooRoomAtmosphereOverlay(period: MolibooTimeOfDay.at(now), animating: false)
                        .allowsHitTesting(false)
                    HStack(spacing: ModulaSpacing.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(resident.displayName)'s room")
                                .font(.system(.title3, design: .rounded).weight(.bold))
                            Text("Walls, a bed, a lamp for the night — free to arrange")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.88))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 4) {
                            Text("Enter")
                                .font(.caption.weight(.bold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75))
                    }
                    .foregroundStyle(.white)
                    .padding(ModulaSpacing.md)
                    .background(
                        LinearGradient(colors: [.clear, Color.black.opacity(0.55)],
                                       startPoint: .top, endPoint: .bottom))
                }
                // The card stands at the scene's design aspect, the
                // one the full room fits by -- at this column's usual
                // width that is the 190 pt the card has always been,
                // and the two surfaces can never drift apart.
                .aspectRatio(MolibooRoomSceneLayout.designAspect, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("world.room.door")
            .accessibilityLabel("\(resident.displayName)'s room. Walls, a bed and a lamp for the night, free to arrange")
        }
        .onAppear {
            now = Date()
            selection = MolibooRoomStore(accountID: accountID,
                                         registryID: resident.registryID).saved
        }
    }
}


// MARK: - Cozy Room Atmosphere & Lighting Depth

private struct MolibooRoomAtmosphereOverlay: View {
    let period: MolibooTimeOfDay
    var lampLit: Bool = false
    let animating: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Soft slanting volumetric sunlight / moonlight shaft from the window
                LinearGradient(
                    colors: [
                        windowTint.opacity(windowOpacity),
                        windowTint.opacity(windowOpacity * 0.35),
                        Color.clear
                    ],
                    startPoint: UnitPoint(x: 0.55, y: 0.25),
                    endPoint: UnitPoint(x: 0.35, y: 0.96)
                )
                .blendMode(.screen)

                // Warm lamp bounce on the right side when evening/night lamp is lit
                if lampLit {
                    RadialGradient(
                        colors: [
                            Color(red: 1.0, green: 0.80, blue: 0.42).opacity(0.32),
                            Color(red: 1.0, green: 0.68, blue: 0.30).opacity(0.11),
                            Color.clear
                        ],
                        center: UnitPoint(x: 0.80, y: 0.62),
                        startRadius: 10,
                        endRadius: max(geo.size.width, geo.size.height) * 0.56
                    )
                    .blendMode(.plusLighter)
                }

                // Delicate floating dust motes catching the window beam
                Canvas { ctx, size in
                    let motes: [(CGFloat, CGFloat, CGFloat, Double)] = [
                        (0.44, 0.54, 2.2, 0.42), (0.51, 0.60, 1.8, 0.36),
                        (0.47, 0.68, 2.4, 0.32), (0.56, 0.58, 1.6, 0.38),
                        (0.53, 0.74, 2.0, 0.28), (0.41, 0.64, 1.5, 0.30),
                        (0.60, 0.67, 1.7, 0.26), (0.48, 0.80, 1.9, 0.24),
                    ]
                    let moteColor = period.isDark
                        ? Color(red: 0.80, green: 0.88, blue: 1.0)
                        : Color(red: 1.0, green: 0.96, blue: 0.80)
                    for (mx, my, r, alpha) in motes {
                        let cx = size.width * mx
                        let cy = size.height * my
                        let glowRect = CGRect(x: cx - r * 2.2, y: cy - r * 2.2, width: r * 4.4, height: r * 4.4)
                        ctx.fill(Path(ellipseIn: glowRect), with: .color(moteColor.opacity(alpha * 0.28)))
                        let dotRect = CGRect(x: cx - r * 0.5, y: cy - r * 0.5, width: r, height: r)
                        ctx.fill(Path(ellipseIn: dotRect), with: .color(moteColor.opacity(alpha)))
                    }
                }
                .blendMode(.plusLighter)

                // Soft depth vignette to frame the room and keep top chrome legible
                RadialGradient(
                    colors: [
                        Color.clear,
                        Color.black.opacity(period.isDark ? 0.30 : 0.12)
                    ],
                    center: UnitPoint(x: 0.5, y: 0.55),
                    startRadius: geo.size.width * 0.32,
                    endRadius: max(geo.size.width, geo.size.height) * 0.80
                )
                .blendMode(.multiply)
            }
        }
    }

    private var windowTint: Color {
        switch period {
        case .morning: Color(red: 1.0, green: 0.94, blue: 0.78)
        case .afternoon: Color(red: 1.0, green: 0.86, blue: 0.60)
        case .evening: Color(red: 0.98, green: 0.70, blue: 0.52)
        case .night: Color(red: 0.58, green: 0.72, blue: 1.0)
        }
    }

    private var windowOpacity: Double {
        switch period {
        case .morning: 0.20
        case .afternoon: 0.22
        case .evening: 0.16
        case .night: 0.14
        }
    }
}
