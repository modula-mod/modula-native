import SwiftUI

// The resident wardrobe's real content (wearables V2A, 2026-12-13;
// Studio overhaul the same day). SwiftUI only, explicit values in and
// callbacks out: the app wraps this in its scrolling Studio screen with
// navigation and the certificate, and the Mac actual-render harness
// renders this identical view. No store, account, haptics or UIKit is
// read here.
//
// Fitting items only, ever: a wisp never sees boots or a hand lantern, a
// sprite never sees a cape over its wings, a floater never sees feet.
// Every card previews the piece on this Moliboo through the same rig
// renderer, not a floating icon that can drift from what is worn.
// Policy (Andrei 2026-12-13, all 12 wardrobe recommendations):
// district sets free/earnable in P0 and citizens' signature pieces
// earnable through World, nothing paid yet. Wearing a server piece
// is not connected here (the server catalogue read is separate,
// read-only work and its route deploy is a separate gate), so this
// screen fails closed and offers only the ten resident pieces it offered before, filtered
// by real sprite truth. The other fitted art is renderer truth,
// never a free-for-all, fake ownership or an equip claim here.
// The ten are free, cosmetic and device-local; there is no shop,
// price, rarity or stat, and server-owned rows stay in Inventory,
// so nothing here claims an account inventory. The painted language (soft category
// tiles, rich cards, a dressed live preview) is Modula's own; no
// mockup name, number, price or edition came with it.

/// A look: real fitting pieces worn together, never a bundle for sale.
/// Sanitised against the live fit table, so a wisp's Starlight is the
/// circlet and the fireflies, with no cape invented for a body that
/// cannot wear one.
struct MolibooWardrobeLook: Identifiable, Equatable {
    let id: String
    let title: String
    let line: String
    let outfit: ResidentOutfit
}

/// Search, sort and looks as pure rules over the real catalogue, so
/// they are testable without a phone and can never surface a piece
/// the fit table refused (callers hand in fitting items only).
enum MolibooWardrobeBrowse {
    enum Sort: String, CaseIterable, Identifiable {
        case catalogue, name, wornFirst
        var id: String { rawValue }
        var title: String {
            switch self {
            case .catalogue: "Catalogue"
            case .name: "Name"
            case .wornFirst: "Worn first"
            }
        }
    }

    static func shown(_ items: [ResidentWearableItem], query: String,
                      sort: Sort, wornIDs: Set<String>) -> [ResidentWearableItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let hits = q.isEmpty ? items : items.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.plainSentence.localizedCaseInsensitiveContains(q)
        }
        switch sort {
        case .catalogue:
            return hits
        case .name:
            return hits.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .wornFirst:
            // Stable within each half: worn pieces first, catalogue
            // order kept, so nothing reshuffles under a finger.
            return hits.filter { wornIDs.contains($0.id) } + hits.filter { !wornIDs.contains($0.id) }
        }
    }

    /// The looks this body can actually wear, at least two pieces each.
    /// The line under a look is built from the SANITISED pieces, in
    /// preset order, never written for the full preset: a wisp's
    /// Garden is flowers and fireflies, and no capelet it cannot
    /// wear is ever promised to it (review 6321090676).
    static func looks(family: String) -> [MolibooWardrobeLook] {
        // Each piece carries the words it contributes to the line,
        // so a piece the fit table refused takes its words with it.
        let presets: [(String, String, [(ResidentWearableSlot, String, String)])] = [
            ("explorer", "Explorer",
             [(.neck, "teal-explorer-scarf", "a scarf"),
              (.satchel, "compass-satchel", "a satchel"),
              (.hand, "warm-hand-lantern", "a warm light"),
              (.feet, "cub-explorer-boots", "boots")]),
            ("starlight", "Starlight",
             [(.head, "lantern-moon-circlet", "a moon circlet"),
              (.back, "starlight-cape", "a starlight cape"),
              (.aura, "firefly-aura", "fireflies")]),
            ("garden", "Garden",
             [(.head, "mosslight-flower-crown", "flowers"),
              (.body, "cream-capelet", "a cream capelet"),
              (.aura, "firefly-aura", "fireflies")]),
            ("reader", "Reader",
             [(.face, "round-brass-glasses", "brass glasses"),
              (.body, "cream-capelet", "a cream capelet"),
              (.satchel, "compass-satchel", "a satchel")]),
        ]
        return presets.compactMap { id, title, pieces in
            let outfit = ResidentOutfit(
                items: Dictionary(uniqueKeysWithValues: pieces.map { ($0.0, $0.1) }))
                .sanitised(family: family)
            guard outfit.items.count >= 2 else { return nil }
            let words = pieces.filter { outfit.items[$0.0] == $0.1 }.map { $0.2 }
            return MolibooWardrobeLook(id: id, title: title,
                                       line: line(words), outfit: outfit)
        }
    }

    /// "Flowers and fireflies", "A scarf, a satchel and a warm light".
    private static func line(_ words: [String]) -> String {
        guard let last = words.last else { return "" }
        let joined = words.count == 1 ? last
            : words.dropLast().joined(separator: ", ") + " and " + last
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }
}


