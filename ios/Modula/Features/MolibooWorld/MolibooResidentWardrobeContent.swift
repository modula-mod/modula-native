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
// renderer, not a floating icon that can drift from what is worn. All ten
// pieces are free and cosmetic; there is no shop, price, rarity or stat,
// and the server wardrobe catalogue is not landed, so nothing here
// claims an account inventory. The painted language (soft category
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
    var scene: ShellScene
    var forceReduceMotion = false
    var bounceToken = 0
    var onToggle: (ResidentWearableItem) -> Void = { _ in }
    var onApplyLook: (ResidentOutfit) -> Void = { _ in }
    var onScene: (ShellScene) -> Void = { _ in }
    var onNatural: () -> Void = {}
    var onSeeItMove: () -> Void = {}

    @State private var category: ResidentWardrobeCategory?
    @State private var query = ""
    @State private var sort: MolibooWardrobeBrowse.Sort = .catalogue
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || forceReduceMotion }

    private var figure: AliveMolibooResidentFigure? {
        AliveMolibooResidentFigure.resolve(dna: companion.dna)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let figure, let dna = companion.dna {
                preview(figure: figure)
                looksRow(figure: figure, dna: dna)
                categoryTiles(family: figure.rig.family)
                searchAndSort
                if figure.rig.family == ResidentWearablesCatalogue.wisp {
                    Text("Made for a body that floats — no boots, no hands, nothing invented.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if figure.rig.family == ResidentWearablesCatalogue.sprite {
                    Text("Wings stay uncovered, so there is no cape here.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                shelves(figure: figure, dna: dna)
                sceneRow
                Text("Free, cosmetic, and saved on this iPhone for now. Signing out clears the local look. Removing everything returns your Moliboo exactly as they were born.")
                    .font(.caption).foregroundStyle(.secondary)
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

    private func visibleCategories(family: String) -> [ResidentWardrobeCategory] {
        let all = ResidentWearablesCatalogue.categories(family: family)
        return category.map { all.contains($0) ? [$0] : all } ?? all
    }

    private struct Shelf: Identifiable {
        let section: ResidentWardrobeCategory
        let items: [ResidentWearableItem]
        var id: String { section.id }
    }

    @ViewBuilder private func shelves(figure: AliveMolibooResidentFigure,
                                      dna: MolibooGenesisDNA) -> some View {
        let wornIDs = Set(outfit.items.values)
        let sections = visibleCategories(family: figure.rig.family).compactMap { section in
            let items = MolibooWardrobeBrowse.shown(
                ResidentWearablesCatalogue.items(category: section, family: figure.rig.family),
                query: query, sort: sort, wornIDs: wornIDs)
            return items.isEmpty ? nil : Shelf(section: section, items: items)
        }
        if sections.isEmpty {
            ContentUnavailableView.search(text: query.trimmingCharacters(in: .whitespacesAndNewlines))
                .accessibilityIdentifier("world.wardrobe.search.empty")
        } else {
            ForEach(sections) { shelf in
                let section = shelf.section, items = shelf.items
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(section.title).font(.headline)
                        Text("\(items.count)").font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)],
                              alignment: .leading, spacing: 12) {
                        ForEach(items) { item in card(item, section: section, dna: dna) }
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
    private func preview(figure: AliveMolibooResidentFigure) -> some View {
        let shape = RoundedRectangle(cornerRadius: 36, style: .continuous)
        return ZStack(alignment: .top) {
            GeometryReader { geo in
                Image(scene.molibooHomeAssetName)
                    .resizable().interpolation(.high).scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height + 180)
                    .offset(y: -120)
                    .clipped()
            }
            AliveMolibooResidentView(companion: companion, compact: true,
                                     forceReduceMotion: forceReduceMotion,
                                     bounceToken: bounceToken,
                                     outfit: outfit, ambientLife: false)
                .frame(maxWidth: .infinity).frame(height: 286).padding(.top, 34)
                .allowsHitTesting(false)
            VStack {
                HStack {
                    if !reduceMotion {
                        Button { onSeeItMove() } label: {
                            Label("See it move", systemImage: "hand.tap")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .background(.thinMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("world.wardrobe.move")
                    }
                    Spacer()
                    if !outfit.sanitised(family: figure.rig.family).isBare {
                        Button { onNatural() } label: {
                            Text("Back to natural")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .background(.thinMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("world.wardrobe.natural")
                    }
                }
                Spacer()
                HStack(spacing: 8) {
                    Text(companion.displayName)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                    Text(companion.isNamed ? "Yours · bonded" : "Not named yet")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(.thinMaterial, in: Capsule())
            }
            .padding(14)
        }
        .frame(height: 344)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
        .accessibilityIdentifier("world.wardrobe.preview")
    }

    /// Whole looks, previewed dressed. One tap wears the look; every
    /// piece can still come off on its own card.
    @ViewBuilder private func looksRow(figure: AliveMolibooResidentFigure,
                                       dna: MolibooGenesisDNA) -> some View {
        let looks = MolibooWardrobeBrowse.looks(family: figure.rig.family)
        if !looks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Looks").font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(looks) { look in
                            let worn = outfit.sanitised(family: figure.rig.family) == look.outfit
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
                                        if worn {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    Text(look.line).font(.caption).foregroundStyle(.secondary)
                                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(10)
                                .frame(width: 164, alignment: .leading)
                                .background(Color.primary.opacity(0.045),
                                            in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .stroke(worn ? Color.accentColor : Color.primary.opacity(0.08),
                                            lineWidth: worn ? 2 : 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(look.title) look\(worn ? ", worn" : "")")
                            .accessibilityHint("Wears \(look.outfit.items.count) real pieces together")
                            .accessibilityIdentifier("world.wardrobe.look.\(look.id)")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func categoryTiles(family: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                tile(title: "All", symbol: "sparkles",
                     tint: Color(red: 0.98, green: 0.89, blue: 0.86),
                     count: ResidentWearablesCatalogue.items(family: family).count,
                     selected: category == nil) { category = nil }
                    .accessibilityIdentifier("world.wardrobe.slot.all")
                ForEach(ResidentWearablesCatalogue.categories(family: family)) { item in
                    tile(title: item.title, symbol: item.symbol, tint: item.tint,
                         count: ResidentWearablesCatalogue.items(category: item, family: family).count,
                         selected: category == item) { category = item }
                        .accessibilityIdentifier("world.wardrobe.slot.\(item.rawValue)")
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func tile(title: String, symbol: String, tint: Color, count: Int,
                      selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.title3.weight(.semibold))
                    .foregroundStyle(pastelInk)
                    .frame(width: 58, height: 52)
                    .background(tint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(selected ? Color.accentColor : .clear, lineWidth: 2.2))
                Text(title).font(.caption.weight(selected ? .bold : .semibold))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Text("\(count)").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var searchAndSort: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search the wardrobe", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("world.wardrobe.search")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 36, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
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

    private func card(_ item: ResidentWearableItem, section: ResidentWardrobeCategory,
                      dna: MolibooGenesisDNA) -> some View {
        let worn = outfit.items[item.slot] == item.id
        return Button { onToggle(item) } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(colors: [section.tint, section.tint.opacity(0.55)],
                                             startPoint: .top, endPoint: .bottom))
                    // The piece on this being, same renderer and rig.
                    MolibooGenesisDNAFigure(
                        dna: dna, size: 96,
                        outfit: ResidentOutfit(items: [item.slot: item.id]))
                        .frame(maxWidth: .infinity).frame(height: 112)
                    // Fixed both ways, like the shelf under it: dark
                    // ink on white, or white on the ink when worn.
                    // Secondary text on white was light on light in
                    // a dark theme.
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
                        .foregroundStyle(.primary).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if worn {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(item.plainSentence)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(worn ? Color.accentColor : Color.primary.opacity(0.08),
                        lineWidth: worn ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.name), \(worn ? "worn" : "not worn"), free")
        .accessibilityHint(worn ? "Tap to remove" : "Tap to wear")
        .accessibilityIdentifier("world.wardrobe.item.\(item.id)")
    }

    private var sceneRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scene").font(.headline)
            HStack(spacing: 12) {
                ForEach([ShellScene.studio, .meadow, .library]) { choice in
                    Button { onScene(choice) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            GeometryReader { geo in
                                Image(choice.molibooHomeAssetName)
                                    .resizable().interpolation(.high).scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height + 60)
                                    .offset(y: -36).clipped()
                            }
                            .frame(height: 92)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(scene == choice ? Color.accentColor : .clear, lineWidth: 2.4))
                            .overlay(alignment: .topTrailing) {
                                if scene == choice {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(Color.white, Color.accentColor)
                                        .padding(6)
                                        .accessibilityHidden(true)
                                }
                            }
                            HStack(spacing: 5) {
                                Text(choice.title).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if scene == choice {
                                    Text("Current").font(.caption2.weight(.bold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("world.wardrobe.scene.\(choice.rawValue)")
                    .accessibilityAddTraits(scene == choice ? [.isSelected] : [])
                }
            }
        }
    }
}
