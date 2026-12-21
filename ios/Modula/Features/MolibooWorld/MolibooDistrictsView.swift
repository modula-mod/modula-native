import SwiftUI
import UIKit

// MARK: - Districts: the citizens' map (v1)
//
// One door, one truth. The Personal Moliboo is pinned outside and above
// the catalogue, unique and unnumbered; below them are the districts the
// bundled registry really describes. Open districts can be visited and
// their citizens met, preview-only. Districts the registry still calls
// draft are named places that are not yet open — a name and a palette
// chip, no citizens, no counts, no promises.
//
// No scene raster is relabelled as a district here: the painted sky
// isles are the World hero only, with no district claimed for them, and
// a district's
// card is its existing family theme and its own citizens' real figures.
// Citizen figures are the static cached thumbs the old picker used,
// bare and as themselves, never live rigs in a scrolling grid and never
// dressed in anyone's outfit. There is no rarity, price, unlock, earn
// rule or ownership word on this surface, because none exists.

/// A district's place identity: the registry accent when it carries
/// one, otherwise the family theme the app already uses. Accent is a
/// place, never a being's worth.
enum MolibooDistrictStyle {
    static func accent(_ district: MolibooDistrict) -> Color {
        district.family.accentHex.flatMap { Color(molibooHex: $0) }
            ?? MolibooCardGallery.stockTheme(familyId: district.id).accent
    }

    static func secondary(_ district: MolibooDistrict) -> Color {
        district.family.accentHex == nil
            ? MolibooCardGallery.stockTheme(familyId: district.id).secondary
            : accent(district).opacity(0.55)
    }
}