/// One piece a person can actually wear here, whichever renderer
/// draws it: only the ten resident pieces, filtered by the body's
/// real fit (sprite truth for DNA v2, rig truth for v1). District
/// and citizen signature pieces are deliberately absent until
/// server ownership and World earning are connected to wearing;
/// no price, rarity, RNG, stat or ownership is invented. Named
/// apart from the server catalogue type on purpose.
struct MolibooWardrobePiece: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let slot: ResidentWearableSlot
    let line: String
}

enum MolibooResidentWardrobeOffering {
    /// The sprite family when this DNA really resolves to a v2 sprite,
    /// nil for a v1 rig body. One read, so Studio, Home, Inventory and
    /// the photo can never disagree about what is worn.
    static func spriteFamily(dna: MolibooGenesisDNA?) -> String? {
        AliveMolibooResidentFigure.resolve(dna: dna)?.style.identity?.family
    }

    static func pieces(rigFamily: String, spriteFamily: String?) -> [MolibooWardrobePiece] {
        guard let spriteFamily else {
            return ResidentWearablesCatalogue.items(family: rigFamily).map {
                MolibooWardrobePiece(id: $0.id, name: $0.name, slot: $0.slot, line: $0.plainSentence)
            }
        }
        var pieces: [MolibooWardrobePiece] = []
        // The ten resident pieces first, in their own order, filtered by
        // sprite truth (an orb has fins, so no hand lantern).
        for item in ResidentWearablesCatalogue.items {
            guard let sprite = MolibooSpriteOutfit.resident[item.id],
                  sprite.families.contains(spriteFamily),
                  let slot = ResidentWearableSlot(rawValue: sprite.slot.rawValue) else { continue }
            pieces.append(.init(id: item.id, name: item.name, slot: slot, line: item.plainSentence))
        }
        return pieces
    }

    static func categories(_ pieces: [MolibooWardrobePiece]) -> [ResidentWardrobeCategory] {
        ResidentWardrobeCategory.allCases.filter { category in
            pieces.contains { category.slots.contains($0.slot) }
        }
    }

    /// Drop unknown, wrong-slot and family-impossible ids against the
    /// catalogue this body is really offered.
    static func sanitised(_ outfit: ResidentOutfit, rigFamily: String,
                          spriteFamily: String?) -> ResidentOutfit {
        let offered = Dictionary(uniqueKeysWithValues:
            pieces(rigFamily: rigFamily, spriteFamily: spriteFamily).map { ($0.id, $0) })
        var kept: [ResidentWearableSlot: String] = [:]
        for (slot, id) in outfit.items where offered[id]?.slot == slot { kept[slot] = id }
        return ResidentOutfit(items: kept)
    }

    /// The four resident looks, re-sanitised against what this body
    /// is really offered (an orb's Explorer loses the hand lantern
    /// and its words with it). District and citizen sets are not
    /// looks here until server ownership is connected to wearing.
    static func looks(rigFamily: String, spriteFamily: String?) -> [MolibooWardrobeLook] {
        let offered = pieces(rigFamily: rigFamily, spriteFamily: spriteFamily)
        return MolibooWardrobeBrowse.looks(family: rigFamily).compactMap { look in
            let clean = sanitised(look.outfit, rigFamily: rigFamily, spriteFamily: spriteFamily)
            guard clean.items.count >= 2 else { return nil }
            let names = offered.filter { clean.items[$0.slot] == $0.id }.map(\.name)
            return MolibooWardrobeLook(id: look.id, title: look.title,
                                       line: names.joined(separator: " · "),
                                       outfit: clean)
        }
    }
}

