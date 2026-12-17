import SwiftUI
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

struct MolibooRoomView: View {
    let resident: MolibooGenesisCompanion
    let outfit: ResidentOutfit
    let family: String
    /// System Reduce Motion or modula's own choice, resolved by the
    /// World the same way its stage resolves it.
    let reduceMotion: Bool
    var onOpenStudio: () -> Void

    @State private var store: MolibooRoomStore
    @State private var selection: MolibooRoomSelection
    @State private var category: MolibooRoomCategory = .wall
    /// The piece the editor is pointed at, outlined in the room. Nil
    /// until a person actually points at something.
    @State private var focused: MolibooRoomCategory?
    @State private var now = Date()
    @State private var speech: String?
    @State private var speechToken = UUID()
    @State private var burst = 0
    @State private var totalTaps = 0
    @State private var lastTap = Date.distantPast
    @State private var hopping = false
    @State private var hearts = 0
    @State private var confirmReset = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @MainActor
    init(resident: MolibooGenesisCompanion, accountID: String?,
         outfit: ResidentOutfit, family: String, reduceMotion: Bool,
         onOpenStudio: @escaping () -> Void) {
        self.resident = resident
        self.outfit = outfit
        self.family = family
        self.reduceMotion = reduceMotion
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
        VStack(spacing: 0) {
            room
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.top, ModulaSpacing.sm)
            categoryRail
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                    editor
                    wardrobeRow
                    honestNotes
                }
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.top, ModulaSpacing.sm)
                .padding(.bottom, 36)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("\(name)'s room")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button(role: .destructive) { confirmReset = true } label: {
                        Label("Start again with the starter room", systemImage: "arrow.counterclockwise")
                    }
                    .disabled(selection.sanitised == .starter)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Room options")
                .accessibilityIdentifier("world.room.options")
            }
        }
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
        .accessibilityIdentifier("world.room")
    }

    // MARK: The room

    private var room: some View {
        GeometryReader { geo in
            ZStack {
                MolibooRoomScene(selection: selection, period: period, now: now)
                furnitureTargets(in: geo.size)
                being(in: geo.size)
                lightChip
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(10)
            }
        }
        .aspectRatio(dynamicTypeSize.isAccessibilitySize ? 1.22 : 1.04, contentMode: .fit)
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous)
            .stroke(Color.primary.opacity(0.10), lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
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
        .background(reduceTransparency ? AnyShapeStyle(Color(uiColor: .systemBackground))
                                       : AnyShapeStyle(.ultraThinMaterial),
                    in: Capsule())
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
        }
    }

    private func furnitureTargets(in size: CGSize) -> some View {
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
            .frame(width: size.width * rect.width, height: size.height * rect.height)
            .position(x: size.width * rect.midX, y: size.height * rect.midY)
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
    private func being(in size: CGSize) -> some View {
        if let dna = resident.dna {
            let figureSize = size.width * 0.30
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
                    MolibooPetHearts(trigger: hearts)
                        .offset(y: -figureSize * 0.42)
                }
                .offset(y: hopping && !reduceMotion ? -16 : 0)
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.55),
                           value: hopping)
            }
            .position(x: size.width * 0.50, y: size.height * 0.705)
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
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(MolibooRoomCategory.allCases) { kind in
                    Button {
                        point(at: kind)
                    } label: {
                        Label(kind.title, systemImage: kind.symbol)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(category == kind
                                        ? Color.accentColor.opacity(0.20)
                                        : Color.primary.opacity(0.06),
                                        in: Capsule())
                            .overlay(Capsule().stroke(
                                category == kind ? Color.accentColor.opacity(0.65) : .clear,
                                lineWidth: 1.6))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(category == kind ? [.isSelected] : [])
                    .accessibilityIdentifier("world.room.category.\(kind.rawValue)")
                }
            }
            .padding(.horizontal, ModulaSpacing.lg)
            .padding(.vertical, ModulaSpacing.sm)
        }
        .scrollIndicators(.hidden)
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
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(
                    minimum: dynamicTypeSize.isAccessibilitySize ? 220 : 148), spacing: 12)],
                alignment: .leading, spacing: 12) {
                ForEach(MolibooRoomCatalogue.items(in: category)) { item in
                    card(item)
                }
            }
        }
    }

    private func card(_ item: MolibooRoomItem) -> some View {
        let chosen = selection.item(item.category).id == item.id
        return Button {
            HapticEngine.shared.play(.selection)
            selection.choose(item)
            store.save(selection)
            focused = item.category
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                MolibooRoomItemArt(item: item)
                    .frame(height: 84)
                    .frame(maxWidth: .infinity)
                    .background(
                        LinearGradient(
                            colors: [Color.primary.opacity(0.045), Color.primary.opacity(0.09)],
                            startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(item.line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Label(chosen ? "In the room" : "Free",
                      systemImage: chosen ? "checkmark.circle.fill" : "gift")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(chosen ? Color.accentColor : Color.secondary)
            }
            .padding(ModulaSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(reduceTransparency ? AnyShapeStyle(Color(uiColor: .secondarySystemBackground))
                                       : AnyShapeStyle(Color.primary.opacity(0.04)),
                    in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous)
            .stroke(chosen ? Color.accentColor : Color.primary.opacity(0.08),
                    lineWidth: chosen ? 2.4 : 1))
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
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(ModulaSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
            Button {
                // The room is already saved piece by piece, so going
                // to Studio can never lose a choice just made.
                onOpenStudio()
            } label: {
                Label("Change the outfit in Studio", systemImage: "paintbrush.pointed")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .accessibilityIdentifier("world.room.studio")
        }
    }

    private var honestNotes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(store.canSave
                  ? "Saved only on this iPhone, for this account. The room does not sync, and switching account removes it from this iPhone — signing back in will not bring it back."
                  : "This visit has no account to save to, so the room lasts only while you are here.",
                  systemImage: "iphone")
            Label(MolibooRoomLight.note(lamp: selection.item(.lamp)),
                  systemImage: "clock")
            Label("Every starter piece is free. \(name) is yours and is never for sale.",
                  systemImage: "heart")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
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
                    HStack(spacing: ModulaSpacing.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(resident.displayName)'s room")
                                .font(.system(.title3, design: .rounded).weight(.bold))
                            Text("Walls, a bed, a lamp for the night — free to arrange")
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(ModulaSpacing.md)
                    .background(
                        LinearGradient(colors: [.clear, Color.black.opacity(0.55)],
                                       startPoint: .top, endPoint: .bottom))
                }
                .frame(height: 190)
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