/// A place, drawn: sky in the district's own accent, a low sun,
/// far and near hills and a path to stand on. Original flat shapes,
/// static and identical under Reduce Motion — colour and ground so a
/// district reads as somewhere, not a pastel card. No raster is
/// relabelled as a district and no citizen is invented into it.
struct MolibooPosterScene: View {
    let accent: Color
    let secondary: Color
    var body: some View {
        Canvas { c, size in
            let w = size.width, h = size.height
            c.fill(Path(CGRect(origin: .zero, size: size)),
                   with: .linearGradient(Gradient(colors: [accent.opacity(0.72), secondary.opacity(0.45),
                                                           Color(red: 1, green: 0.94, blue: 0.82)]),
                                         startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            // Sun and its halo, top right, clear of the title.
            c.fill(Path(ellipseIn: CGRect(x: w*0.74, y: h*0.06, width: h*0.52, height: h*0.52)),
                   with: .color(.white.opacity(0.35)))
            c.fill(Path(ellipseIn: CGRect(x: w*0.79, y: h*0.13, width: h*0.34, height: h*0.34)),
                   with: .color(Color(red: 1, green: 0.88, blue: 0.58)))
            for (x,y,r) in [(0.12,0.16,0.05),(0.30,0.09,0.035),(0.58,0.18,0.04),(0.88,0.52,0.03)] {
                c.fill(Path(ellipseIn: CGRect(x: w*x, y: h*y, width: h*r*2, height: h*r)),
                       with: .color(.white.opacity(0.55)))
            }
            func hill(_ base: CGFloat, _ amp: CGFloat, _ colour: Color, _ phase: CGFloat) {
                var p = Path(); p.move(to: CGPoint(x: 0, y: h))
                for i in 0...40 {
                    let x = w * CGFloat(i)/40
                    p.addLine(to: CGPoint(x: x, y: h*base - sin(CGFloat(i)/40*3.4+phase)*h*amp))
                }
                p.addLine(to: CGPoint(x: w, y: h)); p.closeSubpath()
                c.fill(p, with: .color(colour))
            }
            hill(0.72, 0.07, accent.opacity(0.45), 0.6)
            hill(0.86, 0.05, accent.opacity(0.78), 2.4)
            // The path the citizens stand on.
            var path = Path()
            path.move(to: CGPoint(x: w*0.38, y: h)); path.addLine(to: CGPoint(x: w*0.47, y: h*0.84))
            path.addLine(to: CGPoint(x: w*0.58, y: h*0.84)); path.addLine(to: CGPoint(x: w*0.72, y: h))
            path.closeSubpath()
            c.fill(path, with: .color(Color(red: 0.96, green: 0.86, blue: 0.68).opacity(0.9)))
        }
        .accessibilityHidden(true)
    }
}

/// A citizen's own static figure. Bare, cached, never a live renderer
/// in a grid and never a substitute when art is missing.
struct MolibooCitizenThumb: View {
    let citizen: MolibooRegistryCharacter
    var size: CGFloat = 64

    var body: some View {
        Group {
            if let image = MolibooPortrait.thumb(for: citizen.key, dressed: false) {
                Image(uiImage: image).resizable().interpolation(.medium).scaledToFit()
            } else {
                Color(uiColor: .tertiarySystemFill)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// One citizen to meet. Read-only by construction: the tile navigates
/// to the citizen's detail and writes no kind key, care, memory or
/// wardrobe anywhere.
struct MolibooCitizenTile: View {
    let citizen: MolibooRegistryCharacter
    /// Shown in search, where citizens from several districts mix.
    var districtTitle: String?

    var body: some View {
        if let kind = citizen.kind {
            NavigationLink {
                MolibooCharacterDetailView(kind: kind)
            } label: {
                VStack(spacing: ModulaSpacing.xxs) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(LinearGradient(
                                colors: [Color(red: 0.87, green: 0.92, blue: 0.99),
                                         Color(red: 0.97, green: 0.90, blue: 0.87)],
                                startPoint: .top, endPoint: .bottom))
                        MolibooCitizenThumb(citizen: citizen, size: 82)
                    }
                    .frame(height: 92)
                    Text("#\(citizen.catalogueNumber)")
                        .font(.caption2.monospaced()).foregroundStyle(.secondary)
                    Text(citizen.name)
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(districtTitle ?? citizen.title)
                        .font(.caption2).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    // The action, in words: "Meet" alone explained
                    // nothing. The detail it opens is preview-only,
                    // which the district truth line states.
                    Text("Tap to meet")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 10).padding(.horizontal, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .foregroundStyle(.primary)
                .background(
                    RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
            }
            .buttonStyle(.plain)
            // The identifier the old picker tiles carried, kept because
            // UI tests pin it; the citizen moved, the name did not.
            .accessibilityIdentifier("world.collection.\(citizen.key)")
            .accessibilityLabel("\(citizen.name), number \(citizen.number), \(citizen.title). Meet. Preview only, not your Moliboo")
        }
    }
}

/// The Home door into the districts, replacing the inline family pager:
/// the citizens live in one place now, not in a second catalogue under
/// the resident's home.
struct MolibooDistrictsDoor: View {
    var action: () -> Void

    var body: some View {
        let districts = MolibooDistricts.all()
        let open = districts.filter(\.isOpen)
        let citizens = open.reduce(0) { $0 + $1.visibleCitizens.count }
        VStack(alignment: .leading, spacing: 14) {
            Text("Meet the citizens").font(.headline)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            Button(action: action) {
                HStack(spacing: ModulaSpacing.sm) {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                        Text("Districts")
                            .font(.system(.title3, design: .rounded).weight(.bold))
                        Text(open.isEmpty
                             ? "The named Moliboos of the World"
                             : "\(open.count) districts open · \(citizens) citizens to meet")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Named Moliboos who live in the World. Yours stays yours.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    // Real citizens in registry order, a preview of who
                    // lives there — nobody is a host.
                    HStack(spacing: -14) {
                        ForEach(Array(open.compactMap { $0.visibleCitizens.first }.prefix(3))) { citizen in
                            MolibooCitizenThumb(citizen: citizen, size: 58)
                        }
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                .padding(ModulaSpacing.md)
                .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
            .accessibilityIdentifier("world.districts.door")
            .accessibilityLabel("Districts. \(open.count) districts open, \(citizens) citizens to meet. Preview only")
        }
    }
}

struct MolibooDistrictsView: View {
    /// The Genesis resident, when the server has returned one. Nil is
    /// shown honestly; no being is invented to pin.
    var resident: MolibooGenesisCompanion?
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let districts = MolibooDistricts.all()
        Group {
            if districts.isEmpty {
                ContentUnavailableView("Districts unavailable", systemImage: "map",
                                       description: Text("The Moliboo registry could not be read."))
            } else {
                ScrollView {
                    MolibooDistrictsContent(personal: resident.map(MolibooPinnedPersonal.init),
                                            resident: resident,
                                            districts: districts,
                                            search: search,
                                            onPersonal: { dismiss() })
                        .padding(ModulaSpacing.md)
                        .padding(.bottom, 36)
                }
                .searchable(text: $search, prompt: "Search citizens by name or number")
            }
        }
        .navigationTitle("Districts")
        .accessibilityIdentifier("world.districts")
    }
}

/// The map itself, as content: the app wraps it in a scroll view and
/// navigation, and a render harness can show exactly the same view.
struct MolibooDistrictsContent: View {
    var personal: MolibooPinnedPersonal?
    var resident: MolibooGenesisCompanion?
    var districts: [MolibooDistrict]
    var search: String = ""
    var onPersonal: () -> Void = {}
    @State private var filterID: String?

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            worldHero
            personalCard
            if query.isEmpty {
                // Batch P: the tiles, their citizen count and the cards
                // re-filtered the open districts, and every not-yet-open
                // row re-filtered its own list just to ask whether it
                // was last. Same districts, bound once for this render.
                let open = districts.filter(\.isOpen)
                let notYetOpen = districts.filter { !$0.isOpen }
                districtTiles(open: open)
                Text("The numbered Moliboos are citizens of the World — the same for everyone, and glad to be met. Nobody is born as them.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(open.filter { filterID == nil || $0.id == filterID }) { district in
                    districtCard(district)
                }
                if filterID == nil, !notYetOpen.isEmpty {
                    ModulaSectionHeader(title: "Not yet open", style: .compact)
                        .padding(.top, ModulaSpacing.xs)
                    VStack(spacing: 0) {
                        ForEach(notYetOpen) { district in
                            notYetOpenRow(district)
                            if district.id != notYetOpen.last?.id { Divider().padding(.leading, 44) }
                        }
                    }
                    .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
                }
                Text("Citizens are previews to meet. Nothing here changes your Moliboo, their name, or their home.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                searchResults
            }
        }
    }

    /// The World, painted: original sky-isles art made for this
    /// surface. It claims no district and shows no citizen — the real
    /// places and beings are the cards below.
    private var worldHero: some View {
        ZStack(alignment: .leading) {
            GeometryReader { geo in
                Image("MolibooDistrictSkyIsles")
                    .resizable().interpolation(.high).scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height).clipped()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Meet the\ncitizens")
                    .font(.system(.title, design: .rounded).weight(.heavy))
                    .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.28))
                Text("The named Moliboos\nof the World")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.28).opacity(0.75))
            }
            .padding(.leading, 18)
        }
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Meet the citizens. The named Moliboos of the World")
        .accessibilityIdentifier("world.districts.hero")
    }

    /// Soft place tiles: every open district, its own accent and its
    /// real citizen count. Draft places are not filters to nothing.
    private func districtTiles(open: [MolibooDistrict]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                // The All tile is fixed pastel, so its mark is fixed
                // ink; the district tiles are a translucent accent
                // over the theme and keep the primary colour.
                districtTile(title: "All", accent: Color(red: 0.98, green: 0.89, blue: 0.86),
                             icon: Color(red: 0.10, green: 0.16, blue: 0.28),
                             count: open.reduce(0) { $0 + $1.visibleCitizens.count },
                             selected: filterID == nil) { filterID = nil }
                    .accessibilityIdentifier("world.districts.filter.all")
                ForEach(open) { district in
                    districtTile(title: district.title,
                                 accent: MolibooDistrictStyle.accent(district).opacity(0.35),
                                 count: district.visibleCitizens.count,
                                 selected: filterID == district.id) { filterID = district.id }
                        .accessibilityIdentifier("world.districts.filter.\(district.id)")
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func districtTile(title: String, accent: Color, icon: Color = .primary, count: Int,
                              selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: "map").font(.title3.weight(.semibold))
                    .foregroundStyle(icon)
                    .frame(width: 58, height: 52)
                    .background(accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(selected ? Color.accentColor : .clear, lineWidth: 2.2))
                Text(title).font(.caption.weight(selected ? .bold : .semibold))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text("\(count)").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 82)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    // MARK: Personal, pinned outside the catalogue

    @ViewBuilder private var personalCard: some View {
        if let personal {
            Button(action: onPersonal) {
                HStack(spacing: ModulaSpacing.sm) {
                    if let dna = personal.dna {
                        MolibooGenesisDNAFigure(dna: dna, size: 64).frame(width: 80, height: 80)
                    }
                    VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                        Text(personal.name)
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("\(personal.stateLabel) · unique and unnumbered")
                            .font(.subheadline.weight(.semibold))
                        Text("Visiting the districts with you. Tap to go home.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "house").foregroundStyle(.secondary)
                }
                .padding(ModulaSpacing.md)
                .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
            .accessibilityIdentifier("world.districts.personal")
            .accessibilityLabel("\(personal.name), yours, bonded, unique and unnumbered. Back to their home")
        } else {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: "pawprint").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    Text("Your Moliboo").font(.subheadline.weight(.semibold))
                    Text("Not here yet. The citizens below are nobody's Moliboo.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
            .accessibilityIdentifier("world.districts.personal")
        }
    }

    // MARK: Districts

    private func districtCard(_ district: MolibooDistrict) -> some View {
        let accent = MolibooDistrictStyle.accent(district)
        return NavigationLink {
            MolibooDistrictView(district: district, resident: resident)
        } label: {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                    // Fixed ink: the poster scene is pastel in both
                    // themes, so primary/secondary text (white and
                    // grey in dark) cannot sit on it.
                    VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                        Text(district.title)
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.28))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(cardLine(district))
                            .font(.subheadline)
                            .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.28).opacity(0.72))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        Text("\(district.visibleCitizens.count) citizens")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.28))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Color.white.opacity(0.78), in: Capsule())
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.28).opacity(0.72))
                    }
                    .padding(.top, 2)
                }
                HStack(spacing: ModulaSpacing.sm) {
                    ForEach(district.previewCitizens) { citizen in
                        MolibooCitizenThumb(citizen: citizen, size: 76)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.primary)
            .background {
                MolibooPosterScene(accent: accent, secondary: MolibooDistrictStyle.secondary(district))
                    .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
            }
            .overlay(
                RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                    .strokeBorder(accent.opacity(0.25), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("world.district.\(district.id)")
        .accessibilityLabel("\(district.title), \(district.visibleCitizens.count) citizens\(district.rangeLabel.map { ", \($0)" } ?? "")")
    }

    private func cardLine(_ district: MolibooDistrict) -> String {
        [district.subtitle, district.rangeLabel].compactMap { $0 }.joined(separator: " · ")
    }

    /// A named place and its palette chip. Not a button, no citizens,
    /// no count, no silhouette teasing unreviewed art.
    private func notYetOpenRow(_ district: MolibooDistrict) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Circle().fill(MolibooDistrictStyle.accent(district))
                .frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
            Text(district.title).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text("Not yet open").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, ModulaSpacing.md)
        .frame(minHeight: 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(district.title), not yet open")
        .accessibilityIdentifier("world.district.\(district.id)")
    }

    // MARK: Search (open districts only)

    @ViewBuilder private var searchResults: some View {
        let hits = MolibooDistricts.search(query, in: districts)
        if hits.isEmpty {
            ContentUnavailableView {
                Label("No citizens match", systemImage: "magnifyingglass")
            } description: {
                Text("Search the open districts by name or number, like Nebbi or #072.")
            }
            .accessibilityIdentifier("world.districts.search.empty")
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: ModulaSpacing.gutter)],
                      spacing: ModulaSpacing.gutter) {
                ForEach(hits) { hit in
                    MolibooCitizenTile(citizen: hit.citizen, districtTitle: hit.district.title)
                }
            }
            .accessibilityIdentifier("world.districts.search")
        }
    }
}
