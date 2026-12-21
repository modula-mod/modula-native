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

    @State private var category: ResidentWardrobeCategory?
    @State private var query = ""
    @State private var sort: MolibooWardrobeBrowse.Sort = .catalogue
    @State private var showAllLooks = false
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

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let figure, let dna = companion.dna {
                let spriteFamily = figure.style.identity?.family
                let pieces = MolibooResidentWardrobeOffering.pieces(
                    rigFamily: figure.rig.family, spriteFamily: spriteFamily)
                let clean = MolibooResidentWardrobeOffering.sanitised(
                    outfit, rigFamily: figure.rig.family, spriteFamily: spriteFamily)
                preview(figure: figure, clean: clean)
                looksSection(figure: figure, dna: dna, spriteFamily: spriteFamily, clean: clean)
                categoryTiles(pieces: pieces)
                searchAndSort
                if spriteFamily == "wisp" || figure.rig.family == ResidentWearablesCatalogue.wisp {
                    Text("Made for a body that floats — no boots, no hands, nothing invented.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if spriteFamily == "sprite" || figure.rig.family == ResidentWearablesCatalogue.sprite {
                    Text("Wings stay uncovered, so there is no cape here.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if spriteFamily == "orb" {
                    Text("Fins, not paws — nothing here needs a hand or feet.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                shelves(pieces: pieces, dna: dna)
                sceneRow
                Text("\(pieces.count) resident pieces for this body. Free and cosmetic, saved on this iPhone for now — server-owned pieces live in Inventory, and nothing here is claimed as owned. District sets and citizen signature pieces are not wearable in Studio: they belong to the server catalogue and earning in World, and wearing a server piece is not connected yet, so none is shown as yours here. Signing out clears the local look. Removing everything returns your Moliboo exactly as they were born.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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

    private struct Shelf: Identifiable {
        let section: ResidentWardrobeCategory
        let items: [MolibooWardrobePiece]
        var id: String { section.id }
    }

    @ViewBuilder private func shelves(pieces: [MolibooWardrobePiece],
                                      dna: MolibooGenesisDNA) -> some View {
        let wornIDs = Set(outfit.items.values)
        let all = MolibooResidentWardrobeOffering.categories(pieces)
        let visible = category.map { all.contains($0) ? [$0] : all } ?? all
        let sections = visible.compactMap { section in
            let items = MolibooWardrobeBrowse.shown(
                pieces.filter { section.slots.contains($0.slot) },
                query: query, sort: sort, wornIDs: wornIDs)
            return items.isEmpty ? nil : Shelf(section: section, items: items)
        }
        if sections.isEmpty {
            // Reserved height, so an empty search never collapses the
            // page under the field a person is typing in.
            ContentUnavailableView.search(text: query.trimmingCharacters(in: .whitespacesAndNewlines))
                .frame(minHeight: 220)
                .accessibilityIdentifier("world.wardrobe.search.empty")
        } else {
            ForEach(sections) { shelf in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(shelf.section.title).font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text("\(shelf.items.count)").font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: cardColumns, alignment: .leading, spacing: 12) {
                        ForEach(shelf.items) { item in card(item, section: shelf.section, dna: dna) }
                    }
                }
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

    /// The dressed being in their own painted room, alive on request.
    /// One fixed height whatever is worn, said or reduced: the buttons
    /// live in the overlay, so wearing a first piece never moves the
    /// page.
    private func preview(figure: AliveMolibooResidentFigure, clean: ResidentOutfit) -> some View {
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        let wornCount = clean.items.count
        return ZStack(alignment: .bottom) {
            GeometryReader { geo in
                Image(scene.assetName)
                    .resizable().interpolation(.high).scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height + 180)
                    .offset(y: -120)
                    .clipped()
            }
            // Subtle bottom gradient so the docked stage bar reads cleanly in both light & dark modes
            LinearGradient(
                colors: [.clear, .clear, Color.black.opacity(0.28)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            AliveMolibooResidentView(companion: companion, focusOrDND: focusOrDND,
                                     soundFences: soundFences, compact: true,
                                     forceReduceMotion: forceReduceMotion,
                                     bounceToken: bounceToken,
                                     outfit: outfit, ambientLife: false)
                .frame(maxWidth: .infinity).frame(height: 292).padding(.bottom, 44)
                .contentShape(Rectangle())
                .onTapGesture {
                    HapticEngine.shared.play(.selection)
                    onSeeItMove()
                }

            // Cleanly docked footer inside the stage card: circular interactive
            // controls bottom-left, companion name + equipped count bottom-right.
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    if !reduceMotion {
                        Button {
                            HapticEngine.shared.play(.selection)
                            onSeeItMove()
                        } label: {
                            Image(systemName: "hand.tap.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(width: 38, height: 38)
                                .background(chipFill, in: Circle())
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.90, haptic: nil))
                        .accessibilityLabel("See it move")
                        .accessibilityIdentifier("world.wardrobe.move")
                    }
                    if !clean.isBare {
                        Button {
                            HapticEngine.shared.play(.selection)
                            onNatural()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(width: 38, height: 38)
                                .background(chipFill, in: Circle())
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.90, haptic: nil))
                        .accessibilityLabel("Back to natural")
                        .accessibilityIdentifier("world.wardrobe.natural")
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Text(companion.displayName)
                        .font(.system(.headline, design: .rounded).weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Text(wornCount == 0 ? "Natural" : "\(wornCount) worn")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(wornCount == 0 ? Color.secondary : Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (wornCount == 0 ? Color.primary.opacity(0.08) : Color.accentColor.opacity(0.16)),
                            in: Capsule()
                        )
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(chipFill, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        .frame(height: 350)
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 20, y: 10)
        .accessibilityIdentifier("world.wardrobe.preview")
    }

    /// Whole looks and designed sets, previewed dressed on this being.
    /// A grid, never a rail with a card sliced at the screen edge; four
    /// at rest and the rest only when asked, so the wardrobe itself is
    /// never buried and nothing expands on its own.
    @ViewBuilder private func looksSection(figure: AliveMolibooResidentFigure,
                                           dna: MolibooGenesisDNA,
                                           spriteFamily: String?,
                                           clean: ResidentOutfit) -> some View {
        let looks = MolibooResidentWardrobeOffering.looks(
            rigFamily: figure.rig.family, spriteFamily: spriteFamily)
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
                        lookCard(look, dna: dna, worn: clean == look.outfit)
                    }
                }
            }
        }
    }

    private func lookCard(_ look: MolibooWardrobeLook, dna: MolibooGenesisDNA,
                          worn: Bool) -> some View {
        Button { onApplyLook(look.outfit) } label: {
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
                        .lineLimit(2, reservesSpace: true)
                    Spacer(minLength: 0)
                    // The tick's space is always there, worn or not, so
                    // applying a look cannot reflow its own card.
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .opacity(worn ? 1 : 0)
                        .accessibilityHidden(true)
                }
                Text(look.line)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.primary.opacity(0.76))
                    .lineLimit(3, reservesSpace: true)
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

    /// Every shelf visible at once, in full: a grid of tiles with the
    /// whole name on two reserved lines, never "Satchel & ba" sliced
    /// at a rail's edge.
    private func categoryTiles(pieces: [MolibooWardrobePiece]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 132 : 78), spacing: 10)],
                  alignment: .leading, spacing: 10) {
            tile(title: "All", symbol: "sparkles",
                 tint: Color(red: 0.98, green: 0.89, blue: 0.86),
                 count: pieces.count,
                 selected: category == nil) { category = nil }
                .accessibilityIdentifier("world.wardrobe.slot.all")
            ForEach(MolibooResidentWardrobeOffering.categories(pieces)) { item in
                tile(title: item.title, symbol: item.symbol, tint: item.tint,
                     count: pieces.filter { item.slots.contains($0.slot) }.count,
                     selected: category == item) { category = item }
                    .accessibilityIdentifier("world.wardrobe.slot.\(item.rawValue)")
            }
        }
    }

    private func tile(title: String, symbol: String, tint: Color, count: Int,
                      selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) { action() }
        } label: {
            VStack(spacing: 5) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: symbol)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(pastelInk)
                        .frame(maxWidth: .infinity).frame(height: 50)
                        .background(tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : Color.black.opacity(0.06),
                                          lineWidth: selected ? 2 : 0.75))
                        .shadow(color: selected ? Color.accentColor.opacity(0.20) : .black.opacity(0.04),
                                radius: selected ? 6 : 2, y: 2)
                    Text("\(count)")
                        .font(.system(size: 9, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(pastelInk.opacity(0.75))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.78), in: Capsule())
                        .padding(4)
                }
                Text(title)
                    .font(.caption.weight(selected ? .bold : .semibold))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2, reservesSpace: true)
                Capsule()
                    .fill(selected ? Color.accentColor : Color.clear)
                    .frame(width: 24, height: 3)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
        .accessibilityLabel("\(title), \(count) pieces")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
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
                // Clear keeps its space while the field is empty, so
                // the first typed letter never shifts the field.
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
            .frame(minHeight: 46)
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
                    .frame(minHeight: 46)
                    .background(Color.primary.opacity(0.055), in: Capsule())
            }
            .accessibilityIdentifier("world.wardrobe.sort")
        }
    }

    private func card(_ item: MolibooWardrobePiece, section: ResidentWardrobeCategory,
                      dna: MolibooGenesisDNA) -> some View {
        let worn = outfit.items[item.slot] == item.id
        return Button { onToggle(item) } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(colors: [section.tint, section.tint.opacity(0.55)],
                                             startPoint: .top, endPoint: .bottom))
                    // The actual piece on this being, same renderer
                    // and rig — never a generic symbol.
                    MolibooGenesisDNAFigure(
                        dna: dna, size: 96,
                        outfit: ResidentOutfit(items: [item.slot: item.id]))
                        .frame(maxWidth: .infinity).frame(height: 112)
                    Text(worn ? "Worn" : "Free")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(worn ? pastelInk : Color.white.opacity(0.92), in: Capsule())
                        .foregroundStyle(worn ? Color.white : pastelInk)
                        .padding(8)
                }
                .frame(height: 116)
                HStack(spacing: 6) {
                    Text(item.name).font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(2, reservesSpace: true)
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .opacity(worn ? 1 : 0)
                        .accessibilityHidden(true)
                }
                Text(item.line)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.primary.opacity(0.76))
                    .lineLimit(3, reservesSpace: true)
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
        .accessibilityLabel("\(item.name), \(worn ? "worn" : "not worn"), free on this iPhone")
        .accessibilityHint(worn ? "Tap to remove" : "Tap to wear")
        .accessibilityIdentifier("world.wardrobe.item.\(item.id)")
    }

    private var sceneRow: some View {
        MolibooHomeScenePicker(scene: scene, onScene: onScene)
    }
}