extension MolibooWardrobeBrowse {
    static func shown(_ pieces: [MolibooWardrobePiece], query: String,
                      sort: Sort, wornIDs: Set<String>) -> [MolibooWardrobePiece] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let hits = q.isEmpty ? pieces : pieces.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.line.localizedCaseInsensitiveContains(q)
                || $0.id.localizedCaseInsensitiveContains(q)
        }
        switch sort {
        case .catalogue: return hits
        case .name:
            return hits.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .wornFirst:
            return hits.filter { wornIDs.contains($0.id) } + hits.filter { !wornIDs.contains($0.id) }
        }
    }
}

/// The ink for anything drawn on the fixed pastel shelves and white
/// chips below. Those surfaces do not follow the theme, so their
/// marks must not either: a primary-colour icon is white in a dark
/// theme and vanished on near-white pastel (review 6321090676).
private let pastelInk = Color(red: 0.10, green: 0.16, blue: 0.28)

private extension ResidentWardrobeCategory {
    /// A soft tile per place on the body. Colour is the shelf, never
    /// a rarity or a worth.
    var symbol: String {
        switch self {
        case .head: "crown"
        case .face: "eyeglasses"
        case .neck: "wind"
        case .body: "tshirt"
        case .satchelAndBack: "bag"
        case .hand: "lamp.desk"
        case .feetAndTail: "shoeprints.fill"
        case .auraAndScene: "sparkles"
        }
    }
    var tint: Color {
        switch self {
        case .head: Color(red: 0.98, green: 0.88, blue: 0.72)
        case .face: Color(red: 0.84, green: 0.90, blue: 0.98)
        case .neck: Color(red: 0.80, green: 0.93, blue: 0.90)
        case .body: Color(red: 0.96, green: 0.86, blue: 0.88)
        case .satchelAndBack: Color(red: 0.92, green: 0.86, blue: 0.76)
        case .hand: Color(red: 0.99, green: 0.92, blue: 0.76)
        case .feetAndTail: Color(red: 0.88, green: 0.92, blue: 0.80)
        case .auraAndScene: Color(red: 0.89, green: 0.85, blue: 0.98)
        }
    }
}

struct MolibooResidentWardrobeContent: View {
    let companion: MolibooGenesisCompanion
    var outfit: ResidentOutfit
    var scene: MolibooHomeScene
    var forceReduceMotion = false
    /// The Studio's resolved Focus / Do Not Disturb / Invisible
    /// motion fence for the fitting figure.
    var focusOrDND = false
    /// The Studio session's full sound fence, unconfirmed included,
    /// so the fitting figure's bounce is quiet until the server
    /// Focus and Quiet Hours have both confirmed -- the motion
    /// fence alone would drop exactly that.
    var soundFences = MolibooSoundFences()
    var bounceToken = 0
    var onToggle: (MolibooWardrobePiece) -> Void = { _ in }
    var onApplyLook: (ResidentOutfit) -> Void = { _ in }
    var onScene: (MolibooHomeScene) -> Void = { _ in }
    var onNatural: () -> Void = {}
    var onSeeItMove: () -> Void = {}

    private enum StudioTab: Equatable, Hashable {
        case all
        case looks
        case category(ResidentWardrobeCategory)
    }

    @State private var activeTab: StudioTab = .all
    @State private var query = ""
    @State private var sort: MolibooWardrobeBrowse.Sort = .catalogue
    @State private var showAllLooks = false
    @State private var studioReaction: AliveMolibooCareReaction?
    @State private var localBounceToken = 0
    @State private var outfitHistory: [ResidentOutfit] = []
    @Namespace private var studioCatNS
    @State private var shuffleIndex = 0
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ModulaLivePalette private var palette
    private var reduceMotion: Bool { systemReduceMotion || forceReduceMotion }

    private var figure: AliveMolibooResidentFigure? {
        AliveMolibooResidentFigure.resolve(dna: companion.dna)
    }

    /// Chips over painted art: glass normally, a solid theme surface
    /// under Reduce Transparency so text never sits on a busy painting.
    private var chipFill: AnyShapeStyle {
        reduceTransparency
            ? AnyShapeStyle(palette.surface)
            : AnyShapeStyle(.thinMaterial)
    }

    private var cardColumns: [GridItem] {
        [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 260 : 150), spacing: 12)]
    }

    private var threeColumns: [GridItem] {
        dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible(), spacing: 10)]
            : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
    }

    private func triggerEmote(_ kind: AliveMolibooCareReaction.Kind?) {
        HapticEngine.shared.play(.selection)
        localBounceToken += 1
        onSeeItMove()
        guard let kind else { return }
        let reaction = AliveMolibooCareReaction(kind: kind, token: localBounceToken)
        studioReaction = reaction
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if studioReaction == reaction { studioReaction = nil }
        }
    }

    private func pushHistory(_ current: ResidentOutfit) {
        if outfitHistory.last != current {
            outfitHistory.append(current)
            if outfitHistory.count > 12 { outfitHistory.removeFirst() }
        }
    }

    private func shuffleLook(looks: [MolibooWardrobeLook], pieces: [MolibooWardrobePiece], clean: ResidentOutfit) {
        HapticEngine.shared.play(.selection)
        pushHistory(clean)
        if !looks.isEmpty {
            let candidate = looks[shuffleIndex % looks.count]
            shuffleIndex += 1
            onApplyLook(candidate.outfit)
        } else if !pieces.isEmpty {
            let piece = pieces[shuffleIndex % pieces.count]
            shuffleIndex += 1
            onToggle(piece)
        }
        triggerEmote(.celebrate)
    }

    private func cycleScene() {
        HapticEngine.shared.play(.selection)
        let all = MolibooHomeScene.allCases
        guard let idx = all.firstIndex(of: scene), !all.isEmpty else { return }
        let next = all[(idx + 1) % all.count]
        onScene(next)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let figure, let dna = companion.dna {
                let spriteFamily = figure.style.identity?.family
                let pieces = MolibooResidentWardrobeOffering.pieces(
                    rigFamily: figure.rig.family, spriteFamily: spriteFamily)
                let clean = MolibooResidentWardrobeOffering.sanitised(
                    outfit, rigFamily: figure.rig.family, spriteFamily: spriteFamily)
                let looks = MolibooResidentWardrobeOffering.looks(
                    rigFamily: figure.rig.family, spriteFamily: spriteFamily)

                preview(figure: figure, clean: clean)
                    .overlay(alignment: .topTrailing) {
                        ModulaGlassGroup(spacing: 6) {
                            HStack(spacing: 6) {
                                stageEmoteButton(symbol: "shuffle", tint: .primary, label: "Shuffle") {
                                    shuffleLook(looks: looks, pieces: pieces, clean: clean)
                                }
                                .accessibilityIdentifier("world.wardrobe.shuffle")

                                if !outfitHistory.isEmpty {
                                    stageEmoteButton(symbol: "arrow.uturn.backward", tint: .primary, label: "Undo") {
                                        guard let prev = outfitHistory.popLast() else { return }
                                        HapticEngine.shared.play(.selection)
                                        onApplyLook(prev)
                                    }
                                    .accessibilityIdentifier("world.wardrobe.undo")
                                }

                                if !clean.isBare {
                                    stageEmoteButton(symbol: "arrow.counterclockwise", tint: .primary, label: "Natural") {
                                        HapticEngine.shared.play(.selection)
                                        pushHistory(clean)
                                        onNatural()
                                    }
                                    .accessibilityIdentifier("world.wardrobe.natural")
                                }

                                stageEmoteButton(symbol: "photo.fill", tint: .primary, label: scene.title) {
                                    cycleScene()
                                }
                                .accessibilityIdentifier("world.wardrobe.scene.cycle")
                            }
                            .padding(4)
                            .modulaGlass(in: Capsule(), interactive: true, specular: true)
                        }
                        .padding(12)
                    }
                categoryUnderlineBar(pieces: pieces, hasLooks: !looks.isEmpty)

                if activeTab == .looks {
                    looksSection(looks: looks, dna: dna, clean: clean)
                } else {
                    tactilePiecesGrid(pieces: pieces, dna: dna, clean: clean)
                    if activeTab == .all, !looks.isEmpty {
                        looksSection(looks: looks, dna: dna, clean: clean)
                    }
                }

                searchAndSort
                sceneRow
            } else {
                if let dna = companion.dna {
                    MolibooGenesisDNAFigure(dna: dna, size: 180).frame(height: 220)
                        .frame(maxWidth: .infinity)
                }
                nameRow
                Text("This body does not have an alive rig to dress yet, so nothing is put on them and no other Moliboo's body is borrowed.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var nameRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(companion.displayName).font(.title3.weight(.bold))
            Text(companion.isNamed ? "Yours · bonded" : "Not named yet · yours · bonded")
                .font(.subheadline).foregroundStyle(.secondary)
            Spacer()
        }
    }

    /// Elevated tactile stage card: 4 docked circular emote/motion controls
    /// bottom-left (Wave, Dance, Celebrate, See it move) and the
    /// companion name + equipped badge bottom-right.
    private func preview(figure: AliveMolibooResidentFigure, clean: ResidentOutfit) -> some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        let wornCount = clean.items.count
        return ZStack(alignment: .bottom) {
            GeometryReader { geo in
                Image(scene.assetName)
                    .resizable().interpolation(.high).scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height + 64)
                    .offset(y: -28)
                    .clipped()
            }
            LinearGradient(
                colors: [.clear, .clear, Color.black.opacity(0.36)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            // Grounded multi-layer floor shadow so Matei stands naturally inside the scene
            ZStack {
                Ellipse()
                    .fill(Color.black.opacity(0.30))
                    .frame(width: 128, height: 26)
                    .blur(radius: 10)
                Ellipse()
                    .fill(Color.black.opacity(0.38))
                    .frame(width: 82, height: 14)
                    .blur(radius: 3)
            }
            .padding(.bottom, 54)
            .allowsHitTesting(false)

            AliveMolibooResidentView(companion: companion, focusOrDND: focusOrDND,
                                     soundFences: soundFences, compact: true,
                                     forceReduceMotion: forceReduceMotion,
                                     bounceToken: bounceToken + localBounceToken,
                                     careReaction: studioReaction,
                                     outfit: outfit, ambientLife: false)
                .frame(maxWidth: .infinity).frame(height: 196).padding(.bottom, 52)
                .contentShape(Rectangle())
                .onTapGesture { triggerEmote(.wave) }

            HStack(spacing: 8) {
                if !reduceMotion {
                    HStack(spacing: 6) {
                        stageEmoteButton(symbol: "hand.wave.fill", tint: Color(red: 0.34, green: 0.68, blue: 1.0), label: "Wave") {
                            triggerEmote(.wave)
                        }
                        stageEmoteButton(symbol: "music.note", tint: Color(red: 0.72, green: 0.48, blue: 1.0), label: "Dance") {
                            triggerEmote(.dance)
                        }
                        stageEmoteButton(symbol: "party.popper.fill", tint: Color(red: 1.0, green: 0.64, blue: 0.24), label: "Celebrate") {
                            triggerEmote(.celebrate)
                        }
                        stageEmoteButton(symbol: "sparkles", tint: Color(red: 0.22, green: 0.80, blue: 0.72), label: "See it move") {
                            triggerEmote(nil)
                        }
                        .accessibilityIdentifier("world.wardrobe.move")
                    }
                    .padding(4)
                    .modulaGlass(in: Capsule(), interactive: true, specular: true)
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75))
                }

                Spacer(minLength: 6)

                HStack(spacing: 7) {
                    Text(companion.displayName)
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Text(wornCount == 0 ? "Natural" : "\(wornCount) worn")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(wornCount == 0 ? Color.secondary : Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            (wornCount == 0 ? Color.primary.opacity(0.08) : Color.accentColor.opacity(0.16)),
                            in: Capsule()
                        )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .modulaGlass(in: Capsule(), interactive: false, specular: true)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75))
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .frame(height: 312)
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
        .accessibilityIdentifier("world.wardrobe.preview")
    }

    private func stageEmoteButton(symbol: String, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.16), in: Circle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.88, haptic: nil))
        .accessibilityLabel(label)
    }

    /// Compact tactile action toolbar right under the stage card:
    /// every button is wired to real Studio state.
    private func actionToolbar(looks: [MolibooWardrobeLook], pieces: [MolibooWardrobePiece], clean: ResidentOutfit) -> some View {
        HStack(spacing: 8) {
            toolbarPill(title: "Shuffle", symbol: "shuffle", active: true) {
                shuffleLook(looks: looks, pieces: pieces, clean: clean)
            }
            .accessibilityIdentifier("world.wardrobe.shuffle")

            toolbarPill(title: "Undo", symbol: "arrow.uturn.backward", active: !outfitHistory.isEmpty) {
                guard let prev = outfitHistory.popLast() else { return }
                HapticEngine.shared.play(.selection)
                onApplyLook(prev)
            }
            .disabled(outfitHistory.isEmpty)
            .accessibilityIdentifier("world.wardrobe.undo")

            toolbarPill(title: "Natural", symbol: "arrow.counterclockwise", active: !clean.isBare) {
                HapticEngine.shared.play(.selection)
                pushHistory(clean)
                onNatural()
            }
            .disabled(clean.isBare)
            .accessibilityIdentifier("world.wardrobe.natural")

            toolbarPill(title: scene.title, symbol: "photo.fill", active: true) {
                cycleScene()
            }
            .accessibilityIdentifier("world.wardrobe.scene.cycle")
        }
    }

    private func toolbarPill(title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? .primary : .tertiary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 38)
            .modulaGlass(in: Capsule(), interactive: active, specular: true)
            .overlay(Capsule().strokeBorder(Color.white.opacity(active ? 0.22 : 0.08), lineWidth: 0.8))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
    }

    /// Clean horizontal category bar with crisp colored active underline
    /// and smooth trailing fade mask.
    private func categoryUnderlineBar(pieces: [MolibooWardrobePiece], hasLooks: Bool) -> some View {
        let cats = MolibooResidentWardrobeOffering.categories(pieces)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                categoryTab(title: "All", symbol: "square.grid.2x2.fill", selected: activeTab == .all) {
                    activeTab = .all
                }
                .accessibilityIdentifier("world.wardrobe.slot.all")

                if hasLooks {
                    categoryTab(title: "Looks", symbol: "sparkles", selected: activeTab == .looks) {
                        activeTab = .looks
                    }
                }

                ForEach(cats) { cat in
                    categoryTab(title: cat.title, symbol: cat.symbol, selected: activeTab == .category(cat)) {
                        activeTab = .category(cat)
                    }
                    .accessibilityIdentifier("world.wardrobe.slot.\(cat.rawValue)")
                }
            }
            .padding(.horizontal, 2)
        }
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.0),
                    .init(color: .black, location: 0.91),
                    .init(color: .clear, location: 1.0),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        )
    }

    private func categoryTab(title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                action()
            }
        } label: {
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                    Text(title)
                        .font(.system(size: 13, weight: selected ? .bold : .semibold, design: .rounded))
                        .lineLimit(1)
                }
                .foregroundStyle(selected ? .primary : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background {
                    if selected {
                        Capsule()
                            .fill(Color.accentColor.opacity(0.20))
                            .modulaGlass(in: Capsule(), interactive: false, tint: Color.accentColor.opacity(0.20), specular: true)
                            .matchedGeometryEffect(id: "studio.cat.active", in: studioCatNS)
                    }
                }
            }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Tactile 3-column wardrobe piece grid immediately visible above the fold!
    @ViewBuilder private func tactilePiecesGrid(pieces: [MolibooWardrobePiece],
                                                dna: MolibooGenesisDNA,
                                                clean: ResidentOutfit) -> some View {
        let wornIDs = Set(clean.items.values)
        let filtered: [MolibooWardrobePiece] = {
            switch activeTab {
            case .category(let cat):
                return MolibooWardrobeBrowse.shown(pieces.filter { cat.slots.contains($0.slot) },
                                                   query: query, sort: sort, wornIDs: wornIDs)
            default:
                return MolibooWardrobeBrowse.shown(pieces, query: query, sort: sort, wornIDs: wornIDs)
            }
        }()

        if filtered.isEmpty {
            ContentUnavailableView.search(text: query.trimmingCharacters(in: .whitespacesAndNewlines))
                .frame(minHeight: 180)
                .accessibilityIdentifier("world.wardrobe.search.empty")
        } else {
            LazyVGrid(columns: threeColumns, alignment: .leading, spacing: 10) {
                ForEach(filtered) { item in
                    let section = MolibooResidentWardrobeOffering.categories([item]).first ?? .head
                    compactPieceCard(item, section: section, dna: dna, clean: clean)
                }
            }
        }
    }


    private func compactPieceCard(_ item: MolibooWardrobePiece, section: ResidentWardrobeCategory,
                                  dna: MolibooGenesisDNA, clean: ResidentOutfit) -> some View {
        let worn = clean.items[item.slot] == item.id
        return Button {
            HapticEngine.shared.play(.selection)
            pushHistory(clean)
            onToggle(item)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [section.tint, section.tint.opacity(0.60)],
                                             startPoint: .top, endPoint: .bottom))
                    MolibooGenesisDNAFigure(
                        dna: dna, size: 74,
                        outfit: ResidentOutfit(items: [item.slot: item.id]))
                        .frame(maxWidth: .infinity).frame(height: 82)
                    if worn {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color(uiColor: .systemBackground), Color.accentColor)
                            .padding(5)
                    }
                }
                .frame(height: 86)

                Text(item.name)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)

                Text(worn ? "Worn" : "Free")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(worn ? Color.accentColor : Color.secondary)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(worn ? Color.accentColor : Color.primary.opacity(0.08),
                              lineWidth: worn ? 2 : 0.8))
            .shadow(color: worn ? Color.accentColor.opacity(0.16) : .black.opacity(0.04), radius: worn ? 8 : 3, y: 2)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityLabel("\(item.name), \(worn ? "worn" : "not worn"), free on this iPhone")
        .accessibilityHint(worn ? "Tap to remove" : "Tap to wear")
        .accessibilityIdentifier("world.wardrobe.item.\(item.id)")
    }

    @ViewBuilder private func looksSection(looks: [MolibooWardrobeLook],
                                           dna: MolibooGenesisDNA,
                                           clean: ResidentOutfit) -> some View {
        if !looks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Looks & sets").font(.headline).accessibilityAddTraits(.isHeader)
                    Text("\(looks.count)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if looks.count > 4 {
                        Button(showAllLooks ? "Show fewer" : "Show all") { showAllLooks.toggle() }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("world.wardrobe.looks.all")
                    }
                }
                LazyVGrid(columns: cardColumns, alignment: .leading, spacing: 12) {
                    ForEach(showAllLooks ? looks : Array(looks.prefix(4))) { look in
                        lookCard(look, dna: dna, worn: clean == look.outfit, clean: clean)
                    }
                }
            }
        }
    }

    private func lookCard(_ look: MolibooWardrobeLook, dna: MolibooGenesisDNA,
                          worn: Bool, clean: ResidentOutfit) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            pushHistory(clean)
            onApplyLook(look.outfit)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color(red: 0.88, green: 0.92, blue: 0.99),
                                     Color(red: 0.97, green: 0.90, blue: 0.84)],
                            startPoint: .top, endPoint: .bottom))
                    MolibooGenesisDNAFigure(dna: dna, size: 92, outfit: look.outfit)
                        .frame(height: 104)
                }
                .frame(height: 108)
                HStack(spacing: 6) {
                    Text(look.title).font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .opacity(worn ? 1 : 0)
                        .accessibilityHidden(true)
                }
                Text(look.line)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.primary.opacity(0.76))
                    .lineLimit(2, reservesSpace: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(worn ? Color.accentColor : Color.primary.opacity(0.09),
                              lineWidth: worn ? 2 : 0.85))
            .shadow(color: worn ? Color.accentColor.opacity(0.16) : .black.opacity(0.05), radius: worn ? 10 : 4, y: 3)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityLabel("\(look.title) look\(worn ? ", worn" : "")")
        .accessibilityHint("Wears \(look.outfit.items.count) real pieces together")
        .accessibilityIdentifier("world.wardrobe.look.\(look.id)")
    }

    private var searchAndSort: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search the wardrobe", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("world.wardrobe.search")
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 36, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(query.isEmpty ? 0 : 1)
                .disabled(query.isEmpty)
                .accessibilityLabel("Clear search")
                .accessibilityHidden(query.isEmpty)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Color.primary.opacity(0.055), in: Capsule())
            Menu {
                ForEach(MolibooWardrobeBrowse.Sort.allCases) { option in
                    Button { sort = option } label: {
                        Label(option.title,
                              systemImage: sort == option ? "checkmark" : "arrow.up.arrow.down")
                    }
                }
            } label: {
                Label(sort.title, systemImage: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Color.primary.opacity(0.055), in: Capsule())
            }
            .accessibilityIdentifier("world.wardrobe.sort")
        }
    }

    private var sceneRow: some View {
        MolibooHomeScenePicker(scene: scene, onScene: onScene)
    }
}
